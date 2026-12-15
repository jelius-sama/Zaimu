/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef SBI_STATEMENT_H_
#define SBI_STATEMENT_H_

#include "cutil.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* One sheet row as a reader hands it over: columns A..F as NUL-terminated
 * text, NULL for an empty cell. Everything in the SBI export is text. */
typedef struct {
    const char *cell[6];
} SbiSheetRow;

/* Values match the `method` CHECK list of the transactions table. */
typedef enum {
    SBI_METHOD_UPI,
    SBI_METHOD_CARD,
    SBI_METHOD_NETBANKING,
    SBI_METHOD_NEFT,
    SBI_METHOD_OTHER,
} SbiMethod;

typedef struct {
    int64_t timestamp;     // Unix seconds (UTC). The statement only has a date, so this is
                           // 12:00 IST plus the row's order within that day.
    int64_t amount_paise;  // always > 0
    bool is_income;        // credit column -> income, debit column -> expense
    SbiMethod method;
    bool recognized;       // false: narration layout unknown (method OTHER, merchant = narration)
    String ref;            // UPI RRN/UTR, NEFT UTR or card transaction number
    bool ref_is_synthetic; // true: no bank reference in the narration; ref is derived from
                           // date/amount/narration so re-imports stay idempotent. Never
                           // match it against other sources.
    String merchant;       // <= 120 bytes, never empty
    String description;    // the narration, line-wrap artifacts removed, whitespace collapsed
    /* UPI rows only (data == NULL otherwise). The bank cuts every one of these
     * to a fixed width, so they are hints, not full values. */
    String upi_bank;       // 4-char bank/PSP code: SBIN, YESB, HDFC, PPIW (all FamApp rows) ...
    String upi_vpa;        // counterparty VPA cut to 10 chars: "9181202446", "XX2446@fam"
    String upi_note;       // first word of the UPI note: "Paid", "UPI", "-", "Noti" ...
    int64_t balance_paise; // running balance after this row
} SbiStatementRow;

typedef struct {
    SbiStatementRow *rows; // in statement order
    size_t count;
    bool verified; // the statement's own summary (counts, totals, brought-forward,
                   // closing balance) matched what was parsed
} SbiStatement;

typedef struct {
    // rows: every row of the sheet, in order (header block and summary
    // included; the parser finds the table itself). On success the Result
    // holds a heap SbiStatement*. A running-balance or summary mismatch is an
    // error, so a dropped or garbled row never gets through silently.
    Result (*parse)(const SbiSheetRow *rows, size_t count);
    // Same, straight from the two XML members of an .xlsx that has already been
    // unzipped: xl/sharedStrings.xml and the sheet (xl/worksheets/sheet1.xml).
    Result (*parse_xlsx)(const char *shared_strings_xml, size_t shared_strings_len,
                         const char *sheet_xml, size_t sheet_len);
    void (*destroy)(SbiStatement *statement);
} SbiStatementParserNamespace;

Result sbi_statement_parse(const SbiSheetRow *rows, size_t count);
Result sbi_statement_parse_xlsx(const char *shared_strings_xml, size_t shared_strings_len,
                                const char *sheet_xml, size_t sheet_len);
void sbi_statement_destroy(SbiStatement *statement);
const char *sbi_method_name(SbiMethod method); // "UPI", "CARD", ...

#define SBI_STATEMENT_PARSER_INIT                                                              \
    {.parse = sbi_statement_parse,                                                             \
     .parse_xlsx = sbi_statement_parse_xlsx,                                                   \
     .destroy = sbi_statement_destroy}

extern const SbiStatementParserNamespace SbiStatementParser;

#endif // SBI_STATEMENT_H_
