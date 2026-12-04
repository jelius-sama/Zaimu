/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { http, type Verb } from "./finance";

/* ------------------------------------------------------------------ *
 * Shapes the client expects. Money is integer paise (`*_minor`);      *
 * percentages are plain numbers (12 = 12%); months are "YYYY-MM".     *
 * ------------------------------------------------------------------ */

export type Instrument = "index_fund" | "equity_mf" | "stock" | "debt" | "gold" | "ppf" | "fd" | "other";

export const INSTRUMENTS: { value: Instrument; label: string; }[] = [
    { value: "index_fund", label: "Index fund" },
    { value: "equity_mf", label: "Equity mutual fund" },
    { value: "stock", label: "Stocks" },
    { value: "debt", label: "Debt fund / bonds" },
    { value: "gold", label: "Gold" },
    { value: "ppf", label: "PPF / EPF" },
    { value: "fd", label: "Fixed deposit / RD" },
    { value: "other", label: "Other" },
];

export const instrumentLabel = (v: Instrument) => INSTRUMENTS.find((i) => i.value === v)?.label ?? v;

export interface PlanSettings {
    /** Monthly take-home income */
    monthly_income_minor: number;
}

/** A recurring monthly investment (SIP / RD / PPF deposit ...) */
export interface SipPlan {
    id: string;
    name: string;
    instrument: Instrument;
    monthly_minor: number;
    /** Yearly increase of the monthly amount */
    step_up_pct: number;
    /** Assumed annual return */
    expected_return_pct: number;
    /** What is already invested in it today */
    current_value_minor: number;
}
export type SipPlanInput = Omit<SipPlan, "id">;

/** A target-based goal ("house down payment by 2032") */
export interface Goal {
    id: string;
    name: string;
    target_minor: number;
    /** "YYYY-MM" */
    target_date: string;
    current_minor: number;
    /** Planned monthly contribution towards this goal */
    monthly_minor: number;
    expected_return_pct: number;
}
export type GoalInput = Omit<Goal, "id">;

export interface PlanningData {
    settings: PlanSettings;
    plans: SipPlan[];
    goals: Goal[];
}

/* ------------------------------- API ------------------------------- */

/** Path prefixes still served by the localStorage mock. Remove one when the real route ships. */
const MOCKED_PREFIXES = ["/api/planning"];

async function call<T>(method: Verb, path: string, body?: unknown): Promise<T> {
    if (MOCKED_PREFIXES.some((p) => path.startsWith(p))) return (await mockCall(method, path, body)) as T;
    return http<T>(method, path, {}, body);
}

/** GET    /api/planning               -> PlanningData */
export const fetchPlanning = () => call<PlanningData>("GET", "/api/planning");
/** PUT    /api/planning/settings      -> PlanSettings */
export const saveSettings = (s: PlanSettings) => call<PlanSettings>("PUT", "/api/planning/settings", s);
/** POST   /api/planning/plans         -> SipPlan (with id) */
export const createPlan = (i: SipPlanInput) => call<SipPlan>("POST", "/api/planning/plans", i);
/** PUT    /api/planning/plans/:id     -> SipPlan */
export const updatePlan = (id: string, i: SipPlanInput) => call<SipPlan>("PUT", `/api/planning/plans/${id}`, i);
/** DELETE /api/planning/plans/:id     -> 204 */
export const deletePlan = (id: string) => call<void>("DELETE", `/api/planning/plans/${id}`);
/** POST   /api/planning/goals         -> Goal (with id) */
export const createGoal = (i: GoalInput) => call<Goal>("POST", "/api/planning/goals", i);
/** PUT    /api/planning/goals/:id     -> Goal */
export const updateGoal = (id: string, i: GoalInput) => call<Goal>("PUT", `/api/planning/goals/${id}`, i);
/** DELETE /api/planning/goals/:id     -> 204 */
export const deleteGoal = (id: string) => call<void>("DELETE", `/api/planning/goals/${id}`);

/* ------------------------------ Maths ------------------------------ */

/** Effective monthly rate for an annual percentage */
const monthlyRate = (annualPct: number) => Math.pow(1 + annualPct / 100, 1 / 12) - 1;

export function monthsFromNow(n: number): string {
    const d = new Date(new Date().getFullYear(), new Date().getMonth() + n, 1);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}`;
}

/** Whole months from this month to `target` ("YYYY-MM"); <= 0 means already due */
export function monthsUntil(target: string): number {
    const now = new Date();
    return (Number(target.slice(0, 4)) - now.getFullYear()) * 12 + (Number(target.slice(5, 7)) - 1 - now.getMonth());
}

export interface GoalStatus {
    months_left: number;
    projected_minor: number;
    required_monthly_minor: number;
    shortfall_minor: number;
    on_track: boolean;
}

/** Future value of current savings + planned SIP, and the SIP needed to hit the target. */
export function goalStatus(g: Goal): GoalStatus {
    const n = monthsUntil(g.target_date);
    const target = g.target_minor / 100;
    const cur = g.current_minor / 100;
    const sip = g.monthly_minor / 100;

    if (n <= 0) {
        const short = Math.max(0, target - cur);
        return {
            months_left: n,
            projected_minor: g.current_minor,
            required_monthly_minor: Math.round(short * 100),
            shortfall_minor: Math.round(short * 100),
            on_track: cur >= target,
        };
    }

    const r = monthlyRate(g.expected_return_pct);
    const growth = Math.pow(1 + r, n);
    const annuity = r === 0 ? n : (growth - 1) / r; // end-of-month contributions
    const projected = cur * growth + sip * annuity;
    const required = Math.max(0, (target - cur * growth) / annuity);

    return {
        months_left: n,
        projected_minor: Math.round(projected * 100),
        required_monthly_minor: Math.round(required * 100),
        shortfall_minor: Math.round(Math.max(0, target - projected) * 100),
        on_track: projected >= target,
    };
}

export interface ProjectionOptions {
    years: number;
    /** Added to every plan's expected return (scenario slider) */
    return_delta_pct: number;
    /** When set, `real` values are discounted by this yearly inflation */
    inflation_pct: number | null;
}

export interface ProjectionPoint {
    /** Years from today (integer) */
    year: number;
    /** Rupees (not paise): these feed charts directly */
    invested: number;
    value: number;
    real: number;
}

export interface ProjectionResult {
    points: ProjectionPoint[];
    per_plan: { id: string; name: string; invested: number; value: number; }[];
}

/** Month-by-month simulation; yearly step-ups apply at each 12-month boundary. */
export function projectPortfolio(plans: SipPlan[], opts: ProjectionOptions): ProjectionResult {
    const state = plans.map((p) => ({
        id: p.id,
        name: p.name,
        value: p.current_value_minor / 100,
        invested: p.current_value_minor / 100,
        sip: p.monthly_minor / 100,
        rate: monthlyRate(p.expected_return_pct + opts.return_delta_pct),
        step: 1 + p.step_up_pct / 100,
    }));

    const points: ProjectionPoint[] = [];
    const snap = (month: number) => {
        const invested = state.reduce((s, x) => s + x.invested, 0);
        const value = state.reduce((s, x) => s + x.value, 0);
        const real = opts.inflation_pct === null ? value : value / Math.pow(1 + opts.inflation_pct / 100, month / 12);
        points.push({ year: month / 12, invested, value, real });
    };

    snap(0);
    for (let m = 1; m <= opts.years * 12; m++) {
        for (const s of state) {
            s.value = s.value * (1 + s.rate) + s.sip;
            s.invested += s.sip;
        }
        if (m % 12 === 0) {
            for (const s of state) s.sip *= s.step;
            snap(m);
        }
    }

    return {
        points,
        per_plan: state.map(({ id, name, invested, value }) => ({ id, name, invested, value })),
    };
}

/* ------------------------- localStorage mock ------------------------- *
 * Acts like the server: GET reads, POST/PUT/DELETE mutate, everything    *
 * persists in localStorage. Delete this section when the server lands.   *
 * --------------------------------------------------------------------- */

const STORE_KEY = "zaimu:mock:planning:v1";

const newId = () =>
    globalThis.crypto?.randomUUID?.() ?? `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;

function seed(): PlanningData {
    return {
        settings: { monthly_income_minor: 5_200_000 },
        plans: [
            { id: newId(), name: "Nifty 50 index fund", instrument: "index_fund", monthly_minor: 1_000_000, step_up_pct: 10, expected_return_pct: 12, current_value_minor: 15_000_000 },
            { id: newId(), name: "Flexi cap fund", instrument: "equity_mf", monthly_minor: 500_000, step_up_pct: 10, expected_return_pct: 13, current_value_minor: 6_000_000 },
            { id: newId(), name: "PPF", instrument: "ppf", monthly_minor: 300_000, step_up_pct: 0, expected_return_pct: 7.1, current_value_minor: 12_000_000 },
            { id: newId(), name: "Gold ETF", instrument: "gold", monthly_minor: 200_000, step_up_pct: 0, expected_return_pct: 8, current_value_minor: 2_500_000 },
        ],
        goals: [
            { id: newId(), name: "Emergency fund", target_minor: 30_000_000, target_date: monthsFromNow(18), current_minor: 9_000_000, monthly_minor: 1_000_000, expected_return_pct: 6.5 },
            { id: newId(), name: "House down payment", target_minor: 250_000_000, target_date: monthsFromNow(72), current_minor: 20_000_000, monthly_minor: 1_500_000, expected_return_pct: 11 },
            { id: newId(), name: "Laptop upgrade", target_minor: 12_000_000, target_date: monthsFromNow(10), current_minor: 2_000_000, monthly_minor: 500_000, expected_return_pct: 6 },
        ],
    };
}

function load(): PlanningData {
    try {
        const raw = localStorage.getItem(STORE_KEY);
        if (raw) return JSON.parse(raw) as PlanningData;
    } catch {
        /* corrupted or unavailable: fall through to a fresh seed */
    }
    const fresh = seed();
    persist(fresh);
    return fresh;
}

function persist(db: PlanningData) {
    try {
        localStorage.setItem(STORE_KEY, JSON.stringify(db));
    } catch {
        /* quota / private mode: mutations then last for this page load only */
    }
}

async function mockCall(method: Verb, path: string, body: unknown): Promise<unknown> {
    await new Promise((res) => setTimeout(res, 120 + Math.random() * 180));
    const db = load();

    if (method === "GET" && path === "/api/planning") return db;

    if (method === "PUT" && path === "/api/planning/settings") {
        db.settings = body as PlanSettings;
        persist(db);
        return db.settings;
    }

    const m = /^\/api\/planning\/(plans|goals)(?:\/([^/]+))?$/.exec(path);
    if (m) {
        const list = db[m[1] as "plans" | "goals"] as { id: string; }[];
        const id = m[2];

        if (method === "POST" && !id) {
            const item = { ...(body as object), id: newId() };
            list.push(item);
            persist(db);
            return item;
        }

        const i = id ? list.findIndex((x) => x.id === id) : -1;
        if (id && i < 0) throw new Error("404 Not Found (mock)");

        if (method === "PUT" && id) {
            list[i] = { ...(body as object), id };
            persist(db);
            return list[i];
        }
        if (method === "DELETE" && id) {
            list.splice(i, 1);
            persist(db);
            return undefined;
        }
    }

    throw new Error(`404 Not Found (mock): ${method} ${path}`);
}
