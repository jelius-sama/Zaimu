#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
"""
Fill a Zaimu SQLite database with random but realistic test data.

    python3 schema/seed_data.py                       # zaimu.db, Jan 2025 -> today, random seed
    python3 schema/seed_data.py --seed 42             # same data every run
    python3 schema/seed_data.py --db /tmp/test.db --wipe

What it creates (standard library only, no pip installs):
  * transactions from --start (default 2025-01-01) up to right now in IST, never in the
    future: salary, freelance income, interest, refunds, recurring bills and subscriptions
    (source 'scheduled', same ref format as queries.sql scheduler_generate), everyday UPI /
    card / wallet / cash spending, ATM withdrawals, one-offs such as travel and course fees
  * categories, tags and transaction_tags
  * ingest_events: the raw payload behind each ingested transaction, plus a few 'merged',
    'duplicate' and 'failed' events (skip with --no-events)
  * planning settings, SIP plans, goals, per-month funds (two with rollover on), recurring rules
    with start dates, and instrument metadata, but
    only into tables that are still empty (skip with --no-config)

Existing migrations are applied first if the database is new or behind.
Refuses to touch a database that already has transactions unless you pass --append or --wipe.
"""

import argparse
import calendar
import hashlib
import json
import random
import sqlite3
import sys
from collections import defaultdict
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import NamedTuple

IST = timezone(timedelta(hours=5, minutes=30))
UTC = timezone.utc


# ------------------------------------------------------------------ spending model
class Spend(NamedTuple):
    merchants: list
    category: str
    method: str
    source: str
    weight: float
    lo: float  # rupees
    hi: float  # rupees
    step: int = 0  # round to a multiple of this (ATM)


SPEND = [
    Spend(["Swiggy", "Zomato", "Domino's Pizza", "McDonald's", "Chai Point"], "Food", "UPI", "upi_notification", 22, 120, 950),
    Spend(["FamX · Campus Canteen", "FamX · Juice Corner"], "Food", "WALLET", "email", 10, 30, 220),
    Spend(["BigBasket", "Blinkit", "Zepto", "DMart"], "Groceries", "UPI", "upi_notification", 9, 180, 2600),
    Spend(["Reliance Fresh", "More Supermarket"], "Groceries", "CARD", "statement", 3, 250, 2200),
    Spend(["Uber", "Rapido", "Ola"], "Transport", "UPI", "upi_notification", 12, 45, 650),
    Spend(["Indian Oil"], "Transport", "CARD", "statement", 2, 300, 1500),
    Spend(["Amazon", "Flipkart", "Myntra", "Ajio"], "Shopping", "CARD", "email", 5, 250, 5000),
    Spend(["Decathlon", "Croma"], "Shopping", "NETBANKING", "email", 0.4, 800, 15000),
    Spend(["BookMyShow", "Steam", "PVR Cinemas"], "Entertainment", "UPI", "upi_notification", 3, 120, 1800),
    Spend(["Apollo Pharmacy", "MedPlus"], "Health", "UPI", "upi_notification", 2, 90, 1600),
    Spend(["AMAZON WEB SERVICES"], "Cloud", "NETBANKING", "email", 1.2, 250, 1800),
    Spend(["Tea stall", "Local market", "Auto fare", "Barber"], "Cash", "CASH", "manual", 5, 20, 400),
    Spend(["ATM Withdrawal"], "Cash", "ATM", "statement", 1.5, 500, 5000, 500),
    Spend(["IRCTC", "MakeMyTrip"], "Travel", "NETBANKING", "email", 0.6, 400, 12000),
    Spend(["Local gifts", "Amazon gift card"], "Gifts", "UPI", "upi_notification", 0.5, 300, 4000),
]

# (category, month) -> weight multiplier
SEASON = {
    ("Shopping", 10): 2.0, ("Shopping", 11): 2.5, ("Gifts", 10): 2.0, ("Gifts", 11): 2.0,
    ("Gifts", 12): 1.5, ("Travel", 4): 2.5, ("Travel", 5): 2.5, ("Travel", 12): 3.0, ("Health", 6): 1.5,
}

HOURS = {
    "Food": [8, 9, 13, 14, 20, 21, 22],
    "Transport": [8, 9, 10, 18, 19, 20],
}
EVERYDAY_TAGS = ["friends", "work", "family", "impulse", "reimbursable", "festival"]

# (merchant, category, rupees, method, days of month, tags, first month)
RULES = [
    ("Landlord", "Housing", 8000, "NEFT", [1], [], "2025-01"),
    ("Netflix", "Entertainment", 649, "UPI", [5], ["subscription"], "2025-01"),
    ("Jio", "Bills", 349, "UPI", [12], ["subscription"], "2025-01"),
    ("ACT Fibernet", "Bills", 1180, "IMPS", [8], [], "2025-01"),
    ("Spotify", "Entertainment", 119, "UPI", [18], ["subscription"], "2025-06"),
    ("Mutual fund SIP", "Investments", 10000, "NETBANKING", [7], ["recurring"], "2025-01"),
]

# (name, monthly rupees, categories, rollover on?, {first month: new monthly rupees})
# Funds are planned per month; the changes show a budget being raised part-way through the history.
FUNDS = [
    ("Rent & bills", 11000, ["Housing", "Bills"], False, {}),
    ("Food & groceries", 18000, ["Food", "Groceries"], True, {"2026-01": 20000}),
    ("Transport", 4000, ["Transport"], False, {}),
    ("Shopping & fun", 7000, ["Shopping", "Entertainment"], True, {"2025-10": 8000}),
    ("Cash & misc", 3000, ["Cash"], False, {}),
    ("Health", 2000, ["Health"], False, {}),
    ("Investments", 10000, ["Investments"], False, {}),
]

# (name, instrument, monthly rupees, step-up %, expected return %, invested rupees)
PLANS = [
    ("Nifty 50 index fund", "index_fund", 10000, 10, 12, 150000),
    ("Flexi cap fund", "equity_mf", 5000, 10, 13, 60000),
    ("PPF", "ppf", 3000, 0, 7.1, 120000),
    ("Gold ETF", "gold", 2000, 0, 8, 25000),
]

# (name, target rupees, months from now, saved, monthly, return %)
GOALS = [
    ("Emergency fund", 300000, 18, 90000, 10000, 6.5),
    ("House down payment", 2500000, 72, 200000, 15000, 11),
    ("Laptop upgrade", 120000, 10, 20000, 5000, 6),
]

# Same symbols as the hardcoded holdings in holdings.ts
INSTRUMENTS = [
    ("INF789F1AUV5", "Index fund", "mutual_fund"),
    ("INF204K01K15", "Small cap fund", "mutual_fund"),
    ("INF879O01027", "Flexi cap fund", "mutual_fund"),
    ("INF109K012R6", "Index fund", "mutual_fund"),
    ("GOLDBEES", "Gold", "etf"),
    ("INFY", "Large cap stock", "equity"),
    ("ITC", "Large cap stock", "equity"),
]


# ------------------------------------------------------------------------- helpers
def iso_utc(dt: datetime) -> str:
    u = dt.astimezone(UTC)
    return u.strftime("%Y-%m-%dT%H:%M:%S.") + f"{u.microsecond // 1000:03d}Z"


def month_iter(start: date, end: date):
    y, m = start.year, start.month
    while (y, m) <= (end.year, end.month):
        yield y, m
        y, m = (y + 1, 1) if m == 12 else (y, m + 1)


def add_months(d: date, n: int) -> str:
    idx = d.year * 12 + (d.month - 1) + n
    return f"{idx // 12}-{idx % 12 + 1:02d}"


def apply_migrations(conn: sqlite3.Connection, schema_dir: Path) -> None:
    current = conn.execute("PRAGMA user_version").fetchone()[0]
    for f in sorted(schema_dir.glob("[0-9][0-9][0-9]_*.sql")):
        n = int(f.name[:3])
        if n > current:
            print(f"applying {f.name}")
            conn.executescript(f.read_text())


def wipe(conn: sqlite3.Connection) -> None:
    for t in ("ingest_events", "transaction_tags", "transactions", "tags", "fund_month_categories", "fund_months",
              "funds", "categories", "sip_plans", "goals", "recurring_rules", "instrument_meta"):
        conn.execute(f"DELETE FROM {t}")
    conn.execute("UPDATE planning_settings SET monthly_income_minor = 0")
    conn.execute("DELETE FROM sqlite_sequence")


def empty(conn: sqlite3.Connection, table: str) -> bool:
    return conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0] == 0


# ------------------------------------------------------------------------- config
def seed_config(conn, now: datetime, start: date, salary_minor: int) -> dict:
    """Fill planning/funds/rules/instrument tables that are still empty. Returns rule ids by merchant."""
    rule_ids: dict = {}

    if conn.execute("SELECT monthly_income_minor FROM planning_settings WHERE id = 1").fetchone()[0] == 0:
        conn.execute("UPDATE planning_settings SET monthly_income_minor = ? WHERE id = 1", (salary_minor,))

    if empty(conn, "sip_plans"):
        for name, inst, monthly, step, ret, cur in PLANS:
            conn.execute(
                "INSERT INTO sip_plans (name, instrument, monthly_minor, step_up_pct, expected_return_pct, current_value_minor)"
                " VALUES (?,?,?,?,?,?)", (name, inst, monthly * 100, step, ret, cur * 100))

    if empty(conn, "goals"):
        for name, target, months, saved, monthly, ret in GOALS:
            conn.execute(
                "INSERT INTO goals (name, target_minor, target_date, current_minor, monthly_minor, expected_return_pct)"
                " VALUES (?,?,?,?,?,?)", (name, target * 100, add_months(now.date(), months), saved * 100, monthly * 100, ret))

    if empty(conn, "funds"):
        for pos, (name, monthly, cats, rollover, changes) in enumerate(FUNDS):
            fid = conn.execute("INSERT INTO funds DEFAULT VALUES").lastrowid
            for y, m in month_iter(start, now.date()):
                month = f"{y}-{m:02d}"
                rupees = monthly
                for first, new in sorted(changes.items()):
                    if month >= first:
                        rupees = new
                conn.execute("INSERT INTO fund_months (fund_id, month, name, monthly_minor, rollover, position)"
                             " VALUES (?,?,?,?,?,?)", (fid, month, name, rupees * 100, int(rollover), pos))
                for i, c in enumerate(cats):
                    conn.execute("INSERT OR IGNORE INTO categories (name) VALUES (?)", (c,))
                    cid = conn.execute("SELECT id FROM categories WHERE name = ?", (c,)).fetchone()[0]
                    conn.execute("INSERT INTO fund_month_categories (month, category_id, fund_id, position)"
                                 " VALUES (?,?,?,?)", (month, cid, fid, i))

    if empty(conn, "instrument_meta"):
        for sym, cat, kind in INSTRUMENTS:
            conn.execute("INSERT INTO instrument_meta (symbol, category, kind) VALUES (?,?,?)", (sym, cat, kind))

    if empty(conn, "recurring_rules"):
        for merchant, cat, rupees, method, days, _tags, first in RULES:
            conn.execute("INSERT OR IGNORE INTO categories (name) VALUES (?)", (cat,))
            cid = conn.execute("SELECT id FROM categories WHERE name = ?", (cat,)).fetchone()[0]
            # a rule starts on the 1st of its first month, but never before the generated history does
            rule_start = max(f"{first}-01", start.isoformat())
            rule_ids[merchant] = conn.execute(
                "INSERT INTO recurring_rules (merchant, category_id, amount_minor, method, days_of_month, start_date)"
                " VALUES (?,?,?,?,?,?)", (merchant, cid, rupees * 100, method, json.dumps(days), rule_start)).lastrowid
    return rule_ids


# ---------------------------------------------------------------------- generation
def generate(rng: random.Random, start: date, now: datetime, rule_ids: dict, used: set, density: float):
    txs = []

    def ref(source: str, prefix: str, digits: int) -> str:
        while True:
            r = prefix + "".join(rng.choices("0123456789", k=digits))
            if (source, r) not in used:
                used.add((source, r))
                return r

    for y, m in month_iter(start, now.date()):
        dim = calendar.monthrange(y, m)[1]
        last_day = now.day if (y, m) == (now.year, now.month) else dim

        def add(day, hour, minute, merchant, category, amount_minor, direction, method, source, r, desc="", tags=(), meta=None):
            local = datetime(y, m, day, hour, minute, rng.randrange(60), rng.randrange(1000) * 1000, tzinfo=IST)
            if local > now or local.date() < start:
                return
            txs.append(dict(local=local, merchant=merchant, category=category, amount_minor=max(100, amount_minor),
                            direction=direction, method=method, source=source, ref=r, description=desc,
                            tags=list(tags), meta=meta or {}))

        # income -----------------------------------------------------------------
        salary = 4_500_000 if (y, m) < (2025, 7) else 5_000_000 if y == 2025 else 5_500_000
        add(rng.choice([1, 1, 1, 2, 3]), 10, rng.randrange(60), "Employer Pvt Ltd", "Salary", salary, "income",
            "NEFT", "statement", ref("statement", "NEFT", 12), "Monthly salary credit")
        if rng.random() < 0.55:
            for _ in range(rng.choice([1, 1, 2])):
                add(rng.randint(2, max(2, dim)), rng.randint(10, 20), rng.randrange(60), "Freelance client", "Freelance",
                    rng.randint(1500, 9000) * 100, "income", "UPI", "upi_notification", ref("upi_notification", "", 12),
                    "Received via UPI")
        if m in (3, 6, 9, 12):
            add(dim, 9, rng.randrange(60), "Savings interest", "Interest", rng.randint(300, 900) * 100 + rng.randrange(100),
                "income", "OTHER", "statement", ref("statement", "INT", 10), "Quarterly interest credit")
        if m in (1, 7) and rng.random() < 0.5:
            add(rng.randint(5, 20), 15, rng.randrange(60), "Online course fee", "Education", rng.randint(12000, 30000) * 100,
                "expense", "NETBANKING", "email", ref("email", "", 6), "Course enrolment", ["college"],
                {"terminal_id": str(rng.randrange(10**7, 10**8))})

        # recurring bills and subscriptions --------------------------------------
        for merchant, cat, rupees, method, days, tags, first in RULES:
            if f"{y}-{m:02d}" < first:
                continue
            for d in days:
                day = min(d, dim)
                rid = rule_ids.get(merchant)
                r = f"rule:{rid}:{y}-{m:02d}:{d}" if rid else f"seed:{merchant}:{y}-{m:02d}:{d}"
                add(day, 0, 0, merchant, cat, rupees * 100, "expense", method, "scheduled", r,
                    "AutoPay mandate" if method == "UPI" else "Scheduled payment", tags)

        # everyday spending --------------------------------------------------------
        n = int(rng.randint(38, 62) * density * (last_day / dim))
        weights = [t.weight * SEASON.get((t.category, m), 1.0) for t in SPEND]
        for t in rng.choices(SPEND, weights=weights, k=n):
            merchant = rng.choice(t.merchants)
            amount = t.lo * (t.hi / t.lo) ** rng.random()  # log-uniform: many small, few large
            if t.step:
                amount = max(t.step, round(amount / t.step) * t.step)
            elif t.method in ("UPI", "CASH") and rng.random() < 0.7:
                amount = round(amount)
            else:
                amount = round(amount, 2)

            meta, desc = {}, ""
            if t.source == "upi_notification":
                r, desc = ref("upi_notification", "", 12), rng.choice(["Paid via Google Pay", "Paid via FamApp"])
            elif t.method == "WALLET":
                r, desc = ref("email", "FAM", 9), "FamX wallet purchase"
            elif t.method == "ATM":
                r, desc = ref("statement", "ATM", 8), "ATM cash withdrawal"
            elif t.source == "statement":
                r, desc = ref("statement", "POS", 10), "POS card swipe"
            elif t.source == "manual":
                r, desc = None, rng.choice(["", "", "cash"])
            elif t.method == "NETBANKING":
                meta["terminal_id"] = str(rng.randrange(10**7, 10**8))
                r = ref("email", "", 6)
                desc = (f"The below transaction has been done using your debit card at terminal {meta['terminal_id']}. "
                        "Channel: POS / ECOM. Type: PURCHASE.")
            else:
                r, desc = ref("email", "", 6), "Card transaction alert"

            tags = rng.sample(EVERYDAY_TAGS, k=rng.choice([1, 1, 2])) if rng.random() < 0.12 else []
            add(rng.randint(1, last_day), rng.choice(HOURS.get(t.category, list(range(9, 23)))), rng.randrange(60),
                merchant, t.category, int(round(amount * 100)), "expense", t.method, t.source, r, desc, tags, meta)

        for _ in range(int(n * 0.015)):  # refunds
            add(rng.randint(1, last_day), rng.randint(10, 20), rng.randrange(60), "Amazon refund", "Shopping",
                rng.randint(200, 3000) * 100, "income", "CARD", "email", ref("email", "", 6), "Refund for returned order")

    txs.sort(key=lambda t: t["local"])
    return txs


# ------------------------------------------------------------------------- events
def raw_payload(t: dict) -> str:
    amt = f"{t['amount_minor'] / 100:.2f}"
    loc = t["local"]
    if t["source"] == "upi_notification":
        verb = "Paid" if t["direction"] == "expense" else "Received"
        p = {"app": "com.google.android.apps.nbu.paisa.user",
             "title": f"{verb} ₹{amt} {'to' if t['direction'] == 'expense' else 'from'} {t['merchant']}",
             "text": f"UPI Ref {t['ref']}", "posted_at": iso_utc(loc)}
    elif t["source"] == "email" and t["method"] == "WALLET":
        p = {"from": "no-reply@famapp.in", "subject": "Payment successful",
             "body": f"You paid ₹{amt} to {t['merchant']} using your FamX wallet. Txn {t['ref']}"}
    elif t["source"] == "email":  # net-banking alert, same fields as the C TransactionAlert
        p = {"terminal_owner": t["merchant"].upper(), "terminal_id": t["meta"].get("terminal_id", "00000000"),
             "timestamp": loc.strftime("%b %d, %Y, %H:%M"), "transaction_number": t["ref"], "amount": amt,
             "transaction_type": "PURCHASE" if t["direction"] == "expense" else "REFUND",
             "channel": "POS / ECOM", "message": t["description"]}
    elif t["source"] == "statement":
        p = {"date": loc.strftime("%Y-%m-%d"), "narration": f"{t['method']}/{t['merchant']}/{t['ref']}",
             "debit": amt if t["direction"] == "expense" else "", "credit": amt if t["direction"] == "income" else ""}
    else:
        p = {"rule": t["ref"], "merchant": t["merchant"], "amount": amt}
    return json.dumps(p, ensure_ascii=False, sort_keys=True)


def build_events(rng: random.Random, txs: list, ids: list) -> list:
    """(received_at, source, status, transaction_id, fingerprint, raw_payload, error) rows"""
    rows = []
    fp = lambda s: hashlib.sha256(s.encode()).hexdigest()  # noqa: E731
    for t, tid in zip(txs, ids):
        if t["source"] == "manual":
            continue  # typed in through the UI: never went through the pipeline
        raw = raw_payload(t)
        if t["source"] == "statement":
            received = (t["local"] + timedelta(days=1)).replace(hour=6, minute=0)
        elif t["source"] == "scheduled":
            received = t["local"]
        else:
            received = t["local"] + timedelta(seconds=rng.randint(1, 45))
        rows.append((iso_utc(received), t["source"], "inserted", tid, fp(raw), raw, None))

        if t["source"] == "upi_notification" and rng.random() < 0.04:  # the statement row for it arrives later
            stmt = json.dumps({"date": t["local"].strftime("%Y-%m-%d"), "narration": f"UPI/{t['ref']}/{t['merchant']}",
                               "debit": f"{t['amount_minor'] / 100:.2f}"}, sort_keys=True)
            rows.append((iso_utc((t["local"] + timedelta(days=2)).replace(hour=6, minute=0)), "statement", "merged",
                         tid, fp(stmt), stmt, None))
        if rng.random() < 0.02:  # webhook retry
            rows.append((iso_utc(received + timedelta(minutes=rng.randint(1, 3))), t["source"], "duplicate", tid,
                         fp(raw), raw, None))
        if rng.random() < 0.01:  # something that was not a payment
            junk = json.dumps({"title": "OTP is %06d, do not share" % rng.randrange(10**6)}, sort_keys=True)
            rows.append((iso_utc(received), rng.choice(["upi_notification", "email"]), "failed", None, fp(junk), junk,
                         "not a payment notification"))
    return rows


# --------------------------------------------------------------------------- main
def main() -> int:
    ap = argparse.ArgumentParser(description="Fill a Zaimu SQLite database with random test data.")
    ap.add_argument("--db", default="zaimu.db", help="database file (default: zaimu.db)")
    ap.add_argument("--schema-dir", default=str(Path(__file__).resolve().parent), help="folder with the NNN_*.sql migrations")
    ap.add_argument("--start", default="2025-01-01", help="first day of data, YYYY-MM-DD (default: 2025-01-01)")
    ap.add_argument("--seed", type=int, default=None, help="random seed (default: random, printed)")
    ap.add_argument("--density", type=float, default=1.0, help="multiplier for everyday transaction counts (default 1.0)")
    ap.add_argument("--wipe", action="store_true", help="DELETE all existing ledger/planning/funds data first")
    ap.add_argument("--append", action="store_true", help="add to a database that already has transactions")
    ap.add_argument("--no-events", action="store_true", help="skip ingest_events")
    ap.add_argument("--no-config", action="store_true", help="skip planning, funds, rules and instrument rows")
    a = ap.parse_args()

    seed = a.seed if a.seed is not None else random.SystemRandom().randrange(1, 2**31)
    rng = random.Random(seed)
    start = date.fromisoformat(a.start)
    now = datetime.now(IST)
    if start > now.date():
        print("error: --start is in the future", file=sys.stderr)
        return 1

    conn = sqlite3.connect(a.db, isolation_level=None)
    conn.execute("PRAGMA foreign_keys = ON")
    apply_migrations(conn, Path(a.schema_dir))

    if a.wipe:
        conn.execute("BEGIN")
        wipe(conn)
        conn.execute("COMMIT")
        print("wiped existing data")
    elif not empty(conn, "transactions") and not a.append:
        print(f"error: {a.db} already has transactions. Use --append to add more or --wipe to start over.", file=sys.stderr)
        return 1

    used = {(s, r) for s, r in conn.execute("SELECT source, ref FROM transactions WHERE ref IS NOT NULL")}

    conn.execute("BEGIN")
    try:
        rule_ids = {} if a.no_config else seed_config(conn, now, start, 5_500_000)
        txs = generate(rng, start, now, rule_ids, used, a.density)

        cats = {t["category"] for t in txs if t["category"]}
        tags = {g for t in txs for g in t["tags"]}
        conn.executemany("INSERT OR IGNORE INTO categories (name) VALUES (?)", [(c,) for c in sorted(cats)])
        conn.executemany("INSERT OR IGNORE INTO tags (name) VALUES (?)", [(g,) for g in sorted(tags)])
        cat_id = dict(conn.execute("SELECT name, id FROM categories"))
        tag_id = dict(conn.execute("SELECT name, id FROM tags"))

        ids = []
        for t in txs:
            tid = conn.execute(
                "INSERT INTO transactions (occurred_at, amount_minor, direction, method, source, ref, merchant, category_id, description)"
                " VALUES (?,?,?,?,?,?,?,?,?)",
                (iso_utc(t["local"]), t["amount_minor"], t["direction"], t["method"], t["source"], t["ref"],
                 t["merchant"], cat_id.get(t["category"]), t["description"])).lastrowid
            ids.append(tid)
            for pos, g in enumerate(t["tags"]):
                conn.execute("INSERT INTO transaction_tags (transaction_id, tag_id, position) VALUES (?,?,?)", (tid, tag_id[g], pos))

        n_events = 0
        if not a.no_events:
            events = build_events(rng, txs, ids)
            conn.executemany("INSERT INTO ingest_events (received_at, source, status, transaction_id, fingerprint, raw_payload, error)"
                             " VALUES (?,?,?,?,?,?,?)", events)
            n_events = len(events)
        conn.execute("COMMIT")
    except Exception:
        conn.execute("ROLLBACK")
        raise

    # ---- summary
    print(f"\nseed {seed}: inserted {len(txs)} transactions, {n_events} ingest events")
    lo, hi = conn.execute("SELECT MIN(local_day), MAX(local_day) FROM transactions").fetchone()
    print(f"range (IST): {lo} .. {hi}  (now: {now:%Y-%m-%d %H:%M})")
    print("by source:", dict(conn.execute("SELECT source, COUNT(*) FROM transactions GROUP BY source ORDER BY 2 DESC")))
    for year, inc, exp in conn.execute(
            "SELECT substr(local_month, 1, 4), SUM(CASE WHEN direction='income' THEN amount_minor END),"
            " SUM(CASE WHEN direction='expense' THEN amount_minor END) FROM transactions GROUP BY 1 ORDER BY 1"):
        print(f"{year}: income ₹{(inc or 0) / 100:,.2f}   expenses ₹{(exp or 0) / 100:,.2f}")
    print("integrity:", conn.execute("PRAGMA integrity_check").fetchone()[0], "| FK violations:", len(conn.execute("PRAGMA foreign_key_check").fetchall()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
