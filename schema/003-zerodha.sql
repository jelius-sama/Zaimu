-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
--
-- 003: Zerodha support. Holdings themselves are NOT stored: the server fetches
-- them live from Kite Connect and reshapes them for GET /api/investments/holdings.
-- These two tables only hold what Kite can't tell us.

BEGIN;

-- Kite has no notion of "Index fund" or "Small cap fund", and it reports ETFs
-- like GOLDBEES as plain equity. Look each symbol up here when building a
-- holding; fall back to a heuristic or "Other" when a symbol is missing.
CREATE TABLE instrument_meta (
    symbol        TEXT PRIMARY KEY,                                           -- Kite tradingsymbol
    category      TEXT NOT NULL CHECK (length(trim(category)) > 0),            -- "Index fund", "Small cap fund", "Gold", ...
    kind          TEXT CHECK (kind IN ('equity', 'etf', 'mutual_fund')),       -- NULL = trust what Kite says
    display_name  TEXT                                                         -- NULL = use Kite's name
) STRICT, WITHOUT ROWID;

-- Kite access tokens expire every day (around 06:00 IST), so keep the current
-- one somewhere that survives a restart. Single row. The api_key / api_secret
-- belong in the server config, not here.
-- This is a credential: keep the database file chmod 600, and encrypt the
-- token before writing it if the file is ever backed up off the machine.
CREATE TABLE zerodha_session (
    id           INTEGER PRIMARY KEY CHECK (id = 1),
    access_token TEXT NOT NULL,
    kite_user_id TEXT,
    obtained_at  TEXT NOT NULL,
    expires_at   TEXT NOT NULL
) STRICT;

PRAGMA user_version = 3;

COMMIT;
