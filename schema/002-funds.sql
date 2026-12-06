-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
--
-- 002: Investments > Planning / Goals and the Funds page.
-- Single owner: no user_id columns. If Zaimu ever becomes multi-user, add an
-- owner_id to every table here and in 001 rather than bolting it on per query.

BEGIN;

-- ------------------------------------------------------------ planning_settings
-- Exactly one row (id = 1), created below so GET /api/planning always finds it.
CREATE TABLE planning_settings (
    id                   INTEGER PRIMARY KEY CHECK (id = 1),
    monthly_income_minor INTEGER NOT NULL DEFAULT 0 CHECK (monthly_income_minor >= 0)
) STRICT;

INSERT INTO planning_settings (id) VALUES (1);

-- -------------------------------------------------------------------- sip_plans
-- A recurring monthly investment (SIP, RD, PPF deposit ...).
CREATE TABLE sip_plans (
    id                  INTEGER PRIMARY KEY AUTOINCREMENT,
    name                TEXT    NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),
    instrument          TEXT    NOT NULL CHECK (instrument IN ('index_fund', 'equity_mf', 'stock', 'debt', 'gold', 'ppf', 'fd', 'other')),
    monthly_minor       INTEGER NOT NULL CHECK (monthly_minor >= 0),
    step_up_pct         REAL    NOT NULL DEFAULT 0 CHECK (step_up_pct BETWEEN 0 AND 100),
    expected_return_pct REAL    NOT NULL CHECK (expected_return_pct BETWEEN -50 AND 100),
    current_value_minor INTEGER NOT NULL DEFAULT 0 CHECK (current_value_minor >= 0),
    created_at          TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at          TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

CREATE TRIGGER trg_sip_plans_updated AFTER UPDATE ON sip_plans
FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at
BEGIN
    UPDATE sip_plans SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;
END;

-- ------------------------------------------------------------------------ goals
CREATE TABLE goals (
    id                  INTEGER PRIMARY KEY AUTOINCREMENT,
    name                TEXT    NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),
    target_minor        INTEGER NOT NULL CHECK (target_minor > 0),
    -- "YYYY-MM"
    target_date         TEXT    NOT NULL CHECK (target_date GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]' AND substr(target_date, 6, 2) BETWEEN '01' AND '12'),
    current_minor       INTEGER NOT NULL DEFAULT 0 CHECK (current_minor >= 0),
    monthly_minor       INTEGER NOT NULL DEFAULT 0 CHECK (monthly_minor >= 0),
    expected_return_pct REAL    NOT NULL CHECK (expected_return_pct BETWEEN -50 AND 100),
    created_at          TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at          TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

CREATE TRIGGER trg_goals_updated AFTER UPDATE ON goals
FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at
BEGIN
    UPDATE goals SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;
END;

-- ---------------------------------------------------------------------- funds
-- An envelope: a monthly allocation plus the categories whose spending draws
-- from it. The UI works out "spent" itself from /api/dashboard's by_category.
-- `position` is the list order; when two funds claim a category the first wins.
CREATE TABLE funds (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    name          TEXT    NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),
    monthly_minor INTEGER NOT NULL CHECK (monthly_minor >= 0),
    position      INTEGER NOT NULL DEFAULT 0,
    created_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

CREATE TRIGGER trg_funds_updated AFTER UPDATE ON funds
FOR EACH ROW WHEN NEW.updated_at = OLD.updated_at
BEGIN
    UPDATE funds SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = NEW.id;
END;

-- Deliberately NOT unique on category_id: the API allows two funds to list the
-- same category (the first one in list order gets the spending).
CREATE TABLE fund_categories (
    fund_id     INTEGER NOT NULL REFERENCES funds (id) ON DELETE CASCADE,
    category_id INTEGER NOT NULL REFERENCES categories (id) ON DELETE CASCADE,
    position    INTEGER NOT NULL DEFAULT 0, -- order the user typed them in
    PRIMARY KEY (fund_id, category_id)
) STRICT, WITHOUT ROWID;

CREATE INDEX ix_fund_categories_category ON fund_categories (category_id);

PRAGMA user_version = 2;

COMMIT;
