/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef FUND_MIGRATION_002_
#define FUND_MIGRATION_002_

static const char *FUND_MIGRATION_002 =
    "BEGIN;\n"

    "-- ------------------------------------------------------------ planning_settings\n"
    "-- Exactly one row (id = 1), created below so GET /api/planning always finds it.\n"
    "CREATE TABLE IF NOT EXISTS planning_settings (\n"
    "    id                   INTEGER PRIMARY KEY CHECK (id = 1),\n"
    "    monthly_income_minor INTEGER NOT NULL DEFAULT 0 CHECK (monthly_income_minor >= 0)\n"
    ") STRICT;\n"

    "INSERT OR IGNORE INTO planning_settings (id) VALUES (1);\n"

    "-- -------------------------------------------------------------------- sip_plans\n"
    "-- A recurring monthly investment (SIP, RD, PPF deposit ...).\n"
    "CREATE TABLE IF NOT EXISTS sip_plans (\n"
    "    id                  INTEGER PRIMARY KEY AUTOINCREMENT,\n"
    "    name                TEXT    NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),\n"
    "    instrument          TEXT    NOT NULL CHECK (instrument IN ('index_fund', 'equity_mf', 'stock', 'debt', 'gold', 'ppf', 'fd', 'other')),\n"
    "    monthly_minor       INTEGER NOT NULL CHECK (monthly_minor >= 0),\n"
    "    step_up_pct         REAL    NOT NULL DEFAULT 0 CHECK (step_up_pct BETWEEN 0 AND 100),\n"
    "    expected_return_pct REAL    NOT NULL CHECK (expected_return_pct BETWEEN -50 AND 100),\n"
    "    current_value_minor INTEGER NOT NULL DEFAULT 0 CHECK (current_value_minor >= 0),\n"
    "    created_at          TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"
    "    updated_at          TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))\n"
    ") STRICT;\n"

    "CREATE TRIGGER IF NOT EXISTS trg_sip_plans_updated AFTER UPDATE ON sip_plans\n"
    "FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at\n"
    "BEGIN\n"
    "    UPDATE sip_plans SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;\n"
    "END;\n"

    "-- ------------------------------------------------------------------------ goals\n"
    "CREATE TABLE IF NOT EXISTS goals (\n"
    "    id                  INTEGER PRIMARY KEY AUTOINCREMENT,\n"
    "    name                TEXT    NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),\n"
    "    target_minor        INTEGER NOT NULL CHECK (target_minor > 0),\n"
    "    -- \"YYYY-MM\"\n"
    "    target_date         TEXT    NOT NULL CHECK (target_date GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]' AND substr(target_date, 6, 2) BETWEEN '01' AND '12'),\n"
    "    current_minor       INTEGER NOT NULL DEFAULT 0 CHECK (current_minor >= 0),\n"
    "    monthly_minor       INTEGER NOT NULL DEFAULT 0 CHECK (monthly_minor >= 0),\n"
    "    expected_return_pct REAL    NOT NULL CHECK (expected_return_pct BETWEEN -50 AND 100),\n"
    "    created_at          TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"
    "    updated_at          TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))\n"
    ") STRICT;\n"

    "CREATE TRIGGER IF NOT EXISTS trg_goals_updated AFTER UPDATE ON goals\n"
    "FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at\n"
    "BEGIN\n"
    "    UPDATE goals SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;\n"
    "END;\n"

    "-- ---------------------------------------------------------------------- funds\n"
    "-- An envelope: a monthly allocation plus the categories whose spending draws\n"
    "-- from it. The UI works out \"spent\" itself from /api/dashboard's by_category.\n"
    "-- `position` is the list order; when two funds claim a category the first wins.\n"
    "CREATE TABLE IF NOT EXISTS funds (\n"
    "    id            INTEGER PRIMARY KEY AUTOINCREMENT,\n"
    "    name          TEXT    NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),\n"
    "    monthly_minor INTEGER NOT NULL CHECK (monthly_minor >= 0),\n"
    "    position      INTEGER NOT NULL DEFAULT 0,\n"
    "    created_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"
    "    updated_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))\n"
    ") STRICT;\n"

    "CREATE TRIGGER IF NOT EXISTS trg_funds_updated AFTER UPDATE ON funds\n"
    "FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at\n"
    "BEGIN\n"
    "    UPDATE funds SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;\n"
    "END;\n"

    "-- Deliberately NOT unique on category_id: the API allows two funds to list the\n"
    "-- same category (the first one in list order gets the spending).\n"
    "CREATE TABLE IF NOT EXISTS fund_categories (\n"
    "    fund_id     INTEGER NOT NULL REFERENCES funds (id) ON DELETE CASCADE,\n"
    "    category_id INTEGER NOT NULL REFERENCES categories (id) ON DELETE CASCADE,\n"
    "    position    INTEGER NOT NULL DEFAULT 0, -- order the user typed them in\n"
    "    PRIMARY KEY (fund_id, category_id)\n"
    ") STRICT, WITHOUT ROWID;\n"

    "CREATE INDEX IF NOT EXISTS ix_fund_categories_category ON fund_categories (category_id);\n"

    "PRAGMA user_version = 2;\n"

    "COMMIT;\n";

#endif // FUND_MIGRATION_002_
