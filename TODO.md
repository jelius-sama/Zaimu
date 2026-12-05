# Zaimu backend API contract

Everything the web frontend (`lib/web`) calls, with the exact shapes it expects. Today every endpoint is mocked in the browser (localStorage); this document is the target for the real server. The TypeScript types live in `finance.ts`, `planning.ts`, `holdings.ts`, `funds.ts` and `transactions.ts`.

Not covered here:

- **Auth.** A token cookie will be attached to every request later. Endpoints below assume an authenticated user.
- **Ingestion.** `POST /api/transactions/ingest` (Android notification webhook) and the email, scheduler and statement parsers feed the same transactions table, but the web UI never calls them.
- **Zerodha.** The backend talks to Kite Connect and returns the shapes below. The frontend never sees Kite's format.

## Conventions

| Topic | Rule | Why |
|---|---|---|
| Base | JSON over HTTP, `Content-Type: application/json` on bodies, same origin | The frontend is served from the same binary |
| Money | Integer **paise** in fields named `*_minor`. Never floats. `amount_minor` is always positive; `direction` carries the sign | Floats drift when summed; Kite and the bank emails give rupee decimals, so convert at the edge |
| Percentages | Plain numbers: `12` means 12% | |
| Month | `"YYYY-MM"` | |
| Day | `"YYYY-MM-DD"` | |
| Timestamps | ISO-8601 with offset (UTC is fine), e.g. `"2026-12-03T06:40:00.000Z"` | The client renders in local time |
| Time zone for grouping | **Asia/Kolkata (IST)** wherever the server buckets by month or day (dashboard, months, transaction feed grouping) | The client groups by local month; a transaction at 00:30 IST on the 1st must land in the new month on both sides |
| Cursor | Opaque string. Client sends back `next_cursor` unchanged; `null` means the last page | The mock uses an offset; the real server should use a keyset cursor so edits and inserts don't shift pages |
| Success codes | `200` with a body, `201` for creates (body = created object), `204` for deletes (no body) | The client only checks `res.ok`; it treats `204` as `undefined` |
| Errors | Any non-2xx. The UI shows `"<status> <statusText>"`; a JSON body `{ "error": "message" }` is recommended for later | |
| Unknown ids | `404` | |

## Endpoint summary

| Method | Path | Used by |
|---|---|---|
| GET | `/api/months` | Dashboard, Funds (month pickers) |
| GET | `/api/dashboard` | Dashboard, Funds (spend per category), Ledger tab |
| GET | `/api/transactions` | Ledger component, Transactions page |
| POST | `/api/transactions` | Transactions page (manual entry) |
| PATCH | `/api/transactions/:id` | Transactions page (edit) |
| GET | `/api/investments/holdings` | Investments > Holdings |
| GET | `/api/planning` | Investments > Planning / Goals / Projection, Funds (income) |
| PUT | `/api/planning/settings` | Investments > Planning (income) |
| POST | `/api/planning/plans` | Investments > Planning |
| PUT | `/api/planning/plans/:id` | Investments > Planning |
| DELETE | `/api/planning/plans/:id` | Investments > Planning |
| POST | `/api/planning/goals` | Investments > Goals |
| PUT | `/api/planning/goals/:id` | Investments > Goals |
| DELETE | `/api/planning/goals/:id` | Investments > Goals |
| GET | `/api/funds` | Funds |
| POST | `/api/funds` | Funds > Allocation |
| PUT | `/api/funds/:id` | Funds > Allocation |
| DELETE | `/api/funds/:id` | Funds > Allocation |

---

## Shared type: Transaction

Every ingestion stream is normalized to this before it reaches the API.

```jsonc
{
  "id": "2026-12-0042",          // string, stable, unique
  "occurred_at": "2026-12-03T06:40:00.000Z",
  "amount_minor": 73246,         // integer paise, > 0
  "direction": "expense",        // "expense" | "income"
  "merchant": "AMAZON WEB SERVICES",   // the "title" in the UI
  "category": "Cloud",           // string | null
  "description": "The below transaction has been done using ...",
  "method": "NETBANKING",        // UPI | CARD | NETBANKING | NEFT | IMPS | ATM | WALLET | CASH | OTHER
  "source": "email",             // upi_notification | email | scheduled | statement | manual
  "tags": ["subscription"],      // string[], may be empty
  "ref": "180950"                // bank txn number / UPI ref, used for dedup; null for manual entries
}
```

Notes:

- `source: "manual"` and `method: "CASH"` exist for entries typed in by the user.
- The raw parsed payload (the net-banking `TransactionAlert`, the FamApp JSON) should be kept server-side for debugging. The client never receives it.

---

## Transactions and dashboard

### GET `/api/months`

Fills the month pickers.

- **Request:** no parameters.
- **Response:** `MonthInfo[]`, newest first. Must include the current month even if it has no transactions yet.

```json
[
  { "month": "2026-12", "transaction_count": 41 },
  { "month": "2026-11", "transaction_count": 103 }
]
```

### GET `/api/dashboard`

All aggregates for one month. The Funds page also reads `by_category` from it to compute how much each fund has spent, and uses `totals.transaction_count` as the Ledger's total.

- **Query:** `month` (required, `YYYY-MM`). `400` if missing or malformed.
- **Response:**

```jsonc
{
  "month": "2026-12",
  "totals": {
    "income_minor": 5200000,
    "expense_minor": 4310000,
    "net_minor": 890000,            // income - expense
    "transaction_count": 112,       // all rows in the month, income included
    "prev": { "income_minor": 5200000, "expense_minor": 6020000 }   // previous calendar month, for % deltas
  },
  "daily": [                        // EVERY calendar day of the month, zero-filled, ascending
    { "date": "2026-12-01", "income_minor": 5200000, "expense_minor": 120000 }
  ],
  "by_category": [                  // expenses only, amount desc, NOT truncated; null category -> "Uncategorized"
    { "category": "Food", "amount_minor": 1850000, "count": 41 }
  ],
  "by_method": [                    // expenses only, amount desc
    { "method": "UPI", "amount_minor": 2400000, "count": 70 }
  ],
  "by_merchant": [                  // expenses only, amount desc, NOT truncated
    { "merchant": "Swiggy", "amount_minor": 420000, "count": 9 }
  ]
}
```

Aggregates must reflect edits (changing a category moves spend between categories) and manual inserts.

### GET `/api/transactions`

One list endpoint for two screens:

- **Ledger** (Dashboard, Funds > Ledger): always sends `month`.
- **Transactions page:** sends no `month`, so rows from every month come back in one stream, with search and sorting.

- **Query:**

| Param | Required | Meaning |
|---|---|---|
| `month` | no | `YYYY-MM`. Omit for all months |
| `q` | no | Case-insensitive substring over `merchant`, `description`, `category`, `method`, `ref`, every tag, and the amount as rupees text (`"732.46"`). Omit for no filter |
| `sort` | no | `date_desc` (default), `date_asc`, `amount_desc`, `amount_asc` |
| `cursor` | no | From the previous `next_cursor` |
| `limit` | no | Default 100; the Transactions page sends 50 |

- **Ordering rule (important):** months always stay grouped, because the UI inserts a "December, 2026" heading each time the month changes between adjacent rows. Months run newest first (oldest first for `date_asc`). `sort` orders rows **inside** each month. `amount_*` sorts by magnitude regardless of `direction`; ties break by newest first.
- **Response:**

```json
{
  "items": [ /* Transaction[] */ ],
  "next_cursor": "opaque-or-null",
  "total": 1204
}
```

`total` is the number of rows matching the filters across all pages (not just this page).

### POST `/api/transactions`

Creates a manual entry from the Transactions page. All fields below are accepted on create; after that only some may change (see PATCH).

- **Body:**

```json
{
  "occurred_at": "2026-12-04T09:15:00.000Z",
  "amount_minor": 45000,
  "direction": "expense",
  "merchant": "Tea stall",
  "category": "Food",
  "description": "",
  "method": "CASH",
  "tags": ["cash"]
}
```

- **Server sets:** `id`, `source: "manual"`, `ref: null`.
- **Validation (the UI already enforces these):** `amount_minor` positive integer; `merchant` non-empty; `occurred_at` valid and not in the future; `direction` and `method` from the enums; `tags` array of strings. Return `400` otherwise.
- **Response:** `201` with the created `Transaction`.
- Manual rows don't dedup against ingested ones, so a cash entry later also found in a bank statement would count twice. Decide whether statement import should flag possible duplicates.

### PATCH `/api/transactions/:id`

Edits the safe fields of an existing transaction.

- **Editable fields (everything else is immutable through the API):** `merchant` (title), `category` (`string | null`), `description`, `tags`.
- **Body:** any non-empty subset of those four fields. The UI sends only the fields that changed.

```json
{ "description": "Team lunch", "tags": ["work", "reimbursable"] }
```

- **Rules:** a body containing any other field (`amount_minor`, `occurred_at`, `direction`, `method`, `source`, `ref`, `id`) should get `400`, so bugs surface instead of being silently ignored. Suggested limits: `merchant` at most 120 chars, `description` at most 2000, at most 20 tags of at most 40 chars each.
- **Response:** `200` with the full updated `Transaction`.
- **Why the lock:** amount, date, method, source and ref come from the bank or UPI record. Editing them would break dedup and the statement reconciliation (stream 4).

---

## Investments

### GET `/api/investments/holdings`

Table on Investments > Holdings. The backend proxies Zerodha Kite Connect and merges stocks, ETFs and mutual funds.

- **Request:** no parameters. The Refresh button just calls it again.
- **Response:**

```jsonc
{
  "holdings": [
    {
      "symbol": "INFY",              // Kite tradingsymbol
      "name": "Infosys",
      "kind": "equity",              // "equity" | "etf" | "mutual_fund"
      "category": "Large cap stock", // free text shown as a chip; derived server-side ("Index fund", "Small cap fund", "Gold", ...)
      "quantity": 12,                // float; mutual-fund units are fractional (812.345)
      "avg_price_minor": 148050,     // paise per unit
      "last_price_minor": 161230,    // LTP for stocks/ETFs, latest NAV for funds
      "prev_close_minor": 159875     // paise; null when unknown (mutual funds)
    }
  ],
  "as_of": "2026-12-05T09:58:12.000Z", // time of the quotes
  "source": "zerodha"                  // "zerodha" | "mock"; the UI shows a "Demo data" badge for "mock"
}
```

- **Mapping hints:** `/portfolio/holdings` gives `tradingsymbol`, `quantity`, `average_price`, `last_price`, `close_price`. `/mf/holdings` gives `tradingsymbol`, `fund`, `quantity`, `average_price`, `last_price` and no previous close. Multiply rupee floats by 100 and round.
- **Client maths:** the UI computes invested, value, P&L and day change from these primitives, so no totals are needed in the response.
- **Not yet handled by the UI (recommended contract):** when the Kite session has expired (it resets daily around 06:00 IST), return `503` with `{ "error": "zerodha_login_required", "login_url": "..." }`. The UI currently shows a generic retry card.

### GET `/api/planning`

Loads everything on Investments > Planning, Goals and Projection in one call. The Funds page reads only `settings.monthly_income_minor` from it.

- **Request:** no parameters.
- **Response:**

```jsonc
{
  "settings": { "monthly_income_minor": 5200000 },
  "plans": [ /* SipPlan[] */ ],
  "goals": [ /* Goal[] */ ]
}
```

#### SipPlan

A recurring monthly investment.

```json
{
  "id": "p1",
  "name": "Nifty 50 index fund",
  "instrument": "index_fund",
  "monthly_minor": 1000000,
  "step_up_pct": 10,
  "expected_return_pct": 12,
  "current_value_minor": 15000000
}
```

- `instrument`: `index_fund | equity_mf | stock | debt | gold | ppf | fd | other`.
- `step_up_pct` is the yearly increase of the monthly amount.
- `current_value_minor` is what is already invested (typed in by hand for now; it could later be derived from holdings).

#### Goal

```json
{
  "id": "g1",
  "name": "House down payment",
  "target_minor": 250000000,
  "target_date": "2032-12",
  "current_minor": 20000000,
  "monthly_minor": 1500000,
  "expected_return_pct": 11
}
```

### PUT `/api/planning/settings`

Saves the monthly take-home income (Planning tab, "Income" card).

- **Body:** `{ "monthly_income_minor": 5200000 }` (integer, at least 0)
- **Response:** the saved settings object, same shape.

### POST `/api/planning/plans`

- **Body:** a `SipPlan` without `id`.
- **Validation:** `name` non-empty; `monthly_minor` and `current_value_minor` at least 0; `expected_return_pct` between -50 and 100; `step_up_pct` between 0 and 100.
- **Response:** `201` with the `SipPlan` including `id`.

### PUT `/api/planning/plans/:id`

- **Body:** a full `SipPlan` without `id` (replace semantics). Same validation as POST.
- **Response:** `200` with the updated `SipPlan`. `404` for unknown ids.

### DELETE `/api/planning/plans/:id`

- **Response:** `204`. `404` for unknown ids.

### POST `/api/planning/goals`

- **Body:** a `Goal` without `id`.
- **Validation:** `name` non-empty; `target_minor` greater than 0; `current_minor` and `monthly_minor` at least 0; `target_date` matches `YYYY-MM`; `expected_return_pct` between -50 and 100.
- **Response:** `201` with the `Goal` including `id`.

### PUT `/api/planning/goals/:id`

- **Body:** a full `Goal` without `id` (replace semantics). **Response:** `200` with the updated `Goal`. `404` for unknown ids.

### DELETE `/api/planning/goals/:id`

- **Response:** `204`. `404` for unknown ids.

The projection and goal-status maths (SIP growth, required monthly amount) run in the browser from this data, so the backend only stores it.

---

## Funds

A fund is an envelope: a monthly allocation plus the ledger categories whose expenses draw from it. The UI computes "spent" by matching a month's `by_category` (from `/api/dashboard`) against `categories`, case-insensitively. A category counts toward the **first** fund in list order that lists it, so the server must return funds in a stable order (creation order is fine). Unclaimed categories show as "Not in any fund".

### GET `/api/funds`

- **Request:** no parameters.
- **Response:**

```json
{
  "funds": [
    { "id": "f1", "name": "Food & groceries", "monthly_minor": 2000000, "categories": ["Food", "Groceries"] }
  ]
}
```

### POST `/api/funds`

- **Body:** `{ "name": "Transport", "monthly_minor": 400000, "categories": ["Transport"] }`. `name` non-empty, `monthly_minor` at least 0, `categories` may be empty (a pure reserve).
- **Response:** `201` with the `Fund` including `id`.

### PUT `/api/funds/:id`

- **Body:** a full fund without `id` (replace semantics). **Response:** `200` with the updated `Fund`. `404` for unknown ids.

### DELETE `/api/funds/:id`

- **Response:** `204`. `404` for unknown ids.

The monthly amount currently applies to every month, past ones included. Per-month allocations, rollover and transfers between funds are not part of this contract yet.

---

## Switching a screen from mock to real

| Area | Where to flip it |
|---|---|
| Dashboard data, months, ledger GET | Remove the path from the `MOCKED` set in `finance.ts` |
| Transactions page (feed, create, patch) | Set `MOCKED = false` in `transactions.ts` **and** remove `"/api/transactions"` from `MOCKED` in `finance.ts` |
| Holdings | Set `MOCK_HOLDINGS = false` in `holdings.ts` |
| Planning | Remove `"/api/planning"` from `MOCKED_PREFIXES` in `planning.ts` |
| Funds | Remove `"/api/funds"` from `MOCKED_PREFIXES` in `funds.ts` |
