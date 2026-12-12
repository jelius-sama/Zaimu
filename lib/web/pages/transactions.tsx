/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { createEffect, createMemo, createSignal, For, onCleanup, onSettled, Show } from "solid-js";
import { PencilIcon, PlusIcon, SearchIcon } from "@lucide/solid";
import { toast } from "solid-sonner";
import { Button } from "../components/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "../components/card";
import { Field, FormFooter } from "../components/finance-ui";
import { errMsg, num, toMinor, dayKey } from "../utils";
import { Input } from "../components/input";
import { RecurringDrawer } from "../components/recurring-drawer";
import { Skeleton } from "../components/skeleton";
import {
    dayLabel,
    formatINR,
    timeLabel,
    type Direction,
    type Method,
    type NewTransaction,
    type Transaction,
    type TransactionPatch,
    type TxSort,
} from "../finance";
import { createTransaction, fetchTransactionFeed, patchTransaction, SORTS } from "../transactions";
import {
    Select,
    SelectContent,
    SelectGroup,
    SelectItem,
    SelectTrigger,
    SelectValue
} from "../components/select";
import { Textarea } from "../components/textarea";

export const METHODS: Method[] = ["UPI", "CARD", "NETBANKING", "NEFT", "IMPS", "ATM", "WALLET", "CASH", "OTHER"];

/* ------------------------------ Helpers ------------------------------ */

/** "2026-12" -> "December, 2026" */
const monthHeading = (key: string) =>
    `${new Date(Number(key.slice(0, 4)), Number(key.slice(5, 7)) - 1, 1).toLocaleDateString("en-IN", { month: "long" })}, ${key.slice(0, 4)}`;

const monthKey = (iso: string) => dayKey(iso).slice(0, 7);

const parseTags = (s: string) => [...new Set(s.split(",").map((t) => t.trim().replace(/^#/, "")).filter(Boolean))];

/** Local "YYYY-MM-DDTHH:mm" for <input type="datetime-local"> */
const toLocalInput = (d: Date) =>
    `${dayKey(d.toISOString())}T${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;

type Row = Transaction | { header: string; };
const asHeader = (r: Row): { header: string; } | undefined => ("header" in r ? r : undefined);

/* ------------------------------ Form ------------------------------ */

function TxForm(props: {
    initial?: Transaction;
    onCreate: (body: NewTransaction) => Promise<void>;
    onPatch: (id: string, patch: TransactionPatch) => Promise<void>;
    onCancel: () => void;
}) {
    const t = props.initial;

    // Editable on create AND update
    const [title, setTitle] = createSignal(t?.merchant ?? "");
    const [category, setCategory] = createSignal(t?.category ?? "");
    const [description, setDescription] = createSignal(t?.description ?? "");
    const [tags, setTags] = createSignal((t?.tags ?? []).join(", "));
    // Create only: these are locked once a transaction exists
    const [direction, setDirection] = createSignal<Direction>("expense");
    const [amount, setAmount] = createSignal("");
    const [when, setWhen] = createSignal(toLocalInput(new Date()));
    const [method, setMethod] = createSignal<Method>("UPI");

    const [error, setError] = createSignal("");
    const [saving, setSaving] = createSignal(false);

    async function run(fn: () => Promise<void>) {
        setSaving(true);
        try {
            await fn();
        } catch (err) {
            setError(errMsg(err));
        } finally {
            setSaving(false);
        }
    }

    async function submit(e: SubmitEvent) {
        e.preventDefault();
        const name = title().trim();
        if (!name) return setError("Give the transaction a title.");
        const cat = category().trim() || null;
        const desc = description().trim();
        const tg = parseTags(tags());
        setError("");

        if (t) {
            // Send only what changed (a true PATCH)
            const patch: TransactionPatch = {};
            if (name !== t.merchant) patch.merchant = name;
            if (cat !== t.category) patch.category = cat;
            if (desc !== t.description) patch.description = desc;
            if (tg.join("\u0000") !== t.tags.join("\u0000")) patch.tags = tg;
            if (Object.keys(patch).length === 0) return props.onCancel();
            return run(() => props.onPatch(t.id, patch));
        }

        const amt = num(amount());
        if (!Number.isFinite(amt) || amt <= 0) return setError("Amount must be greater than zero.");
        const date = new Date(when());
        if (Number.isNaN(date.getTime())) return setError("Pick a valid date and time.");
        if (date.getTime() > Date.now() + 60_000) return setError("The date can't be in the future.");

        return run(() =>
            props.onCreate({
                occurred_at: date.toISOString(),
                amount_minor: toMinor(amt),
                direction: direction(),
                merchant: name,
                category: cat,
                description: desc,
                method: method(),
                tags: tg,
            }),
        );
    }

    type DirectionOption = {
        label: string;
        value: Direction;
    };

    const directionOptions: DirectionOption[] = [
        { value: "expense", label: "Expense" },
        { value: "income", label: "Income" },
    ];

    const selectedDirectionOption = createMemo(
        () => directionOptions.find((option) => option.value === direction()) ?? null
    );

    type MethodOption = {
        label: string;
        value: Method;
    };

    const methodOptions = createMemo<MethodOption[]>(() =>
        METHODS.map((m) => ({
            value: m,
            label: m,
        }))
    );

    const selectedMethodOption = createMemo(
        () => methodOptions().find((option) => option.value === method()) ?? null
    );

    return (
        <Card>
            <CardHeader>
                <CardTitle>{t ? "Edit transaction" : "New transaction"}</CardTitle>
                <Show when={t}>
                    <CardDescription>
                        {t!.direction === "income" ? "+" : "−"}
                        {formatINR(t!.amount_minor)} · {dayLabel(t!.occurred_at)} {timeLabel(t!.occurred_at)} · {t!.method} · {t!.source}
                        {t!.ref ? ` · ref ${t!.ref}` : ""}. Amount, date, method and source come from the record and can't be edited.
                    </CardDescription>
                </Show>
            </CardHeader>
            <CardContent>
                <form class="grid gap-4 sm:grid-cols-2" onSubmit={submit}>
                    <Field label="Title" class="sm:col-span-2">
                        <Input value={title()} onInput={(e) => setTitle(e.currentTarget.value)} placeholder="e.g. Coffee House" />
                    </Field>

                    <Show when={!t}>
                        <Field label="Type">
                            <Select<DirectionOption, false>
                                multiple={false}
                                value={selectedDirectionOption()}
                                onValueChange={(option: DirectionOption | null) => {
                                    if (option) setDirection(option.value);
                                }}
                                itemToLabel={(option) => option.label}
                                itemToValue={(option) => option.value}
                            >
                                <SelectTrigger aria-label="Select type">
                                    <SelectValue />
                                </SelectTrigger>
                                <SelectContent>
                                    <SelectGroup>
                                        <For each={directionOptions}>
                                            {(option) => (
                                                <SelectItem value={option} label={option.label}>
                                                    {option.label}
                                                </SelectItem>
                                            )}
                                        </For>
                                    </SelectGroup>
                                </SelectContent>
                            </Select>
                        </Field>
                        <Field label="Amount (₹)">
                            <Input type="number" min="0" step="any" value={amount()} onInput={(e) => setAmount(e.currentTarget.value)} />
                        </Field>
                        <Field label="Date and time">
                            <Input type="datetime-local" value={when()} onInput={(e) => setWhen(e.currentTarget.value)} />
                        </Field>
                        <Field label="Method">
                            <Select<MethodOption, false>
                                multiple={false}
                                value={selectedMethodOption()}
                                onValueChange={(option: MethodOption | null) => {
                                    if (option) setMethod(option.value);
                                }}
                                itemToLabel={(option) => option.label}
                                itemToValue={(option) => option.value}
                            >
                                <SelectTrigger aria-label="Select method">
                                    <SelectValue />
                                </SelectTrigger>
                                <SelectContent>
                                    <SelectGroup>
                                        <For each={methodOptions()}>
                                            {(option) => (
                                                <SelectItem value={option} label={option.label}>
                                                    {option.label}
                                                </SelectItem>
                                            )}
                                        </For>
                                    </SelectGroup>
                                </SelectContent>
                            </Select>
                        </Field>
                    </Show>

                    <Field label="Category" hint="Optional. Funds match on this.">
                        <Input list="tx-categories" value={category()} onInput={(e) => setCategory(e.currentTarget.value)} />
                    </Field>
                    <Field label="Tags" hint="Comma separated">
                        <Input value={tags()} onInput={(e) => setTags(e.currentTarget.value)} placeholder="subscription, work" />
                    </Field>
                    <Field label="Description" class="sm:col-span-2">
                        <Textarea class="w-full" value={description()} onInput={(e) => setDescription(e.currentTarget.value)} />
                    </Field>

                    <div class="sm:col-span-2">
                        <FormFooter error={error()} saving={saving()} onCancel={props.onCancel} />
                    </div>
                </form>
            </CardContent>
        </Card>
    );
}

/* ------------------------------ Row ------------------------------ */

function TxItem(props: { tx: Transaction; onEdit: () => void; }) {
    const income = () => props.tx.direction === "income";
    return (
        <div class="flex items-start justify-between gap-3 border-b border-border/60 py-3 last:border-b-0">
            <div class="min-w-0 flex-1 space-y-1">
                <div class="font-medium break-words">{props.tx.merchant}</div>
                <Show when={props.tx.description}>
                    <div class="text-xs text-muted-foreground break-words">{props.tx.description}</div>
                </Show>
                <div class="flex flex-wrap items-center gap-1.5 text-[11px] text-muted-foreground">
                    <span>
                        {dayLabel(props.tx.occurred_at)} · {timeLabel(props.tx.occurred_at)}
                    </span>
                    <span class="rounded bg-muted px-1.5 py-0.5">{props.tx.method}</span>
                    <Show when={props.tx.category}>
                        <span class="rounded bg-muted px-1.5 py-0.5">{props.tx.category}</span>
                    </Show>
                    <Show when={props.tx.source === "manual"}>
                        <span class="rounded border border-border px-1.5 py-0.5">manual</span>
                    </Show>
                    <For each={props.tx.tags}>
                        {(tag) => <span class="rounded border border-border px-1.5 py-0.5">#{tag}</span>}
                    </For>
                </div>
            </div>
            <div class="flex shrink-0 items-start gap-2">
                <div class={`font-medium tabular-nums ${income() ? "text-chart-2" : ""}`}>
                    {income() ? "+" : "−"}
                    {formatINR(props.tx.amount_minor)}
                </div>
                <Button variant="ghost" size="icon-sm" aria-label={`Edit ${props.tx.merchant}`} onClick={props.onEdit}>
                    <PencilIcon />
                </Button>
            </div>
        </div>
    );
}

/* ------------------------------ Page ------------------------------ */

export default function TransactionsPage() {
    const [items, setItems] = createSignal<Transaction[]>([]);
    const [total, setTotal] = createSignal(0);
    const [loading, setLoading] = createSignal(false);
    const [done, setDone] = createSignal(false);
    const [error, setError] = createSignal<string | null>(null);

    const [q, setQ] = createSignal(""); // what the box shows
    const [query, setQuery] = createSignal(""); // debounced; what the feed uses
    const [sort, setSort] = createSignal<TxSort>("date_desc");
    // `{ tx }` = editing, `{}` = adding, null = closed
    const [form, setForm] = createSignal<{ tx?: Transaction; } | null>(null);
    // Every open creates a new object, so <For> re-creates the form (fresh initial values).
    const formItems = () => {
        const s = form();
        return s ? [s] : [];
    };

    // Control flow lives in plain variables: Solid 2.0 batches signal writes, so a
    // signal read right after its setter would still return the old value.
    let epoch = 0;
    let busy = false;
    let finished = false;
    let cursor: string | null = null;
    let cur = { q: "", sort: "date_desc" as TxSort };
    let sentinel!: HTMLDivElement;
    let observer: IntersectionObserver | undefined;
    let timer: ReturnType<typeof setTimeout> | undefined;

    const rearm = () =>
        // Re-observe so the callback fires again if the sentinel is still on screen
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
            const page = await fetchTransactionFeed({ q: cur.q, sort: cur.sort, cursor });
            if (mine !== epoch) return; // search/sort changed while in flight
            setItems((prev) => [...prev, ...page.items]);
            setTotal(page.total);
            cursor = page.next_cursor;
            finished = cursor === null;
            setDone(finished);
            busy = false;
            setLoading(false);
            rearm();
        } catch (e) {
            if (mine !== epoch) return;
            busy = false;
            setLoading(false);
            setError(errMsg(e));
        }
    }

    function restart() {
        epoch++;
        busy = false;
        finished = false;
        cursor = null;
        setItems([]);
        setTotal(0);
        setDone(false);
        setError(null);
        void loadMore();
    }

    // Start over whenever the (debounced) search or the sort changes; also runs once on mount.
    createEffect(
        () => ({ q: query(), sort: sort() }),
        (v) => {
            cur = v;
            restart();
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
    onCleanup(() => {
        observer?.disconnect();
        clearTimeout(timer);
    });

    const onSearch = (value: string) => {
        setQ(value);
        clearTimeout(timer);
        timer = setTimeout(() => setQuery(value.trim()), 300);
    };

    // Flat list: stable Transaction objects + a heading wherever the month changes.
    const rows = createMemo<Row[]>(() => {
        const out: Row[] = [];
        let last = "";
        for (const tx of items()) {
            const k = monthKey(tx.occurred_at);
            if (k !== last) {
                out.push({ header: monthHeading(k) });
                last = k;
            }
            out.push(tx);
        }
        return out;
    });

    const categories = createMemo(() =>
        [...new Set(items().map((t) => t.category).filter((c): c is string => !!c))].sort(),
    );

    const onCreate = async (body: NewTransaction) => {
        await createTransaction(body);
        toast.success("Transaction added");
        restart(); // reload so the new row lands in the right month for the current search/sort
    };

    const onPatch = async (id: string, patch: TransactionPatch) => {
        const saved = await patchTransaction(id, patch);
        setItems((list) => list.map((t) => (t.id === saved.id ? saved : t)));
        toast.success("Transaction updated");
    };

    const summary = () => {
        if (loading() && items().length === 0) return "Loading…";
        const n = total();
        const base = `${n} transaction${n === 1 ? "" : "s"}`;
        const match = query() ? ` matching “${query()}”` : "";
        const note = sort().startsWith("amount") ? " · sorted within each month" : "";
        return base + match + note;
    };

    type SortOption = {
        label: string;
        value: TxSort;
    };

    const selectedSortOption = createMemo(
        () => SORTS.find((option) => option.value === sort()) ?? null
    );

    return (
        <div class="w-full space-y-6 pb-8 p-4">
            <div class="flex flex-wrap items-center justify-between gap-3">
                <div>
                    <h1 class="text-2xl font-semibold tracking-tight">Transactions</h1>
                    <p class="text-sm text-muted-foreground">
                        Add manual entries and tidy up titles, categories, descriptions and tags.
                    </p>
                </div>
                <div class="flex flex-wrap gap-2">
                    {/* A rule that books transactions changes the feed, so reload it */}
                    <RecurringDrawer onBooked={restart} />
                    <Button onClick={() => setForm({})}>
                        <PlusIcon /> Add transaction
                    </Button>
                </div>
            </div>

            <datalist id="tx-categories">
                <For each={categories()}>{(c) => <option value={c} />}</For>
            </datalist>

            <For each={formItems()}>
                {(s) => (
                    <TxForm
                        initial={s.tx}
                        onCancel={() => setForm(null)}
                        onCreate={async (body) => {
                            await onCreate(body);
                            setForm(null);
                        }}
                        onPatch={async (id, patch) => {
                            await onPatch(id, patch);
                            setForm(null);
                        }}
                    />
                )}
            </For>

            <div class="flex flex-wrap items-center gap-3">
                <div class="relative min-w-60 flex-1">
                    <SearchIcon class="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" />
                    <Input
                        type="search"
                        class="pl-9"
                        aria-label="Search transactions"
                        placeholder="Search title, description, category, tag, amount…"
                        value={q()}
                        onInput={(e) => onSearch(e.currentTarget.value)}
                    />
                </div>
                <Select<SortOption, false>
                    multiple={false}
                    value={selectedSortOption()}
                    onValueChange={(option: SortOption | null) => {
                        if (option) setSort(option.value);
                    }}
                    itemToLabel={(option) => option.label}
                    itemToValue={(option) => option.value}
                >
                    <SelectTrigger aria-label="Sort transactions" class="sm:w-56">
                        <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                        <SelectGroup>
                            <For each={SORTS}>
                                {(option) => (
                                    <SelectItem value={option} label={option.label}>
                                        {option.label}
                                    </SelectItem>
                                )}
                            </For>
                        </SelectGroup>
                    </SelectContent>
                </Select>
            </div>
            <p class="-mt-3 text-sm text-muted-foreground">{summary()}</p>

            <Card>
                <CardContent>
                    <For each={rows()}>
                        {(row) => (
                            <Show
                                when={asHeader(row)}
                                fallback={
                                    <TxItem
                                        tx={row as Transaction}
                                        onEdit={() => setForm({ tx: row as Transaction })}
                                    />
                                }
                            >
                                {(h) => (
                                    <div
                                        class="sticky top-0 z-10 border-b border-border bg-card pt-5 pb-2 text-sm font-semibold first:pt-0"
                                        style={{ color: "#ca9ee6" }} // TODO: update this to pick any random catpuccin color rather than hardcoding it
                                    >
                                        {h().header}
                                    </div>
                                )}
                            </Show>
                        )}
                    </For>

                    <Show when={loading() && items().length === 0}>
                        <div class="space-y-3">
                            <Skeleton class="h-14" />
                            <Skeleton class="h-14" />
                            <Skeleton class="h-14" />
                        </div>
                    </Show>

                    <div ref={sentinel} class="py-4 text-center text-sm text-muted-foreground">
                        <Show when={loading() && items().length > 0}>
                            <span>Loading…</span>
                        </Show>
                        <Show when={error()}>
                            <div class="flex flex-col items-center gap-2">
                                <span class="text-destructive">{error()}</span>
                                <Button variant="outline" size="sm" onClick={() => void loadMore()}>
                                    Retry
                                </Button>
                            </div>
                        </Show>
                        <Show when={done() && !loading() && !error()}>
                            <span>
                                {items().length === 0
                                    ? query()
                                        ? "No transactions match your search."
                                        : "No transactions yet."
                                    : "End of transactions."}
                            </span>
                        </Show>
                    </div>
                </CardContent>
            </Card>
        </div>
    );
}
