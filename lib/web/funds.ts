/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { http, type Verb } from "./finance";
import { currentMonth } from "./utils";

/* ------------------------------------------------------------------ *
 * A fund is an envelope: a monthly allocation plus the ledger         *
 * categories whose expenses are drawn from it. Money is integer paise.*
 *                                                                    *
 * TODO(funds):                                                        *
 * - [ ] Per-month allocations (today one recurring amount applies to  *
 *       every month, including past ones).                            *
 * - [ ] Rollover of unused balance into next month.                   *
 * - [ ] Move money between funds mid-month.                           *
 * - [ ] Explicit fund order endpoint (first fund to list a category   *
 *       wins when two funds claim it).                                *
 * - [ ] Server-side category -> fund matching so reports and the      *
 *       ledger can show the fund per transaction.                     *
 * - [ ] Auto-create an "Investments" fund from the SIP total on the   *
 *       Investments > Planning tab.                                   *
 * ------------------------------------------------------------------ */

export interface Fund {
    id: string;
    name: string;
    /** Monthly allocation */
    monthly_minor: number;
    /** Ledger categories whose expenses draw from this fund */
    categories: string[];
}
export type FundInput = Omit<Fund, "id">;

export interface FundsData {
    funds: Fund[];
}

/* ------------------------------- API ------------------------------- */

/** Path prefixes still served by the localStorage mock. Remove one when the real route ships. */
const MOCKED_PREFIXES = ["/api/funds"];

async function call<T>(method: Verb, path: string, body?: unknown): Promise<T> {
    if (MOCKED_PREFIXES.some((p) => path.startsWith(p))) return (await mockCall(method, path, body)) as T;
    return http<T>(method, path, {}, body);
}

/** GET    /api/funds       -> FundsData */
export const fetchFunds = () => call<FundsData>("GET", "/api/funds");
/** POST   /api/funds       -> Fund (with id) */
export const createFund = (i: FundInput) => call<Fund>("POST", "/api/funds", i);
/** PUT    /api/funds/:id   -> Fund */
export const updateFund = (id: string, i: FundInput) => call<Fund>("PUT", `/api/funds/${id}`, i);
/** DELETE /api/funds/:id   -> 204 */
export const deleteFund = (id: string) => call<void>("DELETE", `/api/funds/${id}`);

/* ------------------------------ Maths ------------------------------ */

export interface FundRow {
    fund: Fund;
    spent_minor: number;
    /** Negative when over budget */
    remaining_minor: number;
    /** null when the fund has no allocation */
    used_pct: number | null;
}

export interface FundsView {
    rows: FundRow[];
    /** Expense categories no fund claims */
    unfunded: { category: string; amount_minor: number; }[];
    unfunded_minor: number;
}

/**
 * Match a month's expense categories to funds. A category counts toward the
 * first fund (in list order) that lists it; the rest is reported as unfunded.
 */
export function fundRows(funds: Fund[], byCategory: { category: string; amount_minor: number; }[]): FundsView {
    const owner = new Map<string, string>(); // lower-cased category -> fund id
    for (const f of funds) {
        for (const c of f.categories) {
            const k = c.toLowerCase();
            if (!owner.has(k)) owner.set(k, f.id);
        }
    }

    const spent = new Map<string, number>();
    const unfunded: { category: string; amount_minor: number; }[] = [];
    for (const c of byCategory) {
        const id = owner.get(c.category.toLowerCase());
        if (id) spent.set(id, (spent.get(id) ?? 0) + c.amount_minor);
        else unfunded.push({ category: c.category, amount_minor: c.amount_minor });
    }

    return {
        rows: funds.map((fund) => {
            const s = spent.get(fund.id) ?? 0;
            return {
                fund,
                spent_minor: s,
                remaining_minor: fund.monthly_minor - s,
                used_pct: fund.monthly_minor > 0 ? (s / fund.monthly_minor) * 100 : null,
            };
        }),
        unfunded,
        unfunded_minor: unfunded.reduce((sum, c) => sum + c.amount_minor, 0),
    };
}

/** Days left in the month including today; null unless `month` is the current month. */
export function daysLeftInMonth(month: string): number | null {
    if (month !== currentMonth()) return null;
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth() + 1, 0).getDate() - now.getDate() + 1;
}

/* ------------------------- localStorage mock ------------------------- *
 * Acts like the server: GET reads, POST/PUT/DELETE mutate, everything    *
 * persists in localStorage. Delete this section when the server lands.   *
 * --------------------------------------------------------------------- */

const STORE_KEY = "zaimu:mock:funds:v1";

const newId = () =>
    globalThis.crypto?.randomUUID?.() ?? `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;

function seed(): FundsData {
    return {
        funds: [
            { id: newId(), name: "Rent & bills", monthly_minor: 1_100_000, categories: ["Housing", "Bills"] },
            { id: newId(), name: "Food & groceries", monthly_minor: 2_000_000, categories: ["Food", "Groceries"] },
            { id: newId(), name: "Transport", monthly_minor: 400_000, categories: ["Transport"] },
            { id: newId(), name: "Shopping & fun", monthly_minor: 800_000, categories: ["Shopping", "Entertainment"] },
            { id: newId(), name: "Cash & misc", monthly_minor: 300_000, categories: ["Cash"] },
        ],
    };
}

function load(): FundsData {
    try {
        const raw = localStorage.getItem(STORE_KEY);
        if (raw) return JSON.parse(raw) as FundsData;
    } catch {
        /* corrupted or unavailable: fall through to a fresh seed */
    }
    const fresh = seed();
    persist(fresh);
    return fresh;
}

function persist(db: FundsData) {
    try {
        localStorage.setItem(STORE_KEY, JSON.stringify(db));
    } catch {
        /* quota / private mode: mutations then last for this page load only */
    }
}

async function mockCall(method: Verb, path: string, body: unknown): Promise<unknown> {
    await new Promise((res) => setTimeout(res, 120 + Math.random() * 180));
    const db = load();

    if (method === "GET" && path === "/api/funds") return db;

    const m = /^\/api\/funds(?:\/([^/]+))?$/.exec(path);
    if (m) {
        const id = m[1];

        if (method === "POST" && !id) {
            const item: Fund = { ...(body as FundInput), id: newId() };
            db.funds.push(item);
            persist(db);
            return item;
        }

        const i = id ? db.funds.findIndex((f) => f.id === id) : -1;
        if (id && i < 0) throw new Error("404 Not Found (mock)");

        if (method === "PUT" && id) {
            db.funds[i] = { ...(body as FundInput), id };
            persist(db);
            return db.funds[i];
        }
        if (method === "DELETE" && id) {
            db.funds.splice(i, 1);
            persist(db);
            return undefined;
        }
    }

    throw new Error(`404 Not Found (mock): ${method} ${path}`);
}
