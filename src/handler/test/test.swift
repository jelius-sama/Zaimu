/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import EmbeddedGlibc
import Shim
import Handler
import Web
import Parser

private var stateLock = pthread_mutex_t()
private var dataStore: Array<Swift.String> = Array.init()

private func initTestHandler() {
    pthread_mutex_init(&stateLock, nil)
}

private func testHandlerGet(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let req = r?.assumingMemoryBound(to: Request.self).pointee,
        let ctx = req.Context
    else {
        return result.err("empty request pointer received")
    }

    if let params = req.Params {
        for (key, value) in params.hashmap {
            string.print("Key: %S, Value: %S\n", key, value)
        }
    }

    if let params = req.Params {
        string.print(
            "dynamic path value = '%S'\n",
            PathParam.get(Unmanaged.passUnretained(params).toOpaque(), "test"))
    }

    pthread_mutex_lock(&stateLock)
    // Properly wrap each stored string in JSON quotes
    let responseBody =
        "[\(dataStore.joined(separator: ", "))]\n"
    pthread_mutex_unlock(&stateLock)

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }
    return result.ok_ptr(nil)
}

private func testHandlerPost(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let req = r?.assumingMemoryBound(to: Request.self).pointee,
        let ctx = req.Context
    else {
        return result.err("empty request pointer received")
    }
    guard let rawData = req.Body.data, req.Body.len > 0 else {
        Server.text(ctx, 400, "Missing Body\n")
        return result.ok_ptr(nil)
    }

    let bodyPtr = UnsafeRawPointer(rawData).bindMemory(to: UInt8.self, capacity: req.Body.len)
    let bodyBuffer = UnsafeBufferPointer(start: bodyPtr, count: req.Body.len)
    let bodyStr = Swift.String(decoding: bodyBuffer, as: UTF8.self)

    // NOTE: I could use my cutil's stack BUT swift doesn't support C Macros very well
    pthread_mutex_lock(&stateLock)
    // Store escaped and quoted JSON string representation
    dataStore.append("\"\(bodyStr)\"")
    pthread_mutex_unlock(&stateLock)

    Server.text(ctx, 201, "Stored successfully!\n")
    return result.ok_ptr(nil)
}

let TestHandler = TestHandlerNamespace(
    initialize: initTestHandler,
    get: testHandlerGet,
    post: testHandlerPost,
)
