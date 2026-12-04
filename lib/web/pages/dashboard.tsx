/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import {
    createEffect,
    createMemo,
    createSignal,
    Errored,
    For,
    isPending,
    Loading,
    onCleanup,
    onSettled,
    Show,
} from "solid-js";
import { Button } from "../components/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "../components/card";
import { ChartCanvas, cssVar } from "../components/chart";
import { Skeleton } from "../components/skeleton";
import {
    fetchDashboard,
    fetchMonths,
    fetchTransactions,
    type DashboardData,
    type MonthInfo,
    type Transaction,
} from "../finance";
import {
    Select,
    SelectContent,
    SelectGroup,
    SelectItem,
    SelectTrigger,
    SelectValue
} from "../components/select";
import {
    Fragment,
    formatINR,
    currentMonth,
    dayKey,
    dayLabel,
    formatINRCompact,
    monthLabel,
    pctChange,
    timeLabel,
} from "../utils";

const INCOME = "#16a34a";
const EXPENSE = "#ef4444";
const PALETTE = [
    "#6366f1", "#f59e0b", "#06b6d4", "#a855f7", "#ec4899",
    "#84cc16", "#f97316", "#64748b", "#14b8a6", "#e11d48",
];

function axisColors() {
    return {
        text: cssVar("--muted-foreground", "#71717a"),
        grid: cssVar("--border", "#e4e4e7"),
    };
}

function MonthPicker(props: {
    value: string;
    onChange: (month: string) => void;
}) {
    // If /api/months fails, fall back to the selected month and current month.
    const months = createMemo(() => fetchMonths().catch(() => [] as MonthInfo[]));

    type MonthOption = {
        label: string;
        value: string;
    };

    const options = createMemo<MonthOption[]>(() => {
        const values = new Set<string>([
            currentMonth(),
            props.value,
            ...months().map((month) => month.month),
        ]);

        return [...values]
            .sort()
            .reverse()
            .map((value) => ({
                value,
                label: monthLabel(value),
            }));
    });

    const selectedOption = createMemo(
        () => options().find((option) => option.value === props.value) ?? null
    );

    return (
        <Select<MonthOption, false>
            multiple={false}
            value={selectedOption()}
            onValueChange={(option: MonthOption | null) => {
                if (option) props.onChange(option.value);
            }}
            itemToLabel={(option) => option.label}
            itemToValue={(option) => option.value}
        >
            <SelectTrigger aria-label="Select month">
                <SelectValue />
            </SelectTrigger>
            <SelectContent>
                <SelectGroup>
                    <For each={options()}>
                        {(option) => (
                            <SelectItem value={option} label={option.label}>
                                {option.label}
                            </SelectItem>
                        )}
                    </For>
                </SelectGroup>
            </SelectContent>
        </Select>
    );
}

function Stat(props: {
    title: string;
    value: string;
    /** % change vs previous month; null = no baseline. Omit to hide. */
    delta?: number | null;
    /** Is an increase good news? (income: yes, expenses: no) */
    upIsGood?: boolean;
    hint?: string;
}) {
    const deltaClass = () => {
        const d = props.delta;
        if (d === null || d === undefined || d === 0) return "text-muted-foreground";
        return d > 0 === (props.upIsGood ?? true) ? "text-emerald-600" : "text-red-600";
    };

    return (
        <Card>
            <CardHeader>
                <CardDescription>{props.title}</CardDescription>
                <CardTitle class="text-2xl tabular-nums">{props.value}</CardTitle>
            </CardHeader>
            <CardContent class="text-xs">
                <Show when={props.delta !== undefined}>
                    <span class={deltaClass()}>
                        {props.delta === null || props.delta === undefined
                            ? "No data last month"
                            : `${props.delta >= 0 ? "↑" : "↓"} ${Math.abs(props.delta).toFixed(1)}% vs last month`}
                    </span>
                </Show>
                <Show when={props.hint}>
                    <span class="text-muted-foreground">{props.hint}</span>
                </Show>
            </CardContent>
        </Card>
    );
}

type DayHeader = { header: string; };
type Row = Transaction | DayHeader;
const asHeader = (r: Row): DayHeader | undefined => ("header" in r ? r : undefined);

function TxRow(props: { tx: Transaction; }) {
    const isIncome = () => props.tx.direction === "income";
    return (
        <div class="flex items-start justify-between gap-4 border-b border-border/60 px-1 py-3 last:border-b-0">
            <div class="min-w-0 space-y-1">
                <div class="font-medium break-words">{props.tx.merchant}</div>
                <Show when={props.tx.description}>
                    <div class="text-xs text-muted-foreground break-words">{props.tx.description}</div>
                </Show>
                <div class="flex flex-wrap items-center gap-1.5 text-[11px] text-muted-foreground">
                    <span>{timeLabel(props.tx.occurred_at)}</span>
                    <span class="rounded bg-muted px-1.5 py-0.5">{props.tx.method}</span>
                    <Show when={props.tx.category}>
                        <span class="rounded bg-muted px-1.5 py-0.5">{props.tx.category}</span>
                    </Show>
                    <For each={props.tx.tags}>
                        {(tag) => <span class="rounded border border-border px-1.5 py-0.5">#{tag}</span>}
                    </For>
                </div>
            </div>
            <div
                class={`shrink-0 font-medium tabular-nums ${isIncome() ? "text-emerald-600" : ""}`}
            >
                {isIncome() ? "+" : "−"}
                {formatINR(props.tx.amount_minor)}
            </div>
        </div>
    );
}

function Ledger(props: { month: string; total: number; }) {
    const [items, setItems] = createSignal<Transaction[]>([]);
    const [loading, setLoading] = createSignal(false);
    const [done, setDone] = createSignal(false);
    const [error, setError] = createSignal<string | null>(null);

    // Control flow lives in plain variables: Solid 2.0 batches signal writes, so a
    // signal read right after its setter would still return the old value.
    let epoch = 0;
    let busy = false;
    let finished = false;
    let cursor: string | null = null;
    let sentinel!: HTMLDivElement;
    let observer: IntersectionObserver | undefined;

    const rearm = () =>
        // Re-observe so the callback fires again if the sentinel is still on screen
        // (short pages would otherwise never trigger the next load).
        requestAnimationFrame(() => {
            observer?.unobserve(sentinel);
            observer?.observe(sentinel);
        });

    async function loadMore() {
        if (busy || finished) return;
        const mine = epoch;
        busy = true;
        setLoading(true);
        setError(null);
        try {
            const page = await fetchTransactions(props.month, cursor);
            if (mine !== epoch) return; // month changed while in flight
            setItems((prev) => [...prev, ...page.items]);
            cursor = page.next_cursor;
            finished = page.next_cursor === null;
            setDone(finished);
            busy = false;
            setLoading(false);
            rearm();
        } catch (e) {
            if (mine !== epoch) return;
            busy = false;
            setLoading(false);
            setError(e instanceof Error ? e.message : "Failed to load transactions");
        }
    }

    // Reset + load the first page whenever the month changes.
    createEffect(
        () => props.month,
        () => {
            epoch++;
            busy = false;
            finished = false;
            cursor = null;
            setItems([]);
            setDone(false);
            setError(null);
            void loadMore();
        },
    );

    onSettled(() => {
        observer = new IntersectionObserver(
            (entries) => {
                if (entries.some((e) => e.isIntersecting) && !error()) void loadMore();
            },
            { rootMargin: "600px 0px" },
        );
        observer.observe(sentinel);
    });
    onCleanup(() => observer?.disconnect());

    // Flat list: stable Transaction objects + lightweight day headers, so appending a
    // page does not re-create rows that are already in the DOM.
    const rows = createMemo<Row[]>(() => {
        const out: Row[] = [];
        let last = "";
        for (const tx of items()) {
            const k = dayKey(tx.occurred_at);
            if (k !== last) {
                out.push({ header: dayLabel(tx.occurred_at) });
                last = k;
            }
            out.push(tx);
        }
        return out;
    });

    return (
        <Card>
            <CardHeader>
                <CardTitle>Transactions</CardTitle>
                <CardDescription>
                    {items().length} of {props.total} loaded · scroll to load more
                </CardDescription>
            </CardHeader>
            <CardContent>
                <For each={rows()}>
                    {(row) => (
                        <Show when={asHeader(row)} fallback={<TxRow tx={row as Transaction} />}>
                            {(h) => (
                                <div class="pt-4 pb-1 text-xs font-semibold uppercase tracking-wide text-muted-foreground">
                                    {h().header}
                                </div>
                            )}
                        </Show>
                    )}
                </For>

                <div ref={sentinel} class="py-4 text-center text-sm text-muted-foreground">
                    <Show when={loading()}>
                        <span>Loading…</span>
                    </Show>
                    <Show when={error()}>
                        <div class="flex flex-col items-center gap-2">
                            <span class="text-red-600">{error()}</span>
                            <Button variant="outline" size="sm" onClick={() => void loadMore()}>
                                Retry
                            </Button>
                        </div>
                    </Show>
                    <Show when={done() && !loading() && !error()}>
                        <span>
                            {items().length === 0 ? "No transactions this month." : "End of month."}
                        </span>
                    </Show>
                </div>
            </CardContent>
        </Card>
    );
}

function Body(props: { data: DashboardData; }) {
    const totals = () => props.data.totals;

    const cashflow = () => {
        const c = axisColors();
        const daily = props.data.daily;
        return {
            type: "bar" as const,
            data: {
                labels: daily.map((d) => String(Number(d.date.slice(8, 10)))),
                datasets: [
                    {
                        label: "Income",
                        data: daily.map((d) => d.income_minor / 100),
                        backgroundColor: INCOME,
                        borderRadius: 3,
                    },
                    {
                        label: "Expenses",
                        data: daily.map((d) => d.expense_minor / 100),
                        backgroundColor: EXPENSE,
                        borderRadius: 3,
                    },
                ],
            },
            options: {
                responsive: true,
                maintainAspectRatio: false,
                interaction: { mode: "index" as const, intersect: false },
                plugins: {
                    legend: { position: "bottom" as const, labels: { color: c.text } },
                    tooltip: {
                        callbacks: {
                            title: (items: any[]) => dayLabel(daily[items[0].dataIndex]!.date + "T00:00:00"),
                            label: (ctx: any) => `${ctx.dataset.label}: ${formatINR(Math.round(ctx.parsed.y * 100))}`,
                        },
                    },
                },
                scales: {
                    x: { grid: { display: false }, ticks: { color: c.text } },
                    y: {
                        beginAtZero: true,
                        grid: { color: c.grid },
                        ticks: { color: c.text, callback: (v: any) => formatINRCompact(Number(v)) },
                    },
                },
            },
        };
    };

    const categoryTotal = () => props.data.by_category.reduce((s, c) => s + c.amount_minor, 0);

    const categories = () => ({
        type: "doughnut" as const,
        data: {
            labels: props.data.by_category.map((c) => c.category),
            datasets: [
                {
                    data: props.data.by_category.map((c) => c.amount_minor / 100),
                    backgroundColor: props.data.by_category.map((_, i) => PALETTE[i % PALETTE.length]),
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
                tooltip: {
                    callbacks: {
                        label: (ctx: any) => `${ctx.label}: ${formatINR(Math.round(ctx.parsed * 100))}`,
                    },
                },
            },
        },
    });

    const methods = () => {
        const c = axisColors();
        return {
            type: "bar" as const,
            data: {
                labels: props.data.by_method.map((m) => m.method),
                datasets: [
                    {
                        label: "Spent",
                        data: props.data.by_method.map((m) => m.amount_minor / 100),
                        backgroundColor: PALETTE[0],
                        borderRadius: 3,
                    },
                ],
            },
            options: {
                indexAxis: "y" as const,
                responsive: true,
                maintainAspectRatio: false,
                plugins: {
                    legend: { display: false },
                    tooltip: {
                        callbacks: {
                            label: (ctx: any) => formatINR(Math.round(ctx.parsed.x * 100)),
                        },
                    },
                },
                scales: {
                    x: {
                        beginAtZero: true,
                        grid: { color: c.grid },
                        ticks: { color: c.text, callback: (v: any) => formatINRCompact(Number(v)) },
                    },
                    y: { grid: { display: false }, ticks: { color: c.text } },
                },
            },
        };
    };

    const merchantMax = () => Math.max(1, ...props.data.by_merchant.map((m) => m.amount_minor));

    return (
        <Fragment>
            <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
                <Stat
                    title="Income"
                    value={formatINR(totals().income_minor)}
                    delta={pctChange(totals().income_minor, totals().prev.income_minor)}
                    upIsGood
                />
                <Stat
                    title="Expenses"
                    value={formatINR(totals().expense_minor)}
                    delta={pctChange(totals().expense_minor, totals().prev.expense_minor)}
                    upIsGood={false}
                />
                <Stat
                    title="Net"
                    value={formatINR(totals().net_minor)}
                    hint={totals().net_minor >= 0 ? "Saved this month" : "Overspent this month"}
                />
                <Stat title="Transactions" value={String(totals().transaction_count)} hint="All sources combined" />
            </div>

            <Card>
                <CardHeader>
                    <CardTitle>Daily cash flow</CardTitle>
                    <CardDescription>Income and expenses per day</CardDescription>
                </CardHeader>
                <CardContent>
                    <ChartCanvas config={cashflow} label="Daily income and expenses bar chart" class="h-72" />
                </CardContent>
            </Card>

            <div class="grid gap-4 lg:grid-cols-2">
                <Card>
                    <CardHeader>
                        <CardTitle>Spending by category</CardTitle>
                    </CardHeader>
                    <CardContent>
                        <Show
                            when={props.data.by_category.length > 0}
                            fallback={<p class="text-sm text-muted-foreground">No expenses this month.</p>}
                        >
                            <div class="grid items-center gap-4 sm:grid-cols-2">
                                <ChartCanvas config={categories} label="Spending by category doughnut chart" class="h-56" />
                                <ul class="max-h-56 space-y-2 overflow-y-auto pr-1 text-sm">
                                    <For each={props.data.by_category}>
                                        {(c, i) => (
                                            <li class="flex items-center justify-between gap-3">
                                                <span class="flex min-w-0 items-center gap-2">
                                                    <span
                                                        class="size-2.5 shrink-0 rounded-full"
                                                        style={{ "background-color": PALETTE[i() % PALETTE.length] }}
                                                    />
                                                    <span class="break-words">{c.category}</span>
                                                </span>
                                                <span class="shrink-0 tabular-nums text-muted-foreground">
                                                    {formatINR(c.amount_minor)} ·{" "}
                                                    {((c.amount_minor / Math.max(1, categoryTotal())) * 100).toFixed(0)}%
                                                </span>
                                            </li>
                                        )}
                                    </For>
                                </ul>
                            </div>
                        </Show>
                    </CardContent>
                </Card>

                <Card>
                    <CardHeader>
                        <CardTitle>Spending by method</CardTitle>
                    </CardHeader>
                    <CardContent>
                        <Show
                            when={props.data.by_method.length > 0}
                            fallback={<p class="text-sm text-muted-foreground">No expenses this month.</p>}
                        >
                            <ChartCanvas config={methods} label="Spending by payment method bar chart" class="h-56" />
                        </Show>
                    </CardContent>
                </Card>
            </div>

            <Card>
                <CardHeader>
                    <CardTitle>Merchants</CardTitle>
                    <CardDescription>Where the money went, highest first</CardDescription>
                </CardHeader>
                <CardContent>
                    <Show
                        when={props.data.by_merchant.length > 0}
                        fallback={<p class="text-sm text-muted-foreground">No expenses this month.</p>}
                    >
                        <ul class="grid max-h-96 gap-x-8 gap-y-3 overflow-y-auto pr-1 sm:grid-cols-2">
                            <For each={props.data.by_merchant}>
                                {(m) => (
                                    <li class="space-y-1 text-sm">
                                        <div class="flex justify-between gap-3">
                                            <span class="break-words">
                                                {m.merchant}
                                                <span class="text-xs text-muted-foreground"> ×{m.count}</span>
                                            </span>
                                            <span class="shrink-0 tabular-nums">{formatINR(m.amount_minor)}</span>
                                        </div>
                                        <div class="h-1.5 rounded-full bg-muted">
                                            <div
                                                class="h-full rounded-full"
                                                style={{
                                                    width: `${(m.amount_minor / merchantMax()) * 100}%`,
                                                    "background-color": PALETTE[0],
                                                }}
                                            />
                                        </div>
                                    </li>
                                )}
                            </For>
                        </ul>
                    </Show>
                </CardContent>
            </Card>

            {/* Keyed to the loaded dashboard's month so list and aggregates never disagree */}
            <Ledger month={props.data.month} total={totals().transaction_count} />
        </Fragment>
    );
}

function DashboardSkeleton() {
    return (
        <Fragment>
            <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
                <For each={[0, 1, 2, 3]}>{() => <Skeleton class="h-28" />}</For>
            </div>
            <Skeleton class="h-96" />
            <div class="grid gap-4 lg:grid-cols-2">
                <Skeleton class="h-72" />
                <Skeleton class="h-72" />
            </div>
        </Fragment>
    );
}

export default function Dashboard() {
    const [month, setMonth] = createSignal(currentMonth());
    const data = createMemo(() => fetchDashboard(month()));
    // True while a *new* month is loading and the previous one is still on screen.
    const refreshing = () => isPending(() => data());

    return (
        <div class="w-full space-y-6 pb-8 p-4">
            <div class="flex flex-wrap items-center justify-between gap-3">
                <div>
                    <h1 class="text-2xl font-semibold tracking-tight">Dashboard</h1>
                    <p class="text-sm text-muted-foreground">
                        {monthLabel(month())}
                        <Show when={refreshing()}>
                            <span> · updating…</span>
                        </Show>
                    </p>
                </div>
                <Loading
                    fallback={
                        <select
                            disabled
                            aria-label="Select month"
                            class="h-9 rounded-md border border-input bg-background px-3 text-sm opacity-60"
                        >
                            <option>{monthLabel(month())}</option>
                        </select>
                    }
                >
                    <MonthPicker value={month()} onChange={setMonth} />
                </Loading>
            </div>

            <Errored
                fallback={(err, reset) => (
                    <Card>
                        <CardHeader>
                            <CardTitle>Couldn't load {monthLabel(month())}</CardTitle>
                            <CardDescription>{err instanceof Error ? err.message : String(err)}</CardDescription>
                        </CardHeader>
                        <CardContent>
                            <Button variant="outline" onClick={reset}>
                                Try again
                            </Button>
                        </CardContent>
                    </Card>
                )}
            >
                <Loading fallback={<DashboardSkeleton />}>
                    <div class={`space-y-6 transition-opacity ${refreshing() ? "opacity-60" : ""}`}>
                        <Body data={data()} />
                    </div>
                </Loading>
            </Errored>
        </div>
    );
}
