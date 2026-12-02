/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import Handler
import Shim
import Web

private let indexAsset: Optional<web_asset> = Web.GetAsset(
    String(
        data: UnsafeMutablePointer(
            mutating: ("/index.html" as StaticString).utf8Start.withMemoryRebound(
                to: CChar.self, capacity: 11
            ) { $0 }), len: 11))?.pointee

private func getIndexHTML(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let req = r?.assumingMemoryBound(to: Request.self).pointee,
        let ctx = req.Context
    else {
        return result.err("empty request pointer received")
    }

    guard let asset = indexAsset, let data = asset.data else {
        return result.err("index.html not found in web bundle")
    }

    Server.static_bytes(ctx, 200, data, asset.len, asset.mime)
    return result.ok_ptr(nil)
}

let WebHandler = WebHandlerNamespace(
    home: getIndexHTML,
    error: getIndexHTML,
    blocked: getIndexHTML,
    notFound: getIndexHTML
)
