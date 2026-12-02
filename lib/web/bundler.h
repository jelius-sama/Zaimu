/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef BUNDLER_H_
#define BUNDLER_H_

#include "cutil.h"
#include <stddef.h>
#include <stdint.h>
#include <string.h>

typedef struct {
    const char *path;
    const char *mime;
    const uint8_t *data;
    size_t len;
} web_asset;

typedef struct {
    const web_asset *assets;
    size_t count;
    const web_asset *(*GetAsset)(const String path);
} web_namespace;

extern const web_namespace Web;

#endif // BUNDLER_H_
