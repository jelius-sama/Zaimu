import type { ComponentProps } from "@solidjs/web";
import * as DrawerPrimitive from "@ui-sdk/solid/drawer";

import { cn } from "../utils";

export const Drawer = DrawerPrimitive.Drawer;
export const DrawerTrigger = DrawerPrimitive.DrawerTrigger;
export const DrawerClose = DrawerPrimitive.DrawerClose;
export function DrawerOverlay(
    props: Omit<
        ComponentProps<typeof DrawerPrimitive.DrawerBackdrop>,
        "class"
    > & {
        class?: string;
    }
) {
    return (
        <DrawerPrimitive.DrawerBackdrop
            {...props}
            class={cn("bg-black/30 supports-backdrop-filter:backdrop-blur-sm", props.class)}
        />
    );
}

export function DrawerContent(
    props: Omit<ComponentProps<typeof DrawerPrimitive.DrawerContent>, "class"> & {
        class?: string;
    }
) {
    // The SDK positions and moves the sheet. Only its contents and appearance are styled here.
    return (
        <>
            <DrawerOverlay />
            <DrawerPrimitive.DrawerContent
                {...props}
                class={cn(
                    "relative flex h-auto max-h-[90svh] flex-col bg-transparent p-4 text-sm before:absolute before:inset-2 before:-z-10 before:rounded-[min(var(--radius-4xl),24px)] before:border before:border-border before:bg-popover before:shadow-xl data-[side=left]:h-svh data-[side=left]:max-h-none data-[side=left]:max-w-sm data-[side=right]:h-svh data-[side=right]:max-h-none data-[side=right]:max-w-sm",
                    props.class
                )}
            />
        </>
    );
}

export function DrawerHandle(
    props: Omit<ComponentProps<typeof DrawerPrimitive.DrawerHandle>, "class"> & {
        class?: string;
    }
) {
    return (
        <DrawerPrimitive.DrawerHandle
            aria-label="Resize drawer"
            {...props}
            class={cn(
                "mx-auto my-3 h-1 w-24 shrink-0 rounded-full bg-muted",
                props.class
            )}
        />
    );
}
export function DrawerTitle(
    props: Omit<ComponentProps<typeof DrawerPrimitive.DrawerTitle>, "class"> & {
        class?: string;
    }
) {
    return (
        <DrawerPrimitive.DrawerTitle
            {...props}
            class={cn("text-base font-medium text-foreground", props.class)}
        />
    );
}
export function DrawerDescription(
    props: Omit<
        ComponentProps<typeof DrawerPrimitive.DrawerDescription>,
        "class"
    > & {
        class?: string;
    }
) {
    return (
        <DrawerPrimitive.DrawerDescription
            {...props}
            class={cn("text-sm text-muted-foreground", props.class)}
        />
    );
}
export function DrawerHeader(props: ComponentProps<"div">) {
    return (
        <div
            {...props}
            data-slot="drawer-header"
            class={cn("gap-0.5 p-4 md:gap-1.5 md:text-left flex flex-col", props.class)}
        />
    );
}
export function DrawerFooter(props: ComponentProps<"div">) {
    return (
        <div
            {...props}
            data-slot="drawer-footer"
            class={cn("gap-2 p-4 mt-auto flex flex-col", props.class)}
        />
    );
}
