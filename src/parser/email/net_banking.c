/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "net_banking.h"
#include <ctype.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define LIT_LEN(s) (sizeof(s) - 1)

const NetBankingEmailParserNamespace NetBankingParser = NET_BANKING_PARSER_INIT;

typedef struct {
    const char *ptr;
    size_t len;
} Span;

typedef enum {
    ENC_IDENTITY,
    ENC_QUOTED_PRINTABLE,
    ENC_BASE64,
} Encoding;

typedef struct {
    const char *id;    // HTML id attribute to look for
    const char *tag;   // element the id must be on
    const char *label; // used in the "missing field" error
    size_t offset;     // where the String lives inside TransactionAlert
    bool required;
} FieldSpec;

static const FieldSpec FIELDS[] = {
    {"bank", "td", "terminal owner name",
     offsetof(TransactionAlert, terminal_owner), true},
    {"termid", "td", "terminal id", offsetof(TransactionAlert, terminal_id),
     true},
    {"dateTime", "td", "date and time", offsetof(TransactionAlert, timestamp),
     true},
    {"transactionNumber", "td", "transaction number",
     offsetof(TransactionAlert, transaction_number), true},
    {"amount", "td", "amount", offsetof(TransactionAlert, amount), true},
    {"tranType", "td", "transaction type",
     offsetof(TransactionAlert, transaction_type), true},
    {"channel", "td", "channel", offsetof(TransactionAlert, channel), true},
    // Not in the table: it is the <p> inside <div id="transactionText">.
    {"transactionText", "div", "message", offsetof(TransactionAlert, message),
     false},
};

/* ------------------------------------------------------------------------ */
/* Small byte/line helpers                                                  */
/* ------------------------------------------------------------------------ */

static char lower(char c) {
    return (c >= 'A' && c <= 'Z') ? (char)(c + 32) : c;
}

static bool is_space(char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\f' ||
           c == '\v';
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

static const char *find_bytes(Span hay, const char *needle, size_t nlen,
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
                b = lower(b);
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

// `prefix` must be lowercase.
static bool starts_with_ci(const char *p, const char *end, const char *prefix) {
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

/* ------------------------------------------------------------------------ */
/* MIME: find the text/html part and decode its transfer encoding           */
/* ------------------------------------------------------------------------ */

static bool locate_html_part(Span raw, Span *body, Encoding *enc) {
    const char *base = raw.ptr;
    const char *end = raw.ptr + raw.len;

    for (const char *ls = base; ls < end; ls = next_line(ls, end)) {
        if (!starts_with_ci(ls, end, "content-type:")) {
            continue;
        }
        const char *v = ls + LIT_LEN("content-type:");
        while (v < end && (*v == ' ' || *v == '\t')) {
            v++;
        }
        if (!starts_with_ci(v, end, "text/html")) {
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
        *enc = ENC_IDENTITY;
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
            if (starts_with_ci(h, end, "content-transfer-encoding:")) {
                const char *t = h + LIT_LEN("content-transfer-encoding:");
                while (t < end && (*t == ' ' || *t == '\t')) {
                    t++;
                }
                if (starts_with_ci(t, end, "quoted-printable")) {
                    *enc = ENC_QUOTED_PRINTABLE;
                } else if (starts_with_ci(t, end, "base64")) {
                    *enc = ENC_BASE64;
                }
            }
        }

        // The body runs until the next occurrence of the opening boundary at
        // the start of a line (or the end of the message for single-part mail).
        const char *be = end;
        if (delim.len > 0) {
            const char *m = bs;
            while ((m = find_bytes((Span){m, (size_t)(end - m)}, delim.ptr,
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
static char *decode_body(Span in, Encoding enc, size_t *out_len) {
    char *out = malloc(in.len + 1);
    if (!out) {
        return NULL;
    }
    size_t n = 0;

    switch (enc) {
    case ENC_IDENTITY:
        memcpy(out, in.ptr, in.len);
        n = in.len;
        break;
    case ENC_QUOTED_PRINTABLE:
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
    case ENC_BASE64: {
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

/* ------------------------------------------------------------------------ */
/* HTML -> text                                                             */
/* ------------------------------------------------------------------------ */

typedef struct {
    char *buf;
    size_t len;
    bool pending_space;
} TextOut;

// Collapses whitespace runs to one space and drops leading/trailing space.
static void text_put(TextOut *o, char c) {
    if (is_space(c)) {
        if (o->len > 0) {
            o->pending_space = true;
        }
        return;
    }
    if (o->pending_space) {
        o->buf[o->len++] = ' ';
        o->pending_space = false;
    }
    o->buf[o->len++] = c;
}

static void text_put_codepoint(TextOut *o, uint32_t cp) {
    if (cp < 0x80) {
        text_put(o, (char)cp);
    } else if (cp == 0xA0) {
        text_put(o, ' ');
    } else if (cp < 0x800) {
        text_put(o, (char)(0xC0 | (cp >> 6)));
        text_put(o, (char)(0x80 | (cp & 0x3F)));
    } else if (cp < 0x10000) {
        text_put(o, (char)(0xE0 | (cp >> 12)));
        text_put(o, (char)(0x80 | ((cp >> 6) & 0x3F)));
        text_put(o, (char)(0x80 | (cp & 0x3F)));
    } else {
        text_put(o, (char)(0xF0 | (cp >> 18)));
        text_put(o, (char)(0x80 | ((cp >> 12) & 0x3F)));
        text_put(o, (char)(0x80 | ((cp >> 6) & 0x3F)));
        text_put(o, (char)(0x80 | (cp & 0x3F)));
    }
}

// p points at '&'. Returns how many input bytes were consumed, 0 if this is
// not a recognised entity (the '&' is then kept literally).
static size_t decode_entity(const char *p, const char *end, TextOut *o) {
    const char *semi = p + 1;
    while (semi < end && semi - p <= 10 && *semi != ';') {
        semi++;
    }
    if (semi >= end || *semi != ';') {
        return 0;
    }

    const char *name = p + 1;
    size_t nlen = (size_t)(semi - name);
    uint32_t cp = 0;

    if (nlen >= 2 && name[0] == '#') {
        bool hex = name[1] == 'x' || name[1] == 'X';
        size_t i = hex ? 2 : 1;
        if (i >= nlen) {
            return 0;
        }
        for (; i < nlen; i++) {
            int d =
                hex ? hex_val(name[i])
                    : (name[i] >= '0' && name[i] <= '9' ? name[i] - '0' : -1);
            if (d < 0) {
                return 0;
            }
            cp = cp * (hex ? 16u : 10u) + (uint32_t)d;
            if (cp > 0x10FFFF) {
                return 0;
            }
        }
    } else if (nlen == 3 && memcmp(name, "amp", 3) == 0) {
        cp = '&';
    } else if (nlen == 2 && memcmp(name, "lt", 2) == 0) {
        cp = '<';
    } else if (nlen == 2 && memcmp(name, "gt", 2) == 0) {
        cp = '>';
    } else if (nlen == 4 && memcmp(name, "quot", 4) == 0) {
        cp = '"';
    } else if (nlen == 4 && memcmp(name, "apos", 4) == 0) {
        cp = '\'';
    } else if (nlen == 4 && memcmp(name, "nbsp", 4) == 0) {
        cp = ' ';
    } else {
        return 0;
    }

    text_put_codepoint(o, cp);
    return (size_t)(semi - p) + 1;
}

// p is just after '<'. Tags that separate words when stripped.
static bool is_separator_tag(const char *p, const char *end) {
    static const char *const names[] = {"br", "p",  "div", "tr",
                                        "td", "th", "li"};
    if (p < end && *p == '/') {
        p++;
    }
    for (size_t i = 0; i < sizeof names / sizeof names[0]; i++) {
        size_t n = strlen(names[i]);
        if (starts_with_ci(p, end, names[i]) && p + n < end &&
            !isalnum((unsigned char)p[n])) {
            return true;
        }
    }
    return false;
}

// Returns a malloc'd, NUL-terminated string. The result is never longer than
// the input, so one allocation of the input size is enough.
static char *html_text(const char *p, const char *end) {
    char *buf = malloc((size_t)(end - p) + 1);
    if (!buf) {
        return NULL;
    }
    TextOut o = {buf, 0, false};

    while (p < end) {
        if (*p == '<') {
            if (end - p >= 4 && memcmp(p, "<!--", 4) == 0) {
                const char *c = find_bytes(
                    (Span){p + 4, (size_t)(end - (p + 4))}, "-->", 3, false);
                p = c ? c + 3 : end;
                continue;
            }
            if (is_separator_tag(p + 1, end)) {
                text_put(&o, ' ');
            }
            while (p < end && *p != '>') {
                p++;
            }
            if (p < end) {
                p++;
            }
            continue;
        }
        if (*p == '&') {
            size_t used = decode_entity(p, end, &o);
            if (used > 0) {
                p += used;
                continue;
            }
        }
        if ((unsigned char)p[0] == 0xC2 && p + 1 < end &&
            (unsigned char)p[1] == 0xA0) {
            text_put(&o, ' '); // UTF-8 NBSP
            p += 2;
            continue;
        }
        text_put(&o, *p++);
    }

    o.buf[o.len] = '\0';
    return o.buf;
}

// Text of the first <tag ... id="id" ...>...</tag>. The tag name is checked on
// purpose: the email has both <div id="dateTime"> (header) and
// <td id="dateTime"> (the value we want). Does not support nested <tag>s.
static char *element_text(Span html, const char *tag, const char *id) {
    char needle[64];
    int nlen = snprintf(needle, sizeof needle, "id=\"%s\"", id);
    if (nlen <= 0 || (size_t)nlen >= sizeof needle) {
        return NULL;
    }

    const char *end = html.ptr + html.len;
    size_t tlen = strlen(tag);
    const char *cur = html.ptr;

    while (cur < end) {
        const char *hit = find_bytes((Span){cur, (size_t)(end - cur)}, needle,
                                     (size_t)nlen, false);
        if (!hit) {
            return NULL;
        }
        cur = hit + nlen;

        // Must be a whole attribute, not the tail of e.g. data-id="...".
        if (hit == html.ptr || !is_space(hit[-1])) {
            continue;
        }
        // Walk back to the '<' of the tag that carries the attribute.
        const char *lt = hit;
        while (lt > html.ptr && *lt != '<' && *lt != '>') {
            lt--;
        }
        if (*lt != '<' || !starts_with_ci(lt + 1, end, tag) ||
            lt + 1 + tlen >= end || isalnum((unsigned char)lt[1 + tlen])) {
            continue;
        }

        const char *gt =
            find_bytes((Span){hit, (size_t)(end - hit)}, ">", 1, false);
        if (!gt) {
            return NULL;
        }
        char close[16];
        snprintf(close, sizeof close, "</%s", tag);
        const char *ce = find_bytes((Span){gt + 1, (size_t)(end - (gt + 1))},
                                    close, strlen(close), true);
        return html_text(gt + 1, ce ? ce : end);
    }
    return NULL;
}

/* ------------------------------------------------------------------------ */
/* Public API                                                               */
/* ------------------------------------------------------------------------ */

void sbi_alert_destroy(TransactionAlert *alert) {
    if (!alert) {
        return;
    }
    for (size_t i = 0; i < sizeof FIELDS / sizeof FIELDS[0]; i++) {
        String *s = (String *)((char *)alert + FIELDS[i].offset);
        if (s->data) {
            string.destroy(s);
        }
    }
    free(alert);
}

Result sbi_alert_parse(const String raw) {
    if (raw.data == NULL || raw.len == 0) {
        return result.err("empty email");
    }

    Span body;
    Encoding enc;
    if (!locate_html_part((Span){raw.data, raw.len}, &body, &enc)) {
        return result.err("no text/html part found");
    }

    size_t html_len = 0;
    char *html = decode_body(body, enc, &html_len);
    if (!html) {
        return result.err("failed to allocate html buffer");
    }
    Span doc = {html, html_len};

    TransactionAlert *alert = calloc(1, sizeof *alert);
    if (!alert) {
        free(html);
        return result.err("failed to allocate transaction alert");
    }

    for (size_t i = 0; i < sizeof FIELDS / sizeof FIELDS[0]; i++) {
        const FieldSpec *f = &FIELDS[i];
        char *text = element_text(doc, f->tag, f->id);
        if (!text && f->required) {
            char msg[96];
            snprintf(msg, sizeof msg, "missing field: %s", f->label);
            sbi_alert_destroy(alert);
            free(html);
            return result.err(msg);
        }
        String value = string.new(text ? text : "");
        free(text);
        // string.new reports allocation failure as data == NULL with len > 0.
        if (value.data == NULL && value.len > 0) {
            sbi_alert_destroy(alert);
            free(html);
            return result.err("failed to allocate field");
        }
        *(String *)((char *)alert + f->offset) = value;
    }

    free(html);
    return result.ok_ptr(alert);
}
