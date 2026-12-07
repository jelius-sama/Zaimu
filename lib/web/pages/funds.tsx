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
import { currentMonth, fetchDashboard, fetchMonths, formatINR, monthLabel, type DashboardData, type MonthInfo } from "../finance";
import {
    createFund,
    daysLeftInMonth,
    deleteFund,
    fetchFunds,
    fundBudget,
    fundUsedPct,
    nextMonth,
    updateFund,
    type Fund,
    type FundInput,
    type FundsData,
} from "../funds";
import { fetchPlanning } from "../planning";
import { Ledger } from "./ledger";
import { pct, toMinor, num, errMsg } from "../utils";
import {
    Select,
    SelectContent,
    SelectGroup,
    SelectItem,
    SelectTrigger,
    SelectValue
} from "../components/select";

/* ------------------------------ Tabs / routing ------------------------------ */

// One URL per tab. Router entry: { path: "/funds/:tab?", component: lazy(() => import("./pages/funds")) }
const ROOT = "/funds";
const TABS = [
    { value: "funds", label: "Funds", href: ROOT },
    { value: "allocation", label: "Allocation", href: `${ROOT}/allocation` },
    { value: "ledger", label: "Ledger", href: `${ROOT}/ledger` },
] as const;

/* ------------------------------ Month select ------------------------------ */

function MonthSelect(props: {
    value: string;
    onChange: (month: string) => void;
    withNext?: boolean;
}) {
    // A failed /api/months must not break the picker: fall back to just the selected month.
    const months = createMemo(() => fetchMonths().catch(() => [] as MonthInfo[]));

    type MonthOption = {
        label: string;
        value: string;
    };

    const options = createMemo<MonthOption[]>(() => {
        const values = new Set<string>([
            currentMonth(),
            props.value,
            // the server lets you prepare next month's funds in advance
            ...(props.withNext ? [nextMonth()] : []),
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

/* ------------------------------ Tab: Funds (day to day) ------------------------------ */

function FundRowView(props: { fund: Fund; daysLeft: number | null; }) {
    const over = () => props.fund.remaining_minor < 0;
    const used = () => fundUsedPct(props.fund) ?? 0;
    const barClass = () => (used() > 100 ? "bg-destructive" : used() >= 85 ? "bg-chart-3" : "bg-primary");
    const perDay = () =>
        props.daysLeft === null ? null : Math.round(Math.max(0, props.fund.remaining_minor) / props.daysLeft);

    return (
        <div class="space-y-2 border-b border-border/60 py-4 first:pt-0 last:border-b-0 last:pb-0">
            <div class="flex items-start justify-between gap-4">
                <div class="min-w-0">
                    <div class="font-medium break-words">{props.fund.name}</div>
                    <div class="mt-1 flex flex-wrap gap-1.5 text-[11px] text-muted-foreground">
                        <For each={props.fund.categories}>
                            {(c) => <span class="rounded bg-muted px-1.5 py-0.5">{c}</span>}
                        </For>
                        <Show when={props.fund.rollover}>
                            <span class="rounded border border-border px-1.5 py-0.5">rolls over</span>
                        </Show>
                    </div>
                </div>
                <div class="shrink-0 text-right">
                    <div class={`font-medium tabular-nums ${over() ? "text-destructive" : ""}`}>
                        {over() ? "−" : ""}
                        {formatINR(Math.abs(props.fund.remaining_minor))}
                    </div>
                    <div class="text-xs text-muted-foreground">{over() ? "over budget" : "left"}</div>
                </div>
            </div>

            <Show when={fundBudget(props.fund) > 0}>
                <div class="h-2 rounded-full bg-muted">
                    <div class={`h-full rounded-full ${barClass()}`} style={{ width: `${Math.min(100, used())}%` }} />
                </div>
            </Show>

            <div class="flex flex-wrap justify-between gap-x-4 text-xs text-muted-foreground">
                <span>
                    {formatINR(props.fund.spent_minor)} of {formatINR(fundBudget(props.fund))}
                    <Show when={fundBudget(props.fund) > 0}> · {pct(used())}</Show>
                    <Show when={props.fund.carry_in_minor > 0}>
                        {" "}
                        (includes {formatINR(props.fund.carry_in_minor)} carried over)
                    </Show>
                </span>
                <Show when={perDay() !== null && !over()}>
                    <span>about {formatINR(perDay() ?? 0)}/day for the rest of the month</span>
                </Show>
            </div>
        </div>
    );
}

function FundsTab(props: { data: FundsData; dash: DashboardData; }) {
    const allocated = () => props.data.funds.reduce((s, f) => s + f.monthly_minor, 0);
    const daysLeft = () => daysLeftInMonth(props.data.month);
    // Overspending in one fund does not shrink what the others have left
    const left = () => props.data.funds.reduce((s, f) => s + Math.max(0, f.remaining_minor), 0);
    const unfundedTotal = () => props.data.unfunded.reduce((s, c) => s + c.amount_minor, 0);
    const safePerDay = () => {
        const d = daysLeft();
        return d === null ? null : Math.round(left() / d);
    };

    return (
        <div class="space-y-6">
            <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
                <Metric title="Allocated" value={formatINR(allocated())} hint={`${props.data.funds.length} funds`} />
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
                            value={formatINR(unfundedTotal())}
                            tone={unfundedTotal() > 0 ? "bad" : undefined}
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
                    <CardDescription>What each fund has left for {monthLabel(props.data.month)}</CardDescription>
                </CardHeader>
                <CardContent>
                    <Show
                        when={props.data.funds.length > 0}
                        fallback={
                            <p class="text-sm text-muted-foreground">
                                No funds planned for this month. Create some on the Allocation tab.
                            </p>
                        }
                    >
                        <For each={props.data.funds}>{(f) => <FundRowView fund={f} daysLeft={daysLeft()} />}</For>
                    </Show>
                </CardContent>
            </Card>

            <Show when={props.data.unfunded.length > 0}>
                <Card>
                    <CardHeader>
                        <CardTitle>Not in any fund</CardTitle>
                        <CardDescription>
                            {formatINR(unfundedTotal())} spent in categories no fund claims. Add them to a fund on the Allocation tab.
                        </CardDescription>
                    </CardHeader>
                    <CardContent class="flex flex-wrap gap-2 text-sm">
                        <For each={props.data.unfunded}>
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

/**
 * Tap-to-toggle suggestions. A category another fund already holds this month
 * is disabled (the server allows one fund per category per month and would answer 409).
 */
function CategoryChips(props: {
    options: string[];
    selected: string[];
    /** lower-cased category -> name of the other fund that holds it */
    claimed: Map<string, string>;
    onToggle: (category: string) => void;
}) {
    return (
        <div class="flex flex-wrap gap-1.5 pt-1">
            <For each={props.options}>
                {(c) => {
                    const owner = () => props.claimed.get(c.toLowerCase());
                    const selected = () => props.selected.includes(c);
                    const blocked = () => !!owner() && !selected();
                    return (
                        <button
                            type="button"
                            disabled={blocked()}
                            title={blocked() ? `Already in “${owner()}” this month` : undefined}
                            class={`rounded-full border px-2.5 py-0.5 text-xs ${selected()
                                ? "border-primary bg-primary text-primary-foreground"
                                : blocked()
                                    ? "cursor-not-allowed border-border text-muted-foreground opacity-40"
                                    : "border-border text-muted-foreground hover:bg-muted"
                                }`}
                            onClick={() => props.onToggle(c)}
                        >
                            {c}
                        </button>
                    );
                }}
            </For>
        </div>
    );
}

function FundForm(props: {
    month: string;
    initial?: Fund;
    suggestions: string[];
    claimed: Map<string, string>;
    onSave: (i: FundInput) => Promise<void>;
    onCancel: () => void;
}) {
    const [name, setName] = createSignal(props.initial?.name ?? "");
    const [monthly, setMonthly] = createSignal(props.initial ? String(props.initial.monthly_minor / 100) : "");
    const [rollover, setRollover] = createSignal(props.initial?.rollover ?? false);
    const [cats, setCats] = createSignal((props.initial?.categories ?? []).join(", "));
    const [error, setError] = createSignal("");
    const [saving, setSaving] = createSignal(false);

    const toggle = (c: string) => {
        const list = parseCats(cats());
        setCats((list.includes(c) ? list.filter((x) => x !== c) : [...list, c]).join(", "));
    };
    const options = () => [...new Set([...props.suggestions, ...parseCats(cats())])];

    async function submit(e: SubmitEvent) {
        e.preventDefault();
        const m = num(monthly());
        if (!name().trim()) return setError("Give the fund a name.");
        if (!Number.isFinite(m) || m < 0) return setError("Monthly amount must be a non-negative number.");

        setError("");
        setSaving(true);
        try {
            await props.onSave({
                name: name().trim(),
                monthly_minor: toMinor(m),
                categories: parseCats(cats()),
                rollover: rollover(),
            });
        } catch (err) {
            setError(errMsg(err)); // e.g. the server's 409: category already in another fund this month
        } finally {
            setSaving(false);
        }
    }

    return (
        <Card>
            <CardHeader>
                <CardTitle>{props.initial ? "Edit fund" : "New fund"}</CardTitle>
                <CardDescription>For {monthLabel(props.month)} only. Other months keep their own plan.</CardDescription>
            </CardHeader>
            <CardContent>
                <form class="grid gap-4 sm:grid-cols-2" onSubmit={submit}>
                    <Field label="Name">
                        <Input value={name()} onInput={(e) => setName(e.currentTarget.value)} placeholder="e.g. Food & groceries" />
                    </Field>
                    <Field label="Monthly amount (₹)">
                        <Input type="number" min="0" step="any" value={monthly()} onInput={(e) => setMonthly(e.currentTarget.value)} />
                    </Field>
                    <label class="flex items-start gap-2 text-sm sm:col-span-2">
                        <input
                            type="checkbox"
                            class="mt-0.5 accent-primary"
                            checked={rollover()}
                            onChange={(e) => setRollover(e.currentTarget.checked)}
                        />
                        <span>
                            <span class="font-medium">Roll over unused money</span>
                            <span class="block text-xs text-muted-foreground">
                                What is left at the end of this month carries into the next. An overspend does not: it resets to zero.
                            </span>
                        </span>
                    </label>
                    <Field
                        label="Ledger categories"
                        class="sm:col-span-2"
                        hint="Comma separated. A category can be in only one fund per month; greyed-out ones are already taken."
                    >
                        <Input value={cats()} onInput={(e) => setCats(e.currentTarget.value)} placeholder="Food, Groceries" />
                        <CategoryChips options={options()} selected={parseCats(cats())} claimed={props.claimed} onToggle={toggle} />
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
    data: FundsData;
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

    const label = () => monthLabel(props.data.month);
    const allocated = () => props.data.funds.reduce((s, f) => s + f.monthly_minor, 0);
    const unallocated = () => props.income_minor - allocated();
    const share = (minor: number) => (props.income_minor > 0 ? (minor / props.income_minor) * 100 : 0);

    // Categories to offer: ones with spending no fund holds, plus ones funds already hold (shown greyed out for other funds)
    const suggestions = () => [
        ...new Set([
            ...props.data.unfunded.map((u) => u.category).filter((c) => c !== "Uncategorized"),
            ...props.data.funds.flatMap((f) => f.categories),
        ]),
    ];
    const claimedByOthers = (excludeId?: string) => {
        const m = new Map<string, string>();
        for (const f of props.data.funds) {
            if (f.id === excludeId) continue;
            for (const c of f.categories) m.set(c.toLowerCase(), f.name);
        }
        return m;
    };

    const doughnut = () => {
        const colors = palette();
        const labels = props.data.funds.map((f) => f.name);
        const data = props.data.funds.map((f) => f.monthly_minor / 100);
        const bg = props.data.funds.map((_, i) => colors[i % colors.length]!);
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
        if (!window.confirm(`Remove “${f.name}” from ${label()}? Other months keep it.`)) return;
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
                <Metric title="Funds" value={String(props.data.funds.length)} />
            </div>

            <Show when={props.data.funds.length > 0}>
                <Card>
                    <CardHeader>
                        <CardTitle>Where your income goes</CardTitle>
                        <CardDescription>{label()}</CardDescription>
                    </CardHeader>
                    <CardContent>
                        <div class="grid items-center gap-4 sm:grid-cols-2">
                            <ChartCanvas config={doughnut} label="Income allocation across funds" class="h-52" />
                            <ul class="space-y-2 text-sm">
                                <For each={props.data.funds}>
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
                        month={props.data.month}
                        initial={s.fund}
                        suggestions={suggestions()}
                        claimed={claimedByOthers(s.fund?.id)}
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
                            <CardTitle>Funds for {label()}</CardTitle>
                            <CardDescription>
                                Changes apply to this month only. A new month starts as a copy of the previous one.
                            </CardDescription>
                        </div>
                        <Button size="sm" onClick={() => setForm({})}>
                            <PlusIcon /> Add fund
                        </Button>
                    </div>
                </CardHeader>
                <CardContent>
                    <Show when={props.data.funds.length > 0} fallback={<p class="text-sm text-muted-foreground">No funds yet for this month.</p>}>
                        <For each={props.data.funds}>
                            {(f) => (
                                <div class="flex items-start justify-between gap-4 border-b border-border/60 py-3 last:border-b-0">
                                    <div class="min-w-0 space-y-1">
                                        <div class="font-medium break-words">{f.name}</div>
                                        <div class="text-xs text-muted-foreground">
                                            {formatINR(f.monthly_minor)}/month · {pct(share(f.monthly_minor))} of income
                                            <Show when={f.rollover}> · rolls over</Show>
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

function Shell(props: { income_minor: number; }) {
    // One month for all three tabs.
    const [month, setMonth] = createSignal(currentMonth());
    // Bumped after every change so the funds are fetched again (the server recomputes
    // carry-overs, so patching local state would go stale).
    const [version, setVersion] = createSignal(0);
    const location = useLocation();
    const navigate = useNavigate();

    // Spending for the selected month (totals and the ledger's count).
    const dash = createMemo(() => fetchDashboard(month()));
    // The month's fund plan with spent / carry-in / remaining computed by the server.
    const fundsData = createMemo(() => {
        version();
        return fetchFunds(month());
    });
    const refreshing = () => isPending(() => dash()) || isPending(() => fundsData());

    const tab = () =>
        TABS.find((t) => t.href !== ROOT && location.pathname.startsWith(t.href))?.value ?? "funds";

    // The handlers below throw on failure; the form / list catches and shows it.
    const onSaveFund = async (id: string | null, input: FundInput) => {
        const m = month(); // capture: the picker may change while the request is in flight
        if (id) await updateFund(m, id, input);
        else await createFund(m, input);
        setVersion((v) => v + 1);
        toast.success(id ? "Fund updated" : "Fund added");
    };

    const onDeleteFund = async (id: string) => {
        await deleteFund(month(), id);
        setVersion((v) => v + 1);
        toast.success("Removed from this month");
    };

    const fade = () => (refreshing() ? "opacity-60 transition-opacity" : "transition-opacity");

    type MonthOption = {
        label: string;
        value: string;
    };

    const disabledMonthOption = createMemo<MonthOption>(() => ({
        value: month(),
        label: monthLabel(month()),
    }));

    return (
        <div class="pb-8 w-full space-y-6 p-4">
            <div class="flex flex-wrap items-center justify-between gap-3">
                <div>
                    <h1 class="text-2xl font-semibold tracking-tight">Funds</h1>
                    <p class="text-sm text-muted-foreground">
                        Plan each month's funds and see what is left day to day.
                        <Show when={refreshing()}> · updating…</Show>
                    </p>
                </div>
                <Loading
                    fallback={
                        <Select<MonthOption, false>
                            multiple={false}
                            disabled
                            value={disabledMonthOption()}
                            itemToLabel={(option) => option.label}
                            itemToValue={(option) => option.value}
                        >
                            <SelectTrigger aria-label="Select month">
                                <SelectValue />
                            </SelectTrigger>
                            <SelectContent>
                                <SelectGroup>
                                    <SelectItem value={disabledMonthOption()} label={disabledMonthOption().label}>
                                        {disabledMonthOption().label}
                                    </SelectItem>
                                </SelectGroup>
                            </SelectContent>
                        </Select>
                    }
                >
                    <MonthSelect value={month()} onChange={setMonth} withNext={tab() === "allocation"} />
                </Loading>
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
                    <div class={fade()}>
                        <Boundary>
                            <FundsTab data={fundsData()} dash={dash()} />
                        </Boundary>
                    </div>
                </TabsContent>
                <TabsContent value="allocation" class="pt-4">
                    <div class={fade()}>
                        <Boundary>
                            <AllocationTab
                                data={fundsData()}
                                income_minor={props.income_minor}
                                onSaveFund={onSaveFund}
                                onDeleteFund={onDeleteFund}
                            />
                        </Boundary>
                    </div>
                </TabsContent>
                <TabsContent value="ledger" class="pt-4">
                    <div class={fade()}>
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
    const income = createMemo(async () => (await fetchPlanning()).settings.monthly_income_minor);

    return (
        <Boundary>
            <Shell income_minor={income()} />
        </Boundary>
    );
}
