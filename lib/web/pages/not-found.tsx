/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { Shell } from "./_shared";

export default function NotFound() {
    return (
        <Shell
            icon="compass"
            tone="neutral"
            title="Page not found"
            subtitle="There's nothing at this address."
        >
            <div class="sa-actions">
                <a class="sa-btn sa-btn--ghost" href="/">Go to sign in</a>
            </div>
        </Shell>
    );
}
