/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import Handler
import Shim
import Web

private var isHandleRegistryInitialized: Swift.Bool = false
private var isDynamicRegistryInitialized: Swift.Bool = false
private var isWildcardRegistryInitialized: Swift.Bool = false

internal var HandleRegistry:
    Dictionary<String, Dictionary<Method, (Optional<UnsafeMutableRawPointer>) -> Result>> = {
        isHandleRegistryInitialized = true

        var routes:
            Dictionary<String, Dictionary<Method, (Optional<UnsafeMutableRawPointer>) -> Result>> =
                [
                    string.new("/"): [
                        Method.GET: Handler.web.home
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
                    string.new("/api/health"): [
                        Method.GET: Handler.healthCheck
                    ],
                    string.new("/api/recurring"): [
                        Method.GET: Handler.zaimu.getRecurringRules,
                        Method.POST: Handler.zaimu.postRecurringRules,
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
                    guard let r else {
                        return result.err("empty request pointer received")
                    }
                    let req = r.assumingMemoryBound(to: Request.self).pointee
                    guard let ctx = req.Context else {
                        return result.err("empty request context received")
                    }

                    Server.static_bytes(ctx, 200, data, len, mime)
                    return result.ok_ptr(nil)
                }
            }
        }

        return routes
    }()

internal var DynamicHandleRegistry: Array<DynamicRouteHandle> = {
    isDynamicRegistryInitialized = true

    return [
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
        DynamicRouteHandle(
            Path: string.new("/api/recurring/{id}"),
            Method: [
                Method.GET: Handler.zaimu.getRecurringRule,
                Method.PATCH: Handler.zaimu.patchRecurringRules,
                Method.DELETE: Handler.zaimu.deleteRecurringRules,
            ]),
    ]
}()

internal var WildcardHandleRegistry: Array<WildcardRouteHandle> = {
    isWildcardRegistryInitialized = true

    return [
        WildcardRouteHandle(
            Path: string.new("/assets/**"),
            Method: [
                Method.GET: StaticAssetsHandler.get
            ])
    ]
}()

func destroyRouteRegistry() {
    if isHandleRegistryInitialized {
        let keys = Array<String>(HandleRegistry.keys)
        HandleRegistry.removeAll(keepingCapacity: false)
        for var key in keys {
            string.destroy(&key)
        }
        isHandleRegistryInitialized = false
    }

    if isDynamicRegistryInitialized {
        let entries = DynamicHandleRegistry
        DynamicHandleRegistry.removeAll(keepingCapacity: false)
        for entry in entries {
            var path = entry.Path
            string.destroy(&path)
        }
        isDynamicRegistryInitialized = false
    }

    if isWildcardRegistryInitialized {
        let entries = WildcardHandleRegistry
        WildcardHandleRegistry.removeAll(keepingCapacity: false)
        for entry in entries {
            var path = entry.Path
            string.destroy(&path)
        }
        isWildcardRegistryInitialized = false
    }
}
