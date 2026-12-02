/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { createSignal, onSettled } from "solid-js";
import { useNavigate } from "@solidjs/router";
import {
    Alert, Shell, Spinner, EP,
    applyResponse, getFlow, isPow, postJson, readStash, solvePow,
    type PowChallenge,
} from "./_shared";

type Phase = "loading" | "solving" | "submitting" | "failed";

const LABEL: Record<Phase, string> = {
    loading: "Requesting challenge…",
    solving: "Solving challenge in your browser…",
    submitting: "Sending result…",
    failed: "Verification didn't finish.",
};

export default function Pow() {
    const navigate = useNavigate();
    const [phase, setPhase] = createSignal<Phase>("loading");
    const [attempts, setAttempts] = createSignal(0);
    const [problem, setProblem] = createSignal<string | null>(null);
    let cancel: (() => void) | undefined;

    const fail = (msg: string) => {
        setProblem(msg);
        setPhase("failed");
    };

    async function loadChallenge(): Promise<PowChallenge | null> {
        const stashed = readStash().pow;
        if (isPow(stashed)) return stashed;

        // Page was reloaded or opened directly: ask the server for the challenge.
        try {
            const res = await fetch(EP.pow, { credentials: "include", headers: { Accept: "application/json" } });
            const data = await res.json();
            const candidate = data?.pow ?? data;
            return isPow(candidate) ? candidate : null;
        } catch {
            return null;
        }
    }

    async function run() {
        setProblem(null);
        setAttempts(0);
        setPhase("loading");

        const challenge = await loadChallenge();
        if (!challenge) return fail("Zaimu didn't provide a challenge. Start over to get a new one.");

        setPhase("solving");
        try {
            const job = solvePow(challenge, (n) => setAttempts(n));
            cancel = job.cancel;
            const nonce = await job.promise;

            setPhase("submitting");
            const res = await postJson(EP.pow, { flow: getFlow(), challenge: challenge.challenge, nonce });
            applyResponse(res, navigate);
        } catch {
            fail("Couldn't finish the check. Make sure you're on HTTPS and can reach Zaimu, then retry.");
        }
    }

    onSettled(() => {
        run();
        return () => cancel?.();
    });

    return (
        <Shell
            icon="cpu"
            title="Checking your browser"
            subtitle="This service needs a short computation before it lets you in. It runs here and usually takes a few seconds."
        >
            <div class="sa-form">
                {problem() ? <Alert>{problem()}</Alert> : null}

                <div class="sa-status" role="status" aria-live="polite">
                    {phase() === "failed" ? null : <Spinner />}
                    <span>{LABEL[phase()]}</span>
                </div>

                <div
                    class="sa-bar"
                    data-state={phase() === "failed" ? "failed" : "active"}
                    aria-hidden="true"
                />

                <div class="sa-stats" aria-hidden="true">
                    <span>attempts</span>
                    <span>{attempts().toLocaleString()}</span>
                </div>

                {phase() === "failed" ? (
                    <div class="sa-actions">
                        <button class="sa-btn" type="button" onClick={() => run()}>Retry</button>
                        <a class="sa-btn sa-btn--ghost" href="/">Start over</a>
                    </div>
                ) : null}
            </div>
        </Shell>
    );
}
