/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { createSignal } from "solid-js";
import { useNavigate } from "@solidjs/router";
import { Alert, Shell, Spinner, EP, applyResponse, getFlow, postJson, readStash } from "./_shared";

export default function Otp() {
    const navigate = useNavigate();
    const info = readStash().otp;
    const [pending, setPending] = createSignal(false);
    const [problem, setProblem] = createSignal<string | null>(null);

    const onSubmit = async (e: Event & { currentTarget: HTMLFormElement; }) => {
        e.preventDefault();
        if (pending()) return;

        const form = new FormData(e.currentTarget);
        const code = String(form.get("code") ?? "").replace(/\s+/g, "");
        const flow = String(form.get("flow") ?? "");

        setProblem(null);
        setPending(true);

        try {
            const res = await postJson(EP.otp, { code, flow });
            applyResponse(res, navigate);
        } catch {
            setProblem("Can't reach Zaimu. Check your connection and try again.");
            setPending(false);
        }
    };

    return (
        <Shell
            icon="key"
            title="Enter your code"
            subtitle={info?.hint ?? "Enter the one-time code from your authenticator to continue."}
        >
            <form class="sa-form" onSubmit={onSubmit} aria-busy={pending() ? "true" : "false"}>
                {problem() ? <Alert>{problem()}</Alert> : null}

                {/* Carries the cookie value the server issued at sign-in. */}
                <input type="hidden" name="flow" value={getFlow()} />

                <div class="sa-field">
                    <label class="sa-label" for="code">One-time code</label>
                    <input
                        class="sa-input sa-otp"
                        id="code"
                        name="code"
                        type="text"
                        inputmode="numeric"
                        autocomplete="one-time-code"
                        placeholder="000000"
                        maxlength={12}
                        required
                        disabled={pending()}
                        ref={(el: HTMLInputElement) => queueMicrotask(() => el.focus())}
                    />
                </div>

                <button class="sa-btn" type="submit" disabled={pending()}>
                    {pending() ? (
                        <>
                            <Spinner /> Verifying…
                        </>
                    ) : (
                        "Verify code"
                    )}
                </button>

                <a class="sa-btn sa-btn--ghost" href="/">Start over</a>
            </form>
        </Shell>
    );
}
