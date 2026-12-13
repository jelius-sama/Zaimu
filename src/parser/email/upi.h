/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef UPI_H_
#define UPI_H_

#include "cutil.h"
#include <stdint.h>

typedef enum {
    UPI_PAID,     // "You have successfully paid ..."     (expense)
    UPI_RECEIVED, // "You have successfully received ..." (income)
} UPITransactionType;

/* Strings are owned cutil Strings, NOT NUL-terminated: always use .len.
 * Release the whole struct with FamAppParser.destroy. */
typedef struct {
    UPITransactionType type;
    String
        merchant;  // payee for FAMAPP_PAID, sender (UPI id) for FAMAPP_RECEIVED
    String amount; // as written, commas removed: "1.00", "1.0", "1250.50"
    int64_t amount_paise;  // same value as an integer, 1.00 -> 100 (no float
                           // rounding)
    int64_t timestamp;     // Unix seconds (UTC); the email's IST time converted
    String transaction_id; // "FMPU01a23524-1b32-7070-ac63-ba613395a1de", usable
                           // as a dedupe key
} UPITransaction;

typedef struct {
    // raw: the full RFC 5322 message (e.g. a .eml file). Parses its text/plain
    // part. On success the Result holds a heap FamAppTransaction*.
    Result (*parse)(const String raw);
    void (*destroy)(UPITransaction *tx);
} UPITxEmailParserNamespace;

Result famapp_parse(const String raw);
void famapp_destroy(UPITransaction *tx);

#define UPI_TRANSACTION_PARSER_INIT                                            \
    {.parse = famapp_parse, .destroy = famapp_destroy}

extern const UPITxEmailParserNamespace UPIParser;

#endif // UPI_H_
