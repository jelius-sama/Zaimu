/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef ZERODHA_MIGRATION_003_
#define ZERODHA_MIGRATION_003_

static const char *ZERODHA_MIGRATION_003 =
    "BEGIN;\n"

    "-- Kite has no notion of \"Index fund\" or \"Small cap fund\", and it reports ETFs\n"
    "-- like GOLDBEES as plain equity. Look each symbol up here when building a\n"
    "-- holding; fall back to a heuristic or \"Other\" when a symbol is missing.\n"
    "CREATE TABLE IF NOT EXISTS instrument_meta (\n"
    "    symbol        TEXT PRIMARY KEY,                                           -- Kite tradingsymbol\n"
    "    category      TEXT NOT NULL CHECK (length(trim(category)) > 0),            -- \"Index fund\", \"Small cap fund\", \"Gold\", ...\n"
    "    kind          TEXT CHECK (kind IN ('equity', 'etf', 'mutual_fund')),       -- NULL = trust what Kite says\n"
    "    display_name  TEXT                                                         -- NULL = use Kite's name\n"
    ") STRICT, WITHOUT ROWID;\n"

    "-- Kite access tokens expire every day (around 06:00 IST), so keep the current\n"
    "-- one somewhere that survives a restart. Single row. The api_key / api_secret\n"
    "-- belong in the server config, not here.\n"
    "-- This is a credential: keep the database file chmod 600, and encrypt the\n"
    "-- token before writing it if the file is ever backed up off the machine.\n"
    "CREATE TABLE IF NOT EXISTS zerodha_session (\n"
    "    id           INTEGER PRIMARY KEY CHECK (id = 1),\n"
    "    access_token TEXT NOT NULL,\n"
    "    kite_user_id TEXT,\n"
    "    obtained_at  TEXT NOT NULL,\n"
    "    expires_at   TEXT NOT NULL\n"
    ") STRICT;\n"

    "PRAGMA user_version = 3;\n"

    "COMMIT;\n";

#endif // ZERODHA_MIGRATION_003_
