/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { clearStash, readStash, Shell } from "./_shared";

export default function ErrorPage() {
    const { message, reference } = readStash();

    return (
        <Shell
            icon="alert"
            tone="red"
            title="Couldn't sign you in"
            subtitle={message ?? "Zaimu couldn't complete this sign-in. Check your details and try again."}
        >
            {reference ? (
                <p class="sa-hint">
                    Reference <span class="sa-code">{reference}</span>
                </p>
            ) : null}
            <div class="sa-actions">
                <a class="sa-btn" href="/" onClick={() => clearStash()}>Try again</a>
            </div>
        </Shell>
    );
}
