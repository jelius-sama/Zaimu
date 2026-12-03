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
