/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import EmbeddedGlibc
import Handler
import Shim

private let assetRootDir: Swift.String = {
    if Zaimu.build == Release {
        guard let dataDirPtr = Zaimu.dataDir else {
            return "."
        }
        let dir = Swift.String(cString: dataDirPtr)
        return dir.hasSuffix("/") ? Swift.String(dir.dropLast()) : dir
    } else {
        var cwdBuf = Array<CChar>(repeating: 0, count: Int(PATH_MAX))
        guard getcwd(&cwdBuf, cwdBuf.count) != nil else {
            return "."
        }
        return Swift.String(cString: cwdBuf)
    }
}()

private func sanitizeAssetPath(_ rawUrlPath: Swift.String) -> Optional<Swift.String> {
    // Strip query string or fragment if present
    let cleanPath: Swift.String
    if let queryIdx = rawUrlPath.firstIndex(of: "?") {
        cleanPath = Swift.String(rawUrlPath[..<queryIdx])
    } else {
        cleanPath = rawUrlPath
    }

    // Must start with "/assets/"
    guard cleanPath.hasPrefix("/assets/") else {
        return Optional<Swift.String>.none
    }

    // Reject null bytes
    guard !cleanPath.utf8.contains(0) else {
        return Optional<Swift.String>.none
    }

    // Validate path segments against directory traversal (".." or ".")
    var normalizedSegments = Array<Swift.String>()
    let components = cleanPath.split(separator: "/", omittingEmptySubsequences: true)

    for segment in components {
        if segment == "." || segment == ".." {
            return Optional<Swift.String>.none
        }
        // Reject URL-encoded traversal attempts (%2e, %2f, %5c)
        let lower = segment.lowercased()
        if lower.contains("%2e") || lower.contains("%2f") || lower.contains("%5c")
            || lower.contains("\\")
        {
            return Optional<Swift.String>.none
        }
        normalizedSegments.append(Swift.String(segment))
    }

    // Must point to an actual file inside /assets/, not just "/assets/"
    guard normalizedSegments.count >= 2 else {
        return Optional<Swift.String>.none
    }

    return Optional<Swift.String>.some("/" + normalizedSegments.joined(separator: "/"))
}

private let mimeTypesMap: Dictionary<Swift.String, Swift.String> = {
    // Minimal fallback in case /etc/mime.types is absent
    var map: Dictionary<Swift.String, Swift.String> = [
        "html": "text/html; charset=utf-8",
        "htm": "text/html; charset=utf-8",
        "css": "text/css; charset=utf-8",
        "js": "application/javascript; charset=utf-8",
        "mjs": "application/javascript; charset=utf-8",
        "json": "application/json; charset=utf-8",
        "svg": "image/svg+xml",
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "webp": "image/webp",
        "ico": "image/x-icon",
        "woff2": "font/woff2",
        "woff": "font/woff",
        "wasm": "application/wasm",
        "txt": "text/plain; charset=utf-8",
    ]

    let filePtr = "/etc/mime.types".withCString { cPath in
        fopen(cPath, "re")
    }
    guard let filePtr else {
        return map
    }
    defer { fclose(filePtr) }

    var lineBuf = Array<CChar>(repeating: 0, count: 4096)
    while fgets(&lineBuf, Int32(lineBuf.count), filePtr) != nil {
        let rawLine = Swift.String(cString: lineBuf)

        // Strip comments starting with '#'
        let cleanLine: Substring
        if let commentIdx = rawLine.firstIndex(of: "#") {
            cleanLine = rawLine[..<commentIdx]
        } else {
            cleanLine = rawLine[...]
        }

        // Split by whitespace
        let tokens = cleanLine.split(whereSeparator: {
            $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\n"
        })
        guard tokens.count >= 2 else {
            continue
        }

        let baseMime = Swift.String(tokens[0])
        // Append utf-8 charset for text/*, application/javascript, and application/json
        let mimeValue: Swift.String
        if baseMime.hasPrefix("text/")
            || baseMime == "application/javascript"
            || baseMime == "application/json"
        {
            mimeValue = baseMime + "; charset=utf-8"
        } else {
            mimeValue = baseMime
        }

        for i in 1..<tokens.count {
            let ext = Swift.String(tokens[i]).lowercased()
            map[ext] = mimeValue
        }
    }

    return map
}()

private func detectMimeType(_ path: Swift.String) -> Swift.String {
    // Extract filename after last '/'
    let filename: Substring
    if let slashIdx = path.lastIndex(of: "/") {
        filename = path[path.index(after: slashIdx)...]
    } else {
        filename = path[...]
    }

    // Extract extension after last '.'
    guard let dotIdx = filename.lastIndex(of: "."), dotIdx != filename.startIndex else {
        return "application/octet-stream"
    }

    let ext = Swift.String(filename[filename.index(after: dotIdx)...]).lowercased()
    if let matched = mimeTypesMap[ext] {
        return matched
    }
    return "application/octet-stream"
}

@c private func get_asset(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let urlPtr = req.Path.data, req.Path.len > 0 else {
        Server.text(ctx, 404, "Not Found\n")
        return result.ok_ptr(nil)
    }

    let urlRawPtr = UnsafeRawPointer(urlPtr).assumingMemoryBound(to: UInt8.self)
    let urlBuffer = UnsafeBufferPointer<UInt8>(start: urlRawPtr, count: Int(req.Path.len))
    let rawUrlPath = Swift.String(decoding: urlBuffer, as: UTF8.self)

    guard let safeRelativePath = sanitizeAssetPath(rawUrlPath) else {
        Server.text(ctx, 404, "Not Found\n")
        return result.ok_ptr(nil)
    }

    let fullPath = assetRootDir + safeRelativePath

    // Verify canonical path via realpath() to prevent symlink escape outside assetRootDir/assets
    var resolvedBuf = Array<CChar>(repeating: 0, count: Int(PATH_MAX))
    let resolvedPtr = fullPath.withCString { cPath in
        realpath(cPath, &resolvedBuf)
    }
    guard resolvedPtr != nil else {
        Server.text(ctx, 404, "Not Found\n")
        return result.ok_ptr(nil)
    }
    let resolvedPath = Swift.String(cString: resolvedBuf)

    var expectedPrefixBuf = Array<CChar>(repeating: 0, count: Int(PATH_MAX))
    let baseAssetsDir = assetRootDir + "/assets"
    let expectedPrefixPtr = baseAssetsDir.withCString { cBase in
        realpath(cBase, &expectedPrefixBuf)
    }
    guard expectedPrefixPtr != nil else {
        Server.text(ctx, 404, "Not Found\n")
        return result.ok_ptr(nil)
    }
    let resolvedBaseDir = Swift.String(cString: expectedPrefixBuf) + "/"

    guard resolvedPath.hasPrefix(resolvedBaseDir) else {
        Server.text(ctx, 404, "Not Found\n")
        return result.ok_ptr(nil)
    }

    // Ensure target is a regular file (not a directory or special device)
    var fileStat = stat()
    let statOk = resolvedPath.withCString { cResolved in
        stat(cResolved, &fileStat) == 0
    }
    guard statOk, (fileStat.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
        Server.text(ctx, 404, "Not Found\n")
        return result.ok_ptr(nil)
    }

    let fileSize = Int(fileStat.st_size)
    let mime = detectMimeType(resolvedPath)

    if fileSize == 0 {
        mime.withCString { mimePtr in
            Server.bytes(ctx, 200, nil, 0, mimePtr)
        }
        return result.ok_ptr(nil)
    }

    let filePtr = resolvedPath.withCString { cResolved in
        fopen(cResolved, "rbe")
    }
    guard let filePtr else {
        Server.text(ctx, 404, "Not Found\n")
        return result.ok_ptr(nil)
    }
    defer { fclose(filePtr) }

    guard let buf = malloc(fileSize) else {
        return result.err("failed to allocate memory for asset")
    }
    defer { free(buf) }

    let totalRead = fread(buf, 1, fileSize, filePtr)
    guard totalRead == fileSize else {
        return result.err("failed to read asset file")
    }

    mime.withCString { mimePtr in
        Server.bytes(ctx, 200, buf, totalRead, mimePtr)
    }

    return result.ok_ptr(nil)
}

let StaticAssetsHandler = StaticAssetsHandlerNamespace(
    get: get_asset,
)
