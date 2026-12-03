import { type ComponentProps } from "@solidjs/web";

import { cn } from "../utils";

const Skeleton = (props: ComponentProps<"div">) => (
    <div
        data-slot="skeleton"
        {...props}
        class={cn("rounded-2xl bg-muted animate-pulse", props.class)}
    />
);

export { Skeleton }
