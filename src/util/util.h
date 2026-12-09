/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef UTIL_H_
#define UTIL_H_

#include <stddef.h>
#include <stdint.h>

typedef struct {
    const char *(*detect)(const char *);
    void (*cleanup)(void);
} Mime;

typedef struct {
    int (*sha256Hex)(const uint8_t *, size_t, char[65]);
} Checksum;

typedef struct {
    Mime mime;
    Checksum checksum;
} UtilNamespace;

extern UtilNamespace Util;

#endif // UTIL_H_
