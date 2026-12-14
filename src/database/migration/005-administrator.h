/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef ADMINISTRATOR_MIGRATION_005_
#define ADMINISTRATOR_MIGRATION_005_

static const char *ADMINISTRATOR_MIGRATION_005 =
    "BEGIN;\n"

    "-- Singleton configuration and operational metadata for the administrator.\n"
    "-- Not used for authentication; stores per-user runtime settings such as\n"
    "-- statement decryption passwords and ingestion preferences.\n"
    "-- Contains sensitive values: keep the database file chmod 600.\n"
    "CREATE TABLE IF NOT EXISTS administrator_config (\n"
    "    id                     INTEGER PRIMARY KEY CHECK (id = 1),\n"
    "    sbi_statement_password TEXT CHECK (sbi_statement_password IS NULL OR length(trim(sbi_statement_password)) > 0),\n"
    "    updated_at             TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))\n"
    ") STRICT;\n"

    "-- Seed the singleton row so callers can simply UPDATE without checking existence.\n"
    "INSERT OR IGNORE INTO administrator_config (id) VALUES (1);\n"

    "PRAGMA user_version = 5;\n"

    "COMMIT;\n";

#endif // ADMINISTRATOR_MIGRATION_005_
