# Zaimu HTTP API Specification

_Auto-generated from live server responses at `http://localhost:8080` on `2026-12-06T14:39:03Z`._

## Conventions

- **Money:** Integer paise (`*_minor`). Never floats.
- **IDs:** Returned as decimal strings.
- **Time zone:** Timestamps are ISO-8601 UTC (`...Z`); month/day grouping uses IST (`UTC+05:30`).
- **Errors:** Non-2xx responses return `{"error": "..."}`.

## Endpoint Index

| # | Method | Path | Live Status |
|---|---|---|---|
| 1 | `GET` | `/api/months` | `200` |
| 2 | `GET` | `/api/dashboard` | `200` |
| 3 | `GET` | `/api/transactions` | `200` |
| 4 | `POST` | `/api/transactions` | `201` |
| 5 | `PATCH` | `/api/transactions/:id` | `200` |
| 6 | `GET` | `/api/planning` | `200` |
| 7 | `PUT` | `/api/planning/settings` | `200` |
| 8 | `POST` | `/api/planning/plans` | `201` |
| 9 | `PUT` | `/api/planning/plans/:id` | `200` |
| 10 | `DELETE` | `/api/planning/plans/:id` | `204` |
| 11 | `POST` | `/api/planning/goals` | `201` |
| 12 | `PUT` | `/api/planning/goals/:id` | `200` |
| 13 | `DELETE` | `/api/planning/goals/:id` | `204` |
| 14 | `GET` | `/api/funds` | `200` |
| 15 | `POST` | `/api/funds` | `201` |
| 16 | `PUT` | `/api/funds/:id` | `200` |
| 17 | `DELETE` | `/api/funds/:id` | `204` |

---
### 1. `GET /api/months`

Returns all IST months containing transactions, plus the current IST month even if empty, ordered newest first.

**Example Request**

```bash
curl -X GET 'http://localhost:8080/api/months'
```

**Live Response (`HTTP 200`)**

```json
[
  {
    "month": "2026-12",
    "transaction_count": 10
  },
  {
    "month": "2026-11",
    "transaction_count": 63
  },
  {
    "month": "2026-10",
    "transaction_count": 55
  },
  "... (21 more items omitted)"
]
```

---

### 2. `GET /api/dashboard`

Returns monthly totals (with previous month comparison), zero-filled daily series, and expense breakdowns by category, method, and merchant.

**Parameters**

| Name | Location | Details |
|---|---|---|
| `month` | query (required) | `YYYY-MM` format. Returns `400` if missing or malformed. |

**Example Request**

```bash
curl -X GET 'http://localhost:8080/api/dashboard?month=2026-12'
```

**Live Response (`HTTP 200`)**

```json
{
  "month": "2026-12",
  "totals": {
    "income_minor": 5500000,
    "expense_minor": 1399261,
    "net_minor": 4100739,
    "transaction_count": 10,
    "prev": {
      "income_minor": 5500000,
      "expense_minor": 4674706
    }
  },
  "daily": [
    {
      "date": "2026-12-01",
      "income_minor": 0,
      "expense_minor": 897824
    },
    {
      "date": "2026-12-02",
      "income_minor": 5500000,
      "expense_minor": 0
    },
    {
      "date": "2026-12-03",
      "income_minor": 0,
      "expense_minor": 344779
    },
    "... (28 more items omitted)"
  ],
  "by_category": [
    {
      "category": "Housing",
      "amount_minor": 800000,
      "count": 1
    },
    {
      "category": "Shopping",
      "amount_minor": 312391,
      "count": 1
    },
    {
      "category": "Groceries",
      "amount_minor": 109984,
      "count": 2
    },
    "... (3 more items omitted)"
  ],
  "by_method": [
    {
      "method": "NEFT",
      "amount_minor": 800000,
      "count": 1
    },
    {
      "method": "CARD",
      "amount_minor": 425628,
      "count": 4
    },
    {
      "method": "UPI",
      "amount_minor": 159471,
      "count": 3
    },
    "... (1 more items omitted)"
  ],
  "by_merchant": [
    {
      "merchant": "Landlord",
      "amount_minor": 800000,
      "count": 1
    },
    {
      "merchant": "Amazon",
      "amount_minor": 312391,
      "count": 1
    },
    {
      "merchant": "Indian Oil",
      "amount_minor": 80849,
      "count": 2
    },
    "... (5 more items omitted)"
  ]
}
```

---

### 3. `GET /api/transactions`

Paginated transaction feed with optional month filter, case-insensitive substring search, and month-grouped sorting.

**Parameters**

| Name | Location | Details |
|---|---|---|
| `month` | query (optional) | `YYYY-MM`. Omit for all months. |
| `q` | query (optional) | Substring search across merchant, description, category, method, ref, tags, and rupee amount. |
| `sort` | query (optional) | `date_desc` (default), `date_asc`, `amount_desc`, or `amount_asc`. |
| `cursor` | query (optional) | Opaque cursor returned in `next_cursor`. |
| `limit` | query (optional) | Page size (`1..500`, default `100`). |

**Example Request**

```bash
curl -X GET 'http://localhost:8080/api/transactions?limit=3&sort=date_desc'
```

**Live Response (`HTTP 200`)**

```json
{
  "items": [
    {
      "id": "1354",
      "occurred_at": "2026-12-04T18:30:36.430Z",
      "amount_minor": 64900,
      "direction": "expense",
      "merchant": "Netflix",
      "category": "Entertainment",
      "description": "AutoPay mandate",
      "method": "UPI",
      "source": "scheduled",
      "tags": [
        "subscription"
      ],
      "ref": "rule:2:2026-12:5"
    },
    {
      "id": "1353",
      "occurred_at": "2026-12-04T15:39:14.669Z",
      "amount_minor": 14162,
      "direction": "expense",
      "merchant": "FamX · Juice Corner",
      "category": "Food",
      "description": "FamX wallet purchase",
      "method": "WALLET",
      "source": "email",
      "tags": [],
      "ref": "FAM888545899"
    },
    {
      "id": "1352",
      "occurred_at": "2026-12-04T15:18:54.988Z",
      "amount_minor": 77596,
      "direction": "expense",
      "merchant": "BigBasket",
      "category": "Groceries",
      "description": "Paid via Google Pay",
      "method": "UPI",
      "source": "upi_notification",
      "tags": [],
      "ref": "096568707808"
    }
  ],
  "next_cursor": "3",
  "total": 1354
}
```

---

### 4. `POST /api/transactions`

Creates a manual transaction (`source: "manual"`, `ref: null`).

**Validation & Rules**

- `occurred_at`: valid ISO-8601 UTC string ending in `Z`, not in the future.
- `amount_minor`: positive integer (paise).
- `direction`: `expense` or `income`.
- `method`: `UPI | CARD | NETBANKING | NEFT | IMPS | ATM | WALLET | CASH | OTHER`.
- `merchant`: non-empty, max 120 chars; `description`: max 2000 chars; `tags`: max 20 items, 1..40 chars each, no commas.

**Request Body**

```json
{
  "occurred_at": "2026-12-01T09:15:00.000Z",
  "amount_minor": 45000,
  "direction": "expense",
  "merchant": "DocGen Tea Stall",
  "category": "Food",
  "description": "Synthetic entry created during API doc generation",
  "method": "CASH",
  "tags": [
    "cash",
    "docgen"
  ]
}
```

**Example Request**

```bash
curl -X POST 'http://localhost:8080/api/transactions' \
  -H 'Content-Type: application/json' \
  -d '{"occurred_at":"2026-12-01T09:15:00.000Z","amount_minor":45000,"direction":"expense","merchant":"DocGen Tea Stall","category":"Food","description":"Synthetic entry created during API doc generation","method":"CASH","tags":["cash","docgen"]}'
```

**Live Response (`HTTP 201`)**

```json
{
  "id": "1355",
  "occurred_at": "2026-12-01T09:15:00.000Z",
  "amount_minor": 45000,
  "direction": "expense",
  "merchant": "DocGen Tea Stall",
  "category": "Food",
  "description": "Synthetic entry created during API doc generation",
  "method": "CASH",
  "source": "manual",
  "tags": [
    "cash",
    "docgen"
  ],
  "ref": null
}
```

---

### 5. `PATCH /api/transactions/:id`

Partially updates editable fields on an existing transaction.

**Parameters**

| Name | Location | Details |
|---|---|---|
| `id` | path (required) | Numeric transaction ID. Returns `404` if unknown. |

**Validation & Rules**

- Only `merchant`, `category` (`string | null`), `description`, and `tags` may be sent.
- Sending any immutable field (`amount_minor`, `occurred_at`, `direction`, `method`, `source`, `ref`, `id`) returns `400`.

**Request Body**

```json
{
  "description": "Updated description from API doc generator",
  "tags": [
    "work",
    "docgen"
  ]
}
```

**Example Request**

```bash
curl -X PATCH 'http://localhost:8080/api/transactions/1355' \
  -H 'Content-Type: application/json' \
  -d '{"description":"Updated description from API doc generator","tags":["work","docgen"]}'
```

**Live Response (`HTTP 200`)**

```json
{
  "id": "1355",
  "occurred_at": "2026-12-01T09:15:00.000Z",
  "amount_minor": 45000,
  "direction": "expense",
  "merchant": "DocGen Tea Stall",
  "category": "Food",
  "description": "Updated description from API doc generator",
  "method": "CASH",
  "source": "manual",
  "tags": [
    "work",
    "docgen"
  ],
  "ref": null
}
```

---

### 6. `GET /api/planning`

Returns planning settings, all SIP plans, and all financial goals.

**Example Request**

```bash
curl -X GET 'http://localhost:8080/api/planning'
```

**Live Response (`HTTP 200`)**

```json
{
  "settings": {
    "monthly_income_minor": 5500000
  },
  "plans": [
    {
      "id": "1",
      "name": "Nifty 50 index fund",
      "instrument": "index_fund",
      "monthly_minor": 1000000,
      "step_up_pct": 10.0,
      "expected_return_pct": 12.0,
      "current_value_minor": 15000000
    },
    {
      "id": "2",
      "name": "Flexi cap fund",
      "instrument": "equity_mf",
      "monthly_minor": 500000,
      "step_up_pct": 10.0,
      "expected_return_pct": 13.0,
      "current_value_minor": 6000000
    },
    {
      "id": "3",
      "name": "PPF",
      "instrument": "ppf",
      "monthly_minor": 300000,
      "step_up_pct": 0.0,
      "expected_return_pct": 7.1,
      "current_value_minor": 12000000
    },
    "... (1 more items omitted)"
  ],
  "goals": [
    {
      "id": "1",
      "name": "Emergency fund",
      "target_minor": 30000000,
      "target_date": "2028-06",
      "current_minor": 9000000,
      "monthly_minor": 1000000,
      "expected_return_pct": 6.5
    },
    {
      "id": "2",
      "name": "House down payment",
      "target_minor": 250000000,
      "target_date": "2032-12",
      "current_minor": 20000000,
      "monthly_minor": 1500000,
      "expected_return_pct": 11.0
    },
    {
      "id": "3",
      "name": "Laptop upgrade",
      "target_minor": 12000000,
      "target_date": "2027-10",
      "current_minor": 2000000,
      "monthly_minor": 500000,
      "expected_return_pct": 6.0
    }
  ]
}
```

---

### 7. `PUT /api/planning/settings`

Updates monthly take-home income in paise.

**Validation & Rules**

- `monthly_income_minor`: integer >= 0.

**Request Body**

```json
{
  "monthly_income_minor": 5200000
}
```

**Example Request**

```bash
curl -X PUT 'http://localhost:8080/api/planning/settings' \
  -H 'Content-Type: application/json' \
  -d '{"monthly_income_minor":5200000}'
```

**Live Response (`HTTP 200`)**

```json
{
  "monthly_income_minor": 5200000
}
```

---

### 8. `POST /api/planning/plans`

Creates a recurring SIP/investment plan.

**Validation & Rules**

- `name`: non-empty, max 120 chars.
- `instrument`: `index_fund | equity_mf | stock | debt | gold | ppf | fd | other`.
- `monthly_minor`, `current_value_minor`: integer >= 0.
- `step_up_pct`: `0..100`; `expected_return_pct`: `-50..100`.

**Request Body**

```json
{
  "name": "DocGen Nifty 50 Index",
  "instrument": "index_fund",
  "monthly_minor": 1000000,
  "step_up_pct": 10,
  "expected_return_pct": 12,
  "current_value_minor": 15000000
}
```

**Example Request**

```bash
curl -X POST 'http://localhost:8080/api/planning/plans' \
  -H 'Content-Type: application/json' \
  -d '{"name":"DocGen Nifty 50 Index","instrument":"index_fund","monthly_minor":1000000,"step_up_pct":10,"expected_return_pct":12,"current_value_minor":15000000}'
```

**Live Response (`HTTP 201`)**

```json
{
  "id": "5",
  "name": "DocGen Nifty 50 Index",
  "instrument": "index_fund",
  "monthly_minor": 1000000,
  "step_up_pct": 10.0,
  "expected_return_pct": 12.0,
  "current_value_minor": 15000000
}
```

---

### 9. `PUT /api/planning/plans/:id`

Replaces an existing SIP plan. Returns `404` if unknown.

**Parameters**

| Name | Location | Details |
|---|---|---|
| `id` | path (required) | Numeric plan ID. |

**Request Body**

```json
{
  "name": "DocGen Nifty 50 Index",
  "instrument": "index_fund",
  "monthly_minor": 1200000,
  "step_up_pct": 10,
  "expected_return_pct": 12.5,
  "current_value_minor": 16000000
}
```

**Example Request**

```bash
curl -X PUT 'http://localhost:8080/api/planning/plans/5' \
  -H 'Content-Type: application/json' \
  -d '{"name":"DocGen Nifty 50 Index","instrument":"index_fund","monthly_minor":1200000,"step_up_pct":10,"expected_return_pct":12.5,"current_value_minor":16000000}'
```

**Live Response (`HTTP 200`)**

```json
{
  "id": "5",
  "name": "DocGen Nifty 50 Index",
  "instrument": "index_fund",
  "monthly_minor": 1200000,
  "step_up_pct": 10.0,
  "expected_return_pct": 12.5,
  "current_value_minor": 16000000
}
```

---

### 10. `DELETE /api/planning/plans/:id`

Deletes a SIP plan. Returns `204` on success or `404` if unknown.

**Parameters**

| Name | Location | Details |
|---|---|---|
| `id` | path (required) | Numeric plan ID. |

**Example Request**

```bash
curl -X DELETE 'http://localhost:8080/api/planning/plans/5'
```

**Live Response (`HTTP 204`)**

_No response body._

---

### 11. `POST /api/planning/goals`

Creates a financial goal.

**Validation & Rules**

- `name`: non-empty, max 120 chars.
- `target_minor`: integer > 0; `current_minor`, `monthly_minor`: integer >= 0.
- `target_date`: `YYYY-MM`; `expected_return_pct`: `-50..100`.

**Request Body**

```json
{
  "name": "DocGen Emergency Fund",
  "target_minor": 50000000,
  "target_date": "2028-12",
  "current_minor": 10000000,
  "monthly_minor": 1500000,
  "expected_return_pct": 8
}
```

**Example Request**

```bash
curl -X POST 'http://localhost:8080/api/planning/goals' \
  -H 'Content-Type: application/json' \
  -d '{"name":"DocGen Emergency Fund","target_minor":50000000,"target_date":"2028-12","current_minor":10000000,"monthly_minor":1500000,"expected_return_pct":8}'
```

**Live Response (`HTTP 201`)**

```json
{
  "id": "4",
  "name": "DocGen Emergency Fund",
  "target_minor": 50000000,
  "target_date": "2028-12",
  "current_minor": 10000000,
  "monthly_minor": 1500000,
  "expected_return_pct": 8.0
}
```

---

### 12. `PUT /api/planning/goals/:id`

Replaces an existing financial goal. Returns `404` if unknown.

**Parameters**

| Name | Location | Details |
|---|---|---|
| `id` | path (required) | Numeric goal ID. |

**Request Body**

```json
{
  "name": "DocGen Emergency Fund",
  "target_minor": 60000000,
  "target_date": "2029-06",
  "current_minor": 12000000,
  "monthly_minor": 1800000,
  "expected_return_pct": 8.5
}
```

**Example Request**

```bash
curl -X PUT 'http://localhost:8080/api/planning/goals/4' \
  -H 'Content-Type: application/json' \
  -d '{"name":"DocGen Emergency Fund","target_minor":60000000,"target_date":"2029-06","current_minor":12000000,"monthly_minor":1800000,"expected_return_pct":8.5}'
```

**Live Response (`HTTP 200`)**

```json
{
  "id": "4",
  "name": "DocGen Emergency Fund",
  "target_minor": 60000000,
  "target_date": "2029-06",
  "current_minor": 12000000,
  "monthly_minor": 1800000,
  "expected_return_pct": 8.5
}
```

---

### 13. `DELETE /api/planning/goals/:id`

Deletes a financial goal. Returns `204` on success or `404` if unknown.

**Parameters**

| Name | Location | Details |
|---|---|---|
| `id` | path (required) | Numeric goal ID. |

**Example Request**

```bash
curl -X DELETE 'http://localhost:8080/api/planning/goals/4'
```

**Live Response (`HTTP 204`)**

_No response body._

---

### 14. `GET /api/funds`

Returns all budget funds in stable order with their linked category names.

**Example Request**

```bash
curl -X GET 'http://localhost:8080/api/funds'
```

**Live Response (`HTTP 200`)**

```json
{
  "funds": [
    {
      "id": "1",
      "name": "Rent & bills",
      "monthly_minor": 1100000,
      "categories": [
        "Housing",
        "Bills"
      ]
    },
    {
      "id": "2",
      "name": "Food & groceries",
      "monthly_minor": 2000000,
      "categories": [
        "Food",
        "Groceries"
      ]
    },
    {
      "id": "3",
      "name": "Transport",
      "monthly_minor": 400000,
      "categories": [
        "Transport"
      ]
    },
    "... (4 more items omitted)"
  ]
}
```

---

### 15. `POST /api/funds`

Creates a budget fund and links its categories (upserting category names case-insensitively).

**Validation & Rules**

- `name`: non-empty, max 120 chars.
- `monthly_minor`: integer >= 0.
- `categories`: array of strings (1..60 chars each); may be empty for a pure reserve.

**Request Body**

```json
{
  "name": "DocGen Transport",
  "monthly_minor": 400000,
  "categories": [
    "Transport"
  ]
}
```

**Example Request**

```bash
curl -X POST 'http://localhost:8080/api/funds' \
  -H 'Content-Type: application/json' \
  -d '{"name":"DocGen Transport","monthly_minor":400000,"categories":["Transport"]}'
```

**Live Response (`HTTP 201`)**

```json
{
  "id": "8",
  "name": "DocGen Transport",
  "monthly_minor": 400000,
  "categories": [
    "Transport"
  ]
}
```

---

### 16. `PUT /api/funds/:id`

Replaces an existing fund and its category links. Returns `404` if unknown.

**Parameters**

| Name | Location | Details |
|---|---|---|
| `id` | path (required) | Numeric fund ID. |

**Request Body**

```json
{
  "name": "DocGen Transport & Fuel",
  "monthly_minor": 500000,
  "categories": [
    "Transport",
    "Fuel"
  ]
}
```

**Example Request**

```bash
curl -X PUT 'http://localhost:8080/api/funds/8' \
  -H 'Content-Type: application/json' \
  -d '{"name":"DocGen Transport & Fuel","monthly_minor":500000,"categories":["Transport","Fuel"]}'
```

**Live Response (`HTTP 200`)**

```json
{
  "id": "8",
  "name": "DocGen Transport & Fuel",
  "monthly_minor": 500000,
  "categories": [
    "Transport",
    "Fuel"
  ]
}
```

---

### 17. `DELETE /api/funds/:id`

Deletes a fund (cascades `fund_categories`). Returns `204` on success or `404` if unknown.

**Parameters**

| Name | Location | Details |
|---|---|---|
| `id` | path (required) | Numeric fund ID. |

**Example Request**

```bash
curl -X DELETE 'http://localhost:8080/api/funds/8'
```

**Live Response (`HTTP 204`)**

_No response body._

---
