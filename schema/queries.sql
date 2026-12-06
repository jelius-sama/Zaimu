-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
--
-- The queries behind each API endpoint, so nobody has to write SQL from scratch.
-- Format: every query starts with `-- name: <id>` and ends at its `;`.
-- Parameters are SQLite named parameters (:month, :q_like, ...).
--
-- Requires SQLite >= 3.44 (aggregate ORDER BY inside json_group_array).
-- "Month" always means an IST month, via the generated transactions.local_month.

-- ============================================================ GET /api/months
-- Every month that has transactions, plus the current IST month even if empty.
-- name: months
WITH cur(month) AS (SELECT strftime('%Y-%m', 'now', '+5 hours', '+30 minutes'))
SELECT m.month AS month, COALESCE(t.n, 0) AS transaction_count
FROM (SELECT local_month AS month FROM transactions UNION SELECT month FROM cur) AS m
LEFT JOIN (SELECT local_month, COUNT(*) AS n FROM transactions GROUP BY local_month) AS t
       ON t.local_month = m.month
ORDER BY m.month DESC;

-- ========================================================== GET /api/dashboard
-- Run the six queries below with the same :month. net_minor = income - expense
-- is computed by the caller.

-- This month (:month) and last month (pass the previous "YYYY-MM" as :month, or
-- use strftime('%Y-%m', :month || '-01', '-1 month') to derive it).
-- name: dashboard_totals
SELECT
    COALESCE(SUM(CASE WHEN direction = 'income'  THEN amount_minor END), 0) AS income_minor,
    COALESCE(SUM(CASE WHEN direction = 'expense' THEN amount_minor END), 0) AS expense_minor,
    COUNT(*)                                                                AS transaction_count
FROM transactions
WHERE local_month = :month;

-- One row per calendar day of the month, zero-filled.
-- name: dashboard_daily
WITH RECURSIVE days(d) AS (
    SELECT :month || '-01'
    UNION ALL
    SELECT date(d, '+1 day') FROM days WHERE date(d, '+1 day') < date(:month || '-01', '+1 month')
)
SELECT
    days.d AS date,
    COALESCE(SUM(CASE WHEN t.direction = 'income'  THEN t.amount_minor END), 0) AS income_minor,
    COALESCE(SUM(CASE WHEN t.direction = 'expense' THEN t.amount_minor END), 0) AS expense_minor
FROM days
LEFT JOIN transactions t ON t.local_day = days.d
GROUP BY days.d
ORDER BY days.d;

-- Expenses only, biggest first, nothing truncated. NULL category -> "Uncategorized".
-- name: dashboard_by_category
SELECT
    COALESCE(c.name, 'Uncategorized') AS category,
    SUM(t.amount_minor)               AS amount_minor,
    COUNT(*)                          AS count
FROM transactions t
LEFT JOIN categories c ON c.id = t.category_id
WHERE t.local_month = :month AND t.direction = 'expense'
GROUP BY t.category_id
ORDER BY amount_minor DESC, category;

-- name: dashboard_by_method
SELECT method, SUM(amount_minor) AS amount_minor, COUNT(*) AS count
FROM transactions
WHERE local_month = :month AND direction = 'expense'
GROUP BY method
ORDER BY amount_minor DESC, method;

-- Grouped on the exact merchant text. Use GROUP BY lower(merchant) if "Swiggy"
-- and "SWIGGY" should merge.
-- name: dashboard_by_merchant
SELECT merchant, SUM(amount_minor) AS amount_minor, COUNT(*) AS count
FROM transactions
WHERE local_month = :month AND direction = 'expense'
GROUP BY merchant
ORDER BY amount_minor DESC, merchant;

-- ======================================================== GET /api/transactions
-- Parameters:
--   :month    "YYYY-MM" or NULL for every month
--   :q_like   NULL for no search, otherwise '%' || escaped(q) || '%' where
--             escaped() puts a backslash before \ % and _ in what the user typed
--   :limit, :offset   the opaque cursor is just the encoded offset
--
-- Replace the /*ORDER_BY*/ marker with ONE of these (whitelist them, never
-- paste user input). Months always stay grouped because the UI draws a heading
-- whenever the month changes between neighbouring rows:
--   date_desc   t.local_month DESC, t.occurred_at DESC, t.id DESC
--   date_asc    t.local_month ASC,  t.occurred_at ASC,  t.id ASC
--   amount_desc t.local_month DESC, t.amount_minor DESC, t.occurred_at DESC, t.id DESC
--   amount_asc  t.local_month DESC, t.amount_minor ASC,  t.occurred_at DESC, t.id DESC
--
-- `tags` comes back as a JSON array in the order the user typed them.
-- name: transactions_feed
SELECT
    t.id, t.occurred_at, t.amount_minor, t.direction, t.merchant,
    c.name AS category, t.description, t.method, t.source, t.ref,
    (SELECT json_group_array(g.name ORDER BY tt.position)
       FROM transaction_tags tt JOIN tags g ON g.id = tt.tag_id
      WHERE tt.transaction_id = t.id) AS tags
FROM transactions t
LEFT JOIN categories c ON c.id = t.category_id
WHERE (:month IS NULL OR t.local_month = :month)
  AND (:q_like IS NULL OR (
        t.merchant    LIKE :q_like ESCAPE '\'
     OR t.description LIKE :q_like ESCAPE '\'
     OR c.name        LIKE :q_like ESCAPE '\'
     OR t.method      LIKE :q_like ESCAPE '\'
     OR t.ref         LIKE :q_like ESCAPE '\'
     OR printf('%.2f', t.amount_minor / 100.0) LIKE :q_like ESCAPE '\'
     OR EXISTS (SELECT 1 FROM transaction_tags tt JOIN tags g ON g.id = tt.tag_id
                 WHERE tt.transaction_id = t.id AND g.name LIKE :q_like ESCAPE '\')))
ORDER BY /*ORDER_BY*/
LIMIT :limit OFFSET :offset;

-- The `total` field: same filters, no paging.
-- name: transactions_count
SELECT COUNT(*) AS total
FROM transactions t
LEFT JOIN categories c ON c.id = t.category_id
WHERE (:month IS NULL OR t.local_month = :month)
  AND (:q_like IS NULL OR (
        t.merchant    LIKE :q_like ESCAPE '\'
     OR t.description LIKE :q_like ESCAPE '\'
     OR c.name        LIKE :q_like ESCAPE '\'
     OR t.method      LIKE :q_like ESCAPE '\'
     OR t.ref         LIKE :q_like ESCAPE '\'
     OR printf('%.2f', t.amount_minor / 100.0) LIKE :q_like ESCAPE '\'
     OR EXISTS (SELECT 1 FROM transaction_tags tt JOIN tags g ON g.id = tt.tag_id
                 WHERE tt.transaction_id = t.id AND g.name LIKE :q_like ESCAPE '\')));

-- One transaction in the API shape (response of POST and PATCH).
-- name: transaction_get
SELECT
    t.id, t.occurred_at, t.amount_minor, t.direction, t.merchant,
    c.name AS category, t.description, t.method, t.source, t.ref,
    (SELECT json_group_array(g.name ORDER BY tt.position)
       FROM transaction_tags tt JOIN tags g ON g.id = tt.tag_id
      WHERE tt.transaction_id = t.id) AS tags
FROM transactions t
LEFT JOIN categories c ON c.id = t.category_id
WHERE t.id = :id;

-- ============================ writes: POST /api/transactions, PATCH, ingestion
-- Run each write sequence inside ONE transaction (BEGIN ... COMMIT).

-- Get-or-create a category and its id in one statement (name match ignores case,
-- the first spelling wins). Skip it and store category_id = NULL for "no category".
-- name: category_upsert
INSERT INTO categories (name) VALUES (:name)
ON CONFLICT (name) DO UPDATE SET name = name
RETURNING id;

-- name: tag_upsert
INSERT INTO tags (name) VALUES (:name)
ON CONFLICT (name) DO UPDATE SET name = name
RETURNING id;

-- name: transaction_insert
INSERT INTO transactions
    (occurred_at, amount_minor, direction, method, source, ref, merchant, category_id, description)
VALUES
    (:occurred_at, :amount_minor, :direction, :method, :source, :ref, :merchant, :category_id, :description)
RETURNING id;

-- Attach tags in the order given (:position = 0, 1, 2 ...).
-- name: transaction_tag_link
INSERT INTO transaction_tags (transaction_id, tag_id, position)
VALUES (:transaction_id, :tag_id, :position);

-- PATCH: only merchant, description and category can change here. Pass 1 in a
-- :set_* flag for each field present in the request body (so null can clear a
-- category). Tags are replaced separately: transaction_tags_clear, then
-- tag_upsert + transaction_tag_link for each tag.
-- name: transaction_patch
UPDATE transactions SET
    merchant    = CASE WHEN :set_merchant    THEN :merchant    ELSE merchant    END,
    description = CASE WHEN :set_description THEN :description ELSE description END,
    category_id = CASE WHEN :set_category    THEN :category_id ELSE category_id END
WHERE id = :id;

-- name: transaction_tags_clear
DELETE FROM transaction_tags WHERE transaction_id = :id;

-- ================================================================== ingestion
-- Same-stream replays are blocked by UNIQUE (source, ref). For a cross-stream
-- match (say a bank statement row for a UPI payment already ingested), look
-- for the same amount and direction within a day either side, then let the
-- parser decide. Statement rows often carry only a date, hence +-1 day.
-- name: dedup_candidates
SELECT id, occurred_at, source, ref, merchant
FROM transactions
WHERE direction = :direction
  AND amount_minor = :amount_minor
  AND occurred_at BETWEEN strftime('%Y-%m-%dT%H:%M:%fZ', :at, '-1 day')
                      AND strftime('%Y-%m-%dT%H:%M:%fZ', :at, '+1 day')
ORDER BY abs(julianday(occurred_at) - julianday(:at))
LIMIT 5;

-- name: ingest_event_insert
INSERT INTO ingest_events (source, status, transaction_id, fingerprint, raw_payload, error)
VALUES (:source, :status, :transaction_id, :fingerprint, :raw_payload, :error)
RETURNING id;

-- Keep the audit trail small: raw emails and notifications are personal data.
-- Failed events are kept so unparsed emails can be fixed and replayed.
-- name: ingest_events_prune
DELETE FROM ingest_events
WHERE received_at < strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-90 days')
  AND status <> 'failed';

-- Stream 3: book every due recurring rule for :month ("YYYY-MM") up to today (IST).
-- Safe to run as often as you like: the ref 'rule:<id>:<month>:<day>' is unique
-- per (source, ref), so INSERT OR IGNORE skips what already exists. Rules are
-- stamped 00:00 IST; days past the end of the month clamp to its last day.
-- :days_in_month is 28..31 for :month.
-- name: scheduler_generate
INSERT OR IGNORE INTO transactions
    (occurred_at, amount_minor, direction, method, source, ref, merchant, category_id, description)
SELECT
    strftime('%Y-%m-%dT%H:%M:%fZ',
             printf('%s-%02d 00:00:00', :month, MIN(CAST(d.value AS INTEGER), :days_in_month)),
             '-5 hours', '-30 minutes'),
    r.amount_minor, r.direction, r.method, 'scheduled',
    printf('rule:%d:%s:%d', r.id, :month, CAST(d.value AS INTEGER)),
    r.merchant, r.category_id, r.description
FROM recurring_rules r, json_each(r.days_of_month) d
WHERE r.active = 1
  AND date(printf('%s-%02d', :month, MIN(CAST(d.value AS INTEGER), :days_in_month)))
      <= date('now', '+5 hours', '+30 minutes');

-- ===================================================================== funds
-- GET /api/funds. `categories` is a JSON array in the order the user typed them.
-- name: funds_list
SELECT
    f.id, f.name, f.monthly_minor,
    (SELECT json_group_array(c.name ORDER BY fc.position)
       FROM fund_categories fc JOIN categories c ON c.id = fc.category_id
      WHERE fc.fund_id = f.id) AS categories
FROM funds f
ORDER BY f.position, f.id;

-- Replace a fund's categories: this delete, then category_upsert + the insert
-- below for each name.
-- name: fund_categories_clear
DELETE FROM fund_categories WHERE fund_id = :fund_id;

-- name: fund_category_link
INSERT INTO fund_categories (fund_id, category_id, position)
VALUES (:fund_id, :category_id, :position);

-- ================================================================ holdings
-- Per-symbol extras for GET /api/investments/holdings (Kite doesn't give these).
-- name: instrument_meta_lookup
SELECT symbol, category, kind, display_name FROM instrument_meta;

-- Planning (GET /api/planning) needs no special query: SELECT the single
-- planning_settings row, then every row of sip_plans and goals ORDER BY id.
