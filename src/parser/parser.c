/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "parser.h"

const EmailParserNamespace EmailParser = {
    .NetBanking = NET_BANKING_PARSER_INIT,
    .UPI = UPI_PARSER_INIT,
};
