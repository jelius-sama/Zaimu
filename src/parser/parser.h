/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef PARSER_H_
#define PARSER_H_

#include "cutil.h"
#include "email.h"

Result parse_dynamic_path(String, String);

typedef struct {
    void *(*create)(void);
    void (*insert)(void *, String, String);
    void (*destroy)(void *);
    String (*get)(void *, const char *);
} PathParamNamespace;

void *path_param_create(void);
void path_param_insert(void *, String, String);
String path_param_get(void *, const char *);
void path_param_destroy(void *);

extern const PathParamNamespace PathParam;
extern const EmailParserNamespace EmailParser;

#endif // PARSER_H_
