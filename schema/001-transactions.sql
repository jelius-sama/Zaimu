-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
--
-- 001: the ledger.
--
-- Every ingestion stream (UPI notification, email, scheduler, statement) is
-- normalized to ONE row shape in `transactions` before it is inserted. The raw
-- input is kept separately in `ingest_events` so a parser bug never loses data.
--
-- Conventions used by every migration:
--   * money     INTEGER paise (`*_minor`), never REAL
--   * time      TEXT ISO-8601 UTC with a trailing Z (what the API returns as-is)
--   * ids       INTEGER PRIMARY KEY AUTOINCREMENT (ids are never reused);
--               the API exposes them as decimal strings
--   * STRICT    tables reject values of the wrong type (SQLite >= 3.37)

PRAGMA journal_mode = WAL; -- file-level and persistent; must run outside a transaction
PRAGMA foreign_keys = ON;  -- per connection: the server must also run this on every connection it opens

BEGIN;

-- ---------------------------------------------------------------- categories
-- "Food", "Groceries", ... Names are unique ignoring case ("food" == "Food"),
-- matching how funds match spending to categories. The API shows the name.
CREATE TABLE categories (
    id   INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL COLLATE NOCASE UNIQUE CHECK (length(trim(name)) BETWEEN 1 AND 60)
) STRICT;

-- ---------------------------------------------------------------------- tags
-- Stored without the leading '#'. Commas are banned because the UI edits tags
-- as a comma separated list.
CREATE TABLE tags (
    id   INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL COLLATE NOCASE UNIQUE CHECK (length(name) BETWEEN 1 AND 40 AND instr(name, ',') = 0)
) STRICT;

-- --------------------------------------------------------------- transactions
CREATE TABLE transactions (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,

    -- Immutable through the API (PATCH may only touch merchant, category, description, tags)
    occurred_at  TEXT    NOT NULL CHECK (julianday(occurred_at) IS NOT NULL AND occurred_at LIKE '%Z'),
    amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
    direction    TEXT    NOT NULL CHECK (direction IN ('expense', 'income')),
    method       TEXT    NOT NULL CHECK (method IN ('UPI', 'CARD', 'NETBANKING', 'NEFT', 'IMPS', 'ATM', 'WALLET', 'CASH', 'OTHER')),
    source       TEXT    NOT NULL CHECK (source IN ('upi_notification', 'email', 'scheduled', 'statement', 'manual')),
    -- Bank txn number / UPI ref. NULL for manual entries. Together with `source`
    -- it makes webhook retries and re-imported statements harmless (see index below).
    ref          TEXT,

    -- Editable through the API. The UI calls `merchant` the "title".
    merchant     TEXT    NOT NULL CHECK (length(trim(merchant)) > 0 AND length(merchant) <= 120),
    category_id  INTEGER REFERENCES categories (id) ON DELETE SET NULL,
    description  TEXT    NOT NULL DEFAULT '' CHECK (length(description) <= 2000),

    created_at   TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at   TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),

    -- Month/day buckets in India Standard Time (UTC+05:30), the one place the
    -- time zone lives. A transaction at 00:30 IST on the 1st lands in the new
    -- month. Dashboard, months list and the feed all group on these columns.
    local_month  TEXT GENERATED ALWAYS AS (strftime('%Y-%m', occurred_at, '+5 hours', '+30 minutes')) STORED,
    local_day    TEXT GENERATED ALWAYS AS (strftime('%Y-%m-%d', occurred_at, '+5 hours', '+30 minutes')) STORED
) STRICT;

-- Same stream + same ref = same transaction (idempotent ingestion).
CREATE UNIQUE INDEX ux_transactions_source_ref ON transactions (source, ref) WHERE ref IS NOT NULL;

-- Feed and dashboard, date ordering (also serves date_asc by scanning backwards).
CREATE INDEX ix_transactions_month_date ON transactions (local_month, occurred_at, id);
-- Feed, amount ordering.
CREATE INDEX ix_transactions_month_amount ON transactions (local_month, amount_minor, occurred_at, id);
-- Daily series and per-day lookups.
CREATE INDEX ix_transactions_day ON transactions (local_day);
-- Category aggregates.
CREATE INDEX ix_transactions_category ON transactions (category_id);
-- Cross-stream duplicate matching (an email alert vs. the later bank statement row).
CREATE INDEX ix_transactions_dedup ON transactions (amount_minor, occurred_at);

CREATE TRIGGER trg_transactions_updated AFTER UPDATE ON transactions
FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at
BEGIN
    UPDATE transactions SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;
END;

-- ----------------------------------------------------------- transaction_tags
-- `position` keeps the order the user typed the tags in.
CREATE TABLE transaction_tags (
    transaction_id INTEGER NOT NULL REFERENCES transactions (id) ON DELETE CASCADE,
    tag_id         INTEGER NOT NULL REFERENCES tags (id) ON DELETE CASCADE,
    position       INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (transaction_id, tag_id)
) STRICT, WITHOUT ROWID;

CREATE INDEX ix_transaction_tags_tag ON transaction_tags (tag_id);

-- --------------------------------------------------------------- ingest_events
-- One row per thing the pipeline received: the raw payload exactly as it
-- arrived, what became of it, and the transaction it produced or matched.
-- Debugging aid and audit trail; the app never reads it to serve the UI.
-- Contains raw email/notification text, so prune it (see queries.sql).
CREATE TABLE ingest_events (
    id             INTEGER PRIMARY KEY AUTOINCREMENT,
    received_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    source         TEXT NOT NULL CHECK (source IN ('upi_notification', 'email', 'scheduled', 'statement')),
    -- inserted  new transaction created
    -- merged    matched an existing transaction (e.g. statement row for an already-seen UPI payment)
    -- duplicate exact replay, ignored
    -- failed    could not be parsed or stored; see `error`
    status         TEXT NOT NULL CHECK (status IN ('inserted', 'merged', 'duplicate', 'failed')),
    transaction_id INTEGER REFERENCES transactions (id) ON DELETE SET NULL,
    fingerprint    TEXT, -- sha256 hex of the raw payload
    raw_payload    TEXT NOT NULL,
    error          TEXT
) STRICT;

-- An identical payload can only be "inserted"/"merged" once; replays are logged as 'duplicate'.
CREATE UNIQUE INDEX ux_ingest_events_fingerprint
    ON ingest_events (source, fingerprint)
    WHERE fingerprint IS NOT NULL AND status IN ('inserted', 'merged');
CREATE INDEX ix_ingest_events_tx ON ingest_events (transaction_id);
CREATE INDEX ix_ingest_events_received ON ingest_events (received_at);

-- ------------------------------------------------------------ recurring_rules
-- Stream 3: fixed AutoPay mandates and bills that apps/banks don't alert reliably.
-- The scheduler turns each rule into transactions (source 'scheduled', ref
-- 'rule:<id>:<YYYY-MM>:<day>', so running it twice never double-books).
CREATE TABLE recurring_rules (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    merchant      TEXT    NOT NULL CHECK (length(trim(merchant)) > 0 AND length(merchant) <= 120),
    category_id   INTEGER REFERENCES categories (id) ON DELETE SET NULL,
    description   TEXT    NOT NULL DEFAULT '' CHECK (length(description) <= 2000),
    amount_minor  INTEGER NOT NULL CHECK (amount_minor > 0),
    direction     TEXT    NOT NULL DEFAULT 'expense' CHECK (direction IN ('expense', 'income')),
    method        TEXT    NOT NULL DEFAULT 'UPI' CHECK (method IN ('UPI', 'CARD', 'NETBANKING', 'NEFT', 'IMPS', 'ATM', 'WALLET', 'CASH', 'OTHER')),
    -- JSON array of days, e.g. [5] or [1, 15]; days past the end of a month clamp to its last day
    days_of_month TEXT    NOT NULL CHECK (json_valid(days_of_month) AND json_type(days_of_month) = 'array'),
    active        INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    created_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

CREATE TRIGGER trg_recurring_rules_updated AFTER UPDATE ON recurring_rules
FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at
BEGIN
    UPDATE recurring_rules SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;
END;

PRAGMA user_version = 1;

COMMIT;
