/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

/* ------------------------------------------------------------------ *
 * Canonical shapes the client expects.                                *
 * Every ingestion stream (UPI webhook, email, scheduler, statement)   *
 * is normalized to `Transaction` BEFORE it reaches these endpoints.   *
 * Money is always an integer in paise (`*_minor`), never a float.     *
 * ------------------------------------------------------------------ */

import { dayKey, pad } from "./utils";

export type Direction = "expense" | "income";
export type Method = "UPI" | "CARD" | "NETBANKING" | "NEFT" | "IMPS" | "ATM" | "WALLET" | "CASH" | "OTHER";
export type Source = "upi_notification" | "email" | "scheduled" | "statement" | "manual";

export interface Transaction {
    id: string;
    /** ISO-8601 with offset (UTC from the server) */
    occurred_at: string;
    /** Always positive; `direction` carries the sign */
    amount_minor: number;
    direction: Direction;
    merchant: string;
    category: string | null;
    description: string;
    method: Method;
    source: Source;
    tags: string[];
    /** Bank txn number / UPI ref; used by the server for cross-stream dedup */
    ref: string | null;
}

export interface MonthInfo {
    /** "YYYY-MM" */
    month: string;
    transaction_count: number;
}

export interface DashboardData {
    /** "YYYY-MM" */
    month: string;
    totals: {
        income_minor: number;
        expense_minor: number;
        net_minor: number;
        transaction_count: number;
        /** Previous calendar month, for deltas */
        prev: { income_minor: number; expense_minor: number; };
    };
    /** One entry per calendar day of the month, zero-filled, ascending */
    daily: { date: string; income_minor: number; expense_minor: number; }[];
    /** Expenses only, sorted by amount desc, NOT truncated */
    by_category: { category: string; amount_minor: number; count: number; }[];
    /** Expenses only, sorted by amount desc */
    by_method: { method: Method; amount_minor: number; count: number; }[];
    /** Expenses only, sorted by amount desc, NOT truncated */
    by_merchant: { merchant: string; amount_minor: number; count: number; }[];
}

export interface TransactionPage {
    items: Transaction[];
    /** Opaque; null when this was the last page */
    next_cursor: string | null;
    /** Rows matching the filters across ALL pages */
    total: number;
}

export type TxSort = "date_desc" | "date_asc" | "amount_desc" | "amount_asc";

/** Fields an update may change. Everything else on a transaction is immutable through the API. */
export type TransactionPatch = Partial<Pick<Transaction, "merchant" | "category" | "description" | "tags">>;

/** Body for a manual entry; the server assigns id, source ("manual") and ref (null). */
export type NewTransaction = Pick<
    Transaction,
    "occurred_at" | "amount_minor" | "direction" | "merchant" | "category" | "description" | "method" | "tags"
>;

/* ------------------------------ API ------------------------------ */

/**
 * Endpoints still served by the mock below. Delete a path from this set the
 * moment the real server route exists; nothing else in the app changes.
 */
const MOCKED = new Set<string>(["/api/months", "/api/dashboard", "/api/transactions"]);

async function get<T>(path: string, params: Record<string, string | undefined> = {}): Promise<T> {
    if (MOCKED.has(path)) return (await mockGet(path, params)) as T;

    return http<T>("GET", path, params);
}

export type Verb = "GET" | "POST" | "PUT" | "PATCH" | "DELETE";

/** Real network call, shared by every API module (finance.ts, planning.ts). */
export async function http<T>(
    method: Verb,
    path: string,
    params: Record<string, string | undefined> = {},
    body?: unknown,
): Promise<T> {
    const url = new URL(path, location.origin);
    for (const [k, v] of Object.entries(params)) {
        if (v !== undefined) url.searchParams.set(k, v);
    }
    const headers: Record<string, string> = { Accept: "application/json" };
    if (body !== undefined) headers["Content-Type"] = "application/json";
    const res = await fetch(url, {
        method,
        headers,
        body: body === undefined ? undefined : JSON.stringify(body),
        credentials: "same-origin",
    });
    if (!res.ok) throw new Error(`${res.status} ${res.statusText || "Request failed"}`);
    if (res.status === 204) return undefined as T;
    return (await res.json()) as T;
}

/* ------------------------------ Mock backend ------------------------------ *
 * Deterministic per month (seeded PRNG), so reloads and pagination are stable.
 * Dashboard aggregates are computed from the same generated rows as the ledger,
 * so totals always match the list. Delete this whole section when the server lands.
 * ------------------------------------------------------------------------- */

interface Tpl {
    merchant: string;
    category: string;
    description: string;
    method: Method;
    source: Source;
    min: number; // rupees
    max: number; // rupees
    weight: number;
    tags?: string[];
}

const RANDOM_EXPENSES: Tpl[] = [
    { merchant: "Swiggy", category: "Food", description: "Paid via Google Pay", method: "UPI", source: "upi_notification", min: 150, max: 900, weight: 8 },
    { merchant: "Zomato", category: "Food", description: "Paid via FamApp", method: "UPI", source: "upi_notification", min: 150, max: 800, weight: 5 },
    { merchant: "FamX · Campus Canteen", category: "Food", description: "FamX wallet purchase", method: "WALLET", source: "email", min: 40, max: 180, weight: 8 },
    { merchant: "BigBasket", category: "Groceries", description: "Paid via Google Pay", method: "UPI", source: "upi_notification", min: 300, max: 2200, weight: 4, tags: ["household"] },
    { merchant: "Reliance Fresh", category: "Groceries", description: "POS card swipe", method: "CARD", source: "statement", min: 200, max: 1800, weight: 3 },
    { merchant: "Uber", category: "Transport", description: "Paid via Google Pay", method: "UPI", source: "upi_notification", min: 90, max: 520, weight: 5 },
    { merchant: "Rapido", category: "Transport", description: "Paid via FamApp", method: "UPI", source: "upi_notification", min: 40, max: 220, weight: 5 },
    { merchant: "Amazon", category: "Shopping", description: "Order payment", method: "CARD", source: "email", min: 250, max: 6000, weight: 3 },
    { merchant: "Steam", category: "Entertainment", description: "Game purchase", method: "NETBANKING", source: "email", min: 300, max: 2500, weight: 1, tags: ["games"] },
    {
        merchant: "AMAZON WEB SERVICES",
        category: "Cloud",
        description: "The below transaction has been done using your debit card at terminal 89052009. Channel: POS / ECOM. Type: PURCHASE.",
        method: "NETBANKING",
        source: "email",
        min: 300,
        max: 1500,
        weight: 1,
    },
    { merchant: "ATM Withdrawal", category: "Cash", description: "ATM cash withdrawal", method: "ATM", source: "statement", min: 500, max: 4000, weight: 1 },
];

const FIXED_EXPENSES: (Tpl & { day: number; })[] = [
    { merchant: "Landlord", category: "Housing", description: "Monthly rent (NEFT)", method: "NEFT", source: "statement", min: 8000, max: 8000, weight: 0, day: 1 },
    { merchant: "Netflix", category: "Entertainment", description: "UPI AutoPay mandate", method: "UPI", source: "scheduled", min: 649, max: 649, weight: 0, day: 5, tags: ["subscription"] },
    { merchant: "Jio", category: "Bills", description: "UPI AutoPay mandate", method: "UPI", source: "scheduled", min: 349, max: 349, weight: 0, day: 12, tags: ["subscription"] },
    { merchant: "ACT Fibernet", category: "Bills", description: "Broadband bill", method: "IMPS", source: "statement", min: 1180, max: 1180, weight: 0, day: 8 },
];

/** xmur3-style string hash feeding a small PRNG */
function seeded(seed: string): () => number {
    let h = 1779033703 ^ seed.length;
    for (let i = 0; i < seed.length; i++) {
        h = Math.imul(h ^ seed.charCodeAt(i), 3432918353);
        h = (h << 13) | (h >>> 19);
    }
    return () => {
        h = Math.imul(h ^ (h >>> 16), 2246822507);
        h = Math.imul(h ^ (h >>> 13), 3266489909);
        h ^= h >>> 16;
        return (h >>> 0) / 4294967296;
    };
}

const monthCache = new Map<string, Transaction[]>();

function genMonth(month: string): Transaction[] {
    const cached = monthCache.get(month);
    if (cached) return cached;

    const y = Number(month.slice(0, 4));
    const m = Number(month.slice(5, 7));
    const days = new Date(y, m, 0).getDate();
    const r = seeded(month);
    const now = new Date();
    const out: Transaction[] = [];

    const add = (day: number, tpl: Tpl, amountMinor: number, direction: Direction = "expense") => {
        const when = new Date(y, m - 1, day, 7 + Math.floor(r() * 15), Math.floor(r() * 60));
        if (when > now) return; // nothing from the future
        out.push({
            id: `${month}-${String(out.length).padStart(4, "0")}`,
            occurred_at: when.toISOString(),
            amount_minor: amountMinor,
            direction,
            merchant: tpl.merchant,
            category: tpl.category,
            description: tpl.description,
            method: tpl.method,
            source: tpl.source,
            tags: tpl.tags ?? [],
            ref: String(100000 + Math.floor(r() * 899999)),
        });
    };
    const amountOf = (t: Tpl) => (t.min === t.max ? t.min * 100 : Math.floor(t.min + r() * (t.max - t.min)) * 100 + Math.floor(r() * 100));

    // Income
    add(1, { merchant: "Employer Pvt Ltd", category: "Salary", description: "Monthly salary credit", method: "NEFT", source: "statement", min: 0, max: 0, weight: 0 }, 5_200_000, "income");
    const freelance = Math.floor(r() * 3);
    for (let i = 0; i < freelance; i++) {
        add(2 + Math.floor(r() * (days - 2)), { merchant: "Freelance client", category: "Freelance", description: "Received via UPI", method: "UPI", source: "upi_notification", min: 0, max: 0, weight: 0 }, (1500 + Math.floor(r() * 6500)) * 100, "income");
    }

    // Recurring
    for (const f of FIXED_EXPENSES) add(Math.min(f.day, days), f, amountOf(f));

    // Everyday spend, weighted pick
    const totalWeight = RANDOM_EXPENSES.reduce((s, t) => s + t.weight, 0);
    const count = 70 + Math.floor(r() * 40);
    for (let i = 0; i < count; i++) {
        let pick = r() * totalWeight;
        const tpl = RANDOM_EXPENSES.find((t) => (pick -= t.weight) < 0) ?? RANDOM_EXPENSES[0]!;
        add(1 + Math.floor(r() * days), tpl, amountOf(tpl));
    }

    out.sort((a, b) => b.occurred_at.localeCompare(a.occurred_at)); // newest first
    monthCache.set(month, out);
    return out;
}

function sumBy<K extends string>(rows: Transaction[], key: (t: Transaction) => K) {
    const map = new Map<K, { amount_minor: number; count: number; }>();
    for (const t of rows) {
        if (t.direction !== "expense") continue;
        const e = map.get(key(t)) ?? { amount_minor: 0, count: 0 };
        e.amount_minor += t.amount_minor;
        e.count++;
        map.set(key(t), e);
    }
    return [...map].map(([k, v]) => ({ k, ...v })).sort((a, b) => b.amount_minor - a.amount_minor);
}

function totalsOf(rows: Transaction[]) {
    let income = 0;
    let expense = 0;
    for (const t of rows) {
        if (t.direction === "income") income += t.amount_minor;
        else expense += t.amount_minor;
    }
    return { income_minor: income, expense_minor: expense };
}

function mockDashboard(month: string): DashboardData {
    const rows = monthRows(month);
    const prevDate = new Date(Number(month.slice(0, 4)), Number(month.slice(5, 7)) - 2, 1);
    const prev = totalsOf(monthRows(`${prevDate.getFullYear()}-${pad(prevDate.getMonth() + 1)}`));
    const t = totalsOf(rows);

    const days = new Date(Number(month.slice(0, 4)), Number(month.slice(5, 7)), 0).getDate();
    const daily = new Map<string, { income_minor: number; expense_minor: number; }>();
    for (let d = 1; d <= days; d++) daily.set(`${month}-${pad(d)}`, { income_minor: 0, expense_minor: 0 });
    for (const tx of rows) {
        const e = daily.get(dayKey(tx.occurred_at));
        if (!e) continue;
        if (tx.direction === "income") e.income_minor += tx.amount_minor;
        else e.expense_minor += tx.amount_minor;
    }

    return {
        month,
        totals: { ...t, net_minor: t.income_minor - t.expense_minor, transaction_count: rows.length, prev },
        daily: [...daily].map(([date, v]) => ({ date, ...v })),
        by_category: sumBy(rows, (x) => x.category ?? "Uncategorized").map(({ k, ...v }) => ({ category: k, ...v })),
        by_method: sumBy(rows, (x) => x.method).map(({ k, ...v }) => ({ method: k, ...v })),
        by_merchant: sumBy(rows, (x) => x.merchant).map(({ k, ...v }) => ({ merchant: k, ...v })),
    };
}

/* ---- Mock transaction store: manual inserts and edits survive reloads ---- */

const EDITS_KEY = "zaimu:mock:tx-edits:v1";
const MANUAL_KEY = "zaimu:mock:tx-manual:v1";

function readStore<T>(key: string, fallback: T): T {
    try {
        const raw = localStorage.getItem(key);
        if (raw) return JSON.parse(raw) as T;
    } catch {
        /* corrupted or unavailable: use the fallback */
    }
    return fallback;
}

function writeStore(key: string, value: unknown) {
    try {
        localStorage.setItem(key, JSON.stringify(value));
    } catch {
        /* quota / private mode: changes then last for this page load only */
    }
}

const monthOf = (iso: string) => dayKey(iso).slice(0, 7);

/** Generated rows + manual inserts for a month, edits applied, newest first */
export function monthRows(month: string): Transaction[] {
    const edits = readStore<Record<string, TransactionPatch>>(EDITS_KEY, {});
    const manual = readStore<Transaction[]>(MANUAL_KEY, []).filter((t) => monthOf(t.occurred_at) === month);
    return [...genMonth(month), ...manual]
        .map((t) => (edits[t.id] ? { ...t, ...edits[t.id] } : t))
        .sort((a, b) => b.occurred_at.localeCompare(a.occurred_at));
}

/** Last 12 months plus any month holding a manual entry; newest first */
function mockMonthKeys(): string[] {
    const now = new Date();
    const keys = new Set<string>();
    for (let i = 0; i < 12; i++) {
        const d = new Date(now.getFullYear(), now.getMonth() - i, 1);
        keys.add(`${d.getFullYear()}-${pad(d.getMonth() + 1)}`);
    }
    for (const t of readStore<Transaction[]>(MANUAL_KEY, [])) keys.add(monthOf(t.occurred_at));
    return [...keys].sort().reverse();
}

/**
 * GET /api/transactions semantics: `month` optional (omit = all months), `q` is a
 * case-insensitive substring match, months always stay grouped (newest month first,
 * oldest first for date_asc) and `sort` orders rows inside each month.
 */
export function mockListTransactions(params: Record<string, string | undefined>): TransactionPage {
    const sort = (params.sort ?? "date_desc") as TxSort;
    const q = (params.q ?? "").trim().toLowerCase();
    const months = params.month ? [params.month] : mockMonthKeys();
    if (sort === "date_asc") months.reverse();

    const matches = (t: Transaction) =>
        !q ||
        [t.merchant, t.description, t.category ?? "", t.method, t.ref ?? "", (t.amount_minor / 100).toFixed(2), ...t.tags].some(
            (s) => s.toLowerCase().includes(q),
        );

    const rows: Transaction[] = [];
    for (const m of months) {
        const list = monthRows(m).filter(matches); // newest first
        if (sort === "date_asc") list.reverse();
        else if (sort === "amount_desc") list.sort((a, b) => b.amount_minor - a.amount_minor || b.occurred_at.localeCompare(a.occurred_at));
        else if (sort === "amount_asc") list.sort((a, b) => a.amount_minor - b.amount_minor || b.occurred_at.localeCompare(a.occurred_at));
        rows.push(...list);
    }

    const offset = Number(params.cursor ?? 0);
    const limit = Number(params.limit ?? 100);
    const next = offset + limit;
    return { items: rows.slice(offset, next), next_cursor: next < rows.length ? String(next) : null, total: rows.length };
}

/** POST /api/transactions */
export function mockAddTransaction(input: NewTransaction): Transaction {
    const tx: Transaction = {
        ...input,
        id: `manual-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`,
        source: "manual",
        ref: null,
    };
    const manual = readStore<Transaction[]>(MANUAL_KEY, []);
    manual.push(tx);
    writeStore(MANUAL_KEY, manual);
    return tx;
}

/** PATCH /api/transactions/:id; only the whitelisted fields are applied, like the real server must */
export function mockEditTransaction(id: string, patch: TransactionPatch): Transaction {
    const manual = readStore<Transaction[]>(MANUAL_KEY, []);
    const base = id.startsWith("manual-")
        ? manual.find((t) => t.id === id)
        : monthRows(id.slice(0, 7)).find((t) => t.id === id);
    if (!base) throw new Error("404 Not Found (mock)");

    const clean: TransactionPatch = {};
    if (patch.merchant !== undefined) clean.merchant = patch.merchant;
    if (patch.category !== undefined) clean.category = patch.category;
    if (patch.description !== undefined) clean.description = patch.description;
    if (patch.tags !== undefined) clean.tags = patch.tags;

    const edits = readStore<Record<string, TransactionPatch>>(EDITS_KEY, {});
    edits[id] = { ...edits[id], ...clean };
    writeStore(EDITS_KEY, edits);

    return monthRows(monthOf(base.occurred_at)).find((t) => t.id === id)!;
}

async function mockGet(path: string, params: Record<string, string | undefined>): Promise<unknown> {
    await new Promise((res) => setTimeout(res, 200 + Math.random() * 300)); // feel real latency / skeletons

    const month = params.month;
    const needMonth = () => {
        if (!month || !/^\d{4}-(0[1-9]|1[0-2])$/.test(month)) throw new Error("400 Bad Request: month=YYYY-MM required");
        return month;
    };

    switch (path) {
        case "/api/months": {
            const now = new Date();
            return Array.from({ length: 12 }, (_, i) => {
                const d = new Date(now.getFullYear(), now.getMonth() - i, 1);
                const mo = `${d.getFullYear()}-${pad(d.getMonth() + 1)}`;
                return { month: mo, transaction_count: monthRows(mo).length } satisfies MonthInfo;
            });
        }
        case "/api/dashboard":
            return mockDashboard(needMonth());
        case "/api/transactions":
            return mockListTransactions({ ...params, month: needMonth() });
    }
    throw new Error(`404 Not Found (mock): ${path}`);
}

/** GET /api/months -> MonthInfo[] (newest first) */
export const fetchMonths = () => get<MonthInfo[]>("/api/months");

/** GET /api/dashboard?month=YYYY-MM -> DashboardData */
export const fetchDashboard = (month: string) => get<DashboardData>("/api/dashboard", { month });

/** GET /api/transactions?month=YYYY-MM&limit=100&cursor=... -> TransactionPage (newest first) */
export const fetchTransactions = (month: string, cursor: string | null, limit = 100) =>
    get<TransactionPage>("/api/transactions", { month, limit: String(limit), cursor: cursor ?? undefined });

/* --------------------------- Formatting --------------------------- */

const inr = new Intl.NumberFormat("en-IN", { style: "currency", currency: "INR" });
const inrCompact = new Intl.NumberFormat("en-IN", {
    style: "currency",
    currency: "INR",
    notation: "compact",
    maximumFractionDigits: 1,
});

export const formatINR = (minor: number) => inr.format(minor / 100);
export const formatINRCompact = (rupees: number) => inrCompact.format(rupees);

export function currentMonth(): string {
    const d = new Date();
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}`;
}

export function monthLabel(month: string): string {
    const d = new Date(Number(month.slice(0, 4)), Number(month.slice(5, 7)) - 1, 1);
    return d.toLocaleDateString("en-IN", { month: "long", year: "numeric" });
}

export const dayLabel = (iso: string) =>
    new Date(iso).toLocaleDateString("en-IN", { weekday: "short", day: "numeric", month: "short" });

export const timeLabel = (iso: string) =>
    new Date(iso).toLocaleTimeString("en-IN", { hour: "2-digit", minute: "2-digit" });

/** Percent change; null when there is no baseline */
export function pctChange(cur: number, prev: number): number | null {
    return prev === 0 ? null : ((cur - prev) / prev) * 100;
}
