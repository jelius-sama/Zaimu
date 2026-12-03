import { type ComponentProps } from "@solidjs/web";
import { merge, omit } from "solid-js";

import { cn } from "../utils";

type CardProps = ComponentProps<"div"> & {
    size?: "default" | "sm";
};

const Card = (props: CardProps) => {
    const local = merge({ size: "default" } as const, props);
    const others = omit(props, "class", "size");
    return (
        <div
            class={cn("gap-(--card-spacing) overflow-hidden rounded-[min(var(--radius-4xl),24px)] bg-card py-(--card-spacing) text-sm text-card-foreground shadow-sm ring-1 ring-foreground/5 [--card-spacing:--spacing(5)] has-[>img:first-child]:pt-0 data-[size=sm]:[--card-spacing:--spacing(4)] dark:ring-foreground/10 *:[img:first-child]:rounded-t-[min(var(--radius-4xl),24px)] *:[img:last-child]:rounded-b-[min(var(--radius-4xl),24px)] group/card flex flex-col", local.class)}
            data-size={local.size}
            data-slot="card"
            {...others}
        />
    );
};

const CardHeader = (props: ComponentProps<"div">) => (
    <div
        data-slot="card-header"
        {...props}
        class={cn(
            "gap-1.5 rounded-t-[min(var(--radius-4xl),24px)] px-(--card-spacing) [.border-b]:pb-(--card-spacing) group/card-header @container/card-header grid auto-rows-min items-start has-data-[slot=card-action]:grid-cols-[1fr_auto] has-data-[slot=card-description]:grid-rows-[auto_auto]",
            props.class
        )}
    />
);

const CardTitle = (props: ComponentProps<"div">) => (
    <div
        data-slot="card-title"
        {...props}
        class={cn("text-base font-medium", props.class)}
    />
);

const CardDescription = (props: ComponentProps<"div">) => (
    <div
        data-slot="card-description"
        {...props}
        class={cn("text-sm text-muted-foreground", props.class)}
    />
);

const CardAction = (props: ComponentProps<"div">) => (
    <div
        data-slot="card-action"
        {...props}
        class={cn(
            "col-start-2 row-span-2 row-start-1 self-start justify-self-end",
            props.class
        )}
    />
);

const CardContent = (props: ComponentProps<"div">) => (
    <div
        data-slot="card-content"
        {...props}
        class={cn("px-(--card-spacing)", props.class)}
    />
);

const CardFooter = (props: ComponentProps<"div">) => (
    <div
        data-slot="card-footer"
        {...props}
        class={cn("rounded-b-[min(var(--radius-4xl),24px)] px-(--card-spacing) [.border-t]:pt-(--card-spacing) flex items-center", props.class)}
    />
);

export {
    Card,
    CardAction,
    CardContent,
    CardDescription,
    CardFooter,
    CardHeader,
    CardTitle,
    type CardProps
}
