import { clsx, type ClassValue } from "clsx";
import { twMerge } from "tailwind-merge";
import { type ParentComponent, createSignal, onSettled } from "solid-js";

export function cn(...inputs: ClassValue[]) {
    return twMerge(clsx(inputs));
}

export const Fragment: ParentComponent = (props) => props.children;

const MOBILE_BREAKPOINT = 768;

export function useIsMobile(fallback = false) {
    const [isMobile, setIsMobile] = createSignal(fallback);
    onSettled(() => {
        const mql = window.matchMedia(`(max-width: ${MOBILE_BREAKPOINT - 1}px)`);
        const onChange = (event: MediaQueryListEvent | MediaQueryList) => {
            setIsMobile(event.matches);
        };
        mql.addEventListener("change", onChange);
        onChange(mql);
        return () => mql.removeEventListener("change", onChange);
    });
    return isMobile;
}

const inr = new Intl.NumberFormat("en-IN", { style: "currency", currency: "INR" });
const inrCompact = new Intl.NumberFormat("en-IN", {
    style: "currency",
    currency: "INR",
    notation: "compact",
    maximumFractionDigits: 1,
});

export const formatINR = (minor: number) => inr.format(minor / 100);
export const formatINRCompact = (rupees: number) => inrCompact.format(rupees);

export const pad = (n: number) => String(n).padStart(2, "0");

export function currentMonth(): string {
    const d = new Date();
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}`;
}

export function monthLabel(month: string): string {
    const d = new Date(Number(month.slice(0, 4)), Number(month.slice(5, 7)) - 1, 1);
    return d.toLocaleDateString("en-IN", { month: "long", year: "numeric" });
}

export function dayKey(iso: string): string {
    const d = new Date(iso);
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

export const dayLabel = (iso: string) =>
    new Date(iso).toLocaleDateString("en-IN", { weekday: "short", day: "numeric", month: "short" });

export const timeLabel = (iso: string) =>
    new Date(iso).toLocaleTimeString("en-IN", { hour: "2-digit", minute: "2-digit" });

/** Percent change; null when there is no baseline */
export function pctChange(cur: number, prev: number): number | null {
    return prev === 0 ? null : ((cur - prev) / prev) * 100;
}

export const pct = (n: number) => `${n.toFixed(1).replace(/\.0$/, "")}%`;
export const num = (s: string) => (s.trim() === "" ? NaN : Number(s));
export const toMinor = (rupees: number) => Math.round(rupees * 100);
export const errMsg = (e: unknown) => (e instanceof Error ? e.message : "Something went wrong");
