/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef SBI_XLSX_STATEMENT_PARSER_
#define SBI_XLSX_STATEMENT_PARSER_

#include "cutil.h"

typedef struct {
    Result (*parse)(void);
    void (*destroy)(void);
} SBIXLSXStatementParserNamespace;

#endif // SBI_XLSX_STATEMENT_PARSER_
