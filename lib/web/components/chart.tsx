/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { createEffect, onCleanup } from "solid-js";
import {
    ArcElement,
    BarController,
    BarElement,
    CategoryScale,
    Chart,
    DoughnutController,
    Filler,
    Legend,
    LinearScale,
    LineController,
    LineElement,
    PointElement,
    Tooltip,
    type ChartConfiguration,
} from "chart.js";

// Register only what we use so esbuild can tree-shake the rest (keeps .rodata small).
// Need another chart type? Register its controller/elements here.
Chart.register(
    ArcElement,
    BarController,
    BarElement,
    CategoryScale,
    DoughnutController,
    Filler,
    Legend,
    LinearScale,
    LineController,
    LineElement,
    PointElement,
    Tooltip,
);

/** Read a CSS custom property from :root (resolved), with a fallback. */
export function cssVar(name: string, fallback: string): string {
    const v = getComputedStyle(document.documentElement).getPropertyValue(name).trim();
    return v || fallback;
}

/**
 * Thin reactive wrapper over Chart.js.
 * `config` is a function so any signal read inside it re-renders the chart
 * (data is patched in place via chart.update(), the canvas is not recreated).
 */
export function ChartCanvas(props: {
    config: () => ChartConfiguration<any>;
    /** Accessible description of the chart */
    label: string;
    /** Size the wrapper, e.g. "h-72" (the chart fills it) */
    class?: string;
}) {
    let canvas!: HTMLCanvasElement;
    let chart: Chart | undefined;

    createEffect(
        () => props.config(),
        (cfg) => {
            if (chart) {
                chart.data = cfg.data;
                chart.options = cfg.options ?? {};
                chart.update();
            } else {
                chart = new Chart(canvas, cfg);
            }
        },
    );

    onCleanup(() => {
        chart?.destroy();
        chart = undefined;
    });

    return (
        <div class={`relative ${props.class ?? "h-72"}`}>
            <canvas ref={canvas} role="img" aria-label={props.label} />
        </div>
    );
}
