/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { createMemo, createSignal, Errored, For, isPending, Loading, Show } from "solid-js";
import { useLocation, useNavigate } from "@solidjs/router";
import { PencilIcon, PlusIcon, RefreshCwIcon, Trash2Icon } from "@lucide/solid";
import { toast } from "solid-sonner";
import { Button } from "../components/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "../components/card";
import { ChartCanvas, cssVar } from "../components/chart";
import { Input } from "../components/input";
import { Skeleton } from "../components/skeleton";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "../components/tabs";
import { errMsg, formatINR, formatINRCompact, monthLabel, num, pct, toMinor } from "../utils";
import { fetchHoldings, holdingStats, type HoldingKind, type HoldingsResponse } from "../holdings";
import {
    createGoal,
    createPlan,
    deleteGoal,
    deletePlan,
    fetchPlanning,
    goalStatus,
    INSTRUMENTS,
    instrumentLabel,
    monthsFromNow,
    projectPortfolio,
    saveSettings,
    updateGoal,
    updatePlan,
    type Goal,
    type GoalInput,
    type Instrument,
    type PlanningData,
    type PlanSettings,
    type SipPlan,
    type SipPlanInput,
} from "../planning";

// One URL per tab. Router entry: { path: "/investments/:tab?", component: lazy(() => import("./pages/investments")) }
const ROOT = "/investments";
const TABS = [
    { value: "holdings", label: "Holdings", href: ROOT },
    { value: "planning", label: "Planning", href: `${ROOT}/planning` },
    { value: "goals", label: "Goals", href: `${ROOT}/goals` },
    { value: "projection", label: "Projection", href: `${ROOT}/projection` },
] as const;

const SELECT_CLS =
    "h-9 w-full rounded-md border border-input bg-background px-3 text-sm shadow-xs outline-none focus-visible:ring-2 focus-visible:ring-ring";

/** Theme-aware series colours (--chart-1..5 from styles/input.css) plus three extras */
const palette = () => [
    cssVar("--chart-1", "#89b4fa"),
    cssVar("--chart-2", "#a6e3a1"),
    cssVar("--chart-3", "#f9e2af"),
    cssVar("--chart-4", "#fab387"),
    cssVar("--chart-5", "#f38ba8"),
    "#94e2d5",
    "#cba6f7",
    "#74c7ec",
];

/** "#rrggbb" + alpha -> "#rrggbbaa"; any other colour format is returned untouched */
const withAlpha = (color: string, hexAlpha: string) => (/^#[0-9a-f]{6}$/i.test(color) ? color + hexAlpha : color);

function Metric(props: { title: string; value: string; hint?: string; tone?: "good" | "bad"; }) {
    return (
        <Card>
            <CardHeader>
                <CardDescription>{props.title}</CardDescription>
                <CardTitle
                    class={`text-2xl tabular-nums ${props.tone === "bad" ? "text-destructive" : props.tone === "good" ? "text-chart-2" : ""}`}
                >
                    {props.value}
                </CardTitle>
            </CardHeader>
            <Show when={props.hint}>
                <CardContent class="text-xs text-muted-foreground">{props.hint}</CardContent>
            </Show>
        </Card>
    );
}

function Field(props: { label: string; hint?: string; class?: string; children?: any; }) {
    return (
        <label class={`block space-y-1.5 text-sm ${props.class ?? ""}`}>
            <span class="font-medium">{props.label}</span>
            {props.children}
            <Show when={props.hint}>
                <span class="block text-xs text-muted-foreground">{props.hint}</span>
            </Show>
        </label>
    );
}

function FormFooter(props: { error: string; saving: boolean; onCancel: () => void; }) {
    return (
        <div class="flex flex-wrap items-center justify-between gap-3 pt-2">
            <span class="text-sm text-destructive">{props.error}</span>
            <div class="flex gap-2">
                <Button type="button" variant="ghost" onClick={props.onCancel}>
                    Cancel
                </Button>
                <Button type="submit" disabled={props.saving}>
                    {props.saving ? "Saving…" : "Save"}
                </Button>
            </div>
        </div>
    );
}

function RowActions(props: { label: string; onEdit: () => void; onDelete: () => void; }) {
    return (
        <div class="flex shrink-0 gap-1">
            <Button variant="ghost" size="icon-sm" aria-label={`Edit ${props.label}`} onClick={props.onEdit}>
                <PencilIcon />
            </Button>
            <Button variant="ghost" size="icon-sm" aria-label={`Delete ${props.label}`} onClick={props.onDelete}>
                <Trash2Icon />
            </Button>
        </div>
    );
}

/* ------------------------------ Plan form ------------------------------ */

type PlanFields = { name: string; instrument: Instrument; monthly: string; step_up: string; ret: string; current: string; };

function PlanForm(props: { initial?: SipPlan; onSave: (i: SipPlanInput) => Promise<void>; onCancel: () => void; }) {
    const [f, setF] = createSignal<PlanFields>({
        name: props.initial?.name ?? "",
        instrument: props.initial?.instrument ?? "index_fund",
        monthly: props.initial ? String(props.initial.monthly_minor / 100) : "",
        step_up: String(props.initial?.step_up_pct ?? 0),
        ret: String(props.initial?.expected_return_pct ?? 12),
        current: String((props.initial?.current_value_minor ?? 0) / 100),
    });
    const [error, setError] = createSignal("");
    const [saving, setSaving] = createSignal(false);
    const set = <K extends keyof PlanFields>(k: K, v: PlanFields[K]) => setF((p) => ({ ...p, [k]: v }));

    async function submit(e: SubmitEvent) {
        e.preventDefault();
        const v = f();
        const monthly = num(v.monthly);
        const step = num(v.step_up);
        const ret = num(v.ret);
        const cur = num(v.current);

        if (!v.name.trim()) return setError("Give the plan a name.");
        if (![monthly, step, ret, cur].every(Number.isFinite) || monthly < 0 || cur < 0)
            return setError("Amounts must be valid, non-negative numbers.");
        if (ret < -50 || ret > 100) return setError("Expected return must be between -50% and 100%.");
        if (step < 0 || step > 100) return setError("Step-up must be between 0% and 100%.");

        setError("");
        setSaving(true);
        try {
            await props.onSave({
                name: v.name.trim(),
                instrument: v.instrument,
                monthly_minor: toMinor(monthly),
                step_up_pct: step,
                expected_return_pct: ret,
                current_value_minor: toMinor(cur),
            });
        } catch (err) {
            setError(errMsg(err));
        } finally {
            setSaving(false);
        }
    }

    return (
        <Card>
            <CardHeader>
                <CardTitle>{props.initial ? "Edit plan" : "New plan"}</CardTitle>
            </CardHeader>
            <CardContent>
                <form class="grid gap-4 sm:grid-cols-2" onSubmit={submit}>
                    <Field label="Name" class="sm:col-span-2">
                        <Input value={f().name} onInput={(e) => set("name", e.currentTarget.value)} placeholder="e.g. Nifty 50 index fund" />
                    </Field>
                    <Field label="Instrument">
                        <select class={SELECT_CLS} onChange={(e) => set("instrument", e.currentTarget.value as Instrument)}>
                            <For each={INSTRUMENTS}>
                                {(i) => (
                                    <option value={i.value} selected={i.value === f().instrument}>
                                        {i.label}
                                    </option>
                                )}
                            </For>
                        </select>
                    </Field>
                    <Field label="Monthly amount (₹)">
                        <Input type="number" min="0" step="any" value={f().monthly} onInput={(e) => set("monthly", e.currentTarget.value)} />
                    </Field>
                    <Field label="Expected return (% / year)">
                        <Input type="number" step="any" value={f().ret} onInput={(e) => set("ret", e.currentTarget.value)} />
                    </Field>
                    <Field label="Yearly step-up (%)" hint="How much the monthly amount grows each year">
                        <Input type="number" min="0" step="any" value={f().step_up} onInput={(e) => set("step_up", e.currentTarget.value)} />
                    </Field>
                    <Field label="Already invested (₹)" class="sm:col-span-2">
                        <Input type="number" min="0" step="any" value={f().current} onInput={(e) => set("current", e.currentTarget.value)} />
                    </Field>
                    <div class="sm:col-span-2">
                        <FormFooter error={error()} saving={saving()} onCancel={props.onCancel} />
                    </div>
                </form>
            </CardContent>
        </Card>
    );
}

/* ------------------------------ Goal form ------------------------------ */

type GoalFields = { name: string; target: string; date: string; current: string; monthly: string; ret: string; };

function GoalForm(props: { initial?: Goal; onSave: (i: GoalInput) => Promise<void>; onCancel: () => void; }) {
    const [f, setF] = createSignal<GoalFields>({
        name: props.initial?.name ?? "",
        target: props.initial ? String(props.initial.target_minor / 100) : "",
        date: props.initial?.target_date ?? monthsFromNow(24),
        current: String((props.initial?.current_minor ?? 0) / 100),
        monthly: String((props.initial?.monthly_minor ?? 0) / 100),
        ret: String(props.initial?.expected_return_pct ?? 8),
    });
    const [error, setError] = createSignal("");
    const [saving, setSaving] = createSignal(false);
    const set = <K extends keyof GoalFields>(k: K, v: GoalFields[K]) => setF((p) => ({ ...p, [k]: v }));

    async function submit(e: SubmitEvent) {
        e.preventDefault();
        const v = f();
        const target = num(v.target);
        const cur = num(v.current);
        const monthly = num(v.monthly);
        const ret = num(v.ret);

        if (!v.name.trim()) return setError("Give the goal a name.");
        if (![target, cur, monthly, ret].every(Number.isFinite) || target <= 0 || cur < 0 || monthly < 0)
            return setError("Target must be positive; other amounts must be non-negative numbers.");
        if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(v.date)) return setError("Pick a target month.");
        if (ret < -50 || ret > 100) return setError("Expected return must be between -50% and 100%.");

        setError("");
        setSaving(true);
        try {
            await props.onSave({
                name: v.name.trim(),
                target_minor: toMinor(target),
                target_date: v.date,
                current_minor: toMinor(cur),
                monthly_minor: toMinor(monthly),
                expected_return_pct: ret,
            });
        } catch (err) {
            setError(errMsg(err));
        } finally {
            setSaving(false);
        }
    }

    return (
        <Card>
            <CardHeader>
                <CardTitle>{props.initial ? "Edit goal" : "New goal"}</CardTitle>
            </CardHeader>
            <CardContent>
                <form class="grid gap-4 sm:grid-cols-2" onSubmit={submit}>
                    <Field label="Name" class="sm:col-span-2">
                        <Input value={f().name} onInput={(e) => set("name", e.currentTarget.value)} placeholder="e.g. House down payment" />
                    </Field>
                    <Field label="Target amount (₹)">
                        <Input type="number" min="0" step="any" value={f().target} onInput={(e) => set("target", e.currentTarget.value)} />
                    </Field>
                    <Field label="Target month">
                        <Input type="month" value={f().date} onInput={(e) => set("date", e.currentTarget.value)} />
                    </Field>
                    <Field label="Saved so far (₹)">
                        <Input type="number" min="0" step="any" value={f().current} onInput={(e) => set("current", e.currentTarget.value)} />
                    </Field>
                    <Field label="Monthly contribution (₹)">
                        <Input type="number" min="0" step="any" value={f().monthly} onInput={(e) => set("monthly", e.currentTarget.value)} />
                    </Field>
                    <Field label="Expected return (% / year)" class="sm:col-span-2">
                        <Input type="number" step="any" value={f().ret} onInput={(e) => set("ret", e.currentTarget.value)} />
                    </Field>
                    <div class="sm:col-span-2">
                        <FormFooter error={error()} saving={saving()} onCancel={props.onCancel} />
                    </div>
                </form>
            </CardContent>
        </Card>
    );
}

/* ------------------------------ Tab: Holdings ------------------------------ */

const signed = (minor: number) => `${minor > 0 ? "+" : minor < 0 ? "−" : ""}${formatINR(Math.abs(minor))}`;
const signedPct = (n: number) => `${n > 0 ? "+" : n < 0 ? "−" : ""}${Math.abs(n).toFixed(2)}%`;
const pnlClass = (n: number) => (n > 0 ? "text-chart-2" : n < 0 ? "text-destructive" : "text-muted-foreground");
const qtyFmt = new Intl.NumberFormat("en-IN", { maximumFractionDigits: 3 });
const KIND_LABEL: Record<HoldingKind, string> = { mutual_fund: "Mutual fund", equity: "Stock", etf: "ETF" };

function HoldingsView(props: { data: HoldingsResponse; refreshing: boolean; onRefresh: () => void; }) {
    // Biggest position first. Every holding is listed; the table scrolls sideways on small screens.
    const rows = createMemo(() =>
        props.data.holdings
            .map((h) => ({ h, s: holdingStats(h) }))
            .sort((a, b) => b.s.value_minor - a.s.value_minor),
    );

    const totals = createMemo(() => {
        let invested = 0;
        let value = 0;
        let day = 0;
        let covered = 0;
        for (const { s } of rows()) {
            invested += s.invested_minor;
            value += s.value_minor;
            if (s.day_change_minor !== null) {
                day += s.day_change_minor;
                covered++;
            }
        }
        return { invested, value, pnl: value - invested, day, partialDay: covered < rows().length };
    });

    const pnlPct = () => (totals().invested > 0 ? (totals().pnl / totals().invested) * 100 : 0);
    const asOf = () => new Date(props.data.as_of).toLocaleTimeString("en-IN", { hour: "2-digit", minute: "2-digit", second: "2-digit" });

    return (
        <div class="space-y-6">
            <div class="flex flex-wrap items-center justify-between gap-3">
                <p class="flex items-center gap-2 text-sm text-muted-foreground">
                    <span>
                        Prices as of {asOf()}
                        <Show when={props.refreshing}> · updating…</Show>
                    </span>
                    <Show when={props.data.source === "mock"}>
                        <span class="rounded bg-muted px-1.5 py-0.5 text-[11px]">Demo data</span>
                    </Show>
                </p>
                <Button variant="outline" size="sm" onClick={props.onRefresh}>
                    <RefreshCwIcon /> Refresh
                </Button>
            </div>

            <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
                <Metric title="Invested" value={formatINR(totals().invested)} hint={`${rows().length} holdings`} />
                <Metric title="Current value" value={formatINR(totals().value)} />
                <Metric
                    title="Total P&L"
                    value={signed(totals().pnl)}
                    hint={signedPct(pnlPct())}
                    tone={totals().pnl >= 0 ? "good" : "bad"}
                />
                <Metric
                    title="Today"
                    value={signed(totals().day)}
                    hint={totals().partialDay ? "Excludes holdings without a previous close" : undefined}
                    tone={totals().day >= 0 ? "good" : "bad"}
                />
            </div>

            <Card>
                <CardHeader>
                    <CardTitle>Holdings</CardTitle>
                    <CardDescription>Stocks, ETFs and mutual funds in your Zerodha account</CardDescription>
                </CardHeader>
                <CardContent>
                    <div class="overflow-x-auto">
                        <table class="w-full min-w-[56rem] text-sm">
                            <thead>
                                <tr class="border-b border-border text-xs text-muted-foreground">
                                    <th class="py-2 pr-4 text-left font-medium">Instrument</th>
                                    <th class="px-3 py-2 text-right font-medium">Qty</th>
                                    <th class="px-3 py-2 text-right font-medium">Avg price</th>
                                    <th class="px-3 py-2 text-right font-medium">LTP / NAV</th>
                                    <th class="px-3 py-2 text-right font-medium">Invested</th>
                                    <th class="px-3 py-2 text-right font-medium">Current value</th>
                                    <th class="px-3 py-2 text-right font-medium">P&amp;L</th>
                                    <th class="py-2 pl-3 text-right font-medium">Day</th>
                                </tr>
                            </thead>
                            <tbody>
                                <For each={rows()}>
                                    {(r) => (
                                        <tr class="border-b border-border/60 align-top last:border-b-0">
                                            <td class="py-3 pr-4">
                                                <div class="font-medium break-words">{r.h.name}</div>
                                                <div class="mt-1 flex flex-wrap items-center gap-1.5 text-[11px] text-muted-foreground">
                                                    <span>{r.h.symbol}</span>
                                                    <span class="rounded bg-muted px-1.5 py-0.5">{KIND_LABEL[r.h.kind]}</span>
                                                    <span class="rounded bg-muted px-1.5 py-0.5">{r.h.category}</span>
                                                </div>
                                            </td>
                                            <td class="px-3 py-3 text-right tabular-nums">{qtyFmt.format(r.h.quantity)}</td>
                                            <td class="px-3 py-3 text-right tabular-nums">{formatINR(r.h.avg_price_minor)}</td>
                                            <td class="px-3 py-3 text-right tabular-nums">{formatINR(r.h.last_price_minor)}</td>
                                            <td class="px-3 py-3 text-right tabular-nums">{formatINR(r.s.invested_minor)}</td>
                                            <td class="px-3 py-3 text-right tabular-nums">{formatINR(r.s.value_minor)}</td>
                                            <td class={`px-3 py-3 text-right tabular-nums ${pnlClass(r.s.pnl_minor)}`}>
                                                <div>{signed(r.s.pnl_minor)}</div>
                                                <div class="text-xs">{signedPct(r.s.pnl_pct)}</div>
                                            </td>
                                            <td class="py-3 pl-3 text-right tabular-nums">
                                                <Show
                                                    when={r.s.day_change_minor !== null}
                                                    fallback={<span class="text-muted-foreground">—</span>}
                                                >
                                                    <div class={pnlClass(r.s.day_change_minor ?? 0)}>
                                                        <div>{signed(r.s.day_change_minor ?? 0)}</div>
                                                        <div class="text-xs">{signedPct(r.s.day_change_pct ?? 0)}</div>
                                                    </div>
                                                </Show>
                                            </td>
                                        </tr>
                                    )}
                                </For>
                            </tbody>
                        </table>
                    </div>
                </CardContent>
            </Card>
        </div>
    );
}

function HoldingsTab() {
    // Bumping `tick` re-runs the fetch; the old table stays on screen while the new quotes load.
    const [tick, setTick] = createSignal(0);
    const data = createMemo(() => {
        tick();
        return fetchHoldings();
    });
    const refreshing = () => isPending(() => data());

    return (
        <Errored
            fallback={(err, reset) => (
                <Card>
                    <CardHeader>
                        <CardTitle>Couldn't load holdings</CardTitle>
                        <CardDescription>{errMsg(err)}</CardDescription>
                    </CardHeader>
                    <CardContent>
                        <Button variant="outline" onClick={reset}>
                            Try again
                        </Button>
                    </CardContent>
                </Card>
            )}
        >
            <Loading fallback={<Skeleton class="h-96" />}>
                <HoldingsView data={data()} refreshing={refreshing()} onRefresh={() => setTick((t) => t + 1)} />
            </Loading>
        </Errored>
    );
}

/* ------------------------------ Tab: Planning ------------------------------ */

function PlanningTab(props: {
    db: PlanningData;
    onSaveSettings: (s: PlanSettings) => Promise<void>;
    onSavePlan: (id: string | null, i: SipPlanInput) => Promise<void>;
    onDeletePlan: (id: string) => Promise<void>;
}) {
    const [income, setIncome] = createSignal(String(props.db.settings.monthly_income_minor / 100));
    // `{ plan }` = editing, `{}` = adding, null = closed
    const [form, setForm] = createSignal<{ plan?: SipPlan; } | null>(null);
    // Every open creates a new object, so <For> re-creates the form (fresh initial values).
    const formItems = () => {
        const s = form();
        return s ? [s] : [];
    };

    const incomeMinor = () => toMinor(num(income()));
    const incomeValid = () => Number.isFinite(incomeMinor()) && incomeMinor() >= 0;
    const incomeDirty = () => incomeValid() && incomeMinor() !== props.db.settings.monthly_income_minor;

    const totalSip = () => props.db.plans.reduce((s, p) => s + p.monthly_minor, 0);
    const corpus = () => props.db.plans.reduce((s, p) => s + p.current_value_minor, 0);
    const monthlyIncome = () => props.db.settings.monthly_income_minor;
    const free = () => monthlyIncome() - totalSip();
    const rate = () => (monthlyIncome() > 0 ? (totalSip() / monthlyIncome()) * 100 : 0);

    const allocation = () => {
        const m = new Map<Instrument, number>();
        for (const p of props.db.plans) m.set(p.instrument, (m.get(p.instrument) ?? 0) + p.monthly_minor);
        return [...m].map(([instrument, amount]) => ({ instrument, amount })).sort((a, b) => b.amount - a.amount);
    };

    const doughnut = () => ({
        type: "doughnut" as const,
        data: {
            labels: allocation().map((a) => instrumentLabel(a.instrument)),
            datasets: [
                {
                    data: allocation().map((a) => a.amount / 100),
                    backgroundColor: allocation().map((_, i) => palette()[i % 8]),
                    borderWidth: 0,
                },
            ],
        },
        options: {
            responsive: true,
            maintainAspectRatio: false,
            cutout: "65%",
            plugins: {
                legend: { display: false },
                tooltip: { callbacks: { label: (ctx: any) => `${ctx.label}: ${formatINR(toMinor(ctx.parsed))}` } },
            },
        },
    });

    async function saveIncome() {
        try {
            await props.onSaveSettings({ monthly_income_minor: incomeMinor() });
        } catch (e) {
            toast.error(errMsg(e));
        }
    }

    async function remove(p: SipPlan) {
        if (!window.confirm(`Delete “${p.name}”?`)) return;
        try {
            await props.onDeletePlan(p.id);
        } catch (e) {
            toast.error(errMsg(e));
        }
    }

    return (
        <div class="space-y-6">
            <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
                <Metric title="Monthly income" value={formatINR(monthlyIncome())} />
                <Metric title="Invested per month" value={formatINR(totalSip())} hint={`${pct(rate())} of income`} />
                <Metric
                    title={free() >= 0 ? "Left after investing" : "Over-allocated by"}
                    value={formatINR(Math.abs(free()))}
                    tone={free() >= 0 ? "good" : "bad"}
                />
                <Metric title="Current corpus" value={formatINR(corpus())} hint={`${props.db.plans.length} plans`} />
            </div>

            <div class="grid gap-4 lg:grid-cols-2">
                <Card>
                    <CardHeader>
                        <CardTitle>Income</CardTitle>
                        <CardDescription>Used for your savings rate and what's left each month</CardDescription>
                    </CardHeader>
                    <CardContent class="flex items-end gap-3">
                        <Field label="Monthly take-home (₹)" class="flex-1">
                            <Input type="number" min="0" step="any" value={income()} onInput={(e) => setIncome(e.currentTarget.value)} />
                        </Field>
                        <Button disabled={!incomeDirty()} onClick={saveIncome}>
                            Save
                        </Button>
                    </CardContent>
                </Card>

                <Card>
                    <CardHeader>
                        <CardTitle>Where each month goes</CardTitle>
                        <CardDescription>Monthly investments by instrument</CardDescription>
                    </CardHeader>
                    <CardContent>
                        <Show
                            when={allocation().length > 0}
                            fallback={<p class="text-sm text-muted-foreground">Add a plan to see the split.</p>}
                        >
                            <div class="grid items-center gap-4 sm:grid-cols-2">
                                <ChartCanvas config={doughnut} label="Monthly investment allocation by instrument" class="h-44" />
                                <ul class="space-y-2 text-sm">
                                    <For each={allocation()}>
                                        {(a, i) => (
                                            <li class="flex items-center justify-between gap-3">
                                                <span class="flex items-center gap-2">
                                                    <span class="size-2.5 rounded-full" style={{ "background-color": palette()[i() % 8] }} />
                                                    {instrumentLabel(a.instrument)}
                                                </span>
                                                <span class="tabular-nums text-muted-foreground">{formatINR(a.amount)}</span>
                                            </li>
                                        )}
                                    </For>
                                </ul>
                            </div>
                        </Show>
                    </CardContent>
                </Card>
            </div>

            <For each={formItems()}>
                {(s) => (
                    <PlanForm
                        initial={s.plan}
                        onCancel={() => setForm(null)}
                        onSave={async (input) => {
                            await props.onSavePlan(s.plan?.id ?? null, input);
                            setForm(null);
                        }}
                    />
                )}
            </For>

            <Card>
                <CardHeader>
                    <div class="flex items-center justify-between gap-3">
                        <div>
                            <CardTitle>Monthly plans</CardTitle>
                            <CardDescription>SIPs and recurring deposits you intend to keep running</CardDescription>
                        </div>
                        <Button size="sm" onClick={() => setForm({})}>
                            <PlusIcon /> Add plan
                        </Button>
                    </div>
                </CardHeader>
                <CardContent>
                    <Show
                        when={props.db.plans.length > 0}
                        fallback={<p class="text-sm text-muted-foreground">No plans yet.</p>}
                    >
                        <For each={props.db.plans}>
                            {(p) => (
                                <div class="flex items-start justify-between gap-4 border-b border-border/60 py-3 last:border-b-0">
                                    <div class="min-w-0 space-y-1">
                                        <div class="flex flex-wrap items-center gap-2">
                                            <span class="font-medium break-words">{p.name}</span>
                                            <span class="rounded bg-muted px-1.5 py-0.5 text-[11px] text-muted-foreground">
                                                {instrumentLabel(p.instrument)}
                                            </span>
                                        </div>
                                        <div class="text-xs text-muted-foreground">
                                            {formatINR(p.monthly_minor)}/month · {pct(p.expected_return_pct)} expected
                                            <Show when={p.step_up_pct > 0}> · {pct(p.step_up_pct)} yearly step-up</Show> · invested so far{" "}
                                            {formatINR(p.current_value_minor)}
                                        </div>
                                    </div>
                                    <RowActions label={p.name} onEdit={() => setForm({ plan: p })} onDelete={() => remove(p)} />
                                </div>
                            )}
                        </For>
                    </Show>
                </CardContent>
            </Card>
        </div>
    );
}

/* ------------------------------ Tab: Goals ------------------------------ */

function GoalCard(props: { goal: Goal; onEdit: () => void; onDelete: () => void; }) {
    const s = () => goalStatus(props.goal);
    const done = () => Math.min(100, (props.goal.current_minor / props.goal.target_minor) * 100);

    return (
        <Card>
            <CardHeader>
                <div class="flex items-start justify-between gap-2">
                    <div class="min-w-0">
                        <CardTitle class="break-words">{props.goal.name}</CardTitle>
                        <CardDescription>
                            {formatINR(props.goal.target_minor)} by {monthLabel(props.goal.target_date)}
                        </CardDescription>
                    </div>
                    <RowActions label={props.goal.name} onEdit={props.onEdit} onDelete={props.onDelete} />
                </div>
            </CardHeader>
            <CardContent class="space-y-3 text-sm">
                <div>
                    <div class="h-2 rounded-full bg-muted">
                        <div class="h-full rounded-full bg-primary" style={{ width: `${done()}%` }} />
                    </div>
                    <div class="mt-1 text-xs text-muted-foreground">{done().toFixed(0)}% saved</div>
                </div>

                <dl class="grid grid-cols-2 gap-x-4 gap-y-1">
                    <dt class="text-muted-foreground">Saved so far</dt>
                    <dd class="text-right tabular-nums">{formatINR(props.goal.current_minor)}</dd>
                    <dt class="text-muted-foreground">Planned per month</dt>
                    <dd class="text-right tabular-nums">{formatINR(props.goal.monthly_minor)}</dd>
                    <dt class="text-muted-foreground">Needed per month</dt>
                    <dd class="text-right tabular-nums">{formatINR(s().required_monthly_minor)}</dd>
                    <dt class="text-muted-foreground">Projected by target</dt>
                    <dd class="text-right tabular-nums">{formatINR(s().projected_minor)}</dd>
                </dl>

                <p class={s().on_track ? "text-chart-2" : "text-destructive"}>
                    {s().on_track
                        ? s().months_left <= 0
                            ? "Target reached."
                            : "On track at the planned contribution."
                        : s().months_left <= 0
                            ? `Target date passed, ${formatINR(s().shortfall_minor)} short.`
                            : `${formatINR(s().shortfall_minor)} short at the target date. Raise the contribution to about ${formatINR(s().required_monthly_minor)}/month.`}
                </p>
            </CardContent>
        </Card>
    );
}

function GoalsTab(props: {
    db: PlanningData;
    onSaveGoal: (id: string | null, i: GoalInput) => Promise<void>;
    onDeleteGoal: (id: string) => Promise<void>;
}) {
    const [form, setForm] = createSignal<{ goal?: Goal; } | null>(null);
    const formItems = () => {
        const s = form();
        return s ? [s] : [];
    };

    async function remove(g: Goal) {
        if (!window.confirm(`Delete “${g.name}”?`)) return;
        try {
            await props.onDeleteGoal(g.id);
        } catch (e) {
            toast.error(errMsg(e));
        }
    }

    return (
        <div class="space-y-6">
            <div class="flex items-center justify-between gap-3">
                <p class="text-sm text-muted-foreground">
                    Each goal shows what your planned contribution grows to, and the monthly amount needed to hit the target.
                </p>
                <Button size="sm" onClick={() => setForm({})}>
                    <PlusIcon /> Add goal
                </Button>
            </div>

            <For each={formItems()}>
                {(s) => (
                    <GoalForm
                        initial={s.goal}
                        onCancel={() => setForm(null)}
                        onSave={async (input) => {
                            await props.onSaveGoal(s.goal?.id ?? null, input);
                            setForm(null);
                        }}
                    />
                )}
            </For>

            <Show
                when={props.db.goals.length > 0}
                fallback={<p class="text-sm text-muted-foreground">No goals yet.</p>}
            >
                <div class="grid gap-4 md:grid-cols-2">
                    <For each={props.db.goals}>
                        {(g) => <GoalCard goal={g} onEdit={() => setForm({ goal: g })} onDelete={() => remove(g)} />}
                    </For>
                </div>
            </Show>
        </div>
    );
}

/* ------------------------------ Tab: Projection ------------------------------ */

function ProjectionTab(props: { db: PlanningData; }) {
    const [years, setYears] = createSignal(15);
    const [delta, setDelta] = createSignal(0);
    const [real, setReal] = createSignal(false);
    const [infl, setInfl] = createSignal("6");

    const inflation = () => {
        const n = num(infl());
        return Number.isFinite(n) && n >= 0 && n <= 30 ? n : 6;
    };

    const result = createMemo(() =>
        projectPortfolio(props.db.plans, {
            years: years(),
            return_delta_pct: delta(),
            inflation_pct: real() ? inflation() : null,
        }),
    );
    const last = () => result().points[result().points.length - 1]!;

    const chart = () => {
        const pts = result().points;
        const c = palette();
        const text = cssVar("--muted-foreground", "#a6adc8");
        const grid = cssVar("--border", "#313244");
        const startYear = new Date().getFullYear();

        const datasets: any[] = [
            {
                label: "Projected value",
                data: pts.map((p) => p.value),
                borderColor: c[0],
                backgroundColor: withAlpha(c[0]!, "26"),
                fill: true,
            },
            {
                label: "Invested",
                data: pts.map((p) => p.invested),
                borderColor: c[2],
                borderDash: [6, 4],
                fill: false,
            },
        ];
        if (real()) {
            datasets.push({ label: "In today's money", data: pts.map((p) => p.real), borderColor: c[1], fill: false });
        }

        return {
            type: "line" as const,
            data: {
                labels: pts.map((p) => String(startYear + p.year)),
                datasets: datasets.map((d) => ({ ...d, tension: 0.25, pointRadius: 0, borderWidth: 2 })),
            },
            options: {
                responsive: true,
                maintainAspectRatio: false,
                interaction: { mode: "index" as const, intersect: false },
                plugins: {
                    legend: { position: "bottom" as const, labels: { color: text } },
                    tooltip: {
                        callbacks: { label: (ctx: any) => `${ctx.dataset.label}: ${formatINR(toMinor(ctx.parsed.y))}` },
                    },
                },
                scales: {
                    x: { grid: { display: false }, ticks: { color: text } },
                    y: {
                        beginAtZero: true,
                        grid: { color: grid },
                        ticks: { color: text, callback: (v: any) => formatINRCompact(Number(v)) },
                    },
                },
            },
        };
    };

    return (
        <Show
            when={props.db.plans.length > 0}
            fallback={<p class="text-sm text-muted-foreground">Add at least one monthly plan to see a projection.</p>}
        >
            <div class="space-y-6">
                <Card>
                    <CardHeader>
                        <CardTitle>Scenario</CardTitle>
                        <CardDescription>Projections are estimates from your assumed returns, not guarantees</CardDescription>
                    </CardHeader>
                    <CardContent class="grid gap-4 sm:grid-cols-3">
                        <Field label="Horizon">
                            <select class={SELECT_CLS} onChange={(e) => setYears(Number(e.currentTarget.value))}>
                                <For each={[5, 10, 15, 20, 25, 30]}>
                                    {(y) => (
                                        <option value={y} selected={y === years()}>
                                            {y} years
                                        </option>
                                    )}
                                </For>
                            </select>
                        </Field>
                        <Field label={`Returns vs your assumptions: ${delta() > 0 ? "+" : ""}${pct(delta())}`}>
                            <input
                                type="range"
                                min="-4"
                                max="4"
                                step="0.5"
                                value={delta()}
                                class="w-full accent-primary"
                                onInput={(e) => setDelta(Number(e.currentTarget.value))}
                            />
                        </Field>
                        <div class="space-y-1.5 text-sm">
                            <label class="flex items-center gap-2 font-medium">
                                <input
                                    type="checkbox"
                                    class="accent-primary"
                                    checked={real()}
                                    onChange={(e) => setReal(e.currentTarget.checked)}
                                />
                                Adjust for inflation
                            </label>
                            <Show when={real()}>
                                <Input type="number" min="0" max="30" step="any" value={infl()} onInput={(e) => setInfl(e.currentTarget.value)} />
                            </Show>
                        </div>
                    </CardContent>
                </Card>

                <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
                    <Metric title={`Projected in ${years()} years`} value={formatINR(toMinor(last().value))} />
                    <Metric title="You put in" value={formatINR(toMinor(last().invested))} />
                    <Metric title="Growth" value={formatINR(toMinor(last().value - last().invested))} tone="good" />
                    <Show when={real()}>
                        <Metric title="In today's money" value={formatINR(toMinor(last().real))} hint={`at ${pct(inflation())} inflation`} />
                    </Show>
                </div>

                <Card>
                    <CardHeader>
                        <CardTitle>Portfolio growth</CardTitle>
                    </CardHeader>
                    <CardContent>
                        <ChartCanvas config={chart} label="Projected portfolio value versus amount invested over time" class="h-80" />
                    </CardContent>
                </Card>

                <Card>
                    <CardHeader>
                        <CardTitle>By plan</CardTitle>
                    </CardHeader>
                    <CardContent>
                        <div class="grid grid-cols-[1fr_auto_auto] gap-x-6 gap-y-2 text-sm">
                            <span class="text-xs text-muted-foreground">Plan</span>
                            <span class="text-right text-xs text-muted-foreground">Invested</span>
                            <span class="text-right text-xs text-muted-foreground">Projected</span>
                            <For each={result().per_plan}>
                                {(p) => (
                                    <>
                                        <span class="break-words">{p.name}</span>
                                        <span class="text-right tabular-nums text-muted-foreground">{formatINR(toMinor(p.invested))}</span>
                                        <span class="text-right tabular-nums">{formatINR(toMinor(p.value))}</span>
                                    </>
                                )}
                            </For>
                        </div>
                    </CardContent>
                </Card>
            </div>
        </Show>
    );
}

/* ------------------------------ Shell + page ------------------------------ */

function Shell(props: { initial: PlanningData; }) {
    // Server state lives in one signal; mutations patch it from the API response.
    const [db, setDb] = createSignal<PlanningData>(props.initial);
    const location = useLocation();
    const navigate = useNavigate();

    const tab = () =>
        TABS.find((t) => t.href !== ROOT && location.pathname.startsWith(t.href))?.value ?? "holdings";

    // The handlers below throw on failure; each tab catches and toasts.
    const onSaveSettings = async (s: PlanSettings) => {
        const saved = await saveSettings(s);
        setDb((d) => ({ ...d, settings: saved }));
        toast.success("Income saved");
    };

    const onSavePlan = async (id: string | null, input: SipPlanInput) => {
        const saved = id ? await updatePlan(id, input) : await createPlan(input);
        setDb((d) => ({ ...d, plans: id ? d.plans.map((p) => (p.id === id ? saved : p)) : [...d.plans, saved] }));
        toast.success(id ? "Plan updated" : "Plan added");
    };

    const onDeletePlan = async (id: string) => {
        await deletePlan(id);
        setDb((d) => ({ ...d, plans: d.plans.filter((p) => p.id !== id) }));
        toast.success("Plan deleted");
    };

    const onSaveGoal = async (id: string | null, input: GoalInput) => {
        const saved = id ? await updateGoal(id, input) : await createGoal(input);
        setDb((d) => ({ ...d, goals: id ? d.goals.map((g) => (g.id === id ? saved : g)) : [...d.goals, saved] }));
        toast.success(id ? "Goal updated" : "Goal added");
    };

    const onDeleteGoal = async (id: string) => {
        await deleteGoal(id);
        setDb((d) => ({ ...d, goals: d.goals.filter((g) => g.id !== id) }));
        toast.success("Goal deleted");
    };

    return (
        <div class="pb-8 w-full space-y-6 p-4">
            <div>
                <h1 class="text-2xl font-semibold tracking-tight">Investments</h1>
                <p class="text-sm text-muted-foreground">What you hold, what you plan to invest, and where it leads.</p>
            </div>

            {/* Controlled by the URL: each trigger navigates, the route decides the active tab */}
            <Tabs value={tab()} class="w-full">
                <TabsList>
                    <For each={TABS}>
                        {(t) => (
                            <TabsTrigger value={t.value} onClick={() => navigate(t.href)}>
                                {t.label}
                            </TabsTrigger>
                        )}
                    </For>
                </TabsList>
                <TabsContent value="holdings" class="pt-4">
                    <HoldingsTab />
                </TabsContent>
                <TabsContent value="planning" class="pt-4">
                    <PlanningTab db={db()} onSaveSettings={onSaveSettings} onSavePlan={onSavePlan} onDeletePlan={onDeletePlan} />
                </TabsContent>
                <TabsContent value="goals" class="pt-4">
                    <GoalsTab db={db()} onSaveGoal={onSaveGoal} onDeleteGoal={onDeleteGoal} />
                </TabsContent>
                <TabsContent value="projection" class="pt-4">
                    <ProjectionTab db={db()} />
                </TabsContent>
            </Tabs>
        </div>
    );
}

export default function PlanningPage() {
    const initial = createMemo(() => fetchPlanning());

    return (
        <Errored
            fallback={(err, reset) => (
                <Card class="mx-auto max-w-6xl">
                    <CardHeader>
                        <CardTitle>Couldn't load your plan</CardTitle>
                        <CardDescription>{errMsg(err)}</CardDescription>
                    </CardHeader>
                    <CardContent>
                        <Button variant="outline" onClick={reset}>
                            Try again
                        </Button>
                    </CardContent>
                </Card>
            )}
        >
            <Loading
                fallback={
                    <div class="w-full space-y-4 p-4">
                        <Skeleton class="h-10 w-72" />
                        <Skeleton class="h-96" />
                    </div>
                }
            >
                <Shell initial={initial()} />
            </Loading>
        </Errored>
    );
}
