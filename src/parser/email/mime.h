/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef MIME_H_
#define MIME_H_

#include <stdbool.h>
#include <stddef.h>

/* Borrowed, non-owning view of bytes. NOT a cutil String: never destroy it. */
typedef struct {
    const char *ptr;
    size_t len;
} Span;

typedef enum {
    MIME_ENC_IDENTITY,
    MIME_ENC_QUOTED_PRINTABLE,
    MIME_ENC_BASE64,
} MimeEncoding;

// First occurrence of needle in hay, or NULL. ci = ASCII case-insensitive
// (then needle must be lowercase).
const char *mime_find_bytes(Span hay, const char *needle, size_t nlen, bool ci);

// `prefix` must be lowercase.
bool mime_starts_with_ci(const char *p, const char *end, const char *prefix);

// Finds the first MIME part whose Content-Type starts with `content_type`
// (lowercase, e.g. "text/plain") and returns its raw body and transfer
// encoding. Works for multipart messages and single-part ones.
bool mime_locate_part(Span raw, const char *content_type, Span *body,
                      MimeEncoding *enc);

// Decodes a part body. Returns a malloc'd buffer (len written to out_len) that
// is also NUL-terminated for convenience; the caller frees it. NULL on OOM.
char *mime_decode_body(Span in, MimeEncoding enc, size_t *out_len);

#endif // MIME_H_
