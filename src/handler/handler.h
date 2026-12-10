/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef HANDLER_H_
#define HANDLER_H_

#include "auth/auth.h"
#include "test/test.h"
#include "web/web.h"
#include "zaimu/zaimu.h"

typedef struct {
    Result (*get)(void *);
} StaticAssetsHandlerNamespace;

typedef struct {
    void (*initialize)(void);
    TestHandlerNamespace test;
    WebHandlerNamespace web;
    AuthHandlerNamespace auth;
    StaticAssetsHandlerNamespace assets;
    ZaimuHandlerNamespace zaimu;
    Result (*healthCheck)(void *);
} HandlerNamespace;

extern const HandlerNamespace Handler;
extern const TestHandlerNamespace TestHandler;
extern const WebHandlerNamespace WebHandler;
extern const StaticAssetsHandlerNamespace StaticAssetsHandler;
extern const AuthHandlerNamespace AuthHandler;
extern const ZaimuHandlerNamespace ZaimuHandler;

#endif // HANDLER_H_
