/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Handler

let AuthHandler = AuthHandlerNamespace(
    signIn: sign_in,
    verifyOtp: verify_otp,
    verifyPow: verify_pow,
)
