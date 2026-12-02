/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef TEST_H_
#define TEST_H_

#include "cutil.h"

typedef struct {
    void (*initialize)();
    Result (*get)(void *);
    Result (*post)(void *);
} TestHandlerNamespace;

#endif
