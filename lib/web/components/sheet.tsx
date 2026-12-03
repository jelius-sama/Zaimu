// Inline SVG icons from Lucide (https://lucide.dev), ISC License, Copyright (c) Lucide Icons and Contributors.
import { type ComponentProps } from "@solidjs/web";
import {
    Dialog as SdkDialog,
    DialogTrigger as SdkDialogTrigger,
    DialogClose as SdkDialogClose,
    DialogBackdrop as SdkDialogBackdrop,
    DialogContent as SdkDialogContent,
    DialogTitle as SdkDialogTitle,
    DialogDescription as SdkDialogDescription
} from "@ui-sdk/solid/dialog";
import { merge, omit, Show, type Component } from "solid-js";

import { cn } from "../utils";
import { Button } from "./button";

type SheetProps = ComponentProps<typeof SdkDialog>;
const Sheet: Component<SheetProps> = (props) => <SdkDialog {...props} />;

type SheetTriggerProps = Omit<
    ComponentProps<typeof SdkDialogTrigger>,
    "class"
> & {
    class?: string;
};
const SheetTrigger = (props: SheetTriggerProps) => (
    <SdkDialogTrigger {...props} />
);

type SheetCloseProps = Omit<ComponentProps<typeof SdkDialogClose>, "class"> & {
    class?: string;
};
const SheetClose = (props: SheetCloseProps) => <SdkDialogClose {...props} />;

type SheetOverlayProps = Omit<
    ComponentProps<typeof SdkDialogBackdrop>,
    "class"
> & {
    class?: string;
};
const SheetOverlay = (props: SheetOverlayProps) => (
    <SdkDialogBackdrop
        {...props}
        class={cn(
            "fixed inset-0 isolate z-50 bg-black/30 supports-backdrop-filter:backdrop-blur-sm transition-opacity duration-300 ease-out data-[starting-style]:opacity-0 data-[ending-style]:opacity-0",
            props.class
        )}
    />
);

type SheetContentProps = (Omit<
    ComponentProps<typeof SdkDialogContent>,
    "class"
> & {
    class?: string;
    "data-slot"?: string;
}) & {
    side?: "top" | "right" | "bottom" | "left";
    showCloseButton?: boolean;
};
const SheetContent = (props: SheetContentProps) => {
    const others = omit(
        props,
        "children",
        "side",
        "showCloseButton",
        "render",
        "data-slot"
    );
    const renderContent: SheetContentProps["render"] = (part, state) => {
        const attributes = merge(part, () => ({
            "data-slot": props["data-slot"] ?? "sheet-content"
        }));
        return props.render ? (
            props.render(attributes, state)
        ) : (
            <div {...attributes} />
        );
    };
    return (
        <>
            <SheetOverlay />
            <SdkDialogContent
                data-side={props.side ?? "right"}
                {...others}
                class={cn(
                    "fixed z-50 flex flex-col bg-popover bg-clip-padding text-sm text-popover-foreground shadow-xl transition-transform duration-300 ease-out",
                    "data-[side=bottom]:inset-x-0 data-[side=bottom]:bottom-0 data-[side=bottom]:h-auto data-[side=bottom]:border-t data-[side=bottom]:data-[starting-style]:translate-y-full data-[side=bottom]:data-[ending-style]:translate-y-full",
                    "data-[side=left]:inset-y-0 data-[side=left]:left-0 data-[side=left]:h-full data-[side=left]:w-3/4 data-[side=left]:border-r data-[side=left]:sm:max-w-sm data-[side=left]:data-[starting-style]:-translate-x-full data-[side=left]:data-[ending-style]:-translate-x-full",
                    "data-[side=right]:inset-y-0 data-[side=right]:right-0 data-[side=right]:h-full data-[side=right]:w-3/4 data-[side=right]:border-l data-[side=right]:sm:max-w-sm data-[side=right]:data-[starting-style]:translate-x-full data-[side=right]:data-[ending-style]:translate-x-full",
                    "data-[side=top]:inset-x-0 data-[side=top]:top-0 data-[side=top]:h-auto data-[side=top]:border-b data-[side=top]:data-[starting-style]:-translate-y-full data-[side=top]:data-[ending-style]:-translate-y-full",
                    props.class
                )}
                render={renderContent}
            >
                {props.children}
                <Show when={props.showCloseButton !== false}>
                    <SdkDialogClose
                        render={(partProps) => (
                            <Button {...partProps} variant="ghost" size="icon-sm" />
                        )}
                        class="absolute top-4 right-4 bg-secondary"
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
                            <path d="M18 6 6 18" />
                            <path d="m6 6 12 12" />
                        </svg>
                        <span class="sr-only">Close</span>
                    </SdkDialogClose>
                </Show>
            </SdkDialogContent>
        </>
    );
};

type SheetHeaderProps = ComponentProps<"div">;
const SheetHeader = (props: SheetHeaderProps) => (
    <div
        data-slot="sheet-header"
        {...props}
        class={cn("gap-1.5 p-6 flex flex-col", props.class)}
    />
);

type SheetFooterProps = ComponentProps<"div">;
const SheetFooter = (props: SheetFooterProps) => (
    <div
        data-slot="sheet-footer"
        {...props}
        class={cn("gap-2 p-6 mt-auto flex flex-col", props.class)}
    />
);

type SheetTitleProps = Omit<ComponentProps<typeof SdkDialogTitle>, "class"> & {
    class?: string;
};
const SheetTitle = (props: SheetTitleProps) => (
    <SdkDialogTitle {...props} class={cn("text-base font-medium text-foreground", props.class)} />
);

type SheetDescriptionProps = Omit<
    ComponentProps<typeof SdkDialogDescription>,
    "class"
> & {
    class?: string;
};
const SheetDescription = (props: SheetDescriptionProps) => (
    <SdkDialogDescription
        {...props}
        class={cn("text-sm text-muted-foreground", props.class)}
    />
);

export {
    Sheet,
    SheetClose,
    SheetContent,
    SheetDescription,
    SheetFooter,
    SheetHeader,
    SheetTitle,
    SheetTrigger
};
