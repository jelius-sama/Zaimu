# Code Style Guide

This document defines the coding standards and conventions for the **Zaimu** codebase.

---

## General Rules

### License Header
Every source file in the repository **must** begin with the project's SPDX license and copyright header:

```swift
/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 First Last <author@domain.tld>
 */
```

---

## Swift

### 1. Explicit Generic Type Syntax (`<>`)
Always use explicit generic angle-bracket syntax (`Optional<T>`, `Array<T>`, `Dictionary<K, V>`) rather than syntactic sugar (`T?`, `[T]`, `[K: V]`).

```swift
// Preferred
private var dataStore: Array<Swift.String> = Array.init()
private let indexAsset: Optional<web_asset> = nil
private let mimeTypes: Dictionary<Swift.String, Swift.String> = Dictionary.init()

// Avoid
private var dataStore: [String] = []
private let indexAsset: web_asset? = nil
private let mimeTypes: [String: String] = [:]
```

### 2. Explicit Optional Unwrapping
Avoid implicit or chained optional chaining (`?.`) when accessing values or evaluating conditions. Explicitly unwrap optionals with `guard let` or `if let`, and use explicit comparisons (`!= nil` / `== nil` or `0` checks) where appropriate.

```swift
// Preferred
guard let r else {
    return result.err("empty request pointer received")
}
let req = r.assumingMemoryBound(to: Request.self).pointee

guard let ctx = req.Context else {
    return result.err("empty request context received")
}

// Avoid
guard let req = r?.assumingMemoryBound(to: Request.self).pointee,
      let ctx = req.Context
else {
    return result.err("empty request pointer received")
}
```

### 3. Standard Library Disambiguation
Because C utility modules (`Cutil`, `EmbeddedGlibc`, `Shim`) are imported alongside Swift code, qualify Swift standard library types (such as `Swift.String` or `Swift.UInt8`) where name collisions with C symbols can occur.

```swift
private struct SignInRequest {
    var ident: Swift.UInt8
    var email: Swift.String
    var password: Swift.String
}
```

### 4. HTTP Handler Signatures & C Interop
All HTTP route handlers exposed to the C server layer must use the standard `@c` calling convention signature accepting `Optional<UnsafeMutableRawPointer>` and returning `Result`:

```swift
@c internal func handler_name(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    // Handle request...

    return result.ok_ptr(nil)
}
```
Full minimal example:
```swift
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
```

* **Client Errors (4xx):** Send the HTTP response directly via `Server.*` and return `result.ok_ptr(nil)` so the caller treats the request lifecycle as cleanly handled.
* **Internal / Server Errors (5xx / failures):** Return `result.err("<message>")` to propagate errors to the caller.

### 5. Imports & Visibility
* Sort `import` statements alphabetically at the top of the file beneath the license header.
* Default to `private` for file-local helpers, state, and request/response DTO structs; use `internal` only for symbols shared across the `Zaimu` module.

```swift
import Cutil
import EmbeddedGlibc
import Handler
import Shim
```

### 6. Leverage Implicit Type & C-String Inference
When Swift can automatically infer a type or implicitly bridge a string literal to a C pointer (`UnsafePointer<CChar>`), avoid redundant `.withCString` closures or explicit intermediate conversions.

```swift
// Preferred
let filePtr = fopen("/etc/mime.types", "re")
guard let filePtr else {
    ...
}

// Avoid
let filePtr = "/etc/mime.types".withCString { cPath in
    fopen(cPath, "re")
}
guard let filePtr else {
    ...
}
```
