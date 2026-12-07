# Zaimu database schema

SQLite, four migrations and one file of ready-made queries. All of it was applied to a scratch database (SQLite 3.45.1) and every query in `queries.sql` was run against sample data.

| File | Contents |
|---|---|
| `001_transactions.sql` | `transactions`, `categories`, `tags`, `transaction_tags`, `ingest_events`, `recurring_rules` |
| `002_planning_funds.sql` | `planning_settings`, `sip_plans`, `goals`, `funds`, `fund_categories` |
| `003_zerodha.sql` | `instrument_meta`, `zerodha_session` |
| `004_funds_monthly_rules.sql` | Funds planned per month (`fund_months`, `fund_month_categories`), rollover, recurring-rule `start_date` / `end_date`. Details in `UPDATE-004.md` |
| `queries.sql` | One named query per endpoint plus the ingestion, scheduler and funds helpers |
| `seed_data.py` | Random test data from Jan 2025 to today (`python3 schema/seed_data.py --help`) |

## Why SQLite

Zaimu is one self-hosted binary for one owner. SQLite is a library you link into that binary: no server to run, no connection pool, and a backup is one file. Personal finance data is at most tens of thousands of rows, which it handles easily. If you wanted PostgreSQL instead, the shape carries over: `timestamptz` replaces the ISO text columns, `AT TIME ZONE 'Asia/Kolkata'` replaces the `local_month` generated column, and `jsonb` replaces `json_group_array`. Say so and I'll port it.

**Requires SQLite 3.44 or newer.** `STRICT` tables need 3.37, generated columns 3.31, and `json_group_array(x ORDER BY y)` needs 3.44. Vendor the amalgamation (`sqlite3.c`, `sqlite3.h`) next to `facil.io` and link it statically so the version is pinned and doesn't depend on whatever the distro ships.

## Setting up

```bash
db=zaimu.db
current=$(sqlite3 "$db" 'PRAGMA user_version;')
for f in schema/[0-9][0-9][0-9]_*.sql; do
    n=$((10#$(basename "$f" | cut -c1-3)))
    if [ "$n" -gt "$current" ]; then
        echo "applying $f"
        sqlite3 -bail "$db" < "$f" || exit 1
    fi
done
chmod 600 "$db"
```

- `PRAGMA user_version` is the migration counter. Each file ends by setting it to its own number, so the loop applies only files newer than what the database already has and is safe to re-run. The next migration is `004_*.sql` ending in `PRAGMA user_version = 4;`.
- Each file runs inside `BEGIN ... COMMIT` and `-bail` stops at the first error, so a failing migration rolls back instead of leaving half a schema.
- `chmod 600` because the file holds your finances and the Zerodha access token.

Run these on **every connection the server opens**:

```sql
PRAGMA foreign_keys = ON;   -- off by default per connection; without it deletes won't cascade
PRAGMA busy_timeout = 5000; -- wait up to 5s on a locked database instead of failing immediately
```

`journal_mode = WAL` is set once by `001` and persists in the file. WAL lets the UI read while the ingest pipeline writes. Back up with `sqlite3 zaimu.db ".backup zaimu-backup.db"`; don't just `cp` the file while the server runs, because recent writes may still sit in the `-wal` file.

## Design decisions

- **One normalized row shape.** Parsers (net-banking email, FamApp, UPI notification, statements, scheduler) all produce the same fields before inserting. The API's `Transaction` maps nearly 1:1 onto `transactions`.
- **Raw input is kept apart.** `ingest_events` stores each payload exactly as received, with an outcome (`inserted`, `merged`, `duplicate`, `failed`) and the transaction it produced. A parser bug then never loses data: fix the parser and replay the `failed` rows. It holds raw emails, so prune it (`ingest_events_prune`, 90 days).
- **Dedup in two layers.** The same stream can't insert the same `(source, ref)` twice, so webhook retries and re-imported statements are harmless. Matching an email alert to the later bank statement row is a fuzzy judgement (`dedup_candidates` finds same amount, same direction, within a day); the parser decides and logs the result as `merged`.
- **Time zone in one place.** `occurred_at` is UTC text, exactly what the API returns. `local_month` and `local_day` are generated columns in IST (UTC+05:30). Every month and day grouping uses them, so a 00:30 IST transaction on the 1st lands in the new month on the server and in the browser alike. Changing the zone later means rebuilding the table, which is why it is defined once.
- **Money is integer paise,** with `amount_minor > 0` and a separate `direction`, matching the API.
- **Categories and tags are tables,** not strings on each row. Names are unique ignoring case, so "food" and "Food" can't drift apart, and funds link to categories by id. The API still shows names; the queries join them in. Tag order is preserved in `transaction_tags.position`.
- **Search uses `LIKE`,** not full-text search, because the API promises substring matching ("amaz" finds "AMAZON WEB SERVICES") and FTS5 matches whole words. A scan is instant at this size. If it ever gets slow, FTS5 with the `trigram` tokenizer is the upgrade.
- **Single owner,** so no `user_id` columns. The auth cookie you add later protects the whole app. If Zaimu ever becomes multi-user, add an owner column to every table at once.
- **Holdings aren't stored.** They're fetched live from Kite and reshaped. Only the extras Kite lacks (category, ETF vs. equity) live in `instrument_meta`, and the daily token lives in `zerodha_session`.
- **Funds are a per-month discipline aid, not balances.** Each month has its own plan, so editing July never rewrites June. A fund's spent and remaining amounts are computed from transactions on every read, never stored, so editing a past transaction can't leave a stale balance. With a fund's rollover flag on, a month's surplus carries into the next; an overspend resets to zero.
- **Immutable fields are enforced in server code,** not the database. PATCH may only change `merchant`, `category`, `description` and `tags`; a database trigger would also block legitimate ingestion refinements such as a statement filling in a missing `ref`.

## Tables to endpoints

| Endpoint | Tables | Query |
|---|---|---|
| `GET /api/months` | `transactions` | `months` |
| `GET /api/dashboard` | `transactions`, `categories` | `dashboard_totals` (this and last month), `dashboard_daily`, `dashboard_by_category`, `dashboard_by_method`, `dashboard_by_merchant` |
| `GET /api/transactions` | `transactions`, `categories`, `tags`, `transaction_tags` | `transactions_feed` + `transactions_count` |
| `POST /api/transactions` | same | `category_upsert`, `transaction_insert`, `tag_upsert`, `transaction_tag_link`, then `transaction_get` |
| `PATCH /api/transactions/:id` | same | `transaction_patch`, `transaction_tags_clear` + tag upserts, then `transaction_get` |
| `GET /api/investments/holdings` | `instrument_meta` (+ live Kite) | `instrument_meta_lookup` |
| `GET /api/planning` and its writes | `planning_settings`, `sip_plans`, `goals` | plain `SELECT` / `INSERT` / `UPDATE` / `DELETE` |
| `GET /api/funds` and its writes (per month) | `funds`, `fund_months`, `fund_month_categories`, `categories` | `fund_month_copy_funds` + `fund_month_copy_categories`, `funds_month_list`, `funds_month_unfunded`, `fund_identity_insert`, `fund_month_insert`, `fund_month_update`, `fund_month_categories_clear`, `fund_month_category_link`, `fund_month_delete`, `fund_orphan_cleanup` |
| Ingestion webhook, email, statements | `transactions`, `ingest_events` | `dedup_candidates`, `ingest_event_insert` |
| Scheduler (stream 3) | `recurring_rules`, `transactions` | `scheduler_generate` |

## What the server still has to do

- **Wrap each multi-statement write in one transaction.** Creating a transaction touches `categories`, `transactions`, `tags` and `transaction_tags`; do it all between `BEGIN` and `COMMIT`.
- **Expose ids as strings.** The columns are integers; the API and frontend use strings.
- **Escape the search term for `LIKE`.** Put a backslash before `\`, `%` and `_` in what the user typed, then wrap it in `%...%` for `:q_like`. The queries already use `ESCAPE '\'`.
- **Run the scheduler** (see Scheduling below).
- **Whitelist the `ORDER BY`.** `queries.sql` lists the four allowed clauses; never paste user input into it.
- **Limit tags to 20 per transaction.** The database caps each tag at 40 characters and bans commas, but the count limit is application-side.
- **Fill in the defaults the migrations don't:** insert at least one `recurring_rules` row for each AutoPay mandate, and rows in `instrument_meta` for each of your funds, ETFs and stocks.

## Scheduling

SQLite has no job scheduler of its own (no `CREATE EVENT`, no `pg_cron`); triggers only fire when something writes. Recurring payments therefore need a timer in the server process: call the `scheduler_generate` query once at startup and then about once an hour. No handler or "mark as paid" button is involved.

- It is idempotent: each booking has the unique ref `rule:<id>:<month>:<day>`, so repeated runs skip what already exists.
- It catches up by itself: it books every due occurrence from each rule's `start_date` to today, so a week of downtime fixes itself on the next run.
- To change a rule's debit day or start date once it has bookings, set `end_date` on the old rule and create a new one starting today. A trigger refuses the edit, because it would re-book every past month.

## Known limits

- Rollover surplus accumulates without limit while the flag stays on. A per-fund cap would be one more column on `fund_months` if you want it.
- The feed cursor is an offset, which is fine for one user. If rows are inserted between page loads you may see a row twice or skip one. A keyset cursor (`(local_month, occurred_at, id) < (:m, :at, :id)`) fixes that if it ever matters.
- `recurring_rules` clamp days past a month's end, so a rule on `[1, 31]` books two rows in February (the 1st and the 28th).
