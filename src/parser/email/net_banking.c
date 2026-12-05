/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "mime.h"
#include "net_banking.h"
#include <ctype.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

const NetBankingEmailParserNamespace NetBankingParser = NET_BANKING_PARSER_INIT;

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
/* HTML -> text                                                             */
/* (MIME part lookup and transfer decoding live in mime.c)                  */
/* ------------------------------------------------------------------------ */

static bool is_space(char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\f' ||
           c == '\v';
}

// FIXME: Duplicate code across mime.c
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
        if (mime_starts_with_ci(p, end, names[i]) && p + n < end &&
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
                const char *c = mime_find_bytes(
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
        const char *hit = mime_find_bytes((Span){cur, (size_t)(end - cur)},
                                          needle, (size_t)nlen, false);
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
        if (*lt != '<' || !mime_starts_with_ci(lt + 1, end, tag) ||
            lt + 1 + tlen >= end || isalnum((unsigned char)lt[1 + tlen])) {
            continue;
        }

        const char *gt =
            mime_find_bytes((Span){hit, (size_t)(end - hit)}, ">", 1, false);
        if (!gt) {
            return NULL;
        }
        char close[16];
        snprintf(close, sizeof close, "</%s", tag);
        const char *ce =
            mime_find_bytes((Span){gt + 1, (size_t)(end - (gt + 1))}, close,
                            strlen(close), true);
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
    MimeEncoding enc;
    if (!mime_locate_part((Span){raw.data, raw.len}, "text/html", &body,
                          &enc)) {
        return result.err("no text/html part found");
    }

    size_t html_len = 0;
    char *html = mime_decode_body(body, enc, &html_len);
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
