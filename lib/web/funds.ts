/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { currentMonth, http } from "./finance";

/* -------------------------------------------------------------------- *
 * Funds are a per-month discipline aid, not balances: each month has   *
 * its own plan (name, amount, categories, rollover flag). The server   *
 * computes spent / carry-in / remaining from the ledger on every read. *
 * Money is integer paise.                                              *
 *                                                                      *
 * Not built on purpose: transfers between funds (edit the two          *
 * amounts for the month instead).                                      *
 * Maybe later: a cap on how much surplus a fund may roll over.         *
 * Maybe also consider rollover of deficits just to make it consistent. *
 * -------------------------------------------------------------------- */

export interface Fund {
    /** Stable across months */
    id: string;
    name: string;
    /** This month's allocation */
    monthly_minor: number;
    /** When on, this month's surplus carries into the next; an overspend resets to zero */
    rollover: boolean;
    categories: string[];
    /** Expenses this month in the fund's categories */
    spent_minor: number;
    /** Surplus rolled in from last month (0 unless last month's flag was on) */
    carry_in_minor: number;
    /** monthly + carry_in - spent; negative = over budget */
    remaining_minor: number;
}

/** An expense category that no fund claims this month ("Uncategorized" for none) */
export interface UnfundedCategory {
    category: string;
    amount_minor: number;
    count: number;
}

export interface FundsData {
    month: string;
    funds: Fund[];
    unfunded: UnfundedCategory[];
}

export interface FundInput {
    name: string;
    monthly_minor: number;
    categories: string[];
    /** Omit on update to keep the current value */
    rollover?: boolean;
}

/* ------------------------------- API ------------------------------- */

/** GET    /api/funds?month=YYYY-MM       -> FundsData (a month never opened is copied from the previous one) */
export const fetchFunds = (month: string) => http<FundsData>("GET", "/api/funds", { month });
/** POST   /api/funds?month=YYYY-MM       -> 201 Fund; 409 if a category is already in another fund that month */
export const createFund = (month: string, input: FundInput) => http<Fund>("POST", "/api/funds", { month }, input);
/** PUT    /api/funds/:id?month=YYYY-MM   -> Fund; changes that month only */
export const updateFund = (month: string, id: string, input: FundInput) =>
    http<Fund>("PUT", `/api/funds/${id}`, { month }, input);
/** DELETE /api/funds/:id?month=YYYY-MM   -> 204; removes the fund from that month only */
export const deleteFund = (month: string, id: string) => http<void>("DELETE", `/api/funds/${id}`, { month });

/* ------------------------------ Helpers ------------------------------ */

/** What the fund has to spend this month: its allocation plus anything rolled in */
export const fundBudget = (f: Fund) => f.monthly_minor + f.carry_in_minor;

/** Share of the budget used; null when the fund has nothing to spend */
export const fundUsedPct = (f: Fund) => (fundBudget(f) > 0 ? (f.spent_minor / fundBudget(f)) * 100 : null);

/** The month after the current one; the server lets you prepare it in advance */
export function nextMonth(): string {
    const now = new Date();
    const d = new Date(now.getFullYear(), now.getMonth() + 1, 1);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}`;
}

/** Days left in the month including today; null unless `month` is the current month. */
export function daysLeftInMonth(month: string): number | null {
    if (month !== currentMonth()) return null;
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth() + 1, 0).getDate() - now.getDate() + 1;
}
