/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "cutil.h"
#include "parser/common.h"
#include "xlsx_sheet.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define MAX_COLS 6 // columns A..F

/* This is a scanner for the fixed, machine-generated shape of a worksheet, not
 * an XML parser: no namespaces, no DTDs, no CDATA. It reads exactly what an
 * .xlsx writer produces for <sst>/<si>/<t> and <sheetData>/<row>/<c>/<v>. */

typedef struct {
    const char *name_b, *name_e;
    const char *attr_b, *attr_e;
    bool closing, self_close;
} Tag;

static bool is_ws(char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

// Advances *pp past the next tag and describes it. Declarations, processing
// instructions and comments are skipped. Returns false at the end of input.
static bool next_tag(const char **pp, const char *end, Tag *t) {
    const char *p = *pp;
    for (;;) {
        p = p < end ? memchr(p, '<', (size_t)(end - p)) : NULL;
        if (!p) {
            *pp = end;
            return false;
        }
        if (p + 1 < end && (p[1] == '?' || p[1] == '!')) {
            if (end - p >= 4 && memcmp(p, "<!--", 4) == 0) {
                const char *c = p + 4;
                while (c + 2 < end &&
                       !(c[0] == '-' && c[1] == '-' && c[2] == '>')) {
                    c++;
                }
                p = c + 2 < end ? c + 3 : end;
            } else {
                const char *gt = memchr(p, '>', (size_t)(end - p));
                p = gt ? gt + 1 : end;
            }
            continue;
        }
        break;
    }

    const char *q = p + 1;
    t->closing = q < end && *q == '/';
    if (t->closing) {
        q++;
    }
    t->name_b = q;
    while (q < end && !is_ws(*q) && *q != '>' && *q != '/') {
        q++;
    }
    t->name_e = q;
    t->attr_b = q;

    char quote = 0;
    while (q < end) {
        char c = *q;
        if (quote) {
            if (c == quote) {
                quote = 0;
            }
        } else if (c == '"' || c == '\'') {
            quote = c;
        } else if (c == '>') {
            break;
        }
        q++;
    }
    if (q >= end) {
        *pp = end;
        return false;
    }
    t->self_close = q > t->attr_b && q[-1] == '/';
    t->attr_e = t->self_close ? q - 1 : q;
    *pp = q + 1;
    return true;
}

static bool tag_is(const Tag *t, const char *name) {
    size_t n = strlen(name);
    return (size_t)(t->name_e - t->name_b) == n &&
           memcmp(t->name_b, name, n) == 0;
}

static bool get_attr(const Tag *t, const char *name, const char **vb,
                     const char **ve) {
    size_t nl = strlen(name);
    const char *p = t->attr_b;
    while (p < t->attr_e) {
        while (p < t->attr_e && is_ws(*p)) {
            p++;
        }
        if (p >= t->attr_e) {
            break;
        }
        const char *nb = p;
        while (p < t->attr_e && *p != '=' && !is_ws(*p)) {
            p++;
        }
        size_t len = (size_t)(p - nb);
        while (p < t->attr_e && is_ws(*p)) {
            p++;
        }
        if (p >= t->attr_e || *p != '=' || len == 0) {
            if (p == nb) {
                p++; // stray character, make progress
            }
            continue;
        }
        p++;
        while (p < t->attr_e && is_ws(*p)) {
            p++;
        }
        if (p >= t->attr_e || (*p != '"' && *p != '\'')) {
            return false;
        }
        char quote = *p++;
        const char *b = p;
        while (p < t->attr_e && *p != quote) {
            p++;
        }
        if (len == nl && memcmp(nb, name, nl) == 0) {
            *vb = b;
            *ve = p;
            return true;
        }
        if (p < t->attr_e) {
            p++;
        }
    }
    return false;
}

// Start of the next tag at or after p (end of the text node).
static const char *text_end(const char *p, const char *end) {
    const char *lt = p < end ? memchr(p, '<', (size_t)(end - p)) : NULL;
    return lt ? lt : end;
}

static size_t count_open(const char *xml, size_t len, const char *name) {
    const char *p = xml;
    const char *end = xml + len;
    size_t n = 0;
    Tag t;
    while (next_tag(&p, end, &t)) {
        if (!t.closing && tag_is(&t, name)) {
            n++;
        }
    }
    return n;
}

// Decodes XML text into w and returns the new write position. Handles the
// five predefined entities, numeric references and Excel's _xHHHH_ escapes
// (a carriage return is stored as _x000D_). The output is never longer than
// the input. No NUL is written.
static char *xml_unescape(const char *b, const char *e, char *w) {
    while (b < e) {
        if (*b == '&') {
            const char *semi = b + 1;
            while (semi < e && semi - b <= 10 && *semi != ';') {
                semi++;
            }
            if (semi < e && *semi == ';') {
                const char *nm = b + 1;
                size_t n = (size_t)(semi - nm);
                uint32_t cp = 0;
                bool ok = true;
                if (n >= 2 && nm[0] == '#') {
                    bool hex = nm[1] == 'x' || nm[1] == 'X';
                    size_t i = hex ? 2 : 1;
                    ok = i < n;
                    for (; ok && i < n; i++) {
                        int d =
                            hex ? parser_hex_val(nm[i])
                                : (nm[i] >= '0' && nm[i] <= '9' ? nm[i] - '0'
                                                                : -1);
                        if (d < 0) {
                            ok = false;
                            break;
                        }
                        cp = cp * (hex ? 16u : 10u) + (uint32_t)d;
                        if (cp > 0x10FFFF) {
                            ok = false;
                        }
                    }
                    ok = ok && cp != 0;
                } else if (n == 3 && memcmp(nm, "amp", 3) == 0) {
                    cp = '&';
                } else if (n == 2 && memcmp(nm, "lt", 2) == 0) {
                    cp = '<';
                } else if (n == 2 && memcmp(nm, "gt", 2) == 0) {
                    cp = '>';
                } else if (n == 4 && memcmp(nm, "quot", 4) == 0) {
                    cp = '"';
                } else if (n == 4 && memcmp(nm, "apos", 4) == 0) {
                    cp = '\'';
                } else {
                    ok = false;
                }
                if (ok) {
                    w += parser_utf8_encode(cp, w);
                    b = semi + 1;
                    continue;
                }
            }
        } else if (*b == '_' && e - b >= 7 && b[1] == 'x' && b[6] == '_') {
            int h0 = parser_hex_val(b[2]), h1 = parser_hex_val(b[3]);
            int h2 = parser_hex_val(b[4]), h3 = parser_hex_val(b[5]);
            if (h0 >= 0 && h1 >= 0 && h2 >= 0 && h3 >= 0) {
                uint32_t cp =
                    (uint32_t)((h0 << 12) | (h1 << 8) | (h2 << 4) | h3);
                if (cp != 0 && (cp < 0xD800 || cp > 0xDFFF)) {
                    w += parser_utf8_encode(cp, w);
                    b += 7;
                    continue;
                }
            }
        }
        *w++ = *b++;
    }
    return w;
}

/* ------------------------------------------------------------------------ */
/* xl/sharedStrings.xml                                                     */
/* ------------------------------------------------------------------------ */

// <si><t>text</t></si>, or rich text <si><r><t>a</t></r><r><t>b</t></r></si>.
// Phonetic runs (<rPh>) are not part of the text and are skipped.
static const char *read_shared(const char *xml, size_t len, SbiSheetGrid *g) {
    if (!xml || len == 0) {
        return NULL;
    }
    size_t n = count_open(xml, len, "si");
    g->shared_arena = malloc(len + n + 1);
    g->strings = calloc(n ? n : 1, sizeof *g->strings);
    if (!g->shared_arena || !g->strings) {
        return "out of memory";
    }

    char *w = g->shared_arena;
    const char *p = xml;
    const char *end = xml + len;
    bool in_si = false, in_rph = false;
    size_t idx = 0;
    Tag t;
    while (next_tag(&p, end, &t)) {
        if (tag_is(&t, "si")) {
            if (t.closing || t.self_close) {
                if (in_si || t.self_close) {
                    if (t.self_close && idx < n) {
                        g->strings[idx] = w;
                    }
                    *w++ = '\0';
                    idx++;
                }
                in_si = false;
            } else if (idx < n) {
                g->strings[idx] = w;
                in_si = true;
            } else {
                break;
            }
            in_rph = false;
        } else if (in_si && tag_is(&t, "rPh")) {
            in_rph = !t.closing && !t.self_close;
        } else if (in_si && !in_rph && !t.closing && !t.self_close &&
                   tag_is(&t, "t")) {
            w = xml_unescape(p, text_end(p, end), w);
        }
        if (idx >= n && !in_si) {
            break;
        }
    }
    g->string_count = idx;
    return NULL;
}

/* ------------------------------------------------------------------------ */
/* xl/worksheets/sheetN.xml                                                 */
/* ------------------------------------------------------------------------ */

static int col_from_ref(const char *b, const char *e) {
    int col = 0, n = 0;
    while (b < e && *b >= 'A' && *b <= 'Z') {
        col = col * 26 + (*b - 'A' + 1);
        b++;
        if (++n > 3) {
            return -1;
        }
    }
    return n == 0 ? -1 : col - 1;
}

static const char *read_sheet(const char *xml, size_t len, SbiSheetGrid *g) {
    if (!xml || len == 0) {
        return "empty sheet xml";
    }
    size_t n_rows = count_open(xml, len, "row");
    size_t n_cells = count_open(xml, len, "c");
    g->rows = calloc(n_rows + 1, sizeof *g->rows); // +1: cells before any <row>
    g->cell_arena = malloc(len + n_cells + 1);
    if (!g->rows || !g->cell_arena) {
        return "out of memory";
    }

    char *w = g->cell_arena;
    const char *p = xml;
    const char *end = xml + len;
    SbiSheetRow *cur = NULL;
    int last_col = -1;
    Tag t;

    while (next_tag(&p, end, &t)) {
        if (t.closing) {
            continue;
        }
        if (tag_is(&t, "row")) {
            cur = &g->rows[g->count++];
            last_col = -1;
            continue;
        }
        if (!tag_is(&t, "c")) {
            continue;
        }
        if (!cur) {
            cur = &g->rows[g->count++];
        }

        const char *vb, *ve;
        int col =
            get_attr(&t, "r", &vb, &ve) ? col_from_ref(vb, ve) : last_col + 1;
        if (col >= 0) {
            last_col = col;
        }
        char kind =
            'v'; // s = shared string, i = inline string, v = the <v> text as is
        if (get_attr(&t, "t", &vb, &ve)) {
            if (ve - vb == 1 && *vb == 's') {
                kind = 's';
            } else if (ve - vb == 9 && memcmp(vb, "inlineStr", 9) == 0) {
                kind = 'i';
            }
        }
        if (t.self_close) {
            continue; // styled but empty cell
        }

        const char *vtb = NULL, *vte = NULL;
        char *inline_start = w;
        bool have_inline = false, in_is = false, in_rph = false;
        Tag c;
        while (next_tag(&p, end, &c)) {
            if (c.closing) {
                if (tag_is(&c, "c")) {
                    break;
                }
                if (tag_is(&c, "is")) {
                    in_is = false;
                } else if (tag_is(&c, "rPh")) {
                    in_rph = false;
                }
            } else if (tag_is(&c, "v") && !c.self_close) {
                vtb = p;
                vte = text_end(p, end);
            } else if (tag_is(&c, "is")) {
                in_is = !c.self_close;
            } else if (in_is && tag_is(&c, "rPh")) {
                in_rph = !c.self_close;
            } else if (in_is && !in_rph && tag_is(&c, "t") && !c.self_close) {
                w = xml_unescape(p, text_end(p, end), w);
                have_inline = true;
            }
        }

        const char *text = NULL;
        if (kind == 'i' && have_inline) {
            *w++ = '\0';
            text = inline_start;
        } else if (kind == 's' && vtb) {
            size_t idx = 0;
            const char *d = vtb;
            while (d < vte && is_ws(*d)) {
                d++;
            }
            if (d == vte || *d < '0' || *d > '9') {
                return "unreadable shared string index";
            }
            for (; d < vte && *d >= '0' && *d <= '9'; d++) {
                idx = idx * 10 + (size_t)(*d - '0');
                if (idx > 100000000) {
                    return "unreadable shared string index";
                }
            }
            if (idx >= g->string_count) {
                return "shared string index out of range";
            }
            text = g->strings[idx];
        } else if (kind == 'v' && vtb) {
            char *start = w;
            w = xml_unescape(vtb, vte, w);
            *w++ = '\0';
            text = start;
        }
        if (text && col >= 0 && col < MAX_COLS) {
            cur->cell[col] = text;
        }
    }
    return NULL;
}

/* ------------------------------------------------------------------------ */
/* Public API                                                               */
/* ------------------------------------------------------------------------ */

void sbi_sheet_destroy(SbiSheetGrid *g) {
    if (!g) {
        return;
    }
    free(g->rows);
    free(g->shared_arena);
    free((void *)g->strings);
    free(g->cell_arena);
    free(g);
}

Result sbi_sheet_read(const char *shared_xml, size_t shared_len,
                      const char *sheet_xml, size_t sheet_len) {
    SbiSheetGrid *g = calloc(1, sizeof *g);
    if (!g) {
        return result.err("failed to allocate sheet");
    }
    const char *problem = read_shared(shared_xml, shared_len, g);
    if (!problem) {
        problem = read_sheet(sheet_xml, sheet_len, g);
    }
    if (problem) {
        sbi_sheet_destroy(g);
        return result.err(problem);
    }
    return result.ok_ptr(g);
}

Result sbi_statement_parse_xlsx(const char *shared_xml, size_t shared_len,
                                const char *sheet_xml, size_t sheet_len) {
    Result r = sbi_sheet_read(shared_xml, shared_len, sheet_xml, sheet_len);
    if (!r.is_ok) {
        return r;
    }
    SbiSheetGrid *g = result.unwrap_ptr(&r);
    Result out = sbi_statement_parse(g->rows, g->count);
    sbi_sheet_destroy(g); // the statement owns copies of everything it needs
    return out;
}
