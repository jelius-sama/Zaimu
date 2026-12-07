/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

// Small pieces shared by the finance pages. pages/investments.tsx still has its own
// copies of these; switch it over to this file whenever convenient.
// >> Okay, don't forget future me

import { Errored, Loading, Show } from "solid-js";
import { PencilIcon, Trash2Icon } from "@lucide/solid";
import { Button } from "./button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "./card";
import { cssVar } from "./chart";
import { Skeleton } from "./skeleton";
import { errMsg } from "../utils";

/** Theme-aware series colours (--chart-1..5 from styles/input.css) plus three extras */
export const palette = () => [
    cssVar("--chart-1", "#89b4fa"),
    cssVar("--chart-2", "#a6e3a1"),
    cssVar("--chart-3", "#f9e2af"),
    cssVar("--chart-4", "#fab387"),
    cssVar("--chart-5", "#f38ba8"),
    "#94e2d5",
    "#cba6f7",
    "#74c7ec",
];

export function Metric(props: { title: string; value: string; hint?: string; tone?: "good" | "bad"; }) {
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

export function Field(props: { label: string; hint?: string; class?: string; children?: any; }) {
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

export function DivField(props: { label: string; hint?: string; class?: string; children?: any; }) {
    return (
        <div class={`block space-y-1.5 text-sm ${props.class ?? ""}`}>
            <span class="block font-medium">{props.label}</span>
            {props.children}
            <Show when={props.hint}>
                <span class="block text-xs text-muted-foreground">{props.hint}</span>
            </Show>
        </div>
    );
}

export function FormFooter(props: { error: string; saving: boolean; onCancel: () => void; }) {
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

export function RowActions(props: { label: string; onEdit: () => void; onDelete: () => void; }) {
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

/** Error card with retry + skeleton while anything inside is loading */
export function Boundary(props: { children?: any; }) {
    return (
        <Errored
            fallback={(err, reset) => (
                <Card>
                    <CardHeader>
                        <CardTitle>Couldn't load this</CardTitle>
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
                    <div class="space-y-4 w-full p-4">
                        <Skeleton class="h-28" />
                        <Skeleton class="h-72" />
                    </div>
                }
            >
                {props.children}
            </Loading>
        </Errored>
    );
}
