/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import EmbeddedGlibc
import Shim
import Handler
import Parser

enum Method: Int {
    case GET, HEAD, POST, PUT, DELETE, CONNECT, OPTIONS, TRACE, PATCH, QUERY, UNKNOWN

    @inline(__always)
    private static func equals(_ data: UnsafeRawPointer, _ len: Int, _ literal: StaticString)
        -> Bool
    {
        len == literal.utf8CodeUnitCount && memcmp(data, literal.utf8Start, len) == 0
    }

    static func from(x: String) -> Method {
        guard let data = x.data else { return .UNKNOWN }
        let len = Int(x.len)

        switch len {
        case 3:
            if equals(data, len, "GET") { return .GET }
            if equals(data, len, "PUT") { return .PUT }
        case 4:
            if equals(data, len, "POST") { return .POST }
            if equals(data, len, "HEAD") { return .HEAD }
        case 5:
            if equals(data, len, "PATCH") { return .PATCH }
            if equals(data, len, "TRACE") { return .TRACE }
            if equals(data, len, "QUERY") { return .QUERY }
        case 6:
            if equals(data, len, "DELETE") { return .DELETE }
        case 7:
            if equals(data, len, "OPTIONS") { return .OPTIONS }
            if equals(data, len, "CONNECT") { return .CONNECT }
        default:
            break
        }

        return .UNKNOWN
    }
}

struct Request {
    let Context: Optional<OpaquePointer>
    let Path: String
    let Method: Method
    let Body: String
    let Params: Optional<PathParamBox>
}

struct DynamicRouteHandle {
    var Path: String
    let Method: Dictionary<Method, (Optional<UnsafeMutableRawPointer>) -> Result>
}

struct WildcardRouteHandle {
    var Path: String
    let Method: Dictionary<Method, (Optional<UnsafeMutableRawPointer>) -> Result>
}

public final class PathParamBox {
    var hashmap: Dictionary<String, String> = Dictionary.init()

    deinit {
        for (key, value) in hashmap {
            withUnsafePointer(to: key) { k in
                string.destroy(UnsafeMutablePointer(mutating: k))
            }
            withUnsafePointer(to: value) { v in
                string.destroy(UnsafeMutablePointer(mutating: v))
            }
        }
    }
}

@c(path_param_create)
public func createPathParam() -> Optional<UnsafeMutableRawPointer> {
    let box = PathParamBox()
    return Unmanaged.passRetained(box).toOpaque()
}

@c(path_param_insert)
public func insertPathParam(
    ctx: Optional<UnsafeMutableRawPointer>,
    key: String,
    value: String
) {
    guard let ctx = ctx else { return }

    let box = Unmanaged<PathParamBox>.fromOpaque(ctx).takeUnretainedValue()
    box.hashmap[key] = value
}

@c(path_param_get)
public func getPathParam(
    ctx: Optional<UnsafeMutableRawPointer>,
    key: UnsafePointer<CChar>,
) -> String {
    guard let ctx = ctx else { return String(data: nil, len: 0) }

    let box = Unmanaged<PathParamBox>.fromOpaque(ctx).takeUnretainedValue()
    var k = string.new(key)
    if let val = box.hashmap[k] {
        string.destroy(&k)
        return val
    } else {
        string.destroy(&k)
        return String(data: nil, len: 0)
    }
}

@c(path_param_destroy)
public func destroyPathParam(ctx: Optional<UnsafeMutableRawPointer>) {
    guard let ctx = ctx else { return }
    // Consuming the retained reference lets ARC run deinit and free the box.
    _ = Unmanaged<PathParamBox>.fromOpaque(ctx).takeRetainedValue()
}

func Route(req: Optional<OpaquePointer>, method: String, path: String, body: String) -> Result {
    let currentMethod = Method.from(x: method)
    let isAPIRequest: Bool = withUnsafePointer(to: path) { p in
        withUnsafePointer(to: APIPrefix) { prefix in
            string.has_prefix(
                UnsafeMutablePointer(mutating: p), UnsafeMutablePointer(mutating: prefix),
                StringFlags(
                    rawValue: CUTIL_STRF_CSTR.rawValue | CUTIL_STRF_PRESERVE_SOURCE.rawValue)
            );
        }
    }

    if isAPIRequest {
        logInfo("Zaimu API Request @", String.into(method), String.into(path))
    }

    if let routeMethods = HandleRegistry[path] {
        if let handler = routeMethods[currentMethod] {
            let r = Request(
                Context: req,
                Path: path,
                Method: currentMethod,
                Body: body,
                Params: nil
            )
            var handlerResult = withUnsafePointer(to: r) {
                handler(UnsafeMutablePointer(mutating: $0))
            }

            if result.is_err(&handlerResult) {
                logError(
                    "Zaimu API Handle @", String.into(method), "\(String.into(path)):",
                    String.into(handlerResult.error)
                )
                string.destroy(&handlerResult.error)
            }
            result.destroy(&handlerResult)
            return result.ok_ptr(nil)
        } else {
            Server.text(req, 405, "Method Not Allowed\n")
            return result.ok_ptr(nil)
        }
    }

    for handle in DynamicHandleRegistry {
        var parsing_r = parse_dynamic_path(handle.Path, path)
        if result.is_err(&parsing_r) {
            string.destroy(&parsing_r.error)
            result.destroy(&parsing_r)
            continue
        }

        let temp = result.unwrap_ptr(&parsing_r)
        let box = Unmanaged<PathParamBox>.fromOpaque(temp!).takeRetainedValue()

        let r = Request(
            Context: req,
            Path: path,
            Method: currentMethod,
            Body: body,
            Params: box
        )
        result.destroy(&parsing_r)

        if let handler = handle.Method[currentMethod] {
            var handlerResult = withUnsafePointer(to: r) {
                handler(UnsafeMutablePointer(mutating: $0))
            }

            if result.is_err(&handlerResult) {
                logError(
                    "Zaimu API Handle @", String.into(method), "\(String.into(path)):",
                    String.into(handlerResult.error)
                )
                string.destroy(&handlerResult.error)
            }
            result.destroy(&handlerResult)
            return result.ok_ptr(nil)
        } else {
            Server.text(req, 405, "Method Not Allowed\n")
            return result.ok_ptr(nil)
        }
    }

    for handle in WildcardHandleRegistry {
        if !WildcardPathParser.matchWildcard(handle.Path, path) {
            continue
        }

        if let handler = handle.Method[currentMethod] {
            let r = Request(
                Context: req,
                Path: path,
                Method: currentMethod,
                Body: body,
                Params: nil
            )
            var handlerResult = withUnsafePointer(to: r) {
                handler(UnsafeMutablePointer(mutating: $0))
            }

            if result.is_err(&handlerResult) {
                logError(
                    "Zaimu API Handle @", String.into(method), "\(String.into(path)):",
                    String.into(handlerResult.error)
                )
                string.destroy(&handlerResult.error)
            }
            result.destroy(&handlerResult)
            return result.ok_ptr(nil)
        } else {
            Server.text(req, 405, "Method Not Allowed\n")
            return result.ok_ptr(nil)
        }
    }

    if isAPIRequest {
        Server.text(req, 404, "Not Found\n")
    } else {
        let r = Request(
            Context: req,
            Path: path,
            Method: currentMethod,
            Body: body,
            Params: nil
        )
        var handlerResult = withUnsafePointer(to: r) {
            WebHandler.notFound(UnsafeMutablePointer(mutating: $0))
        }

        if result.is_err(&handlerResult) {
            logError(
                "Zaimu API Handle @", String.into(method), "\(String.into(path)):",
                String.into(handlerResult.error)
            )
            string.destroy(&handlerResult.error)
        }
        result.destroy(&handlerResult)
    }

    return result.ok_ptr(nil)
}
