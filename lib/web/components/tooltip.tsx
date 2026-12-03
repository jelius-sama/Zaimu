type TooltipProps = ComponentProps<typeof SdkTooltip>;
import { type ComponentProps } from "@solidjs/web";
import {
    Tooltip as SdkTooltip,
    TooltipTrigger as SdkTooltipTrigger,
    TooltipContent as SdkTooltipContent,
    TooltipArrow as SdkTooltipArrow
} from "@ui-sdk/solid/tooltip";
import { omit } from "solid-js";

import { cn } from "../utils";
const Tooltip = (props: TooltipProps) => <SdkTooltip {...props} />;
type TooltipTriggerProps = Omit<
    ComponentProps<typeof SdkTooltipTrigger>,
    "class"
> & {
    class?: string;
};
const TooltipTrigger = (props: TooltipTriggerProps) => (
    <SdkTooltipTrigger {...props} />
);
type TooltipContentProps = Omit<
    ComponentProps<typeof SdkTooltipContent>,
    "class"
> & {
    class?: string;
};
const TooltipContent = (props: TooltipContentProps) => {
    const others = omit(props, "class", "children");
    return (
        <>
            <SdkTooltipContent
                class={cn(
                    "inline-flex items-center gap-1.5 rounded-xl px-3 py-1.5 text-xs has-data-[slot=kbd]:pr-1.5 data-ending-style:animate-out data-ending-style:fade-out-0 data-ending-style:zoom-out-95 data-[side=bottom]:slide-in-from-top-2 data-[side=left]:slide-in-from-right-2 data-[side=right]:slide-in-from-left-2 data-[side=top]:slide-in-from-bottom-2 **:data-[slot=kbd]:relative **:data-[slot=kbd]:isolate **:data-[slot=kbd]:z-50 **:data-[slot=kbd]:rounded-lg data-[state=delayed-open]:animate-in data-[state=delayed-open]:fade-in-0 data-[state=delayed-open]:zoom-in-95 data-open:animate-in data-open:fade-in-0 data-open:zoom-in-95 z-50 w-fit max-w-xs origin-(--transform-origin) bg-foreground text-background",
                    props.class
                )}
                {...others}
            >
                {props.children}
                <SdkTooltipArrow class="size-2.5 translate-y-[calc(-50%-2px)] rotate-45 rounded-[2px] data-[side=left]:translate-x-[-1.5px] data-[side=right]:translate-x-[1.5px] z-50 bg-foreground fill-foreground" />
            </SdkTooltipContent>
        </>
    );
};
export { Tooltip, TooltipContent, TooltipTrigger }
