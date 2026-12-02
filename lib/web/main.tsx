/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import { render } from "@solidjs/web";
import { Loading } from "solid-js";
import { lazy } from "solid-js";
import { createRouter } from "@solidjs/router";

export const Router = createRouter({
    routes: [
        { path: "/", component: lazy(() => import("./pages/sign-in")) },
        { path: "/otp", component: lazy(() => import("./pages/otp")) },
        { path: "/pow", component: lazy(() => import("./pages/pow")) },
        { path: "/error", component: lazy(() => import("./pages/error")) },
        { path: "/blocked", component: lazy(() => import("./pages/blocked")) },
        { path: "*404", component: lazy(() => import("./pages/not-found")) },
    ],
});

const root = document.getElementById("root");

if (!root) {
    throw new Error('Could not find the element with id="root".');
}

const App = () => {
    return (
        <Router>
            {(props) => (
                <Loading
                    fallback={
                        <div class="sa-stage" role="status" aria-label="Loading">
                            <span class="sa-spinner sa-spinner--lg" />
                        </div>
                    }
                >
                    <main>{props.children}</main>
                </Loading>
            )}
        </Router>
    );
};

render(() => <App />, root);
