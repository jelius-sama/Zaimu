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

import { pad } from "./utils";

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

export type Verb = "GET" | "POST" | "PUT" | "PATCH" | "DELETE";

/** A non-2xx response. `message` is the server's {"error": "..."} text when it sent one. */
export class ApiError extends Error {
    status: number;

    constructor(status: number, message: string) {
        super(message);
        this.name = "ApiError";
        this.status = status;
    }
}

/** The one place every API module talks to the server (finance.ts, planning.ts, funds.ts, ...). */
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
        credentials: "same-origin", // the auth cookie rides along automatically once it exists
    });

    if (!res.ok) {
        let detail = "";
        try {
            const data = await res.json();
            if (data && typeof data.error === "string") detail = data.error;
        } catch {
            /* no JSON body */
        }
        throw new ApiError(res.status, detail || `${res.status} ${res.statusText || "Request failed"}`);
    }
    if (res.status === 204) return undefined as T;
    return (await res.json()) as T;
}

const get = <T>(path: string, params: Record<string, string | undefined> = {}) => http<T>("GET", path, params);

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
