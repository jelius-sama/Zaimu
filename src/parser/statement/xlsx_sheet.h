/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef SBI_XLSX_SHEET_H_
#define SBI_XLSX_SHEET_H_

#include "cutil.h"
#include "sbi_statement.h"
#include <stddef.h>

/* The cells of one worksheet, columns A..F, resolved to text. Built from the
 * two XML members of an already unzipped .xlsx. */
typedef struct {
    SbiSheetRow *rows; // one per <row> element, in file order (empty rows included)
    size_t count;
    /* private */
    char *shared_arena;
    const char **strings;
    size_t string_count;
    char *cell_arena;
} SbiSheetGrid;

// shared_strings_xml may be NULL/0 if the workbook has no xl/sharedStrings.xml.
// On success the Result holds a heap SbiSheetGrid*; every cell pointer in it
// stays valid until sbi_sheet_destroy.
Result sbi_sheet_read(const char *shared_strings_xml, size_t shared_strings_len,
                      const char *sheet_xml, size_t sheet_len);
void sbi_sheet_destroy(SbiSheetGrid *grid);

#endif // SBI_XLSX_SHEET_H_
