/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef NET_BANKING_PARSER_H_
#define NET_BANKING_PARSER_H_

#include "cutil.h"

/* Every field is an owned cutil String: whitespace-collapsed
 * Release the whole struct with `EmailParser.NetBanking.destroy()` */
typedef struct {
    String terminal_owner; // "AMAZON WEB SERVICES"
    String terminal_id;    // "89052009"
    String timestamp;      // "Dec 03, 2026, 12:10" (as written in the email)
    String transaction_number; // "180950"
    String amount;             // "732.46" (INR, kept as text on purpose)
    String transaction_type;   // "PURCHASE"
    String channel;            // "POS / ECOM"
    String message; // "The below transaction has been done using ..."
} TransactionAlert;

typedef struct {
    // raw: the full RFC 5322 message (headers + MIME body), e.g. a .eml file.
    // On success the Result holds a heap TransactionAlert* (result.unwrap_ptr).
    Result (*parse)(const String raw);
    void (*destroy)(TransactionAlert *alert);
} NetBankingEmailParserNamespace;

Result sbi_alert_parse(const String raw);
void sbi_alert_destroy(TransactionAlert *alert);

#define NET_BANKING_PARSER_INIT                                                \
    {.parse = sbi_alert_parse, .destroy = sbi_alert_destroy}

#endif // NET_BANKING_PARSER_H_
