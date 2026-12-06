/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef UTIL_H_
#define UTIL_H_

typedef struct {
    const char *(*detect)(const char *);
    void (*cleanup)(void);
} Mime;

typedef struct {
    Mime mime;
} UtilNamespace;

extern UtilNamespace Util;

#endif // UTIL_H_
