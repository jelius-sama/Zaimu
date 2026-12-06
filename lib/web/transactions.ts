/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import {
    http,
    type NewTransaction,
    type Transaction,
    type TransactionPage,
    type TransactionPatch,
    type TxSort,
} from "./finance";

export const SORTS: { value: TxSort; label: string; }[] = [
    { value: "date_desc", label: "Newest first" },
    { value: "date_asc", label: "Oldest first" },
    { value: "amount_desc", label: "Amount: high to low" },
    { value: "amount_asc", label: "Amount: low to high" },
];

/** GET /api/transactions?q=&sort=&cursor=&limit= (no month = every month, grouped by month) */
export const fetchTransactionFeed = (opts: {
    q: string;
    sort: TxSort;
    cursor: string | null;
    /** Server accepts 1..500 */
    limit?: number;
}) =>
    http<TransactionPage>("GET", "/api/transactions", {
        q: opts.q.trim() || undefined, // empty search = parameter omitted
        sort: opts.sort,
        cursor: opts.cursor ?? undefined,
        limit: String(opts.limit ?? 50),
    });

/** POST /api/transactions -> 201 Transaction (manual entry) */
export const createTransaction = (body: NewTransaction) => http<Transaction>("POST", "/api/transactions", {}, body);

/** PATCH /api/transactions/:id -> Transaction (only merchant, category, description, tags) */
export const patchTransaction = (id: string, patch: TransactionPatch) =>
    http<Transaction>("PATCH", `/api/transactions/${id}`, {}, patch);
