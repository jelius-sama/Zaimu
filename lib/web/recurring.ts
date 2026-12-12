/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { http, type Direction, type Method } from "./finance";

/* ------------------------------------------------------------------ *
 * Recurring rules (bills, subscriptions, regular income). The server   *
 * books them as transactions (source "scheduled") on the debit days.   *
 * Money is integer paise; dates are IST calendar dates "YYYY-MM-DD".   *
 * Rule ids are NUMBERS here (unlike transaction/fund ids).             *
 * ------------------------------------------------------------------ */

export interface RecurringRule {
    id: number;
    /** The "title" in the UI */
    merchant: string;
    category: string | null;
    description: string;
    amount_minor: number;
    direction: Direction;
    method: Method;
    /** Sorted, unique, 1..31; days past a month's end clamp to its last day */
    days_of_month: number[];
    start_date: string;
    end_date: string | null;
    active: boolean;
    /** Read-only: scheduled transactions already booked */
    booked_count: number;
    /** Read-only: true when booked_count > 0. The debit days and start date can no longer change. */
    schedule_locked: boolean;
    created_at: string;
    updated_at: string;
}

export interface RecurringRuleList {
    items: RecurringRule[];
    total: number;
}

export interface RecurringInput {
    merchant: string;
    amount_minor: number;
    days_of_month: number[];
    category?: string | null;
    description?: string | null;
    direction?: Direction;
    method?: Method;
    start_date?: string;
    end_date?: string | null;
    active?: boolean;
}

/** PATCH body: only the fields being changed. Send null to clear category / description / end_date. */
export type RecurringPatch = Partial<RecurringInput>;

export const PAYMENT_METHODS: Method[] = ["UPI", "CARD", "NETBANKING", "NEFT", "IMPS", "ATM", "WALLET", "CASH", "OTHER"];

/* ------------------------------- API ------------------------------- */

/** GET    /api/recurring            -> { items, total }, active first */
export const fetchRecurring = () => http<RecurringRuleList>("GET", "/api/recurring");

/** POST   /api/recurring            -> RecurringRule; an active rule books its due occurrences before the response */
export const createRecurring = (body: RecurringInput) => http<RecurringRule>("POST", "/api/recurring", {}, body);

/** PATCH  /api/recurring/:id        -> RecurringRule; 409 if days_of_month / start_date change on a booked rule */
export const patchRecurring = (id: number, patch: RecurringPatch) =>
    http<RecurringRule>("PATCH", `/api/recurring/${id}`, {}, patch);

/** DELETE /api/recurring/:id        -> { deleted, id }; 409 once the rule has bookings (pause or end it instead) */
export const deleteRecurring = (id: number) => http<{ deleted: true; id: number; }>("DELETE", `/api/recurring/${id}`);

/* ------------------------------ Helpers ------------------------------ */

const pad2 = (n: number) => String(n).padStart(2, "0");

/** Local calendar date as "YYYY-MM-DD" (offset in days, e.g. -1 = yesterday) */
export function todayISO(offsetDays = 0): string {
    const d = new Date();
    d.setDate(d.getDate() + offsetDays);
    return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}`;
}

/** True for a real calendar date written as "YYYY-MM-DD" */
export function isValidDate(s: string): boolean {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
    const y = Number(s.slice(0, 4));
    const m = Number(s.slice(5, 7));
    const d = Number(s.slice(8, 10));
    const date = new Date(y, m - 1, d);
    return date.getFullYear() === y && date.getMonth() === m - 1 && date.getDate() === d;
}

/** "2026-12-01" -> "1 Dec 2026" */
export function formatDay(s: string): string {
    return new Date(Number(s.slice(0, 4)), Number(s.slice(5, 7)) - 1, Number(s.slice(8, 10))).toLocaleDateString("en-IN", {
        day: "numeric",
        month: "short",
        year: "numeric",
    });
}

export type RuleStatus = "active" | "paused" | "ended";

/** Ended = the end date has passed; paused = switched off; otherwise active */
export function ruleStatus(r: RecurringRule): RuleStatus {
    if (r.end_date !== null && r.end_date < todayISO()) return "ended";
    return r.active ? "active" : "paused";
}
