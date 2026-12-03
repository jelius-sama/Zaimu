/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { FileQuestionIcon, ArrowLeftIcon } from "@lucide/solid";
import { Button } from "../components/button";
import {
    Card,
    CardContent,
    CardDescription,
    CardFooter,
    CardHeader,
    CardTitle,
} from "../components/card";

export default function NotFound() {
    return (
        <div class="flex min-h-[calc(100vh-4rem)] items-center justify-center p-4">
            <Card class="w-full max-w-md text-center">
                <CardHeader class="items-center">
                    <div class="mb-2 flex size-12 items-center justify-center rounded-full bg-muted">
                        <FileQuestionIcon class="size-6 text-muted-foreground" />
                    </div>
                    <CardTitle class="text-2xl">404 — Page Not Found</CardTitle>
                    <CardDescription>
                        The page you are looking for doesn't exist or has been moved.
                    </CardDescription>
                </CardHeader>
                <CardContent>
                    <p class="text-sm text-muted-foreground">
                        Double-check the URL or head back to your dashboard.
                    </p>
                </CardContent>
                <CardFooter class="justify-center">
                    <Button as="a" href="/">
                        <ArrowLeftIcon class="mr-2 size-4" />
                        Back to Dashboard
                    </Button>
                </CardFooter>
            </Card>
        </div>
    );
}
