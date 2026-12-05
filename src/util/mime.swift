/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import EmbeddedGlibc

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

public func detectMimeType(_ path: Swift.String) -> Swift.String {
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
