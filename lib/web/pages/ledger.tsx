import { createEffect, createMemo, createSignal, For, onCleanup, onSettled, Show } from "solid-js";
import { fetchTransactions, Transaction } from "../finance";
import { dayKey, dayLabel, formatINR, timeLabel } from "../utils";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "../components/card";
import { Button } from "../components/button";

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

export function Ledger(props: { month: string; total: number; }) {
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

