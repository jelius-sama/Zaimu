/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Handler

let Handler = HandlerNamespace(
    initialize: init_handler,
    test: TestHandler,
    web: WebHandler,
    auth: AuthHandler,
    assets: StaticAssetsHandler,
    zaimu: ZaimuHandler,
    healthCheck: health_check,
)

func init_handler() {
    TestHandler.initialize()
}
