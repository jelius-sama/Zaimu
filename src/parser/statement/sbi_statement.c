/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "cutil.h"
#include "parser/common.h"
#include "sbi_statement.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

const SbiStatementParserNamespace SbiStatementParser =
    SBI_STATEMENT_PARSER_INIT;

#define MAX_MERCHANT_BYTES 120
#define NOON_IST_SECONDS (12 * 3600)

enum { COL_DATE, COL_DETAILS, COL_REF, COL_DEBIT, COL_CREDIT, COL_BALANCE };

/* Where the pieces of one narration are, as ranges into the wrap-fixed text. */
typedef struct {
    SbiMethod method;
    bool recognized;
    const char *ref_b, *ref_e;
    const char *merchant_b, *merchant_e;
    const char *bank_b, *bank_e;
    const char *vpa_b, *vpa_e;
    const char *note_b, *note_e;
} Narration;

/* ------------------------------------------------------------------------ */
/* Small helpers                                                            */
/* ------------------------------------------------------------------------ */

static bool is_ws(char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

static bool is_digit(char c) { return c >= '0' && c <= '9'; }

static bool is_alnum(char c) {
    return is_digit(c) || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

static bool starts_with(const char *s, const char *prefix) {
    return strncmp(s, prefix, strlen(prefix)) == 0;
}

static const char *cell(const SbiSheetRow *r, int col) {
    return r->cell[col] ? r->cell[col] : "";
}

static bool is_blank(const char *s) {
    for (; *s; s++) {
        if (!is_ws(*s)) {
            return false;
        }
    }
    return true;
}

// "dd/mm/yyyy", nothing else.
static bool parse_date(const char *s, unsigned *y, unsigned *m, unsigned *d) {
    while (is_ws(*s)) {
        s++;
    }
    if (!(is_digit(s[0]) && is_digit(s[1]) && s[2] == '/' && is_digit(s[3]) &&
          is_digit(s[4]) && s[5] == '/' && is_digit(s[6]) && is_digit(s[7]) &&
          is_digit(s[8]) && is_digit(s[9]))) {
        return false;
    }
    *d = (unsigned)((s[0] - '0') * 10 + (s[1] - '0'));
    *m = (unsigned)((s[3] - '0') * 10 + (s[4] - '0'));
    *y = (unsigned)((s[6] - '0') * 1000 + (s[7] - '0') * 100 +
                    (s[8] - '0') * 10 + (s[9] - '0'));
    const char *t = s + 10;
    while (is_ws(*t)) {
        t++;
    }
    if (*t != '\0' || *m < 1 || *m > 12 || *d < 1 ||
        *d > parser_days_in_month(*y, *m)) {
        return false;
    }
    return true;
}

// "1,000.00", "40.00", "0.73CR". sign: +1 for CR, -1 for DR, 0 if no suffix.
static bool parse_money(const char *s, int64_t *paise, int *sign) {
    while (is_ws(*s)) {
        s++;
    }
    int64_t whole = 0;
    int digits = 0;
    while (is_digit(*s) || *s == ',') {
        if (*s != ',') {
            if (++digits > 15) {
                return false;
            }
            whole = whole * 10 + (*s - '0');
        }
        s++;
    }
    if (digits == 0) {
        return false;
    }
    int64_t frac = 0;
    int frac_digits = 0;
    if (*s == '.') {
        s++;
        while (is_digit(*s)) {
            if (++frac_digits > 2) {
                return false;
            }
            frac = frac * 10 + (*s - '0');
            s++;
        }
        if (frac_digits == 0) {
            return false;
        }
        if (frac_digits == 1) {
            frac *= 10;
        }
    }
    int sg = 0;
    if ((s[0] == 'C' || s[0] == 'c') && (s[1] == 'R' || s[1] == 'r')) {
        sg = 1;
        s += 2;
    } else if ((s[0] == 'D' || s[0] == 'd') && (s[1] == 'R' || s[1] == 'r')) {
        sg = -1;
        s += 2;
    }
    while (is_ws(*s)) {
        s++;
    }
    if (*s != '\0') {
        return false;
    }
    *paise = whole * 100 + frac;
    if (sign) {
        *sign = sg;
    }
    return true;
}

static bool parse_count(const char *s, size_t *out) {
    while (is_ws(*s)) {
        s++;
    }
    if (!is_digit(*s)) {
        return false;
    }
    size_t v = 0;
    while (is_digit(*s)) {
        v = v * 10 + (size_t)(*s - '0');
        if (v > 10000000) {
            return false;
        }
        s++;
    }
    while (is_ws(*s)) {
        s++;
    }
    if (*s != '\0') {
        return false;
    }
    *out = v;
    return true;
}

static uint32_t fnv1a(const char *s) {
    uint32_t h = 2166136261u;
    for (; *s; s++) {
        h ^= (unsigned char)*s;
        h *= 16777619u;
    }
    return h;
}

/* ------------------------------------------------------------------------ */
/* Narration                                                                */
/* ------------------------------------------------------------------------ */

// The export wraps the narration at a fixed width, even in the middle of a
// word ("ga\n jay8689@" is "gajay8689@"). The wrap is a newline plus one
// space, so drop both.
static char *wrap_fix(const char *s) {
    size_t n = strlen(s);
    char *out = malloc(n + 1);
    if (!out) {
        return NULL;
    }
    size_t w = 0;
    for (size_t i = 0; i < n; i++) {
        if (s[i] == '\r') {
            continue;
        }
        if (s[i] == '\n') {
            if (i + 1 < n && s[i + 1] == ' ') {
                i++;
            }
            continue;
        }
        out[w++] = s[i];
    }
    out[w] = '\0';
    return out;
}

// Whitespace runs -> one space, trimmed, in place.
static void collapse_ws(char *s) {
    size_t w = 0;
    bool pending = false;
    for (size_t r = 0; s[r]; r++) {
        if (is_ws(s[r])) {
            if (w > 0) {
                pending = true;
            }
            continue;
        }
        if (pending) {
            s[w++] = ' ';
            pending = false;
        }
        s[w++] = s[r];
    }
    s[w] = '\0';
}

static void trim_range(const char **b, const char **e) {
    while (*b < *e && is_ws(**b)) {
        (*b)++;
    }
    while (*e > *b && is_ws((*e)[-1])) {
        (*e)--;
    }
}

static const char *find_double_space(const char *b, const char *e) {
    for (; b + 1 < e; b++) {
        if (b[0] == ' ' && b[1] == ' ') {
            return b;
        }
    }
    return e;
}

// WDL TFR   UPI/DR/670106597761/ROUSHAN /SBIN/gajay8689@/UPI   0097691162095 AT
// 07388 BISHNUPUR
//                   ^ 12-digit UTR      ^name  ^bank ^VPA (cut to 10 chars)
//                   ^note
// The 13-digit number at the end is NOT a per-transaction reference: it repeats
// across different transactions (and weeks), so it is ignored.
static bool parse_upi(const char *s, Narration *n) {
    const char *u = strstr(s, "UPI/DR/");
    if (!u) {
        u = strstr(s, "UPI/CR/");
    }
    if (!u) {
        return false;
    }
    const char *p = u + 7;
    size_t digits = 0;
    while (is_digit(p[digits])) {
        digits++;
    }
    if (digits != 12 || p[12] != '/') {
        return false;
    }
    n->ref_b = p;
    n->ref_e = p + 12;
    p += 13;

    const char *name_end = strchr(p, '/');
    const char *bank_end = name_end ? strchr(name_end + 1, '/') : NULL;
    const char *vpa_end = bank_end ? strchr(bank_end + 1, '/') : NULL;
    if (!vpa_end) {
        return false;
    }
    n->bank_b = name_end + 1;
    n->bank_e = bank_end;
    trim_range(&n->bank_b, &n->bank_e);
    n->vpa_b = bank_end + 1;
    n->vpa_e = vpa_end;
    trim_range(&n->vpa_b, &n->vpa_e);
    n->note_b =
        vpa_end +
        1; // first word only; the rest is the bank's own number and branch
    n->note_e = n->note_b;
    while (*n->note_e && !is_ws(*n->note_e)) {
        n->note_e++;
    }

    n->merchant_b = p;
    n->merchant_e = name_end;
    trim_range(&n->merchant_b, &n->merchant_e);
    if (n->merchant_b == n->merchant_e) { // no name: fall back to the VPA
        n->merchant_b = n->vpa_b;
        n->merchant_e = n->vpa_e;
    }
    return true;
}

// DEP TFR   NEFT*HDFC0000240*HDFCH01441533066*BSE CLEARING LI   0099509044300
// AT 07388 ...
//                 ^ IFSC      ^ UTR             ^ sender name (cut by the bank)
static bool parse_neft(const char *s, Narration *n) {
    const char *u = strstr(s, "NEFT*");
    if (!u) {
        return false;
    }
    const char *ifsc_end = strchr(u + 5, '*');
    if (!ifsc_end) {
        return false;
    }
    const char *utr = ifsc_end + 1;
    const char *utr_end = strchr(utr, '*');
    if (!utr_end || utr_end - utr < 6) {
        return false;
    }
    for (const char *c = utr; c < utr_end; c++) {
        if (!is_alnum(*c)) {
            return false;
        }
    }
    n->ref_b = utr;
    n->ref_e = utr_end;
    const char *rest = utr_end + 1;
    const char *end = rest + strlen(rest);
    n->merchant_b = rest;
    n->merchant_e = find_double_space(rest, end);
    trim_range(&n->merchant_b, &n->merchant_e);
    return true;
}

// POS ATM PURCH   OTHPG 180950   AMAZON WEB SERVICES   MUMBAI
//                 ^gateway ^ card transaction number (the email's "transaction
//                 number")
static bool parse_card(const char *s, Narration *n) {
    const char *u = strstr(s, "POS ATM PURCH");
    if (!u) {
        return false;
    }
    const char *end = s + strlen(s);
    const char *p = u + sizeof("POS ATM PURCH") - 1;
    while (p < end && is_ws(*p)) {
        p++;
    }
    while (p < end && !is_ws(*p)) {
        p++; // gateway code
    }
    while (p < end && is_ws(*p)) {
        p++;
    }
    const char *num = p;
    while (p < end && is_digit(*p)) {
        p++;
    }
    if (p - num < 4 || (p < end && !is_ws(*p))) {
        return false;
    }
    n->ref_b = num;
    n->ref_e = p;

    // "<merchant>   <city>": the city follows the last double space.
    const char *mb = p;
    const char *me = end;
    trim_range(&mb, &me);
    size_t len = (size_t)(me - mb);
    size_t cut = len;
    for (size_t i = len; i >= 2; i--) {
        if (mb[i - 2] == ' ' && mb[i - 1] == ' ') {
            cut = i - 2;
            break;
        }
    }
    n->merchant_b = mb;
    n->merchant_e = mb + cut;
    trim_range(&n->merchant_b, &n->merchant_e);
    return true;
}

// WDL TFR   INB Coin Zerodha   0010996688113 OF NATIONAL SECURITIES CL AT 07388
// ... Internet-banking transfer. Nothing in it is a proven per-transaction
// reference, so the caller derives a synthetic one.
static bool parse_inb(const char *s, Narration *n) {
    const char *u = strstr(s, " INB ");
    if (!u) {
        return false;
    }
    const char *p = u + 5;
    const char *end = p + strlen(p);
    n->merchant_b = p;
    n->merchant_e = find_double_space(p, end);
    trim_range(&n->merchant_b, &n->merchant_e);
    return true;
}

static void classify(const char *fixed, Narration *n) {
    static bool (*const parsers[])(const char *, Narration *) = {
        parse_upi, parse_neft, parse_card, parse_inb};
    static const SbiMethod methods[] = {SBI_METHOD_UPI, SBI_METHOD_NEFT,
                                        SBI_METHOD_CARD, SBI_METHOD_NETBANKING};
    for (size_t i = 0; i < sizeof parsers / sizeof parsers[0]; i++) {
        memset(n, 0, sizeof *n);
        if (parsers[i](fixed, n)) {
            n->method = methods[i];
            n->recognized = true;
            return;
        }
    }
    memset(n, 0, sizeof *n);
    n->method = SBI_METHOD_OTHER;
}

/* ------------------------------------------------------------------------ */
/* Rows                                                                     */
/* ------------------------------------------------------------------------ */

static bool set_string(const char *b, const char *e, size_t cap, String *out) {
    size_t len = (size_t)(e - b);
    if (len > cap) {
        len = cap;
        while (len > 0 && ((unsigned char)b[len] & 0xC0) == 0x80) {
            len--; // do not cut a UTF-8 sequence in half
        }
    }
    return parser_make_string(b, len, out);
}

// Returns NULL on success, or a static message describing what is wrong.
static const char *fill_row(const SbiSheetRow *src, SbiStatement *st, size_t k,
                            uint32_t *ymd) {
    SbiStatementRow *row = &st->rows[k];
    unsigned y, m, d;
    if (!parse_date(cell(src, COL_DATE), &y, &m, &d)) {
        return "unreadable date";
    }

    const char *debit = cell(src, COL_DEBIT);
    const char *credit = cell(src, COL_CREDIT);
    bool has_debit = !is_blank(debit);
    bool has_credit = !is_blank(credit);
    if (has_debit == has_credit) {
        return "expected exactly one of debit or credit";
    }
    int64_t amount;
    if (!parse_money(has_debit ? debit : credit, &amount, NULL) ||
        amount <= 0) {
        return "unreadable amount";
    }
    int64_t balance;
    int sign;
    if (!parse_money(cell(src, COL_BALANCE), &balance, &sign)) {
        return "unreadable balance";
    }
    row->amount_paise = amount;
    row->is_income = has_credit;
    row->balance_paise = sign < 0 ? -balance : balance;

    // Date only in the statement: 12:00 IST (far from any day boundary), plus
    // one second per earlier row of the same day to keep the statement order.
    uint32_t key = y * 10000 + m * 100 + d;
    ymd[k] = key;
    int64_t seq = 0;
    for (size_t j = 0; j < k; j++) {
        if (ymd[j] == key) {
            seq++;
        }
    }
    row->timestamp = parser_days_from_civil(y, m, d) * 86400 +
                     NOON_IST_SECONDS - PARSER_IST_OFFSET_SECONDS + seq;

    char *fixed = wrap_fix(cell(src, COL_DETAILS));
    if (!fixed) {
        return "out of memory";
    }
    size_t flen = strlen(fixed);
    char *desc = malloc(flen + 1);
    if (!desc) {
        free(fixed);
        return "out of memory";
    }
    memcpy(desc, fixed, flen + 1);
    collapse_ws(desc);

    Narration nar;
    classify(fixed, &nar);
    row->method = nar.method;
    row->recognized = nar.recognized;

    bool ok = true;
    const char *problem = NULL;

    if (nar.ref_b && nar.ref_e > nar.ref_b) {
        ok = set_string(nar.ref_b, nar.ref_e, SIZE_MAX, &row->ref);
    } else {
        char base[96];
        char ref[128];
        snprintf(base, sizeof base, "SBI-%04u%02u%02u-%c-%lld-%08x", y, m, d,
                 row->is_income ? 'C' : 'D', (long long)amount, fnv1a(desc));
        size_t blen = strlen(base);
        size_t ordinal = 1;
        for (size_t j = 0; j < k; j++) {
            const String *r = &st->rows[j].ref;
            if (st->rows[j].ref_is_synthetic && r->len > blen &&
                strncmp(r->data, base, blen) == 0 && r->data[blen] == '-') {
                ordinal++;
            }
        }
        snprintf(ref, sizeof ref, "%s-%zu", base, ordinal);
        row->ref_is_synthetic = true;
        ok = parser_make_string(ref, strlen(ref), &row->ref);
    }

    if (ok) {
        if (nar.merchant_b && nar.merchant_e > nar.merchant_b) {
            ok = set_string(nar.merchant_b, nar.merchant_e, MAX_MERCHANT_BYTES,
                            &row->merchant);
        } else if (desc[0] != '\0') {
            ok = set_string(desc, desc + strlen(desc), MAX_MERCHANT_BYTES,
                            &row->merchant);
        } else {
            ok = parser_make_string("Unknown", 7, &row->merchant);
        }
    }
    if (ok) {
        ok = parser_make_string(desc, strlen(desc), &row->description);
    }
    if (ok && nar.bank_e > nar.bank_b) {
        ok = set_string(nar.bank_b, nar.bank_e, SIZE_MAX, &row->upi_bank);
    }
    if (ok && nar.vpa_e > nar.vpa_b) {
        ok = set_string(nar.vpa_b, nar.vpa_e, SIZE_MAX, &row->upi_vpa);
    }
    if (ok && nar.note_e > nar.note_b) {
        ok = set_string(nar.note_b, nar.note_e, SIZE_MAX, &row->upi_note);
    }
    if (!ok) {
        problem = "out of memory";
    }

    free(fixed);
    free(desc);
    return problem;
}

/* ------------------------------------------------------------------------ */
/* Integrity checks                                                         */
/* ------------------------------------------------------------------------ */

// Compares what was parsed with the statement's own "Statement Summary" block.
// *verified stays false when that block is absent. Returns NULL or a message.
static const char *verify_summary(const SbiSheetRow *rows, size_t count,
                                  const SbiStatement *st, bool *verified) {
    *verified = false;
    size_t i = 0;
    while (i < count && !starts_with(cell(&rows[i], 0), "Brought Forward")) {
        i++;
    }
    if (i + 1 >= count || st->count == 0) {
        return NULL;
    }
    const SbiSheetRow *v = &rows[i + 1];
    int64_t brought, total_debit, total_credit, closing;
    int brought_sign, closing_sign;
    size_t debit_count, credit_count;
    if (!parse_money(cell(v, 0), &brought, &brought_sign) ||
        !parse_count(cell(v, 1), &debit_count) ||
        !parse_count(cell(v, 2), &credit_count) ||
        !parse_money(cell(v, 3), &total_debit, NULL) ||
        !parse_money(cell(v, 4), &total_credit, NULL) ||
        !parse_money(cell(v, 5), &closing, &closing_sign)) {
        return "statement summary is unreadable";
    }
    if (brought_sign < 0) {
        brought = -brought;
    }
    if (closing_sign < 0) {
        closing = -closing;
    }

    size_t dc = 0, cc = 0;
    int64_t dsum = 0, csum = 0;
    for (size_t k = 0; k < st->count; k++) {
        if (st->rows[k].is_income) {
            cc++;
            csum += st->rows[k].amount_paise;
        } else {
            dc++;
            dsum += st->rows[k].amount_paise;
        }
    }
    if (dc != debit_count || cc != credit_count) {
        return "summary mismatch: debit/credit row counts differ (a row is "
               "missing or extra)";
    }
    if (dsum != total_debit || csum != total_credit) {
        return "summary mismatch: debit/credit totals differ";
    }
    const SbiStatementRow *first = &st->rows[0];
    if (first->balance_paise -
            (first->is_income ? first->amount_paise : -first->amount_paise) !=
        brought) {
        return "summary mismatch: first row does not follow from the "
               "brought-forward balance";
    }
    if (st->rows[st->count - 1].balance_paise != closing) {
        return "summary mismatch: last balance differs from the closing "
               "balance";
    }
    *verified = true;
    return NULL;
}

/* ------------------------------------------------------------------------ */
/* Public API                                                               */
/* ------------------------------------------------------------------------ */

const char *sbi_method_name(SbiMethod method) {
    switch (method) {
    case SBI_METHOD_UPI:
        return "UPI";
    case SBI_METHOD_CARD:
        return "CARD";
    case SBI_METHOD_NETBANKING:
        return "NETBANKING";
    case SBI_METHOD_NEFT:
        return "NEFT";
    case SBI_METHOD_OTHER:
        break;
    }
    return "OTHER";
}

void sbi_statement_destroy(SbiStatement *st) {
    if (!st) {
        return;
    }
    for (size_t k = 0; k < st->count; k++) {
        SbiStatementRow *r = &st->rows[k];
        if (r->ref.data) {
            string.destroy(&r->ref);
        }
        if (r->merchant.data) {
            string.destroy(&r->merchant);
        }
        if (r->description.data) {
            string.destroy(&r->description);
        }
        if (r->upi_bank.data) {
            string.destroy(&r->upi_bank);
        }
        if (r->upi_vpa.data) {
            string.destroy(&r->upi_vpa);
        }
        if (r->upi_note.data) {
            string.destroy(&r->upi_note);
        }
    }
    free(st->rows);
    free(st);
}

static Result fail(SbiStatement *st, uint32_t *ymd, size_t sheet_row,
                   const char *why) {
    char msg[160];
    if (sheet_row > 0) {
        snprintf(msg, sizeof msg, "sheet row %zu: %s", sheet_row, why);
    } else {
        snprintf(msg, sizeof msg, "%s", why);
    }
    sbi_statement_destroy(st);
    free(ymd);
    return result.err(msg);
}

Result sbi_statement_parse(const SbiSheetRow *rows, size_t count) {
    if (!rows || count == 0) {
        return result.err("empty statement");
    }

    size_t header = 0;
    while (header < count &&
           !(strcmp(cell(&rows[header], COL_DATE), "Date") == 0 &&
             starts_with(cell(&rows[header], COL_DETAILS), "Details"))) {
        header++;
    }
    if (header == count) {
        return result.err("transaction table header not found");
    }

    // The table runs until the first row whose first cell is not a date.
    size_t first = header + 1;
    size_t n = 0;
    unsigned y, m, d;
    while (first + n < count &&
           parse_date(cell(&rows[first + n], COL_DATE), &y, &m, &d)) {
        n++;
    }
    if (n == 0) {
        return result.err("no transactions found");
    }

    SbiStatement *st = calloc(1, sizeof *st);
    uint32_t *ymd = malloc(n * sizeof *ymd);
    if (!st || !ymd) {
        free(st);
        free(ymd);
        return result.err("failed to allocate statement");
    }
    st->rows = calloc(n, sizeof *st->rows);
    if (!st->rows) {
        free(st);
        free(ymd);
        return result.err("failed to allocate statement rows");
    }
    st->count =
        n; // rows are zeroed, so destroy works on a partly filled statement

    for (size_t k = 0; k < n; k++) {
        const char *problem = fill_row(&rows[first + k], st, k, ymd);
        if (problem) {
            return fail(st, ymd, first + k + 1, problem);
        }
    }
    free(ymd);

    // Running balance: every row must follow from the one before it.
    for (size_t k = 1; k < n; k++) {
        const SbiStatementRow *prev = &st->rows[k - 1];
        const SbiStatementRow *cur = &st->rows[k];
        int64_t expected =
            prev->balance_paise +
            (cur->is_income ? cur->amount_paise : -cur->amount_paise);
        if (cur->balance_paise != expected) {
            return fail(st, NULL, first + k + 1,
                        "balance does not follow from the previous row");
        }
    }

    const char *problem = verify_summary(rows, count, st, &st->verified);
    if (problem) {
        return fail(st, NULL, 0, problem);
    }
    return result.ok_ptr(st);
}
