/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "mime.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define LIT_LEN(s) (sizeof(s) - 1)

static char lower(char c) {
    return (c >= 'A' && c <= 'Z') ? (char)(c + 32) : c;
}

static int hex_val(char c) {
    if (c >= '0' && c <= '9') {
        return c - '0';
    }
    if (c >= 'a' && c <= 'f') {
        return c - 'a' + 10;
    }
    if (c >= 'A' && c <= 'F') {
        return c - 'A' + 10;
    }
    return -1;
}

static int b64_val(char c) {
    if (c >= 'A' && c <= 'Z') {
        return c - 'A';
    }
    if (c >= 'a' && c <= 'z') {
        return c - 'a' + 26;
    }
    if (c >= '0' && c <= '9') {
        return c - '0' + 52;
    }
    if (c == '+' || c == '-') {
        return 62;
    }
    if (c == '/' || c == '_') {
        return 63;
    }
    return -1;
}

static const char *line_end(const char *p, const char *end) {
    while (p < end && *p != '\n') {
        p++;
    }
    return p;
}

static const char *next_line(const char *p, const char *end) {
    const char *e = line_end(p, end);
    return e < end ? e + 1 : end;
}

// Start of the line that precedes the one starting at `p` (requires p > base).
static const char *prev_line(const char *base, const char *p) {
    const char *q = p - 1;
    while (q > base && q[-1] != '\n') {
        q--;
    }
    return q;
}

const char *mime_find_bytes(Span hay, const char *needle, size_t nlen,
                            bool ci) {
    if (nlen == 0 || hay.len < nlen) {
        return NULL;
    }
    for (size_t i = 0; i + nlen <= hay.len; i++) {
        size_t k = 0;
        while (k < nlen) {
            char a = hay.ptr[i + k];
            char b = needle[k];
            if (ci) {
                a = lower(a);
            }
            if (a != b) {
                break;
            }
            k++;
        }
        if (k == nlen) {
            return hay.ptr + i;
        }
    }
    return NULL;
}

bool mime_starts_with_ci(const char *p, const char *end, const char *prefix) {
    size_t n = strlen(prefix);
    if ((size_t)(end - p) < n) {
        return false;
    }
    for (size_t i = 0; i < n; i++) {
        if (lower(p[i]) != prefix[i]) {
            return false;
        }
    }
    return true;
}

bool mime_locate_part(Span raw, const char *content_type, Span *body,
                      MimeEncoding *enc) {
    const char *base = raw.ptr;
    const char *end = raw.ptr + raw.len;

    for (const char *ls = base; ls < end; ls = next_line(ls, end)) {
        if (!mime_starts_with_ci(ls, end, "content-type:")) {
            continue;
        }
        const char *v = ls + LIT_LEN("content-type:");
        while (v < end && (*v == ' ' || *v == '\t')) {
            v++;
        }
        if (!mime_starts_with_ci(v, end, content_type)) {
            continue;
        }

        // Walk back to the boundary line that opens this part, if any. Its
        // text is also what closes the part later. hs ends up at the first
        // header line of the part.
        const char *hs = ls;
        Span delim = {NULL, 0};
        while (hs > base) {
            const char *prev = prev_line(base, hs);
            if (end - prev >= 2 && prev[0] == '-' && prev[1] == '-') {
                const char *pe = line_end(prev, end);
                if (pe > prev && pe[-1] == '\r') {
                    pe--;
                }
                delim = (Span){prev, (size_t)(pe - prev)};
                break;
            }
            hs = prev;
        }

        // Read the part headers up to the blank line.
        *enc = MIME_ENC_IDENTITY;
        const char *bs = end;
        for (const char *h = hs; h < end; h = next_line(h, end)) {
            const char *he = line_end(h, end);
            size_t n = (size_t)(he - h);
            if (n > 0 && h[n - 1] == '\r') {
                n--;
            }
            if (n == 0) {
                bs = he < end ? he + 1 : end;
                break;
            }
            if (mime_starts_with_ci(h, end, "content-transfer-encoding:")) {
                const char *t = h + LIT_LEN("content-transfer-encoding:");
                while (t < end && (*t == ' ' || *t == '\t')) {
                    t++;
                }
                if (mime_starts_with_ci(t, end, "quoted-printable")) {
                    *enc = MIME_ENC_QUOTED_PRINTABLE;
                } else if (mime_starts_with_ci(t, end, "base64")) {
                    *enc = MIME_ENC_BASE64;
                }
            }
        }

        // The body runs until the next occurrence of the opening boundary at
        // the start of a line (or the end of the message for single-part mail).
        const char *be = end;
        if (delim.len > 0) {
            const char *m = bs;
            while ((m = mime_find_bytes((Span){m, (size_t)(end - m)}, delim.ptr,
                                        delim.len, false)) != NULL) {
                if (m == bs || m[-1] == '\n') {
                    be = m;
                    break;
                }
                m++;
            }
        }
        // The line break right before a boundary belongs to the boundary.
        if (be > bs && be[-1] == '\n') {
            be--;
        }
        if (be > bs && be[-1] == '\r') {
            be--;
        }

        *body = (Span){bs, (size_t)(be - bs)};
        return true;
    }
    return false;
}

// Output never exceeds the input size for any of the three encodings.
char *mime_decode_body(Span in, MimeEncoding enc, size_t *out_len) {
    char *out = malloc(in.len + 1);
    if (!out) {
        return NULL;
    }
    size_t n = 0;

    switch (enc) {
    case MIME_ENC_IDENTITY:
        if (in.len > 0) {
            memcpy(out, in.ptr, in.len);
        }
        n = in.len;
        break;
    case MIME_ENC_QUOTED_PRINTABLE:
        for (size_t i = 0; i < in.len; i++) {
            char c = in.ptr[i];
            if (c != '=') {
                out[n++] = c;
            } else if (i + 1 < in.len && in.ptr[i + 1] == '\n') {
                i += 1; // soft line break
            } else if (i + 2 < in.len && in.ptr[i + 1] == '\r' &&
                       in.ptr[i + 2] == '\n') {
                i += 2; // soft line break (CRLF)
            } else if (i + 2 < in.len && hex_val(in.ptr[i + 1]) >= 0 &&
                       hex_val(in.ptr[i + 2]) >= 0) {
                out[n++] = (char)((hex_val(in.ptr[i + 1]) << 4) |
                                  hex_val(in.ptr[i + 2]));
                i += 2;
            } else {
                out[n++] = c;
            }
        }
        break;
    case MIME_ENC_BASE64: {
        uint32_t acc = 0;
        int bits = 0;
        for (size_t i = 0; i < in.len; i++) {
            if (in.ptr[i] == '=') {
                break;
            }
            int v = b64_val(in.ptr[i]);
            if (v < 0) {
                continue; // line breaks, spaces
            }
            acc = (acc << 6) | (uint32_t)v;
            bits += 6;
            if (bits >= 8) {
                bits -= 8;
                out[n++] = (char)((acc >> bits) & 0xFF);
            }
        }
        break;
    }
    }

    out[n] = '\0';
    *out_len = n;
    return out;
}
