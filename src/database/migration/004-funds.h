/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef FUND_MIGRATION_004_
#define FUND_MIGRATION_004_

// This migration makes it so that any unused funds from previous months are carries over
// as surplus to the current month so that I can use those money (more more fun), deficits
// are currently not carries over. Funds are just for hygene, it is not indicative of
// actual balance and purchasing power, if I spent more than what the funds expect me to
// be spending, so be it, it will just reset to 0 the next month.
static const char *FUND_MIGRATION_004 =
    "BEGIN;\n"

    "-- ======================================================================== funds\n"
    "CREATE TABLE IF NOT EXISTS fund_months (\n"
    "    fund_id       INTEGER NOT NULL REFERENCES funds (id) ON DELETE CASCADE,\n"
    "    month         TEXT    NOT NULL CHECK (month GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]' AND substr(month, 6, 2) BETWEEN '01' AND '12'),\n"
    "    name          TEXT    NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),\n"
    "    monthly_minor INTEGER NOT NULL CHECK (monthly_minor >= 0),\n"
    "    rollover      INTEGER NOT NULL DEFAULT 0 CHECK (rollover IN (0, 1)),\n"
    "    position      INTEGER NOT NULL DEFAULT 0, -- list order within the month\n"
    "    created_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"
    "    updated_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"
    "    PRIMARY KEY (fund_id, month)\n"
    ") STRICT, WITHOUT ROWID;\n"

    "CREATE INDEX IF NOT EXISTS ix_fund_months_month ON fund_months (month, position, fund_id);\n"

    "CREATE TRIGGER IF NOT EXISTS trg_fund_months_updated AFTER UPDATE ON fund_months\n"
    "FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at\n"
    "BEGIN\n"
    "    UPDATE fund_months SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')\n"
    "    WHERE fund_id = NEW.fund_id AND month = NEW.month;\n"
    "END;\n"

    "-- PRIMARY KEY (month, category_id) is the \"one fund per category per month\" rule.\n"
    "-- Deleting a fund from a month (or the month row) removes its category links.\n"
    "CREATE TABLE IF NOT EXISTS fund_month_categories (\n"
    "    month       TEXT    NOT NULL,\n"
    "    category_id INTEGER NOT NULL REFERENCES categories (id) ON DELETE CASCADE,\n"
    "    fund_id     INTEGER NOT NULL,\n"
    "    position    INTEGER NOT NULL DEFAULT 0, -- order the user typed them in\n"
    "    PRIMARY KEY (month, category_id),\n"
    "    FOREIGN KEY (fund_id, month) REFERENCES fund_months (fund_id, month) ON DELETE CASCADE\n"
    ") STRICT, WITHOUT ROWID;\n"

    "CREATE INDEX IF NOT EXISTS ix_fund_month_categories_fund ON fund_month_categories (fund_id, month, position);\n"

    "-- ---- migrate: copy today's plan into every month from the first transaction to now\n"
    "WITH RECURSIVE\n"
    "cur(m) AS (SELECT strftime('%Y-%m', 'now', '+5 hours', '+30 minutes')),\n"
    "months(m) AS (\n"
    "    SELECT MIN((SELECT m FROM cur), COALESCE((SELECT MIN(local_month) FROM transactions), (SELECT m FROM cur)))\n"
    "    UNION ALL\n"
    "    SELECT strftime('%Y-%m', m || '-01', '+1 month') FROM months WHERE m < (SELECT m FROM cur)\n"
    ")\n"
    "INSERT OR IGNORE INTO fund_months (fund_id, month, name, monthly_minor, rollover, position)\n"
    "SELECT f.id, months.m, f.name, f.monthly_minor, 0, f.position\n"
    "FROM funds f CROSS JOIN months;\n"

    "-- The old design let two funds claim one category (the first in list order got the\n"
    "-- spending). Keep exactly that outcome: the first fund by (position, id) keeps the\n"
    "-- category, later ones lose it.\n"
    "INSERT OR IGNORE INTO fund_month_categories (month, category_id, fund_id, position)\n"
    "SELECT fm.month, fc.category_id, fc.fund_id, fc.position\n"
    "FROM fund_months fm\n"
    "JOIN fund_categories fc ON fc.fund_id = fm.fund_id\n"
    "WHERE fc.fund_id = (\n"
    "    SELECT f2.id\n"
    "    FROM fund_categories fc2 JOIN funds f2 ON f2.id = fc2.fund_id\n"
    "    WHERE fc2.category_id = fc.category_id\n"
    "    ORDER BY f2.position, f2.id\n"
    "    LIMIT 1\n"
    ");\n"

    "-- ---- `funds` becomes identity only (keeps its ids, so API ids stay valid)\n"
    "DROP TABLE fund_categories;\n"
    "DROP TRIGGER trg_funds_updated;\n"
    "ALTER TABLE funds DROP COLUMN name;\n"
    "ALTER TABLE funds DROP COLUMN monthly_minor;\n"
    "ALTER TABLE funds DROP COLUMN position;\n"
    "ALTER TABLE funds DROP COLUMN updated_at;\n"

    "-- ============================================================== recurring_rules\n"
    "-- start_date: an occurrence is booked only if its date is on or after start_date. Start 15 Jun with debit day 20 books 20 Jun; start\n"
    "--   29 Jun with debit day 10 skips June and first books 10 Jul.\n"
    "-- end_date: NULL while active; occurrences after it are not booked, history stays.\n"
    "-- days_of_month is the debit day(s); days past a month's end clamp to its last day.\n"
    "DROP TRIGGER trg_recurring_rules_updated;\n"

    "CREATE TABLE IF NOT EXISTS recurring_rules_new (\n"
    "    id            INTEGER PRIMARY KEY AUTOINCREMENT,\n"
    "    merchant      TEXT    NOT NULL CHECK (length(trim(merchant)) > 0 AND length(merchant) <= 120),\n"
    "    category_id   INTEGER REFERENCES categories (id) ON DELETE SET NULL,\n"
    "    description   TEXT    NOT NULL DEFAULT '' CHECK (length(description) <= 2000),\n"
    "    amount_minor  INTEGER NOT NULL CHECK (amount_minor > 0),\n"
    "    direction     TEXT    NOT NULL DEFAULT 'expense' CHECK (direction IN ('expense', 'income')),\n"
    "    method        TEXT    NOT NULL DEFAULT 'UPI' CHECK (method IN ('UPI', 'CARD', 'NETBANKING', 'NEFT', 'IMPS', 'ATM', 'WALLET', 'CASH', 'OTHER')),\n"
    "    days_of_month TEXT    NOT NULL CHECK (json_valid(days_of_month) AND json_type(days_of_month) = 'array'),\n"
    "    start_date    TEXT    NOT NULL CHECK (start_date GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]-[0-3][0-9]' AND date(start_date) IS NOT NULL),\n"
    "    end_date      TEXT    CHECK (end_date IS NULL OR (end_date GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]-[0-3][0-9]' AND date(end_date) IS NOT NULL AND end_date >= start_date)),\n"
    "    active        INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),\n"
    "    created_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),\n"
    "    updated_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))\n"
    ") STRICT;\n"

    "INSERT OR IGNORE INTO recurring_rules_new\n"
    "    (id, merchant, category_id, description, amount_minor, direction, method, days_of_month,\n"
    "     start_date, end_date, active, created_at, updated_at)\n"
    "SELECT\n"
    "    r.id, r.merchant, r.category_id, r.description, r.amount_minor, r.direction, r.method, r.days_of_month,\n"
    "    COALESCE(\n"
    "        (SELECT MIN(t.local_day) FROM transactions t WHERE t.source = 'scheduled' AND t.ref LIKE 'rule:' || r.id || ':%'),\n"
    "        date(r.created_at, '+5 hours', '+30 minutes')\n"
    "    ),\n"
    "    NULL, r.active, r.created_at, r.updated_at\n"
    "FROM recurring_rules r;\n"

    "DROP TABLE recurring_rules;\n"
    "ALTER TABLE recurring_rules_new RENAME TO recurring_rules;\n"

    "CREATE TRIGGER IF NOT EXISTS trg_recurring_rules_updated AFTER UPDATE ON recurring_rules\n"
    "FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at\n"
    "BEGIN\n"
    "    UPDATE recurring_rules SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;\n"
    "END;\n"

    "-- The scheduler books every missed occurrence from start_date up to today, and\n"
    "-- identifies each one by the ref 'rule:<id>:<month>:<day>'. Changing the debit\n"
    "-- days or the start date of a rule that already has bookings would make the\n"
    "-- scheduler re-book every past month under new refs, so the database refuses.\n"
    "-- To change the schedule: set end_date on the old rule, create a new rule with\n"
    "-- the new days and a start_date of today. (amount_minor, merchant, category,\n"
    "-- active and end_date can be edited freely; they only affect future bookings.)\n"
    "CREATE TRIGGER IF NOT EXISTS trg_recurring_rules_schedule_locked\n"
    "BEFORE UPDATE OF days_of_month, start_date ON recurring_rules\n"
    "FOR EACH ROW\n"
    "WHEN (NEW.days_of_month <> OLD.days_of_month OR NEW.start_date <> OLD.start_date)\n"
    " AND EXISTS (SELECT 1 FROM transactions WHERE source = 'scheduled' AND ref LIKE 'rule:' || OLD.id || ':%')\n"
    "BEGIN\n"
    "    SELECT RAISE(ABORT, 'rule already has bookings: set end_date and create a new rule instead');\n"
    "END;\n"

    "PRAGMA user_version = 4;\n"

    "COMMIT;\n";

#endif // FUND_MIGRATION_004_
