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
                    string.new("/api/months"): [
                        Method.GET: Handler.zaimu.getMonths
                    ],
                    string.new("/api/dashboard"): [
                        Method.GET: Handler.zaimu.getDashboardData
                    ],
                    string.new("/api/transactions"): [
                        Method.GET: Handler.zaimu.getTransactionData,
                        Method.POST: Handler.zaimu.postTransactionData,
                    ],
                    string.new("/api/planning"): [
                        Method.GET: Handler.zaimu.getPlanningData
                    ],
                    string.new("/api/planning/settings"): [
                        Method.PUT: Handler.zaimu.putPlanningSettings
                    ],
                    string.new("/api/planning/plans"): [
                        Method.POST: Handler.zaimu.postPlanningPlans
                    ],
                    string.new("/api/planning/goals"): [
                        Method.POST: Handler.zaimu.postPlanningGoals
                    ],
                    string.new("/api/funds"): [
                        Method.GET: Handler.zaimu.getFunds,
                        Method.POST: Handler.zaimu.postFunds,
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
        ]),
    DynamicRouteHandle(
        Path: string.new("/api/transactions/{id}"),
        Method: [
            Method.PATCH: Handler.zaimu.patchTransactionData
        ]),
    DynamicRouteHandle(
        Path: string.new("/api/planning/plans/{id}"),
        Method: [
            Method.PUT: Handler.zaimu.putPlanningPlans,
            Method.DELETE: Handler.zaimu.deletePlanningPlans,
        ]),
    DynamicRouteHandle(
        Path: string.new("/api/planning/goals/{id}"),
        Method: [
            Method.PUT: Handler.zaimu.putPlanningGoals,
            Method.DELETE: Handler.zaimu.deletePlanningGoals,
        ]),
    DynamicRouteHandle(
        Path: string.new("/api/funds/{id}"),
        Method: [
            Method.PUT: Handler.zaimu.putFunds,
            Method.DELETE: Handler.zaimu.deleteFunds,
        ]),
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
