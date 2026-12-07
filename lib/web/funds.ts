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
 * - [X] Per-month allocations (today one recurring amount applies to  *
 *       every month, including past ones).                            *
 * - [X] Rollover of unused balance into next month.                   *
 * - [-] Move money between funds mid-month.                           *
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

const call = <T>(method: Verb, path: string, body?: unknown) => http<T>(method, path, {}, body);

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
