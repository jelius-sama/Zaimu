/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef TRANSACTION_MIGRATION_001_
#define TRANSACTION_MIGRATION_001_

static const char *TRANSACTION_MIGRATION_001 =
    "BEGIN;\n"

    "-- ---------------------------------------------------------------- categories\n"
    "-- \"Food\", \"Groceries\", ... Names are unique ignoring case (\"food\" == \"Food\"),\n"
    "-- matching how funds match spending to categories. The API shows the name.\n"
    "CREATE TABLE IF NOT EXISTS categories (\n"
    "    id   INTEGER PRIMARY KEY AUTOINCREMENT,\n"
    "    name TEXT NOT NULL COLLATE NOCASE UNIQUE CHECK (length(trim(name)) BETWEEN 1 AND 60)\n"
    ") STRICT;\n"

    "-- ---------------------------------------------------------------------- tags\n"
    "-- Stored without the leading '#'. Commas are banned because the UI edits tags\n"
    "-- as a comma separated list.\n"
    "CREATE TABLE IF NOT EXISTS tags (\n"
    "    id   INTEGER PRIMARY KEY AUTOINCREMENT,\n"
    "    name TEXT NOT NULL COLLATE NOCASE UNIQUE CHECK (length(name) BETWEEN 1 AND 40 AND instr(name, ',') = 0)\n"
    ") STRICT;\n"

    "-- --------------------------------------------------------------- transactions\n"
    "CREATE TABLE IF NOT EXISTS transactions (\n"
    "    id           INTEGER PRIMARY KEY AUTOINCREMENT,\n"

    "    -- Immutable through the API (PATCH may only touch merchant, category, description, tags)\n"
    "    occurred_at  TEXT    NOT NULL CHECK (julianday(occurred_at) IS NOT NULL AND occurred_at LIKE '%Z'),\n"
    "    amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),\n"
    "    direction    TEXT    NOT NULL CHECK (direction IN ('expense', 'income')),\n"
    "    method       TEXT    NOT NULL CHECK (method IN ('UPI', 'CARD', 'NETBANKING', 'NEFT', 'IMPS', 'ATM', 'WALLET', 'CASH', 'OTHER')),\n"
    "    source       TEXT    NOT NULL CHECK (source IN ('upi_notification', 'email', 'scheduled', 'statement', 'manual')),\n"
    "    -- Bank txn number / UPI ref. NULL for manual entries. Together with `source`\n"
    "    -- it makes webhook retries and re-imported statements harmless (see index below).\n"
    "    ref          TEXT,\n"

    "    -- Editable through the API. The UI calls `merchant` the \"title\".\n"
    "    merchant     TEXT    NOT NULL CHECK (length(trim(merchant)) > 0 AND length(merchant) <= 120),\n"
    "    category_id  INTEGER REFERENCES categories (id) ON DELETE SET NULL,\n"
    "    description  TEXT    NOT NULL DEFAULT '' CHECK (length(description) <= 2000),\n"

    "    created_at   TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"
    "    updated_at   TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"

    "    -- Month/day buckets in India Standard Time (UTC+05:30), the one place the\n"
    "    -- time zone lives. A transaction at 00:30 IST on the 1st lands in the new\n"
    "    -- month. Dashboard, months list and the feed all group on these columns.\n"
    "    local_month  TEXT GENERATED ALWAYS AS (strftime('%Y-%m', occurred_at, '+5 hours', '+30 minutes')) STORED,\n"
    "    local_day    TEXT GENERATED ALWAYS AS (strftime('%Y-%m-%d', occurred_at, '+5 hours', '+30 minutes')) STORED\n"
    ") STRICT;\n"

    "-- Same stream + same ref = same transaction (idempotent ingestion).\n"
    "CREATE UNIQUE INDEX IF NOT EXISTS ux_transactions_source_ref ON transactions (source, ref) WHERE ref IS NOT NULL;\n"

    "-- Feed and dashboard, date ordering (also serves date_asc by scanning backwards).\n"
    "CREATE INDEX IF NOT EXISTS ix_transactions_month_date ON transactions (local_month, occurred_at, id);\n"
    "-- Feed, amount ordering.\n"
    "CREATE INDEX IF NOT EXISTS ix_transactions_month_amount ON transactions (local_month, amount_minor, occurred_at, id);\n"
    "-- Daily series and per-day lookups.\n"
    "CREATE INDEX IF NOT EXISTS ix_transactions_day ON transactions (local_day);\n"
    "-- Category aggregates.\n"
    "CREATE INDEX IF NOT EXISTS ix_transactions_category ON transactions (category_id);\n"
    "-- Cross-stream duplicate matching (an email alert vs. the later bank statement row).\n"
    "CREATE INDEX IF NOT EXISTS ix_transactions_dedup ON transactions (amount_minor, occurred_at);\n"

    "CREATE TRIGGER IF NOT EXISTS trg_transactions_updated AFTER UPDATE ON transactions\n"
    "FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at\n"
    "BEGIN\n"
    "    UPDATE transactions SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;\n"
    "END;\n"

    "-- ----------------------------------------------------------- transaction_tags\n"
    "-- `position` keeps the order the user typed the tags in.\n"
    "CREATE TABLE IF NOT EXISTS transaction_tags (\n"
    "    transaction_id INTEGER NOT NULL REFERENCES transactions (id) ON DELETE CASCADE,\n"
    "    tag_id         INTEGER NOT NULL REFERENCES tags (id) ON DELETE CASCADE,\n"
    "    position       INTEGER NOT NULL DEFAULT 0,\n"
    "    PRIMARY KEY (transaction_id, tag_id)\n"
    ") STRICT, WITHOUT ROWID;\n"

    "CREATE INDEX IF NOT EXISTS ix_transaction_tags_tag ON transaction_tags (tag_id);\n"

    "-- --------------------------------------------------------------- ingest_events\n"
    "-- One row per thing the pipeline received: the raw payload exactly as it\n"
    "-- arrived, what became of it, and the transaction it produced or matched.\n"
    "-- Debugging aid and audit trail; the app never reads it to serve the UI.\n"
    "-- Contains raw email/notification text, so prune it (see queries.sql).\n"
    "CREATE TABLE IF NOT EXISTS ingest_events (\n"
    "    id             INTEGER PRIMARY KEY AUTOINCREMENT,\n"
    "    received_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"
    "    source         TEXT NOT NULL CHECK (source IN ('upi_notification', 'email', 'scheduled', 'statement')),\n"
    "    -- inserted  new transaction created\n"
    "    -- merged    matched an existing transaction (e.g. statement row for an already-seen UPI payment)\n"
    "    -- duplicate exact replay, ignored\n"
    "    -- failed    could not be parsed or stored; see `error`\n"
    "    status         TEXT NOT NULL CHECK (status IN ('inserted', 'merged', 'duplicate', 'failed')),\n"
    "    transaction_id INTEGER REFERENCES transactions (id) ON DELETE SET NULL,\n"
    "    fingerprint    TEXT, -- sha256 hex of the raw payload\n"
    "    raw_payload    TEXT NOT NULL,\n"
    "    error          TEXT\n"
    ") STRICT;\n"

    "-- An identical payload can only be \"inserted\"/\"merged\" once; replays are logged as 'duplicate'.\n"
    "CREATE UNIQUE INDEX IF NOT EXISTS ux_ingest_events_fingerprint\n"
    "    ON ingest_events (source, fingerprint)\n"
    "    WHERE fingerprint IS NOT NULL AND status IN ('inserted', 'merged');\n"
    "CREATE INDEX IF NOT EXISTS ix_ingest_events_tx ON ingest_events (transaction_id);\n"
    "CREATE INDEX IF NOT EXISTS ix_ingest_events_received ON ingest_events (received_at);\n"

    "-- ------------------------------------------------------------ recurring_rules\n"
    "-- Stream 3: fixed AutoPay mandates and bills that apps/banks don't alert reliably.\n"
    "-- The scheduler turns each rule into transactions (source 'scheduled', ref\n"
    "-- 'rule:<id>:<YYYY-MM>:<day>', so running it twice never double-books).\n"
    "CREATE TABLE IF NOT EXISTS recurring_rules (\n"
    "    id            INTEGER PRIMARY KEY AUTOINCREMENT,\n"
    "    merchant      TEXT    NOT NULL CHECK (length(trim(merchant)) > 0 AND length(merchant) <= 120),\n"
    "    category_id   INTEGER REFERENCES categories (id) ON DELETE SET NULL,\n"
    "    description   TEXT    NOT NULL DEFAULT '' CHECK (length(description) <= 2000),\n"
    "    amount_minor  INTEGER NOT NULL CHECK (amount_minor > 0),\n"
    "    direction     TEXT    NOT NULL DEFAULT 'expense' CHECK (direction IN ('expense', 'income')),\n"
    "    method        TEXT    NOT NULL DEFAULT 'UPI' CHECK (method IN ('UPI', 'CARD', 'NETBANKING', 'NEFT', 'IMPS', 'ATM', 'WALLET', 'CASH', 'OTHER')),\n"
    "    -- JSON array of days, e.g. [5] or [1, 15]; days past the end of a month clamp to its last day\n"
    "    days_of_month TEXT    NOT NULL CHECK (json_valid(days_of_month) AND json_type(days_of_month) = 'array'),\n"
    "    active        INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),\n"
    "    created_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"
    "    updated_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))\n"
    ") STRICT;\n"

    "CREATE TRIGGER IF NOT EXISTS trg_recurring_rules_updated AFTER UPDATE ON recurring_rules\n"
    "FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at\n"
    "BEGIN\n"
    "    UPDATE recurring_rules SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;\n"
    "END;\n"

    "PRAGMA user_version = 1;\n"

    "COMMIT;\n";

#endif // TRANSACTION_MIGRATION_001_
