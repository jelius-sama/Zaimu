import { type ComponentProps, type JSX } from "@solidjs/web";
import { cva, type VariantProps } from "class-variance-authority";
import { omit } from "solid-js";

import { cn } from "../utils";
import { Button, type ButtonProps } from "./button";
import { Input } from "./input";
import { Textarea } from "./textarea";

type InputGroupProps = ComponentProps<"div">;

const InputGroup = (props: InputGroupProps) => (
    <div
        data-slot="input-group"
        role="group"
        {...props}
        class={cn(
            "h-8 rounded-2xl border border-transparent bg-input/50 transition-[color,box-shadow] duration-200 in-data-[slot=combobox-content]:focus-within:border-inherit in-data-[slot=combobox-content]:focus-within:ring-0 has-[[data-slot][aria-invalid=true]]:border-destructive has-[[data-slot][aria-invalid=true]]:ring-3 has-[[data-slot][aria-invalid=true]]:ring-destructive/20 has-[[data-ui=input-group-control]:focus-visible]:border-ring has-[[data-ui=input-group-control]:focus-visible]:ring-3 has-[[data-ui=input-group-control]:focus-visible]:ring-ring/30 has-[>[data-align=block-end]]:h-auto has-[>[data-align=block-end]]:flex-col has-[>[data-align=block-start]]:h-auto has-[>[data-align=block-start]]:flex-col dark:has-[[data-slot][aria-invalid=true]]:ring-destructive/40 has-[>[data-align=block-end]]:[&>input]:pt-3 has-[>[data-align=block-start]]:[&>input]:pb-3 has-[>[data-align=inline-end]]:[&>input]:pr-1.5 has-[>[data-align=inline-start]]:[&>input]:pl-1.5 group/input-group relative flex w-full min-w-0 items-center outline-none has-[>textarea]:h-auto",
            props.class
        )}
    />
);

const inputGroupAddonVariants = cva(
    "h-auto gap-2 py-1.5 text-sm font-medium text-muted-foreground group-data-[disabled=true]/input-group:opacity-50 [&_*]:data-[slot=kbd]:rounded-2xl [&_*]:data-[slot=kbd]:bg-muted-foreground/10 [&_*]:data-[slot=kbd]:px-1.5 [&>svg:not([class*='size-'])]:size-4 flex cursor-text items-center justify-center select-none",
    {
        variants: {
            align: {
                "inline-start": "pl-2 has-[>button]:ml-[-0.3rem] has-[>kbd]:ml-[-0.15rem] order-first",
                "inline-end": "pr-2 has-[>button]:mr-[-0.3rem] has-[>kbd]:mr-[-0.15rem] order-last",
                "block-start":
                    "px-2.5 pt-2 group-has-[>input]/input-group:pt-2 [.border-b]:pb-2 order-first w-full justify-start",
                "block-end":
                    "px-2.5 pb-2 group-has-[>input]/input-group:pb-2 [.border-t]:pt-2 order-last w-full justify-start"
            }
        },
        defaultVariants: {
            align: "inline-start"
        }
    }
);

type InputGroupAddonProps = ComponentProps<"div"> &
    VariantProps<typeof inputGroupAddonVariants>;

const handleInputGroupAddonClick: JSX.EventHandler<
    HTMLDivElement,
    MouseEvent
> = (event) => {
    if ((event.target as HTMLElement).closest("button")) {
        return;
    }
    event.currentTarget.parentElement?.querySelector("input")?.focus();
};

const InputGroupAddon = (props: InputGroupAddonProps) => {
    const others = omit(props, "class", "align");
    const align = () => props.align ?? "inline-start";
    return (
        <div
            role="group"
            data-slot="input-group-addon"
            data-align={align()}
            class={cn(inputGroupAddonVariants({ align: align() }), props.class)}
            onClick={handleInputGroupAddonClick}
            {...others}
        />
    );
};

const inputGroupButtonVariants = cva(
    "gap-2 rounded-2xl text-sm flex items-center shadow-none",
    {
        variants: {
            size: {
                xs: "h-6 gap-1 rounded-xl px-1.5 [&>svg:not([class*='size-'])]:size-3.5",
                sm: "",
                "icon-xs": "size-6 rounded-xl p-0 has-[>svg]:p-0",
                "icon-sm": "size-8 p-0 has-[>svg]:p-0"
            }
        },
        defaultVariants: {
            size: "xs"
        }
    }
);

type InputGroupButtonProps = Omit<ButtonProps, "size"> &
    VariantProps<typeof inputGroupButtonVariants> & {
        type?: "button" | "submit" | "reset";
    };

const InputGroupButton = (props: InputGroupButtonProps) => {
    const others = omit(props, "class", "type", "variant", "size");
    const size = () => props.size ?? "xs";
    const variant = () => props.variant ?? "ghost";
    const type = () => props.type ?? "button";
    return (
        <Button
            type={type()}
            data-size={size()}
            variant={variant()}
            class={cn(inputGroupButtonVariants({ size: size() }), props.class)}
            {...others}
        />
    );
};

type InputGroupTextProps = ComponentProps<"span">;

const InputGroupText = (props: InputGroupTextProps) => (
    <span
        {...props}
        class={cn(
            "gap-2 text-sm text-muted-foreground [&_svg:not([class*='size-'])]:size-4 flex items-center [&_svg]:pointer-events-none",
            props.class
        )}
    />
);

type InputGroupInputProps = ComponentProps<typeof Input>;

const InputGroupInput = (props: InputGroupInputProps) => (
    <Input
        data-slot="input-group-control"
        data-ui="input-group-control"
        {...props}
        class={cn("rounded-none border-0 bg-transparent shadow-none ring-0 focus-visible:ring-0 aria-invalid:ring-0 dark:bg-transparent flex-1", props.class)}
    />
);

type InputGroupTextareaProps = ComponentProps<"textarea">;

const InputGroupTextarea = (props: InputGroupTextareaProps) => (
    <Textarea
        data-slot="input-group-control"
        data-ui="input-group-control"
        {...props}
        class={cn("rounded-none border-0 bg-transparent py-2 shadow-none ring-0 focus-visible:ring-0 aria-invalid:ring-0 dark:bg-transparent flex-1 resize-none", props.class)}
    />
);

export {
    InputGroup,
    InputGroupAddon,
    InputGroupButton,
    InputGroupInput,
    InputGroupText,
    InputGroupTextarea,
    type InputGroupAddonProps,
    type InputGroupButtonProps,
    type InputGroupInputProps,
    type InputGroupProps,
    type InputGroupTextareaProps,
    type InputGroupTextProps
}
