/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef SHIM_H_
#define SHIM_H_

#include "cutil.h"
#include <stddef.h>
#include <stdint.h>

#define AuthAPIPrefix "/_selfauth/api"

// A compiler bug on version 6.3.2 makes it not possible to use `string.vsprint`
// from swift side, we use `cutil_vsprint_bridge` as a temporary workaround
// against that, it works in latest version 6.4.2 so this workaround will be
// removed in the future
static inline String cutil_vsprint_bridge(const char *fmt, va_list args) {
    return string.vsprint(fmt, args);
}

// Forward-declare an opaque struct.
// Swift natively bridges this to `OpaquePointer`.
typedef struct HttpRequest HttpRequest;

// The Swift callback signature
typedef void (*HttpRouteHandler)(HttpRequest *, String, String, String);

// C APIs exposed to Swift
typedef struct {
    void (*start)(const char *, const uint16_t, HttpRouteHandler);
    void (*json)(HttpRequest *, uint16_t, const void *, size_t);
    void (*text)(HttpRequest *, uint16_t, const char *);
    void (*bytes)(HttpRequest *, uint16_t, const void *, size_t, const char *);
    void (*static_bytes)(HttpRequest *, uint16_t, const void *, size_t,
                         const char *);
    void (*html)(HttpRequest *, uint16_t, const char *);
} ServerNamespace;

Result parse_dynamic_path(String, String);

typedef struct {
    void *(*create)(void);
    void (*insert)(void *, String, String);
    void (*destroy)(void *);
    String (*get)(void *, const char *);
} PathParamNamespace;

extern const ServerNamespace Server;

void *path_param_create(void);
void path_param_insert(void *, String, String);
String path_param_get(void *, const char *);
void path_param_destroy(void *);

extern const PathParamNamespace PathParam;

#endif // SHIM_H_
