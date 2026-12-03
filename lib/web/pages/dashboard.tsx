/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { toast } from "solid-sonner";
import { Button } from "../components/button";

export default function Dashboard() {
    return (
        <div class="flex flex-wrap gap-2">
            <Button variant="outline" onClick={() => toast("Event has been created")}>
                Default
            </Button>
            <Button
                variant="outline"
                onClick={() => toast.success("Event has been created")}
            >
                Success
            </Button>
            <Button
                variant="outline"
                onClick={() =>
                    toast.info("Be at the area 10 minutes before the event time")
                }
            >
                Info
            </Button>
            <Button
                variant="outline"
                onClick={() =>
                    toast.warning("Event start time cannot be earlier than 8am")
                }
            >
                Warning
            </Button>
            <Button
                variant="outline"
                onClick={() => toast.error("Event has not been created")}
            >
                Error
            </Button>
            <Button
                variant="outline"
                onClick={() => {
                    toast.promise<{ name: string; }>(
                        () =>
                            new Promise((resolve) =>
                                setTimeout(() => resolve({ name: "Event" }), 2000)
                            ),
                        {
                            loading: "Loading...",
                            success: (data) => `${data.name} has been created`,
                            error: "Error"
                        }
                    );
                }}
            >
                Promise
            </Button>
        </div>
    );
}
