#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>

"""
Runs live curl requests against all 17 ZaimuHandlerNamespace endpoints and
generates a Markdown API specification from the actual server responses.
"""

import argparse
import datetime
import json
import subprocess
import sys
from typing import Any, Dict, List, Optional, Tuple


def run_curl(
    method: str,
    url: str,
    payload: Optional[Dict[str, Any]] = None,
) -> Tuple[int, str, str]:
    """Execute curl and return (http_status, raw_body, display_curl_cmd)."""
    cmd: List[str] = ["curl", "-sS", "-X", method, url]
    display_parts: List[str] = [f"curl -X {method} '{url}'"]

    if payload is not None:
        body_str = json.dumps(payload, separators=(",", ":"))
        cmd.extend(["-H", "Content-Type: application/json", "-d", body_str])
        display_parts.append("-H 'Content-Type: application/json'")
        display_parts.append(f"-d '{body_str}'")

    cmd.extend(["-w", "\n%{http_code}"])

    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(
            f"curl failed ({proc.returncode}) for {method} {url}: {proc.stderr.strip()}"
        )

    out = proc.stdout
    sep = out.rfind("\n")
    if sep == -1:
        raise RuntimeError(f"Unexpected curl output for {method} {url}: {out!r}")

    raw_body = out[:sep]
    status = int(out[sep + 1 :].strip())
    return status, raw_body, " \\\n  ".join(display_parts)


def truncate_sample(obj: Any, max_items: int = 3) -> Any:
    """Keep live responses readable by trimming long arrays to the first N items."""
    if isinstance(obj, list):
        if len(obj) <= max_items:
            return [truncate_sample(x, max_items) for x in obj]
        trimmed = [truncate_sample(x, max_items) for x in obj[:max_items]]
        trimmed.append(f"... ({len(obj) - max_items} more items omitted)")
        return trimmed
    if isinstance(obj, dict):
        return {k: truncate_sample(v, max_items) for k, v in obj.items()}
    return obj


def format_json_block(raw_body: str, truncate: bool = True) -> str:
    if not raw_body.strip():
        return "_No response body._"
    try:
        parsed = json.loads(raw_body)
        if truncate:
            parsed = truncate_sample(parsed)
        return "```json\n" + json.dumps(parsed, indent=2, ensure_ascii=False) + "\n```"
    except json.JSONDecodeError:
        return "```text\n" + raw_body + "\n```"


def render_endpoint(
    index: int,
    method: str,
    path_template: str,
    summary: str,
    curl_cmd: str,
    status: int,
    raw_body: str,
    params: Optional[List[Tuple[str, str, str]]] = None,
    request_rules: Optional[List[str]] = None,
    request_payload: Optional[Dict[str, Any]] = None,
    truncate: bool = True,
) -> str:
    lines: List[str] = [
        f"### {index}. `{method} {path_template}`",
        "",
        summary,
        "",
    ]

    if params:
        lines.append("**Parameters**")
        lines.append("")
        lines.append("| Name | Location | Details |")
        lines.append("|---|---|---|")
        for name, loc, desc in params:
            lines.append(f"| `{name}` | {loc} | {desc} |")
        lines.append("")

    if request_rules:
        lines.append("**Validation & Rules**")
        lines.append("")
        for rule in request_rules:
            lines.append(f"- {rule}")
        lines.append("")

    if request_payload is not None:
        lines.append("**Request Body**")
        lines.append("")
        lines.append("```json")
        lines.append(json.dumps(request_payload, indent=2, ensure_ascii=False))
        lines.append("```")
        lines.append("")

    lines.append("**Example Request**")
    lines.append("")
    lines.append("```bash")
    lines.append(curl_cmd)
    lines.append("```")
    lines.append("")
    lines.append(f"**Live Response (`HTTP {status}`)**")
    lines.append("")
    lines.append(format_json_block(raw_body, truncate=truncate))
    lines.append("")
    lines.append("---")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Generate live API documentation for Zaimu via curl."
    )
    parser.add_argument(
        "--base-url",
        default="http://localhost:8080",
        help="Base URL of the running Zaimu server (default: http://localhost:8080)",
    )
    parser.add_argument(
        "--out",
        default="docs/API.md",
        help="Output Markdown file path (default: docs/API.md)",
    )
    args = parser.parse_args()
    base = args.base_url.rstrip("/")

    sections: List[str] = []
    index_rows: List[Tuple[int, str, str, int]] = []

    def record(
        idx: int,
        method: str,
        path_template: str,
        summary: str,
        curl_cmd: str,
        status: int,
        raw_body: str,
        params: Optional[List[Tuple[str, str, str]]] = None,
        request_rules: Optional[List[str]] = None,
        request_payload: Optional[Dict[str, Any]] = None,
        truncate: bool = True,
    ) -> None:
        index_rows.append((idx, method, path_template, status))
        sections.append(
            render_endpoint(
                index=idx,
                method=method,
                path_template=path_template,
                summary=summary,
                curl_cmd=curl_cmd,
                status=status,
                raw_body=raw_body,
                params=params,
                request_rules=request_rules,
                request_payload=request_payload,
                truncate=truncate,
            )
        )

    # 1. GET /api/months
    s1, b1, c1 = run_curl("GET", f"{base}/api/months")
    months_data = json.loads(b1) if b1 else []
    sample_month = months_data[0]["month"] if months_data else "2026-12"
    record(
        1,
        "GET",
        "/api/months",
        "Returns all IST months containing transactions, plus the current IST month even if empty, ordered newest first.",
        c1,
        s1,
        b1,
    )

    # 2. GET /api/dashboard
    s2, b2, c2 = run_curl("GET", f"{base}/api/dashboard?month={sample_month}")
    record(
        2,
        "GET",
        "/api/dashboard",
        "Returns monthly totals (with previous month comparison), zero-filled daily series, and expense breakdowns by category, method, and merchant.",
        c2,
        s2,
        b2,
        params=[("month", "query (required)", "`YYYY-MM` format. Returns `400` if missing or malformed.")],
    )

    # 3. GET /api/transactions
    s3, b3, c3 = run_curl("GET", f"{base}/api/transactions?limit=3&sort=date_desc")
    record(
        3,
        "GET",
        "/api/transactions",
        "Paginated transaction feed with optional month filter, case-insensitive substring search, and month-grouped sorting.",
        c3,
        s3,
        b3,
        params=[
            ("month", "query (optional)", "`YYYY-MM`. Omit for all months."),
            ("q", "query (optional)", "Substring search across merchant, description, category, method, ref, tags, and rupee amount."),
            ("sort", "query (optional)", "`date_desc` (default), `date_asc`, `amount_desc`, or `amount_asc`."),
            ("cursor", "query (optional)", "Opaque cursor returned in `next_cursor`."),
            ("limit", "query (optional)", "Page size (`1..500`, default `100`)."),
        ],
        truncate=False,
    )

    # 4. POST /api/transactions
    tx_create_payload = {
        "occurred_at": "2026-12-01T09:15:00.000Z",
        "amount_minor": 45000,
        "direction": "expense",
        "merchant": "DocGen Tea Stall",
        "category": "Food",
        "description": "Synthetic entry created during API doc generation",
        "method": "CASH",
        "tags": ["cash", "docgen"],
    }
    s4, b4, c4 = run_curl("POST", f"{base}/api/transactions", tx_create_payload)
    created_tx = json.loads(b4)
    created_tx_id = created_tx["id"]
    record(
        4,
        "POST",
        "/api/transactions",
        "Creates a manual transaction (`source: \"manual\"`, `ref: null`).",
        c4,
        s4,
        b4,
        request_rules=[
            "`occurred_at`: valid ISO-8601 UTC string ending in `Z`, not in the future.",
            "`amount_minor`: positive integer (paise).",
            "`direction`: `expense` or `income`.",
            "`method`: `UPI | CARD | NETBANKING | NEFT | IMPS | ATM | WALLET | CASH | OTHER`.",
            "`merchant`: non-empty, max 120 chars; `description`: max 2000 chars; `tags`: max 20 items, 1..40 chars each, no commas.",
        ],
        request_payload=tx_create_payload,
        truncate=False,
    )

    # 5. PATCH /api/transactions/:id
    tx_patch_payload = {
        "description": "Updated description from API doc generator",
        "tags": ["work", "docgen"],
    }
    s5, b5, c5 = run_curl(
        "PATCH", f"{base}/api/transactions/{created_tx_id}", tx_patch_payload
    )
    record(
        5,
        "PATCH",
        "/api/transactions/:id",
        "Partially updates editable fields on an existing transaction.",
        c5,
        s5,
        b5,
        params=[("id", "path (required)", "Numeric transaction ID. Returns `404` if unknown.")],
        request_rules=[
            "Only `merchant`, `category` (`string | null`), `description`, and `tags` may be sent.",
            "Sending any immutable field (`amount_minor`, `occurred_at`, `direction`, `method`, `source`, `ref`, `id`) returns `400`.",
        ],
        request_payload=tx_patch_payload,
        truncate=False,
    )

    # 6. GET /api/planning
    s6, b6, c6 = run_curl("GET", f"{base}/api/planning")
    planning_data = json.loads(b6)
    orig_income = planning_data.get("settings", {}).get("monthly_income_minor", 0)
    record(
        6,
        "GET",
        "/api/planning",
        "Returns planning settings, all SIP plans, and all financial goals.",
        c6,
        s6,
        b6,
    )

    # 7. PUT /api/planning/settings
    settings_payload = {"monthly_income_minor": 5200000}
    s7, b7, c7 = run_curl("PUT", f"{base}/api/planning/settings", settings_payload)
    # Restore original setting so DB stays untouched
    run_curl("PUT", f"{base}/api/planning/settings", {"monthly_income_minor": orig_income})
    record(
        7,
        "PUT",
        "/api/planning/settings",
        "Updates monthly take-home income in paise.",
        c7,
        s7,
        b7,
        request_rules=["`monthly_income_minor`: integer >= 0."],
        request_payload=settings_payload,
        truncate=False,
    )

    # 8. POST /api/planning/plans
    plan_create_payload = {
        "name": "DocGen Nifty 50 Index",
        "instrument": "index_fund",
        "monthly_minor": 1000000,
        "step_up_pct": 10,
        "expected_return_pct": 12,
        "current_value_minor": 15000000,
    }
    s8, b8, c8 = run_curl("POST", f"{base}/api/planning/plans", plan_create_payload)
    plan_id = json.loads(b8)["id"]
    record(
        8,
        "POST",
        "/api/planning/plans",
        "Creates a recurring SIP/investment plan.",
        c8,
        s8,
        b8,
        request_rules=[
            "`name`: non-empty, max 120 chars.",
            "`instrument`: `index_fund | equity_mf | stock | debt | gold | ppf | fd | other`.",
            "`monthly_minor`, `current_value_minor`: integer >= 0.",
            "`step_up_pct`: `0..100`; `expected_return_pct`: `-50..100`.",
        ],
        request_payload=plan_create_payload,
        truncate=False,
    )

    # 9. PUT /api/planning/plans/:id
    plan_update_payload = {
        "name": "DocGen Nifty 50 Index",
        "instrument": "index_fund",
        "monthly_minor": 1200000,
        "step_up_pct": 10,
        "expected_return_pct": 12.5,
        "current_value_minor": 16000000,
    }
    s9, b9, c9 = run_curl(
        "PUT", f"{base}/api/planning/plans/{plan_id}", plan_update_payload
    )
    record(
        9,
        "PUT",
        "/api/planning/plans/:id",
        "Replaces an existing SIP plan. Returns `404` if unknown.",
        c9,
        s9,
        b9,
        params=[("id", "path (required)", "Numeric plan ID.")],
        request_payload=plan_update_payload,
        truncate=False,
    )

    # 10. DELETE /api/planning/plans/:id
    s10, b10, c10 = run_curl("DELETE", f"{base}/api/planning/plans/{plan_id}")
    record(
        10,
        "DELETE",
        "/api/planning/plans/:id",
        "Deletes a SIP plan. Returns `204` on success or `404` if unknown.",
        c10,
        s10,
        b10,
        params=[("id", "path (required)", "Numeric plan ID.")],
        truncate=False,
    )

    # 11. POST /api/planning/goals
    goal_create_payload = {
        "name": "DocGen Emergency Fund",
        "target_minor": 50000000,
        "target_date": "2028-12",
        "current_minor": 10000000,
        "monthly_minor": 1500000,
        "expected_return_pct": 8,
    }
    s11, b11, c11 = run_curl("POST", f"{base}/api/planning/goals", goal_create_payload)
    goal_id = json.loads(b11)["id"]
    record(
        11,
        "POST",
        "/api/planning/goals",
        "Creates a financial goal.",
        c11,
        s11,
        b11,
        request_rules=[
            "`name`: non-empty, max 120 chars.",
            "`target_minor`: integer > 0; `current_minor`, `monthly_minor`: integer >= 0.",
            "`target_date`: `YYYY-MM`; `expected_return_pct`: `-50..100`.",
        ],
        request_payload=goal_create_payload,
        truncate=False,
    )

    # 12. PUT /api/planning/goals/:id
    goal_update_payload = {
        "name": "DocGen Emergency Fund",
        "target_minor": 60000000,
        "target_date": "2029-06",
        "current_minor": 12000000,
        "monthly_minor": 1800000,
        "expected_return_pct": 8.5,
    }
    s12, b12, c12 = run_curl(
        "PUT", f"{base}/api/planning/goals/{goal_id}", goal_update_payload
    )
    record(
        12,
        "PUT",
        "/api/planning/goals/:id",
        "Replaces an existing financial goal. Returns `404` if unknown.",
        c12,
        s12,
        b12,
        params=[("id", "path (required)", "Numeric goal ID.")],
        request_payload=goal_update_payload,
        truncate=False,
    )

    # 13. DELETE /api/planning/goals/:id
    s13, b13, c13 = run_curl("DELETE", f"{base}/api/planning/goals/{goal_id}")
    record(
        13,
        "DELETE",
        "/api/planning/goals/:id",
        "Deletes a financial goal. Returns `204` on success or `404` if unknown.",
        c13,
        s13,
        b13,
        params=[("id", "path (required)", "Numeric goal ID.")],
        truncate=False,
    )

    # 14. GET /api/funds
    s14, b14, c14 = run_curl("GET", f"{base}/api/funds?month={sample_month}")
    record(
        14,
        "GET",
        "/api/funds",
        "Returns the requested month's funds (with computed `spent_minor`, `carry_in_minor`, and `remaining_minor`) plus `unfunded` expense categories. Copies the latest earlier month's plan on first access.",
        c14,
        s14,
        b14,
        params=[
            ("month", "query (optional)", "`YYYY-MM`, defaults to current IST month. Returns `400` if malformed or later than next IST month."),
        ],
    )

    # 15. POST /api/funds
    fund_create_payload = {
        "name": "DocGen Commute",
        "monthly_minor": 400000,
        "categories": ["DocGen Commute"],
        "rollover": True,
    }
    s15, b15, c15 = run_curl(
        "POST", f"{base}/api/funds?month={sample_month}", fund_create_payload
    )
    fund_id = json.loads(b15)["id"]
    record(
        15,
        "POST",
        "/api/funds",
        "Creates a new fund in the specified month and links its categories. Returns `201` in list-item shape.",
        c15,
        s15,
        b15,
        params=[
            ("month", "query (optional)", "`YYYY-MM`, defaults to current IST month. Returns `400` if malformed or later than next IST month."),
        ],
        request_rules=[
            "`name`: non-empty, max 120 chars (duplicates allowed within a month).",
            "`monthly_minor`: integer >= 0.",
            "`rollover`: optional boolean, defaults to `false`.",
            "`categories`: array of strings (1..60 chars each); may be empty for a pure reserve.",
            "Returns `409` if any category is already claimed by another fund in that month.",
        ],
        request_payload=fund_create_payload,
        truncate=False,
    )

    # 16. PUT /api/funds/:id
    fund_update_payload = {
        "name": "DocGen Commute & Fuel",
        "monthly_minor": 500000,
        "categories": ["DocGen Commute", "DocGen Fuel"],
    }
    s16, b16, c16 = run_curl(
        "PUT", f"{base}/api/funds/{fund_id}?month={sample_month}", fund_update_payload
    )
    record(
        16,
        "PUT",
        "/api/funds/:id",
        "Replaces a fund's name, amount, categories, and optionally `rollover` for that month only. Returns `404` if not in that month.",
        c16,
        s16,
        b16,
        params=[
            ("id", "path (required)", "Numeric fund ID."),
            ("month", "query (optional)", "`YYYY-MM`, defaults to current IST month."),
        ],
        request_rules=[
            "Omitting `rollover` preserves the fund's existing rollover flag for that month.",
            "Returns `409` if any category is already claimed by another fund in that month.",
        ],
        request_payload=fund_update_payload,
        truncate=False,
    )

    # 17. DELETE /api/funds/:id
    s17, b17, c17 = run_curl(
        "DELETE", f"{base}/api/funds/{fund_id}?month={sample_month}"
    )
    record(
        17,
        "DELETE",
        "/api/funds/:id",
        "Removes a fund from the specified month only (other months keep it). Drops the `funds` identity row if no month references it. Returns `204` or `404`.",
        c17,
        s17,
        b17,
        params=[
            ("id", "path (required)", "Numeric fund ID."),
            ("month", "query (optional)", "`YYYY-MM`, defaults to current IST month."),
        ],
        truncate=False,
    )

    generated_at = datetime.datetime.now(datetime.timezone.utc).strftime(
        "%Y-%m-%dT%H:%M:%SZ"
    )
    header: List[str] = [
        "# Zaimu HTTP API Specification",
        "",
        f"_Auto-generated from live server responses at `{base}` on `{generated_at}`._",
        "",
        "## Conventions",
        "",
        "- **Money:** Integer paise (`*_minor`). Never floats.",
        "- **IDs:** Returned as decimal strings.",
        "- **Time zone:** Timestamps are ISO-8601 UTC (`...Z`); month/day grouping uses IST (`UTC+05:30`).",
        "- **Errors:** Non-2xx responses return `{\"error\": \"...\"}`.",
        "",
        "## Endpoint Index",
        "",
        "| # | Method | Path | Live Status |",
        "|---|---|---|---|",
    ]
    for idx, method, path_template, status in index_rows:
        header.append(f"| {idx} | `{method}` | `{path_template}` | `{status}` |")
    header.extend(["", "---", ""])

    doc = "\n".join(header) + "\n".join(sections)

    with open(args.out, "w", encoding="utf-8") as f:
        f.write(doc)

    print(
        f"Wrote {args.out} ({len(index_rows)} endpoints documented). "
        f"Note: 1 synthetic transaction (id={created_tx_id}) was inserted via POST /api/transactions."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
