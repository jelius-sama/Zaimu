/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { ServerCrashIcon, RotateCwIcon, HomeIcon } from "@lucide/solid";
import { Button } from "../components/button";
import {
    Card,
    CardContent,
    CardDescription,
    CardFooter,
    CardHeader,
    CardTitle,
} from "../components/card";

export interface ErrorPageProps {
    error?: unknown;
    reset?: () => void;
}

export default function ServerError(props: ErrorPageProps) {
    const handleRetry = () => {
        if (props.reset) {
            props.reset();
        } else {
            window.location.reload();
        }
    };

    return (
        <div class="flex min-h-[calc(100vh-4rem)] items-center justify-center p-4">
            <Card class="w-full max-w-md text-center">
                <CardHeader class="items-center">
                    <div class="mb-2 flex size-12 items-center justify-center rounded-full bg-destructive/10">
                        <ServerCrashIcon class="size-6 text-destructive" />
                    </div>
                    <CardTitle class="text-2xl">500 — Internal Server Error</CardTitle>
                    <CardDescription>
                        Something went wrong on our end while processing your request.
                    </CardDescription>
                </CardHeader>
                <CardContent>
                    <p class="text-sm text-muted-foreground">
                        Please try refreshing the page, or return to the dashboard if the problem persists.
                    </p>
                </CardContent>
                <CardFooter class="justify-center gap-2">
                    <Button variant="outline" onClick={handleRetry}>
                        <RotateCwIcon class="mr-2 size-4" />
                        Try Again
                    </Button>
                    <Button as="a" href="/">
                        <HomeIcon class="mr-2 size-4" />
                        Dashboard
                    </Button>
                </CardFooter>
            </Card>
        </div>
    );
}
