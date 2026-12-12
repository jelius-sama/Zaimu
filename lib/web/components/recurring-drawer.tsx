/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { createMemo, createSignal, For, Show, createEffect } from "solid-js";
import { PencilIcon, PlusIcon, RepeatIcon } from "@lucide/solid";
import { toast } from "solid-sonner";
import { ApiError, formatINR, type Direction, type Method } from "../finance";
import {
    createRecurring,
    deleteRecurring,
    fetchRecurring,
    formatDay,
    isValidDate,
    patchRecurring,
    ruleStatus,
    todayISO,
    type RecurringInput,
    type RecurringPatch,
    type RecurringRule,
    type RecurringRuleList,
} from "../recurring";
import { Button } from "./button";
import {
    Drawer,
    DrawerClose,
    DrawerContent,
    DrawerDescription,
    DrawerFooter,
    DrawerHeader,
    DrawerTitle,
    DrawerTrigger,
} from "./drawer";
import { Boundary, Field, FormFooter } from "./finance-ui";
import { errMsg, num, toMinor } from "../utils";
import { Input } from "./input";
import {
    Select,
    SelectContent,
    SelectGroup,
    SelectItem,
    SelectTrigger,
    SelectValue
} from "../components/select";
import { METHODS } from "../pages/transactions";
import { Calendar } from "./calendar";
import {
    InputGroup,
    InputGroupAddon,
    InputGroupButton,
    InputGroupInput
} from "./input-group";
import { Popover, PopoverContent, PopoverTrigger } from "./popover";
import { Textarea } from "./textarea";

type View =
    | { kind: "list"; }
    | { kind: "new"; }
    | { kind: "edit"; rule: RecurringRule; }
    | { kind: "replace"; rule: RecurringRule; };

const sameDays = (a: number[], b: number[]) => a.length === b.length && a.every((d, i) => d === b[i]);

/** "Day 5" / "Days 1, 15" */
const daysText = (days: number[]) => `${days.length === 1 ? "Day" : "Days"} ${days.join(", ")}`;

/* ------------------------------ Form ------------------------------ */

function RuleForm(props: {
    mode: "new" | "edit" | "replace";
    rule?: RecurringRule;
    /** `old` is the rule before the change (null when created) */
    onSaved: (old: RecurringRule | null, saved: RecurringRule) => void;
    onDone: () => void;
    /** Called after a 409, so the list shows the rule's current lock state */
    onConflict: () => void;
}) {
    const r = props.rule;
    const editing = props.mode === "edit" && !!r;
    const locked = editing && !!r?.schedule_locked;
    // Replacing copies everything but starts fresh: new start date, no end date
    const fresh = props.mode !== "edit";

    const [title, setTitle] = createSignal(r?.merchant ?? "");
    const [category, setCategory] = createSignal(r?.category ?? "");
    const [description, setDescription] = createSignal(r?.description ?? "");
    const [amount, setAmount] = createSignal(r ? String(r.amount_minor / 100) : "");
    const [direction, setDirection] = createSignal<Direction>(r?.direction ?? "expense");
    const [method, setMethod] = createSignal<Method>(r?.method ?? "UPI");
    const [days, setDays] = createSignal<number[]>(r ? [...r.days_of_month] : []);
    const [start, setStart] = createSignal(fresh ? todayISO() : (r?.start_date ?? todayISO()));
    const [end, setEnd] = createSignal(fresh ? "" : (r?.end_date ?? ""));
    const [active, setActive] = createSignal(fresh ? true : (r?.active ?? true));
    // Replace flow: stop the old rule first so the two never book the same day
    const canEndOld = props.mode === "replace" && !!r && ruleStatus(r) === "active";
    const [endOld, setEndOld] = createSignal(true);

    const [error, setError] = createSignal("");
    const [saving, setSaving] = createSignal(false);

    const toggleDay = (d: number) =>
        setDays((list) => (list.includes(d) ? list.filter((x) => x !== d) : [...list, d].sort((a, b) => a - b)));

    async function run(fn: () => Promise<void>) {
        setSaving(true);
        try {
            await fn();
        } catch (err) {
            setError(errMsg(err));
            if (err instanceof ApiError && err.status === 409) props.onConflict();
        } finally {
            setSaving(false);
        }
    }

    async function submit(e: SubmitEvent) {
        e.preventDefault();
        const name = title().trim();
        const cat = category().trim() || null;
        const desc = description().trim();
        const amt = num(amount());
        const endDate = end().trim() || null;

        if (!name) return setError("Give the rule a title.");
        if (name.length > 120) return setError("The title can be at most 120 characters.");
        if (!Number.isFinite(amt) || amt <= 0) return setError("Amount must be greater than zero.");
        if (cat && cat.length > 60) return setError("The category can be at most 60 characters.");
        if (desc.length > 2000) return setError("The description can be at most 2000 characters.");
        if (days().length === 0) return setError("Pick at least one day of the month.");
        if (!locked && !isValidDate(start())) return setError("Pick a valid start date.");
        if (endDate !== null && !isValidDate(endDate)) return setError("Pick a valid end date, or clear it.");
        if (endDate !== null && endDate < (locked ? (r?.start_date ?? start()) : start()))
            return setError("The end date can't be before the start date.");
        setError("");

        if (editing && r) {
            // A true PATCH: only what changed. A booked rule never sends days or start date.
            const patch: RecurringPatch = {};
            if (name !== r.merchant) patch.merchant = name;
            if (cat !== r.category) patch.category = cat;
            if (desc !== r.description) patch.description = desc;
            if (toMinor(amt) !== r.amount_minor) patch.amount_minor = toMinor(amt);
            if (direction() !== r.direction) patch.direction = direction();
            if (method() !== r.method) patch.method = method();
            if (endDate !== r.end_date) patch.end_date = endDate;
            if (active() !== r.active) patch.active = active();
            if (!locked) {
                if (!sameDays(days(), r.days_of_month)) patch.days_of_month = days();
                if (start() !== r.start_date) patch.start_date = start();
            }
            if (Object.keys(patch).length === 0) return props.onDone();
            return run(async () => {
                const saved = await patchRecurring(r.id, patch);
                props.onSaved(r, saved);
                props.onDone();
            });
        }

        const body: RecurringInput = {
            merchant: name,
            amount_minor: toMinor(amt),
            days_of_month: days(),
            category: cat,
            description: desc,
            direction: direction(),
            method: method(),
            start_date: start(),
            end_date: endDate,
            active: active(),
        };
        return run(async () => {
            if (canEndOld && endOld() && r) {
                // End the old rule yesterday (it can't end before it started, so pause it instead)
                const yesterday = todayISO(-1);
                const ended = await patchRecurring(r.id, yesterday >= r.start_date ? { end_date: yesterday } : { active: false });
                props.onSaved(r, ended);
            }
            const created = await createRecurring(body);
            props.onSaved(null, created);
            props.onDone();
        });
    }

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

    const formatDate = new Intl.DateTimeFormat("en-US", {
        day: "2-digit",
        month: "long",
        year: "numeric",
        timeZone: "UTC",
    });

    function formatIsoDate(iso: string) {
        if (!iso) return "";
        const parsed = new Date(iso);
        return Number.isNaN(parsed.getTime()) ? iso : formatDate.format(parsed);
    }

    const [startOpen, setStartOpen] = createSignal(false);
    const [startMonth, setStartMonth] = createSignal(
        (start() || new Date().toISOString().slice(0, 7)).slice(0, 7)
    );
    const [startText, setStartText] = createSignal(formatIsoDate(start()));

    const [endOpen, setEndOpen] = createSignal(false);
    const [endMonth, setEndMonth] = createSignal(
        (end() || start() || new Date().toISOString().slice(0, 7)).slice(0, 7)
    );
    const [endText, setEndText] = createSignal(formatIsoDate(end()));

    createEffect(
        () => start(),
        (value) => {
            setStartText(formatIsoDate(value));
            if (value) setStartMonth(value.slice(0, 7));
        }
    );

    createEffect(
        () => ({ end: end(), start: start() }),
        ({ end: endVal, start: startVal }) => {
            setEndText(formatIsoDate(endVal));
            if (endVal) {
                setEndMonth(endVal.slice(0, 7));
            } else if (startVal) {
                setEndMonth(startVal.slice(0, 7));
            }
        }
    );

    return (
        <form class="grid gap-4 rounded-lg border border-border p-4 sm:grid-cols-2" onSubmit={submit}>
            <div class="sm:col-span-2">
                <h3 class="font-medium">
                    {props.mode === "edit" ? "Edit rule" : props.mode === "replace" ? "Replace schedule" : "New rule"}
                </h3>
                <Show when={props.mode === "replace"}>
                    <p class="text-xs text-muted-foreground">
                        A rule with bookings can't change its days or start date, so this creates a new rule from the old one, starting today.
                    </p>
                </Show>
            </div>

            <Field label="Title" class="sm:col-span-2">
                <Input value={title()} onInput={(e) => setTitle(e.currentTarget.value)} placeholder="e.g. Airtel Fiber" />
            </Field>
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
            <Field label="Category" hint="Optional. Funds match on this.">
                <Input list="tx-categories" value={category()} onInput={(e) => setCategory(e.currentTarget.value)} />
            </Field>

            <div class="space-y-1.5 sm:col-span-2">
                <span class="text-sm font-medium">Days of the month</span>
                <div class="grid grid-cols-7 gap-1.5">
                    <For each={Array.from({ length: 31 }, (_, i) => i + 1)}>
                        {(d) => (
                            <button
                                type="button"
                                disabled={locked}
                                aria-pressed={days().includes(d) ? "true" : "false"}
                                class={`h-8 rounded-md border text-xs tabular-nums ${days().includes(d)
                                    ? "border-primary bg-primary text-primary-foreground"
                                    : "border-border text-muted-foreground hover:bg-muted"
                                    } ${locked ? "cursor-not-allowed opacity-50" : ""}`}
                                onClick={() => toggleDay(d)}
                            >
                                {d}
                            </button>
                        )}
                    </For>
                </div>
                <span class="block text-xs text-muted-foreground">
                    Pick one or more. Days past a short month's end (like 31 in February) book on its last day.
                </span>
            </div>

            <Show when={locked}>
                <p class="rounded-md bg-muted/50 p-3 text-xs text-muted-foreground sm:col-span-2">
                    This rule already has {r?.booked_count} booking{r?.booked_count === 1 ? "" : "s"}, so its days and start date are fixed.
                    To change them, set an end date (or pause it) and create a new rule with “Replace schedule”.
                </p>
            </Show>

            <Field label="Start date" hint="Debits book from this date on.">
                <InputGroup>
                    <InputGroupInput
                        id="start-date"
                        placeholder="June 01, 2025"
                        disabled={locked}
                        value={startText()}
                        onInput={(e) => {
                            const text = e.currentTarget.value;
                            setStartText(text);
                            if (!text.trim()) {
                                setStart("");
                                return;
                            }
                            const parsed = new Date(text);
                            if (Number.isNaN(parsed.getTime())) return;
                            const isoDate = /^\d{4}-\d{2}-\d{2}$/.test(text)
                                ? text
                                : new Date(
                                    Date.UTC(
                                        parsed.getFullYear(),
                                        parsed.getMonth(),
                                        parsed.getDate()
                                    )
                                )
                                    .toISOString()
                                    .slice(0, 10);
                            setStart(isoDate);
                            setStartMonth(isoDate.slice(0, 7));
                        }}
                        onKeyDown={(event) => {
                            if (!locked && event.key === "ArrowDown") {
                                event.preventDefault();
                                setStartOpen(true);
                            }
                        }}
                    />
                    <InputGroupAddon align="inline-end">
                        <Popover open={startOpen()} onOpenChange={setStartOpen}>
                            <PopoverTrigger
                                render={(part) => (
                                    <InputGroupButton
                                        {...part}
                                        disabled={locked}
                                        variant="ghost"
                                        size="icon-xs"
                                        aria-label="Select start date"
                                    >
                                        <svg
                                            width="24"
                                            height="24"
                                            viewBox="0 0 24 24"
                                            fill="none"
                                            stroke="currentColor"
                                            stroke-width="2"
                                            stroke-linecap="round"
                                            stroke-linejoin="round"
                                            aria-hidden="true"
                                        >
                                            <path d="M8 2v3" />
                                            <path d="M16 2v3" />
                                            <rect x="3" y="3" width="18" height="18" rx="2" />
                                            <path d="M3 9h18" />
                                        </svg>
                                    </InputGroupButton>
                                )}
                            />
                            <PopoverContent
                                class="w-auto overflow-hidden p-0"
                                align="end"
                                sideOffset={10}
                            >
                                <Calendar
                                    value={start()}
                                    month={startMonth()}
                                    onMonthChange={setStartMonth}
                                    onValueChange={(selection) => {
                                        if (typeof selection !== "string") return;
                                        setStart(selection);
                                        setStartText(formatIsoDate(selection));
                                        setStartOpen(false);
                                    }}
                                />
                            </PopoverContent>
                        </Popover>
                    </InputGroupAddon>
                </InputGroup>
            </Field>

            <Field label="End date" hint="Optional. Nothing books after it.">
                <InputGroup>
                    <InputGroupInput
                        id="end-date"
                        placeholder="Optional"
                        value={endText()}
                        onInput={(e) => {
                            const text = e.currentTarget.value;
                            setEndText(text);
                            if (!text.trim()) {
                                setEnd("");
                                return;
                            }
                            const parsed = new Date(text);
                            if (Number.isNaN(parsed.getTime())) return;
                            const isoDate = /^\d{4}-\d{2}-\d{2}$/.test(text)
                                ? text
                                : new Date(
                                    Date.UTC(
                                        parsed.getFullYear(),
                                        parsed.getMonth(),
                                        parsed.getDate()
                                    )
                                )
                                    .toISOString()
                                    .slice(0, 10);
                            if (start() && isoDate < start()) return;
                            setEnd(isoDate);
                            setEndMonth(isoDate.slice(0, 7));
                        }}
                        onKeyDown={(event) => {
                            if (event.key === "ArrowDown") {
                                event.preventDefault();
                                setEndOpen(true);
                            }
                        }}
                    />
                    <InputGroupAddon align="inline-end">
                        <Popover open={endOpen()} onOpenChange={setEndOpen}>
                            <PopoverTrigger
                                render={(part) => (
                                    <InputGroupButton
                                        {...part}
                                        variant="ghost"
                                        size="icon-xs"
                                        aria-label="Select end date"
                                    >
                                        <svg
                                            width="24"
                                            height="24"
                                            viewBox="0 0 24 24"
                                            fill="none"
                                            stroke="currentColor"
                                            stroke-width="2"
                                            stroke-linecap="round"
                                            stroke-linejoin="round"
                                            aria-hidden="true"
                                        >
                                            <path d="M8 2v3" />
                                            <path d="M16 2v3" />
                                            <rect x="3" y="3" width="18" height="18" rx="2" />
                                            <path d="M3 9h18" />
                                        </svg>
                                    </InputGroupButton>
                                )}
                            />
                            <PopoverContent
                                class="w-auto overflow-hidden p-0"
                                align="end"
                                sideOffset={10}
                            >
                                <Calendar
                                    value={end()}
                                    min={start() || undefined}
                                    month={endMonth()}
                                    onMonthChange={setEndMonth}
                                    onValueChange={(selection) => {
                                        if (typeof selection !== "string") return;
                                        if (start() && selection < start()) return;
                                        setEnd(selection);
                                        setEndText(formatIsoDate(selection));
                                        setEndOpen(false);
                                    }}
                                />
                            </PopoverContent>
                        </Popover>
                    </InputGroupAddon>
                </InputGroup>
            </Field>

            <Field label="Description" class="sm:col-span-2">
                <Textarea class="w-full" value={description()} onInput={(e) => setDescription(e.currentTarget.value)} />
            </Field>

            <label class="flex items-center gap-2 text-sm sm:col-span-2">
                <input type="checkbox" class="accent-primary" checked={active()} onChange={(e) => setActive(e.currentTarget.checked)} />
                Active (books transactions)
            </label>
            <Show when={canEndOld}>
                <label class="flex items-start gap-2 text-sm sm:col-span-2">
                    <input type="checkbox" class="mt-0.5 accent-primary" checked={endOld()} onChange={(e) => setEndOld(e.currentTarget.checked)} />
                    <span>
                        End the old rule yesterday
                        <span class="block text-xs text-muted-foreground">
                            Stops the old and new rule from booking the same payment. If the old rule already booked today, start the new one tomorrow.
                        </span>
                    </span>
                </label>
            </Show>

            <div class="sm:col-span-2">
                <FormFooter error={error()} saving={saving()} onCancel={props.onDone} />
            </div>
        </form>
    );
}

/* ------------------------------ Rule card ------------------------------ */

function RuleCard(props: {
    rule: RecurringRule;
    onEdit: () => void;
    onReplace: () => void;
    onChanged: (old: RecurringRule, saved: RecurringRule) => void;
    onReload: () => void;
}) {
    const [busy, setBusy] = createSignal(false);
    const [error, setError] = createSignal("");
    const [endEditing, setEndEditing] = createSignal(false);
    const [endValue, setEndValue] = createSignal("");

    const status = () => ruleStatus(props.rule);
    const income = () => props.rule.direction === "income";
    const statusClass = () =>
        status() === "active" ? "bg-chart-2/20 text-chart-2" : status() === "paused" ? "bg-muted text-muted-foreground" : "bg-destructive/15 text-destructive";

    async function run(fn: () => Promise<void>) {
        setBusy(true);
        setError("");
        try {
            await fn();
        } catch (err) {
            setError(errMsg(err));
            // A scheduler tick may have booked the rule while this was open: show its real state
            if (err instanceof ApiError && err.status === 409) props.onReload();
        } finally {
            setBusy(false);
        }
    }

    const patch = (p: RecurringPatch, done: string) =>
        run(async () => {
            const saved = await patchRecurring(props.rule.id, p);
            props.onChanged(props.rule, saved);
            setEndEditing(false);
            toast.success(done);
        });

    const remove = () => {
        if (!window.confirm(`Delete “${props.rule.merchant}”? This can't be undone.`)) return;
        void run(async () => {
            await deleteRecurring(props.rule.id);
            props.onReload();
            toast.success("Rule deleted");
        });
    };

    const openEnd = () => {
        setEndValue(props.rule.end_date ?? "");
        setEndEditing(true);
    };

    const saveEnd = () => {
        const v = endValue().trim();
        if (v !== "" && !isValidDate(v)) return setError("Pick a valid date.");
        if (v !== "" && v < props.rule.start_date) return setError("The end date can't be before the start date.");
        void patch({ end_date: v === "" ? null : v }, v === "" ? "End date cleared" : "End date set");
    };

    return (
        <div class="space-y-2 rounded-lg border border-border p-3">
            <div class="flex items-start justify-between gap-3">
                <div class="min-w-0 space-y-1">
                    <div class="flex flex-wrap items-center gap-2">
                        <span class="font-medium break-words">{props.rule.merchant}</span>
                        <span class={`rounded px-1.5 py-0.5 text-[11px] capitalize ${statusClass()}`}>{status()}</span>
                    </div>
                    <Show when={props.rule.description}>
                        <div class="text-xs text-muted-foreground break-words">{props.rule.description}</div>
                    </Show>
                    <div class="text-xs text-muted-foreground">
                        {daysText(props.rule.days_of_month)} · from {formatDay(props.rule.start_date)}
                        <Show when={props.rule.end_date}> · until {formatDay(props.rule.end_date ?? "")}</Show>
                    </div>
                    <div class="flex flex-wrap items-center gap-1.5 text-[11px] text-muted-foreground">
                        <span class="rounded bg-muted px-1.5 py-0.5">{props.rule.method}</span>
                        <Show when={props.rule.category}>
                            <span class="rounded bg-muted px-1.5 py-0.5">{props.rule.category}</span>
                        </Show>
                        <span>
                            {props.rule.booked_count} booked
                        </span>
                    </div>
                </div>
                <div class={`shrink-0 font-medium tabular-nums ${income() ? "text-chart-2" : ""}`}>
                    {income() ? "+" : "−"}
                    {formatINR(props.rule.amount_minor)}
                </div>
            </div>

            <Show when={endEditing()}>
                <div class="flex flex-wrap items-center gap-2">
                    <Input
                        type="date"
                        class="w-44"
                        aria-label="End date"
                        min={props.rule.start_date}
                        value={endValue()}
                        onInput={(e) => setEndValue(e.currentTarget.value)}
                    />
                    <Button size="sm" disabled={busy()} onClick={saveEnd}>
                        Save
                    </Button>
                    <Show when={props.rule.end_date}>
                        <Button size="sm" variant="outline" disabled={busy()} onClick={() => patch({ end_date: null }, "End date cleared")}>
                            Clear
                        </Button>
                    </Show>
                    <Button size="sm" variant="ghost" onClick={() => setEndEditing(false)}>
                        Cancel
                    </Button>
                </div>
            </Show>

            <Show when={props.rule.schedule_locked}>
                <p class="text-xs text-muted-foreground">
                    Has bookings, so its days and start date are fixed. Pause it, set an end date, or replace the schedule.
                </p>
            </Show>
            <Show when={error()}>
                <p class="text-xs text-destructive">{error()}</p>
            </Show>

            <div class="flex flex-wrap gap-2">
                <Button size="sm" variant="ghost" onClick={props.onEdit}>
                    <PencilIcon /> Edit
                </Button>
                <Show when={status() !== "ended"}>
                    <Button
                        size="sm"
                        variant="outline"
                        disabled={busy()}
                        onClick={() => patch({ active: !props.rule.active }, props.rule.active ? "Rule paused" : "Rule resumed")}
                    >
                        {props.rule.active ? "Pause" : "Resume"}
                    </Button>
                </Show>
                <Button size="sm" variant="outline" disabled={busy()} onClick={openEnd}>
                    {props.rule.end_date ? "Change end date" : "Set end date"}
                </Button>
                <Show
                    when={props.rule.schedule_locked}
                    fallback={
                        <Button size="sm" variant="destructive" disabled={busy()} onClick={remove}>
                            Delete
                        </Button>
                    }
                >
                    <Button size="sm" variant="outline" disabled={busy()} onClick={props.onReplace}>
                        Replace schedule
                    </Button>
                </Show>
            </div>
        </div>
    );
}

/* ------------------------------ List ------------------------------ */

function RuleList(props: {
    data: RecurringRuleList;
    filter: "all" | "active";
    onFilter: (f: "all" | "active") => void;
    onNew: () => void;
    onEdit: (r: RecurringRule) => void;
    onReplace: (r: RecurringRule) => void;
    onChanged: (old: RecurringRule, saved: RecurringRule) => void;
    onReload: () => void;
}) {
    const running = () => props.data.items.filter((r) => ruleStatus(r) === "active");
    const stopped = () => props.data.items.filter((r) => ruleStatus(r) !== "active");

    const card = (r: RecurringRule) => (
        <RuleCard rule={r} onEdit={() => props.onEdit(r)} onReplace={() => props.onReplace(r)} onChanged={props.onChanged} onReload={props.onReload} />
    );

    return (
        <div class="space-y-4">
            <div class="flex items-center justify-between gap-2">
                <div class="flex gap-1">
                    <Button size="sm" variant={props.filter === "all" ? "secondary" : "ghost"} onClick={() => props.onFilter("all")}>
                        All
                    </Button>
                    <Button size="sm" variant={props.filter === "active" ? "secondary" : "ghost"} onClick={() => props.onFilter("active")}>
                        Active only
                    </Button>
                </div>
                <Button size="sm" onClick={props.onNew}>
                    <PlusIcon /> New rule
                </Button>
            </div>

            <Show when={props.data.items.length > 0} fallback={<p class="text-sm text-muted-foreground">No recurring rules yet.</p>}>
                <div class="space-y-3">
                    <For each={running()}>{(r) => card(r)}</For>
                </div>
                <Show when={props.filter === "all" && stopped().length > 0}>
                    <div class="space-y-3">
                        <h3 class="pt-2 text-xs font-semibold uppercase tracking-wide text-muted-foreground">Paused and ended</h3>
                        <For each={stopped()}>{(r) => card(r)}</For>
                    </div>
                </Show>
            </Show>
        </div>
    );
}

/* ------------------------------ Panel + drawer ------------------------------ */

function RecurringPanel(props: { onBooked: () => void; }) {
    const [view, setView] = createSignal<View>({ kind: "list" });
    const [filter, setFilter] = createSignal<"all" | "active">("all");
    // Bumped after every change so the list is fetched again (booked_count and schedule_locked come from the server)
    const [version, setVersion] = createSignal(0);
    const rules = createMemo(() => {
        version();
        return fetchRecurring();
    });
    const reload = () => setVersion((v) => v + 1);

    // Every view change creates a new object, so <For> re-creates the form (fresh initial values).
    const formViews = () => {
        const v = view();
        return v.kind === "list" ? [] : [v];
    };

    // POST and PATCH book any due occurrences before they respond. When that added transactions,
    // tell the page so it reloads its feed (nothing else about a rule changes past transactions).
    const afterChange = (old: RecurringRule | null, saved: RecurringRule) => {
        reload();
        const added = saved.booked_count - (old?.booked_count ?? 0);
        if (added > 0) {
            props.onBooked();
            toast.success(`${added} scheduled transaction${added === 1 ? "" : "s"} booked`);
        }
    };

    return (
        <div class="space-y-4 pb-4">
            <For each={formViews()}>
                {(v) => {
                    const x = v as Exclude<View, { kind: "list"; }>;
                    return (
                        <RuleForm
                            mode={x.kind}
                            rule={"rule" in x ? x.rule : undefined}
                            onSaved={afterChange}
                            onDone={() => setView({ kind: "list" })}
                            onConflict={reload}
                        />
                    );
                }}
            </For>

            <Show when={view().kind === "list"}>
                <RuleList
                    data={rules()}
                    filter={filter()}
                    onFilter={setFilter}
                    onNew={() => setView({ kind: "new" })}
                    onEdit={(rule) => setView({ kind: "edit", rule })}
                    onReplace={(rule) => setView({ kind: "replace", rule })}
                    onChanged={afterChange}
                    onReload={reload}
                />
            </Show>
        </div>
    );
}

/** "Recurring" button + right-hand drawer to manage recurring rules */
export function RecurringDrawer(props: { onBooked: () => void; }) {
    return (
        <Drawer side="right">
            <DrawerTrigger render={(p) => <Button {...p} variant="outline" />}>
                <RepeatIcon /> Recurring
            </DrawerTrigger>
            <DrawerContent class="data-[side=right]:sm:max-w-lg">
                <DrawerHeader>
                    <DrawerTitle>Recurring payments</DrawerTitle>
                    <DrawerDescription>Bills, subscriptions and income that book themselves on the days you pick.</DrawerDescription>
                </DrawerHeader>
                <div class="no-scrollbar flex-1 overflow-y-auto px-4">
                    <Boundary>
                        <RecurringPanel onBooked={props.onBooked} />
                    </Boundary>
                </div>
                <DrawerFooter>
                    <DrawerClose render={(p) => <Button {...p} variant="outline" />}>Close</DrawerClose>
                </DrawerFooter>
            </DrawerContent>
        </Drawer>
    );
}
