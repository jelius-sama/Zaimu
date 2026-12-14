/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import SQLite

let migrations: Array<UnsafePointer<CChar>> = [
    TRANSACTION_MIGRATION_001,
    FUND_MIGRATION_002,
    ZERODHA_MIGRATION_003,
    FUND_MIGRATION_004,
    ADMINISTRATOR_MIGRATION_005,
]
