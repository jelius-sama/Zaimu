/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import {
    http,
    mockAddTransaction,
    mockEditTransaction,
    mockListTransactions,
    type NewTransaction,
    type Transaction,
    type TransactionPage,
    type TransactionPatch,
    type TxSort,
} from "./finance";

/**
 * Flip to false once the server routes exist. Also remove "/api/transactions"
 * from the MOCKED set in finance.ts (the Ledger's month-scoped GET uses that one).
 */
const MOCKED = true;

const delay = (ms: number) => new Promise((res) => setTimeout(res, ms + Math.random() * 150));

export const SORTS: { value: TxSort; label: string; }[] = [
    { value: "date_desc", label: "Newest first" },
    { value: "date_asc", label: "Oldest first" },
    { value: "amount_desc", label: "Amount: high to low" },
    { value: "amount_asc", label: "Amount: low to high" },
];

/** GET /api/transactions?q=&sort=&cursor=&limit= (no month = every month, grouped by month) */
export async function fetchTransactionFeed(opts: {
    q: string;
    sort: TxSort;
    cursor: string | null;
    limit?: number;
}): Promise<TransactionPage> {
    const params = {
        q: opts.q.trim() || undefined,
        sort: opts.sort,
        cursor: opts.cursor ?? undefined,
        limit: String(opts.limit ?? 50),
    };
    if (MOCKED) {
        await delay(150);
        return mockListTransactions(params);
    }
    return http<TransactionPage>("GET", "/api/transactions", params);
}

/** POST /api/transactions -> Transaction (manual entry) */
export async function createTransaction(body: NewTransaction): Promise<Transaction> {
    if (MOCKED) {
        await delay(150);
        return mockAddTransaction(body);
    }
    return http<Transaction>("POST", "/api/transactions", {}, body);
}

/** PATCH /api/transactions/:id -> Transaction (only merchant, category, description, tags) */
export async function patchTransaction(id: string, patch: TransactionPatch): Promise<Transaction> {
    if (MOCKED) {
        await delay(150);
        return mockEditTransaction(id, patch);
    }
    return http<Transaction>("PATCH", `/api/transactions/${id}`, {}, patch);
}
