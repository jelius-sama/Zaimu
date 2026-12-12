import { type ComponentProps } from "@solidjs/web";
import { omit } from "solid-js";

import { cn } from "../utils";

type TextareaProps = ComponentProps<"textarea">;

const Textarea = (props: TextareaProps) => {
    const others = omit(props, "class", "rows");
    return (
        <textarea
            data-slot="textarea"
            class={cn(
                "resize-none rounded-2xl border border-transparent bg-input/50 px-2.5 py-2 text-base transition-[color,box-shadow] duration-200 focus-visible:border-ring focus-visible:ring-3 focus-visible:ring-ring/30 aria-invalid:border-destructive aria-invalid:ring-3 aria-invalid:ring-destructive/20 md:text-sm dark:aria-invalid:border-destructive/50 dark:aria-invalid:ring-destructive/40 flex min-h-16 w-full outline-none placeholder:text-muted-foreground disabled:cursor-not-allowed disabled:opacity-50",
                props.rows == null && "field-sizing-content",
                props.class
            )}
            rows={props.rows}
            {...others}
        />
    );
};

export { Textarea, type TextareaProps }
