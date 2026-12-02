/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef HANDLER_H_
#define HANDLER_H_

#include "auth/auth.h"
#include "test/test.h"
#include "web/web.h"

typedef struct {
    void (*initialize)(void);
    TestHandlerNamespace test;
    WebHandlerNamespace web;
    AuthHandlerNamespace auth;
} HandlerNamespace;

extern HandlerNamespace Handler;
extern TestHandlerNamespace TestHandler;
extern WebHandlerNamespace WebHandler;
extern AuthHandlerNamespace AuthHandler;

#endif // HANDLER_H_
