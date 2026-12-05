/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { createMemo, createSignal, For, isPending, Loading, Show } from "solid-js";
import { useLocation, useNavigate } from "@solidjs/router";
import { PlusIcon } from "@lucide/solid";
import { toast } from "solid-sonner";
import { Button } from "../components/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "../components/card";
import { ChartCanvas, cssVar } from "../components/chart";
import {
    Boundary,
    Field,
    FormFooter,
    Metric,
    palette,
    RowActions,
} from "../components/finance-ui";
import { Input } from "../components/input";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "../components/tabs";
import { fetchDashboard, fetchMonths, type DashboardData, type MonthInfo } from "../finance";
import {
    createFund,
    daysLeftInMonth,
    deleteFund,
    fetchFunds,
    fundRows,
    updateFund,
    type Fund,
    type FundInput,
    type FundRow,
} from "../funds";
import { fetchPlanning } from "../planning";
import { Ledger } from "./ledger";
import {
    currentMonth,
    formatINR,
    monthLabel,
    errMsg,
    pct,
    num,
    toMinor,
} from "../utils";

/* ------------------------------ Tabs / routing ------------------------------ */

// One URL per tab. Router entry: { path: "/funds/:tab?", component: lazy(() => import("./pages/funds")) }
const ROOT = "/funds";
const TABS = [
    { value: "funds", label: "Funds", href: ROOT },
    { value: "allocation", label: "Allocation", href: `${ROOT}/allocation` },
    { value: "ledger", label: "Ledger", href: `${ROOT}/ledger` },
] as const;

const MONTH_SELECT_CLS =
    "h-9 rounded-md border border-input bg-background px-3 text-sm shadow-xs outline-none focus-visible:ring-2 focus-visible:ring-ring";

/* ------------------------------ Month select ------------------------------ */

function MonthSelect(props: { value: string; onChange: (month: string) => void; }) {
    // A failed /api/months must not break the picker: fall back to just the selected month.
    const months = createMemo(() => fetchMonths().catch(() => [] as MonthInfo[]));
    const options = () =>
        [...new Set<string>([currentMonth(), props.value, ...months().map((m) => m.month)])].sort().reverse();

    return (
        <select aria-label="Select month" class={MONTH_SELECT_CLS} onChange={(e) => props.onChange(e.currentTarget.value)}>
            <For each={options()}>
                {(m) => (
                    <option value={m} selected={m === props.value}>
                        {monthLabel(m)}
                    </option>
                )}
            </For>
        </select>
    );
}

/* ------------------------------ Tab: Funds (day to day) ------------------------------ */

function FundRowView(props: { row: FundRow; daysLeft: number | null; }) {
    const over = () => props.row.remaining_minor < 0;
    const used = () => props.row.used_pct ?? 0;
    const barClass = () => (used() > 100 ? "bg-destructive" : used() >= 85 ? "bg-chart-3" : "bg-primary");
    const perDay = () =>
        props.daysLeft === null ? null : Math.round(Math.max(0, props.row.remaining_minor) / props.daysLeft);

    return (
        <div class="space-y-2 border-b border-border/60 py-4 first:pt-0 last:border-b-0 last:pb-0">
            <div class="flex items-start justify-between gap-4">
                <div class="min-w-0">
                    <div class="font-medium break-words">{props.row.fund.name}</div>
                    <div class="mt-1 flex flex-wrap gap-1.5 text-[11px] text-muted-foreground">
                        <For each={props.row.fund.categories}>
                            {(c) => <span class="rounded bg-muted px-1.5 py-0.5">{c}</span>}
                        </For>
                    </div>
                </div>
                <div class="shrink-0 text-right">
                    <div class={`font-medium tabular-nums ${over() ? "text-destructive" : ""}`}>
                        {over() ? "−" : ""}
                        {formatINR(Math.abs(props.row.remaining_minor))}
                    </div>
                    <div class="text-xs text-muted-foreground">{over() ? "over budget" : "left"}</div>
                </div>
            </div>

            <Show when={props.row.used_pct !== null}>
                <div class="h-2 rounded-full bg-muted">
                    <div class={`h-full rounded-full ${barClass()}`} style={{ width: `${Math.min(100, used())}%` }} />
                </div>
            </Show>

            <div class="flex flex-wrap justify-between gap-x-4 text-xs text-muted-foreground">
                <span>
                    {formatINR(props.row.spent_minor)} of {formatINR(props.row.fund.monthly_minor)}
                    <Show when={props.row.used_pct !== null}> · {pct(used())}</Show>
                </span>
                <Show when={perDay() !== null && !over()}>
                    <span>about {formatINR(perDay() ?? 0)}/day for the rest of the month</span>
                </Show>
            </div>
        </div>
    );
}

function FundsTab(props: { funds: Fund[]; dash: DashboardData; }) {
    const view = createMemo(() => fundRows(props.funds, props.dash.by_category));
    const allocated = () => props.funds.reduce((s, f) => s + f.monthly_minor, 0);
    const daysLeft = () => daysLeftInMonth(props.dash.month);
    // Overspending in one fund does not shrink what the others have left
    const left = () => view().rows.reduce((s, r) => s + Math.max(0, r.remaining_minor), 0);
    const safePerDay = () => {
        const d = daysLeft();
        return d === null ? null : Math.round(left() / d);
    };

    return (
        <div class="space-y-6">
            <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
                <Metric title="Allocated" value={formatINR(allocated())} hint={`${props.funds.length} funds`} />
                <Metric
                    title="Spent"
                    value={formatINR(props.dash.totals.expense_minor)}
                    hint={`${props.dash.totals.transaction_count} transactions`}
                />
                <Metric title="Left in funds" value={formatINR(left())} />
                <Show
                    when={safePerDay() !== null}
                    fallback={
                        <Metric
                            title="Unfunded spending"
                            value={formatINR(view().unfunded_minor)}
                            tone={view().unfunded_minor > 0 ? "bad" : undefined}
                        />
                    }
                >
                    <Metric
                        title="Safe to spend per day"
                        value={formatINR(safePerDay() ?? 0)}
                        hint={`${daysLeft()} days left including today`}
                    />
                </Show>
            </div>

            <Card>
                <CardHeader>
                    <CardTitle>Funds</CardTitle>
                    <CardDescription>What each fund has left for {monthLabel(props.dash.month)}</CardDescription>
                </CardHeader>
                <CardContent>
                    <Show
                        when={view().rows.length > 0}
                        fallback={<p class="text-sm text-muted-foreground">No funds yet. Create some on the Allocation tab.</p>}
                    >
                        <For each={view().rows}>{(r) => <FundRowView row={r} daysLeft={daysLeft()} />}</For>
                    </Show>
                </CardContent>
            </Card>

            <Show when={view().unfunded.length > 0}>
                <Card>
                    <CardHeader>
                        <CardTitle>Not in any fund</CardTitle>
                        <CardDescription>
                            {formatINR(view().unfunded_minor)} spent in categories no fund claims. Add them to a fund on the Allocation tab.
                        </CardDescription>
                    </CardHeader>
                    <CardContent class="flex flex-wrap gap-2 text-sm">
                        <For each={view().unfunded}>
                            {(c) => (
                                <span class="rounded-md bg-muted px-2 py-1">
                                    {c.category} <span class="tabular-nums text-muted-foreground">{formatINR(c.amount_minor)}</span>
                                </span>
                            )}
                        </For>
                    </CardContent>
                </Card>
            </Show>
        </div>
    );
}

/* ------------------------------ Fund form ------------------------------ */

const parseCats = (s: string) => [...new Set(s.split(",").map((x) => x.trim()).filter(Boolean))];

/** Tap-to-toggle suggestions from this month's ledger categories */
function CategoryChips(props: { selected: string[]; onToggle: (category: string) => void; }) {
    const known = createMemo(() =>
        fetchDashboard(currentMonth())
            .then((d) => d.by_category.map((c) => c.category))
            .catch(() => [] as string[]),
    );
    const all = () => [...new Set([...known(), ...props.selected])];

    return (
        <div class="flex flex-wrap gap-1.5 pt-1">
            <For each={all()}>
                {(c) => (
                    <button
                        type="button"
                        class={`rounded-full border px-2.5 py-0.5 text-xs ${props.selected.includes(c)
                            ? "border-primary bg-primary text-primary-foreground"
                            : "border-border text-muted-foreground hover:bg-muted"
                            }`}
                        onClick={() => props.onToggle(c)}
                    >
                        {c}
                    </button>
                )}
            </For>
        </div>
    );
}

function FundForm(props: { initial?: Fund; onSave: (i: FundInput) => Promise<void>; onCancel: () => void; }) {
    const [name, setName] = createSignal(props.initial?.name ?? "");
    const [monthly, setMonthly] = createSignal(props.initial ? String(props.initial.monthly_minor / 100) : "");
    const [cats, setCats] = createSignal((props.initial?.categories ?? []).join(", "));
    const [error, setError] = createSignal("");
    const [saving, setSaving] = createSignal(false);

    const toggle = (c: string) => {
        const list = parseCats(cats());
        setCats((list.includes(c) ? list.filter((x) => x !== c) : [...list, c]).join(", "));
    };

    async function submit(e: SubmitEvent) {
        e.preventDefault();
        const m = num(monthly());
        if (!name().trim()) return setError("Give the fund a name.");
        if (!Number.isFinite(m) || m < 0) return setError("Monthly amount must be a non-negative number.");

        setError("");
        setSaving(true);
        try {
            await props.onSave({ name: name().trim(), monthly_minor: toMinor(m), categories: parseCats(cats()) });
        } catch (err) {
            setError(errMsg(err));
        } finally {
            setSaving(false);
        }
    }

    return (
        <Card>
            <CardHeader>
                <CardTitle>{props.initial ? "Edit fund" : "New fund"}</CardTitle>
            </CardHeader>
            <CardContent>
                <form class="grid gap-4 sm:grid-cols-2" onSubmit={submit}>
                    <Field label="Name">
                        <Input value={name()} onInput={(e) => setName(e.currentTarget.value)} placeholder="e.g. Food & groceries" />
                    </Field>
                    <Field label="Monthly amount (₹)">
                        <Input type="number" min="0" step="any" value={monthly()} onInput={(e) => setMonthly(e.currentTarget.value)} />
                    </Field>
                    <Field
                        label="Ledger categories"
                        class="sm:col-span-2"
                        hint="Comma separated. Spending in these categories draws from this fund; a category counts toward the first fund that lists it."
                    >
                        <Input value={cats()} onInput={(e) => setCats(e.currentTarget.value)} placeholder="Food, Groceries" />
                        <Loading>
                            <CategoryChips selected={parseCats(cats())} onToggle={toggle} />
                        </Loading>
                    </Field>
                    <div class="sm:col-span-2">
                        <FormFooter error={error()} saving={saving()} onCancel={props.onCancel} />
                    </div>
                </form>
            </CardContent>
        </Card>
    );
}

/* ------------------------------ Tab: Allocation ------------------------------ */

function AllocationTab(props: {
    funds: Fund[];
    income_minor: number;
    onSaveFund: (id: string | null, i: FundInput) => Promise<void>;
    onDeleteFund: (id: string) => Promise<void>;
}) {
    // `{ fund }` = editing, `{}` = adding, null = closed
    const [form, setForm] = createSignal<{ fund?: Fund; } | null>(null);
    // Every open creates a new object, so <For> re-creates the form (fresh initial values).
    const formItems = () => {
        const s = form();
        return s ? [s] : [];
    };

    const allocated = () => props.funds.reduce((s, f) => s + f.monthly_minor, 0);
    const unallocated = () => props.income_minor - allocated();
    const share = (minor: number) => (props.income_minor > 0 ? (minor / props.income_minor) * 100 : 0);

    const doughnut = () => {
        const colors = palette();
        const labels = props.funds.map((f) => f.name);
        const data = props.funds.map((f) => f.monthly_minor / 100);
        const bg = props.funds.map((_, i) => colors[i % colors.length]!);
        if (unallocated() > 0) {
            labels.push("Unallocated");
            data.push(unallocated() / 100);
            bg.push(cssVar("--accent", "#45475a"));
        }
        return {
            type: "doughnut" as const,
            data: { labels, datasets: [{ data, backgroundColor: bg, borderWidth: 0 }] },
            options: {
                responsive: true,
                maintainAspectRatio: false,
                cutout: "65%",
                plugins: {
                    legend: { display: false },
                    tooltip: { callbacks: { label: (ctx: any) => `${ctx.label}: ${formatINR(toMinor(ctx.parsed))}` } },
                },
            },
        };
    };

    async function remove(f: Fund) {
        if (!window.confirm(`Delete “${f.name}”?`)) return;
        try {
            await props.onDeleteFund(f.id);
        } catch (e) {
            toast.error(errMsg(e));
        }
    }

    return (
        <div class="space-y-6">
            <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
                <Metric title="Monthly income" value={formatINR(props.income_minor)} hint="Edit it on Investments > Planning" />
                <Metric title="Allocated" value={formatINR(allocated())} hint={`${pct(share(allocated()))} of income`} />
                <Metric
                    title={unallocated() >= 0 ? "Unallocated" : "Over-allocated by"}
                    value={formatINR(Math.abs(unallocated()))}
                    tone={unallocated() >= 0 ? "good" : "bad"}
                />
                <Metric title="Funds" value={String(props.funds.length)} />
            </div>

            <Show when={props.funds.length > 0}>
                <Card>
                    <CardHeader>
                        <CardTitle>Where your income goes</CardTitle>
                    </CardHeader>
                    <CardContent>
                        <div class="grid items-center gap-4 sm:grid-cols-2">
                            <ChartCanvas config={doughnut} label="Income allocation across funds" class="h-52" />
                            <ul class="space-y-2 text-sm">
                                <For each={props.funds}>
                                    {(f, i) => (
                                        <li class="flex items-center justify-between gap-3">
                                            <span class="flex min-w-0 items-center gap-2">
                                                <span class="size-2.5 shrink-0 rounded-full" style={{ "background-color": palette()[i() % 8] }} />
                                                <span class="break-words">{f.name}</span>
                                            </span>
                                            <span class="shrink-0 tabular-nums text-muted-foreground">
                                                {formatINR(f.monthly_minor)} · {pct(share(f.monthly_minor))}
                                            </span>
                                        </li>
                                    )}
                                </For>
                            </ul>
                        </div>
                    </CardContent>
                </Card>
            </Show>

            <For each={formItems()}>
                {(s) => (
                    <FundForm
                        initial={s.fund}
                        onCancel={() => setForm(null)}
                        onSave={async (input) => {
                            await props.onSaveFund(s.fund?.id ?? null, input);
                            setForm(null);
                        }}
                    />
                )}
            </For>

            <Card>
                <CardHeader>
                    <div class="flex items-center justify-between gap-3">
                        <div>
                            <CardTitle>Funds</CardTitle>
                            <CardDescription>The monthly amount applies to every month</CardDescription>
                        </div>
                        <Button size="sm" onClick={() => setForm({})}>
                            <PlusIcon /> Add fund
                        </Button>
                    </div>
                </CardHeader>
                <CardContent>
                    <Show when={props.funds.length > 0} fallback={<p class="text-sm text-muted-foreground">No funds yet.</p>}>
                        <For each={props.funds}>
                            {(f) => (
                                <div class="flex items-start justify-between gap-4 border-b border-border/60 py-3 last:border-b-0">
                                    <div class="min-w-0 space-y-1">
                                        <div class="font-medium break-words">{f.name}</div>
                                        <div class="text-xs text-muted-foreground">
                                            {formatINR(f.monthly_minor)}/month · {pct(share(f.monthly_minor))} of income
                                        </div>
                                        <div class="flex flex-wrap gap-1.5 text-[11px] text-muted-foreground">
                                            <Show
                                                when={f.categories.length > 0}
                                                fallback={<span>No categories (a reserve; nothing is drawn from it)</span>}
                                            >
                                                <For each={f.categories}>
                                                    {(c) => <span class="rounded bg-muted px-1.5 py-0.5">{c}</span>}
                                                </For>
                                            </Show>
                                        </div>
                                    </div>
                                    <RowActions label={f.name} onEdit={() => setForm({ fund: f })} onDelete={() => remove(f)} />
                                </div>
                            )}
                        </For>
                    </Show>
                </CardContent>
            </Card>
        </div>
    );
}

/* ------------------------------ Tab: Ledger ------------------------------ */

function LedgerTab(props: { dash: DashboardData; }) {
    // Keyed to the loaded dashboard's month so the list and the count never disagree.
    // Assumes the extracted component takes { month: string; total: number }.
    return <Ledger month={props.dash.month} total={props.dash.totals.transaction_count} />;
}

/* ------------------------------ Shell + page ------------------------------ */

function Shell(props: { initial: { funds: Fund[]; income_minor: number; }; }) {
    // Server state lives in one signal; mutations patch it from the API response.
    const [funds, setFunds] = createSignal<Fund[]>(props.initial.funds);
    const [month, setMonth] = createSignal(currentMonth());
    const location = useLocation();
    const navigate = useNavigate();

    // Spending for the selected month; shared by the Funds and Ledger tabs.
    const dash = createMemo(() => fetchDashboard(month()));
    const refreshing = () => isPending(() => dash());

    const tab = () =>
        TABS.find((t) => t.href !== ROOT && location.pathname.startsWith(t.href))?.value ?? "funds";

    // The handlers below throw on failure; the form / list catches and shows it.
    const onSaveFund = async (id: string | null, input: FundInput) => {
        const saved = id ? await updateFund(id, input) : await createFund(input);
        setFunds((list) => (id ? list.map((f) => (f.id === id ? saved : f)) : [...list, saved]));
        toast.success(id ? "Fund updated" : "Fund added");
    };

    const onDeleteFund = async (id: string) => {
        await deleteFund(id);
        setFunds((list) => list.filter((f) => f.id !== id));
        toast.success("Fund deleted");
    };

    return (
        <div class="pb-8 w-full space-y-6 p-4">
            <div class="flex flex-wrap items-center justify-between gap-3">
                <div>
                    <h1 class="text-2xl font-semibold tracking-tight">Funds</h1>
                    <p class="text-sm text-muted-foreground">
                        Split your income into funds and see what is left day to day.
                        <Show when={tab() !== "allocation" && refreshing()}> · updating…</Show>
                    </p>
                </div>
                <Show when={tab() !== "allocation"}>
                    <Loading fallback={<select disabled aria-label="Select month" class={`${MONTH_SELECT_CLS} opacity-60`}><option>{monthLabel(month())}</option></select>}>
                        <MonthSelect value={month()} onChange={setMonth} />
                    </Loading>
                </Show>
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
                <TabsContent value="funds" class="pt-4">
                    <div class={refreshing() ? "opacity-60 transition-opacity" : "transition-opacity"}>
                        <Boundary>
                            <FundsTab funds={funds()} dash={dash()} />
                        </Boundary>
                    </div>
                </TabsContent>
                <TabsContent value="allocation" class="pt-4">
                    <AllocationTab
                        funds={funds()}
                        income_minor={props.initial.income_minor}
                        onSaveFund={onSaveFund}
                        onDeleteFund={onDeleteFund}
                    />
                </TabsContent>
                <TabsContent value="ledger" class="pt-4">
                    <div class={refreshing() ? "opacity-60 transition-opacity" : "transition-opacity"}>
                        <Boundary>
                            <LedgerTab dash={dash()} />
                        </Boundary>
                    </div>
                </TabsContent>
            </Tabs>
        </div>
    );
}

export default function FundsPage() {
    // Income comes from Investments > Planning so there is one source of truth for it.
    const initial = createMemo(async () => {
        const [data, planning] = await Promise.all([fetchFunds(), fetchPlanning()]);
        return { funds: data.funds, income_minor: planning.settings.monthly_income_minor };
    });

    return (
        <Boundary>
            <Shell initial={initial()} />
        </Boundary>
    );
}
