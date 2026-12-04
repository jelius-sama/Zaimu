/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { http } from "./finance";

/* ------------------------------------------------------------------ *
 * TODO(zerodha): replace the hardcoded data below with the real thing *
 *                                                                    *
 * - [ ] Server: GET /api/investments/holdings proxies Kite Connect:   *
 *       `GET /portfolio/holdings` (stocks + ETFs) and                 *
 *       `GET /mf/holdings` (mutual funds), merged into `Holding[]`.   *
 *       Kite returns rupee floats; convert to integer paise there.    *
 * - [ ] Server: Kite access tokens expire daily (~06:00 IST). Keep     *
 *       api_key/secret server-side, run the login redirect flow, and  *
 *       return a "login required" state the UI can show with a link.  *
 * - [ ] Day change: Kite has no previous close for mutual funds, so    *
 *       `prev_close_minor` is null for them. Derive it from NAV        *
 *       history server-side, or keep hiding it.                       *
 * - [ ] Live refresh: poll during market hours (09:15-15:30 IST), or   *
 *       stream via the Kite ticker websocket proxied by the server    *
 *       (SSE to the browser). Today only the Refresh button exists.   *
 * - [ ] Returns: XIRR/CAGR needs transactions (tradebook, MF orders).  *
 * - [ ] Planning tab: derive each plan's "already invested" from these *
 *       holdings instead of typing it in by hand.                     *
 * - [ ] Prefer Kite's own pnl/day_change fields over the client maths  *
 *       in holdingStats() once the server passes them through.        *
 * ------------------------------------------------------------------ */

export type HoldingKind = "mutual_fund" | "equity" | "etf";

export interface Holding {
    /** Kite tradingsymbol */
    symbol: string;
    name: string;
    kind: HoldingKind;
    /** "Index fund", "Small cap fund", ... (server-derived, not from Kite) */
    category: string;
    /** Units / shares; mutual-fund units are fractional */
    quantity: number;
    /** Paise per unit */
    avg_price_minor: number;
    /** LTP for stocks/ETFs, latest NAV for funds */
    last_price_minor: number;
    /** Previous close; null when unknown (mutual funds) */
    prev_close_minor: number | null;
}

export interface HoldingsResponse {
    holdings: Holding[];
    /** ISO-8601 time of the quotes */
    as_of: string;
    source: "zerodha" | "mock";
}

const PATH = "/api/investments/holdings";

/** Flip to false once the server route exists. */
const MOCK_HOLDINGS = true;

/** GET /api/investments/holdings -> HoldingsResponse */
export async function fetchHoldings(): Promise<HoldingsResponse> {
    if (MOCK_HOLDINGS) return mockHoldings();
    return http<HoldingsResponse>("GET", PATH);
}

/** Money maths in paise; day change is null when there is no previous close. */
export function holdingStats(h: Holding) {
    const invested = Math.round(h.quantity * h.avg_price_minor);
    const value = Math.round(h.quantity * h.last_price_minor);
    const pnl = value - invested;
    const prev = h.prev_close_minor;
    return {
        invested_minor: invested,
        value_minor: value,
        pnl_minor: pnl,
        pnl_pct: invested > 0 ? (pnl / invested) * 100 : 0,
        day_change_minor: prev === null ? null : Math.round(h.quantity * (h.last_price_minor - prev)),
        day_change_pct: prev ? ((h.last_price_minor - prev) / prev) * 100 : null,
    };
}

/* ------------------------- Hardcoded mock data ------------------------- */

const HARDCODED: Holding[] = [
    { symbol: "INF789F1AUV5", name: "UTI Nifty 50 Index Fund - Direct Growth", kind: "mutual_fund", category: "Index fund", quantity: 812.345, avg_price_minor: 14_210, last_price_minor: 16_842, prev_close_minor: null },
    { symbol: "INF204K01K15", name: "Nippon India Small Cap Fund - Direct Growth", kind: "mutual_fund", category: "Small cap fund", quantity: 410.12, avg_price_minor: 12_840, last_price_minor: 17_195, prev_close_minor: null },
    { symbol: "INF879O01027", name: "Parag Parikh Flexi Cap Fund - Direct Growth", kind: "mutual_fund", category: "Flexi cap fund", quantity: 905.66, avg_price_minor: 6_235, last_price_minor: 8_420, prev_close_minor: null },
    { symbol: "INF109K012R6", name: "ICICI Prudential Nifty Next 50 Index Fund - Direct Growth", kind: "mutual_fund", category: "Index fund", quantity: 300.5, avg_price_minor: 5_520, last_price_minor: 6_680, prev_close_minor: null },
    { symbol: "GOLDBEES", name: "Nippon India ETF Gold BeES", kind: "etf", category: "Gold", quantity: 150, avg_price_minor: 5_210, last_price_minor: 7_435, prev_close_minor: 7_390 },
    { symbol: "INFY", name: "Infosys", kind: "equity", category: "Large cap stock", quantity: 12, avg_price_minor: 148_050, last_price_minor: 161_230, prev_close_minor: 159_875 },
    { symbol: "ITC", name: "ITC", kind: "equity", category: "Large cap stock", quantity: 80, avg_price_minor: 41_025, last_price_minor: 42_860, prev_close_minor: 43_010 },
];

async function mockHoldings(): Promise<HoldingsResponse> {
    await new Promise((res) => setTimeout(res, 250 + Math.random() * 350));
    return {
        // Tiny random walk per call so the Refresh button visibly does something
        holdings: HARDCODED.map((h) => ({
            ...h,
            last_price_minor: Math.round(h.last_price_minor * (1 + (Math.random() - 0.5) * 0.006)),
        })),
        as_of: new Date().toISOString(),
        source: "mock",
    };
}
