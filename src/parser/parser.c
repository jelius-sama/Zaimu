/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "parser.h"

const EmailParserNamespace EmailParser = {
    .CardTx = CARD_TRANSACTION_PARSER_INIT,
    .UPITx = UPI_TRANSACTION_PARSER_INIT,
};

const StatementParserNamespace StatementParser = {
    .sbiStatementParser = SBI_STATEMENT_PARSER_INIT,
};
