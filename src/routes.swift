/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import Handler
import Web
import Shim

let HandleRegistry:
    Dictionary<String, Dictionary<Method, (Optional<UnsafeMutableRawPointer>) -> Result>> = {
        var routes:
            Dictionary<String, Dictionary<Method, (Optional<UnsafeMutableRawPointer>) -> Result>> =
                [
                    // TODO: Depending on auth state of the user we may need to forward this request to downstream service
                    string.new("/"): [
                        Method.GET: Handler.web.home,
                        Method.POST: TestHandler.post,  // or Handler.test.post (from import Handler, uses C header through modulemap)
                    ],
                    string.new("/_selfauth/error"): [
                        Method.GET: Handler.web.error
                    ],
                    string.new("/_selfauth/blocked"): [
                        Method.GET: Handler.web.blocked
                    ],
                    string.new("/_selfauth/api/sign-in"): [
                        Method.POST: Handler.auth.signIn
                    ],
                    string.new("/_selfauth/api/otp"): [
                        Method.POST: TestHandler.post
                    ],
                    string.new("/_selfauth/api/pow"): [
                        Method.POST: TestHandler.post
                    ],
                ]

        if let assets = Web.assets {
            for i in 0..<Web.count {
                let asset = assets[i]
                guard let path = asset.path, let data = asset.data else {
                    continue
                }

                let len = asset.len
                let mime = asset.mime

                routes[string.new(path), default: Dictionary.init()][.GET] = { r in
                    guard let req = r?.assumingMemoryBound(to: Request.self).pointee,
                        let ctx = req.Context
                    else {
                        return result.err("empty request pointer received")
                    }

                    Server.static_bytes(ctx, 200, data, len, mime)
                    return result.ok_ptr(nil)
                }
            }
        }

        return routes
    }()

let DynamicHandleRegistry: Array<DynamicRouteHandle> = [
    DynamicRouteHandle(
        Path: string.new("/api/{test}/handler"),
        Method: [
            Method.GET: TestHandler.get  // or Handler.test.post (from import Handler, uses C header through modulemap)
        ])
]

let WildcardHandleRegistry: Array<WildcardRouteHandle> = [
    WildcardRouteHandle(
        Path: string.new("/assets/**"),
        Method: [
            Method.GET: StaticAssetsHandler.get
        ])
    // WildcardRouteHandle(
    //     Path: string.new("/**.jpg"),
    //     Method: [
    //         Method.GET: TestHandler.get
    //     ]),
    // WildcardRouteHandle(
    //     Path: string.new("/**/media/*.mkv"),
    //     Method: [
    //         Method.GET: TestHandler.get
    //     ]),
]
