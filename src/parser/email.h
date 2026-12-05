/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef EMAIL_PARSER_H_
#define EMAIL_PARSER_H_

#include "email/net_banking.h"
#include "email/upi.h"

typedef struct {
    NetBankingEmailParserNamespace NetBanking;
    UPIEmailParserNamespace UPI;
} EmailParserNamespace;

#endif // EMAIL_PARSER_H_
