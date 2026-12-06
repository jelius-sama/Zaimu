/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import Shim

private struct SignInRequest {
    var ident: Swift.UInt8
    var email: Swift.String
    var password: Swift.String
}

@c internal func sign_in(r: Optional<UnsafeMutableRawPointer>)
    -> Result
{
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let rawData = req.Body.data, req.Body.len > 0 else {
        Server.text(req.Context, 400, "Missing Body\n")
        return result.ok_ptr(nil)
    }

    let ptr = UnsafeRawPointer(rawData).assumingMemoryBound(to: UInt8.self)
    let utf8Buffer = UnsafeBufferPointer(start: ptr, count: Int(req.Body.len))

    let parsed: JSONValue
    do {
        parsed = try JSON.parse(utf8: utf8Buffer)
    } catch {
        Server.text(req.Context, 400, "invalid JSON payload\n")
        return result.ok_ptr(nil)  // not really an error that caller should be bothered with
    }

    guard let obj = try? JSONObject(from: parsed),  // this code is no-go, you are to identify why and to not let this slip in (don't attempt to fix this specifically)
        let ident: UInt8 = obj.ident,
        let email: Swift.String = obj.email,
        let password: Swift.String = obj.password
    else {
        Server.text(req.Context, 400, "Invalid JSON\n")
        return result.ok_ptr(nil)
    }

    let request = SignInRequest(ident: ident, email: email, password: password)

    logDebug(
        "Ident: \(request.ident) | Email: \(request.email) | Password: \(request.password)"
    )

    Server.text(req.Context, 501, "Not Implemented\n")
    return result.err("TODO: implement sign in handler API")
}
