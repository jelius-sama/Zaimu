/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { render } from "@solidjs/web";
import { Loading } from "solid-js";
import { lazy } from "solid-js";
import { createRouter } from "@solidjs/router";
import { Toaster } from "./components/toast";
import { BarChart3Icon, ChartCandlestickIcon, ReceiptJapaneseYenIcon, CreditCardIcon, SettingsIcon } from '@lucide/solid';
import { useLocation } from "@solidjs/router";
import { For } from "solid-js";
import {
    Sidebar,
    SidebarContent,
    SidebarGroup,
    SidebarGroupContent,
    SidebarGroupLabel,
    SidebarHeader,
    SidebarMenu,
    SidebarMenuButton,
    SidebarMenuItem,
    useSidebar,
} from "./components/sidebar";
import { SidebarInset, SidebarTrigger, SidebarProvider } from "./components/sidebar";
import { useIsMobile } from "./utils";
import { ScrollArea } from "./components/scroll-area";

const ITEMS = [
    {
        title: "Dashboard",
        url: "/",
        icon: BarChart3Icon,
    },
    {
        title: "Funds",
        url: "/funds",
        icon: ReceiptJapaneseYenIcon,
    },
    {
        title: "Investments",
        url: "/investments",
        icon: ChartCandlestickIcon,
    },
    {
        title: "Transactions",
        url: "/transactions",
        icon: CreditCardIcon,
    },
    {
        title: "Settings",
        url: "/settings",
        icon: SettingsIcon,
    },
];

export const Router = createRouter({
    routes: [
        { path: "/", component: lazy(() => import("./pages/dashboard")) },
        { path: "/settings", component: lazy(() => import("./pages/not-found")) },
        { path: "/investments/:tab?", component: lazy(() => import("./pages/investment")) },
        { path: "/funds/:tab?", component: lazy(() => import("./pages/funds")) },
        { path: "/transactions", component: lazy(() => import("./pages/transactions")) },
        { path: "*404", component: lazy(() => import("./pages/not-found")) },
    ],
});

function AppSidebar() {
    const location = useLocation();
    const sidebarCtx = useSidebar();
    const isMobile = useIsMobile();

    const handleClose = () => {
        if (isMobile()) {
            if (sidebarCtx.openMobile()) sidebarCtx.setOpenMobile(false);
        }
    };

    return (
        <Sidebar collapsible="icon">
            <SidebarHeader class="border-b border-sidebar-border">
                <div class="flex items-center gap-2 py-1 overflow-hidden">
                    <img
                        src="/assets/zaimu.png"
                        class="size-8 shrink-0 rounded-sm bg-sidebar-primary object-cover"
                    />
                    <div class="flex flex-col truncate transition-opacity duration-200 group-data-[collapsible=icon]:opacity-0">
                        <span class="truncate text-sm font-semibold">Zaimu</span>
                        <span class="truncate text-xs text-sidebar-foreground/70">財務</span>
                    </div>
                </div>
            </SidebarHeader>
            <SidebarContent>
                <SidebarGroup>
                    <SidebarGroupLabel>Navigation</SidebarGroupLabel>
                    <SidebarGroupContent>
                        <SidebarMenu>
                            <For each={ITEMS}>
                                {(item) => (
                                    <SidebarMenuItem>
                                        <SidebarMenuButton
                                            onClick={handleClose}
                                            isActive={location.pathname === item.url}
                                            tooltip={item.title}
                                            as="a"
                                            href={item.url}
                                        >
                                            <item.icon />
                                            <span>{item.title}</span>
                                        </SidebarMenuButton>
                                    </SidebarMenuItem>
                                )}
                            </For>
                        </SidebarMenu>
                    </SidebarGroupContent>
                </SidebarGroup>
            </SidebarContent>
        </Sidebar>
    );
}

const root = document.getElementById("root");

if (!root) {
    throw new Error('Could not find the element with id="root".');
}

const App = () => {
    return (
        <Router>
            {(props) => (
                <SidebarProvider>
                    <AppSidebar />
                    <SidebarInset class="min-w-0 overflow-x-hidden">
                        <header class="flex shrink-0 items-center gap-2 border-b border-sidebar-border px-4 h-15.25">
                            <SidebarTrigger class="-ml-2 size-10" />
                        </header>
                        <Loading
                            fallback={
                                <div class="sa-stage" role="status" aria-label="Loading">
                                    <span class="sa-spinner sa-spinner--lg" />
                                </div>
                            }
                        >
                            <ScrollArea
                                type="hover"
                                class="h-[calc(100vh-(var(--spacing)*15))] w-full min-w-0"
                            >
                                {props.children}
                            </ScrollArea>
                        </Loading>
                    </SidebarInset>
                    <Toaster />
                </SidebarProvider>
            )}
        </Router>
    );
};

render(() => <App />, root);
