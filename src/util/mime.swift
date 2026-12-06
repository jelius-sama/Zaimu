/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import EmbeddedGlibc
import Util

private let defaultMimeType: UnsafePointer<CChar> = {
    let staticStr: StaticString = "application/octet-stream"
    return UnsafeRawPointer(staticStr.utf8Start).assumingMemoryBound(to: CChar.self)
}()

private func makePermanentCString(_ s: Swift.String) -> UnsafePointer<CChar> {
    guard let ptr = strdup(s) else {
        fatalError("Out of memory duplicating MIME type string")
    }
    return UnsafePointer(ptr)
}

private func internMimeMap(_ rawMap: Dictionary<Swift.String, Swift.String>)
    -> Dictionary<Swift.String, UnsafePointer<CChar>>
{
    var internedPool: Dictionary<Swift.String, UnsafePointer<CChar>> = Dictionary.init()
    var finalMap: Dictionary<Swift.String, UnsafePointer<CChar>> = Dictionary.init()
    finalMap.reserveCapacity(rawMap.count)

    for (ext, mime) in rawMap {
        if let existingPtr = internedPool[mime] {
            finalMap[ext] = existingPtr
        } else {
            let newPtr = makePermanentCString(mime)
            internedPool[mime] = newPtr
            finalMap[ext] = newPtr
        }
    }

    return finalMap
}

private var mimeTypesMap: Dictionary<Swift.String, UnsafePointer<CChar>> = {
    var tempMap: Dictionary<Swift.String, Swift.String> = [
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
        return internMimeMap(tempMap)
    }
    defer { fclose(filePtr) }

    var lineBuf: Array<CChar> = Array.init(repeating: 0, count: 4096)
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
            tempMap[ext] = mimeValue
        }
    }

    return internMimeMap(tempMap)
}()

@c private func detect_mime_type(path: Optional<UnsafePointer<CChar>>)
    -> Optional<UnsafePointer<CChar>>
{
    guard let path else {
        return defaultMimeType
    }

    let pathStr = Swift.String(cString: path)

    // Extract filename after last '/'
    let filename: Substring
    if let slashIdx = pathStr.lastIndex(of: "/") {
        filename = pathStr[pathStr.index(after: slashIdx)...]
    } else {
        filename = pathStr[...]
    }

    // Extract extension after last '.'
    guard let dotIdx = filename.lastIndex(of: "."), dotIdx != filename.startIndex else {
        return defaultMimeType
    }

    let ext = Swift.String(filename[filename.index(after: dotIdx)...]).lowercased()
    if let matched = mimeTypesMap[ext] {
        return matched
    }
    return defaultMimeType
}

@c private func cleanup_mime_types() {
    if mimeTypesMap.isEmpty {
        return
    }

    // Deduplicate shared pointers before freeing to prevent double-free
    var uniquePointers: Set<UnsafeMutableRawPointer> = Set.init()
    for (_, ptr) in mimeTypesMap {
        uniquePointers.insert(UnsafeMutableRawPointer(mutating: ptr))
    }

    // Clear the map first so no dangling pointers remain accessible
    mimeTypesMap.removeAll(keepingCapacity: false)

    for rawPtr in uniquePointers {
        free(rawPtr)
    }
}

// FIXME: This does not belong to this file
let Util = UtilNamespace(
    mime: Mime(
        detect: detect_mime_type,
        cleanup: cleanup_mime_types,
    )
)
