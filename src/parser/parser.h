/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef PARSER_H_
#define PARSER_H_

#include "cutil.h"
#include "email.h"
#include "statement.h"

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

// TODO: Update name and make PathParamParserNamespace and PathParamParser
extern const PathParamNamespace PathParam;
extern const EmailParserNamespace EmailParser;
extern const StatementParserNamespace StatementParser;

typedef struct {
    bool (*matchWildcard)(String, String);
} WildcardPathParserNamespace;

extern const WildcardPathParserNamespace WildcardPathParser;

#endif // PARSER_H_
