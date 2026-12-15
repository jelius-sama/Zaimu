/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef PARSER_COMMON_H_
#define PARSER_COMMON_H_

#include "cutil.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* IST is UTC+05:30 and has no daylight saving. */
#define PARSER_IST_OFFSET_SECONDS (5 * 3600 + 30 * 60)

// Copies len bytes into a new cutil String (not NUL-terminated, like
// string.new). Returns false on allocation failure.
bool parser_make_string(const char *src, size_t len, String *out);

// Encodes a Unicode code point as UTF-8 into out; returns the length (1..4).
size_t parser_utf8_encode(uint32_t cp, char out[4]);

// 0..15 for a hex digit, -1 for anything else.
int parser_hex_val(char c);

unsigned parser_days_in_month(unsigned year, unsigned month);

// Days since 1970-01-01 for a proleptic Gregorian date, so no timegm or
// Foundation is needed.
int64_t parser_days_from_civil(int64_t y, unsigned m, unsigned d);

#endif // PARSER_COMMON_H_
