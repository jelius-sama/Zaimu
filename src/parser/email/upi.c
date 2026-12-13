/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "cutil.h"
#include "mime.h"
#include "upi.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

const UPITxEmailParserNamespace FamAppParser = UPI_TRANSACTION_PARSER_INIT;

#define LIT(s) (s), (sizeof(s) - 1)
#define AMOUNT_TEXT_CAP 32 // at most 15 digits + '.' + 2 digits + NUL

/* IST is UTC+05:30. */
#define IST_OFFSET_SECONDS (5 * 3600 + 30 * 60)

typedef struct {
    UPITransactionType type;
    char amount[AMOUNT_TEXT_CAP];
    int64_t paise;
    Span merchant;
    int64_t timestamp;
    Span txn_id;
} Fields;

/* ------------------------------------------------------------------------ */
/* Small scanning helpers                                                   */
/* ------------------------------------------------------------------------ */

static bool is_ws(char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

static bool is_digit(char c) { return c >= '0' && c <= '9'; }

static bool is_alpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

static void skip_ws(const char **pp, const char *end) {
    while (*pp < end && is_ws(**pp)) {
        (*pp)++;
    }
}

// Collapses whitespace runs (including line breaks) to one space and trims the
// ends, in place. Returns the new length.
static size_t collapse_ws(char *s, size_t n) {
    size_t w = 0;
    bool pending = false;
    for (size_t r = 0; r < n; r++) {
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
    return w;
}

// Reads between min_digits and max_digits digits; a longer digit run fails.
static bool read_uint(const char **pp, const char *end, int min_digits,
                      int max_digits, unsigned *out) {
    const char *p = *pp;
    unsigned v = 0;
    int n = 0;
    while (p < end && n < max_digits && is_digit(*p)) {
        v = v * 10 + (unsigned)(*p - '0');
        p++;
        n++;
    }
    if (n < min_digits || (p < end && is_digit(*p))) {
        return false;
    }
    *out = v;
    *pp = p;
    return true;
}

/* ------------------------------------------------------------------------ */
/* Amount: "₹1.00", "₹1.0", "₹1,250.50"                                     */
/* ------------------------------------------------------------------------ */

static bool parse_amount(const char *p, const char *end, const char **after,
                         char *text, int64_t *paise) {
    skip_ws(&p, end);
    // U+20B9 RUPEE SIGN in UTF-8
    if (end - p < 3 || (unsigned char)p[0] != 0xE2 ||
        (unsigned char)p[1] != 0x82 || (unsigned char)p[2] != 0xB9) {
        return false;
    }
    p += 3;
    skip_ws(&p, end);

    size_t n = 0;
    int digits = 0;
    int64_t whole = 0;
    while (p < end && (is_digit(*p) || *p == ',')) {
        if (*p != ',') {
            if (++digits > 15) {
                return false;
            }
            whole = whole * 10 + (*p - '0');
            text[n++] = *p;
        }
        p++;
    }
    if (digits == 0) {
        return false;
    }

    int64_t frac = 0;
    int frac_digits = 0;
    if (p + 1 < end && *p == '.' && is_digit(p[1])) {
        text[n++] = '.';
        p++;
        while (p < end && is_digit(*p)) {
            if (++frac_digits > 2) {
                return false; // not a rupee/paise amount
            }
            frac = frac * 10 + (*p - '0');
            text[n++] = *p;
            p++;
        }
        if (frac_digits == 1) {
            frac *= 10;
        }
    }
    text[n] = '\0';

    *paise = whole * 100 + frac;
    *after = p;
    return true;
}

/* ------------------------------------------------------------------------ */
/* Timestamp: "10:34 AM IST, 02 December 2026"                              */
/* ------------------------------------------------------------------------ */

static const char *const MONTHS[12] = {
    "january", "february", "march",     "april",   "may",      "june",
    "july",    "august",   "september", "october", "november", "december",
};

// Full name or 3-letter abbreviation, any case. Returns 1..12, or 0.
static unsigned month_from_word(const char *w, size_t n) {
    for (unsigned m = 0; m < 12; m++) {
        size_t full = strlen(MONTHS[m]);
        if (n != 3 && n != full) {
            continue;
        }
        size_t i = 0;
        while (i < n) {
            char c = w[i];
            if (c >= 'A' && c <= 'Z') {
                c = (char)(c + 32);
            }
            if (c != MONTHS[m][i]) {
                break;
            }
            i++;
        }
        if (i == n) {
            return m + 1;
        }
    }
    return 0;
}

static unsigned days_in_month(unsigned year, unsigned month) {
    static const unsigned days[12] = {31, 28, 31, 30, 31, 30,
                                      31, 31, 30, 31, 30, 31};
    bool leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    return (month == 2 && leap) ? 29 : days[month - 1];
}

// Days since 1970-01-01 for a proleptic Gregorian date (Howard Hinnant's
// days_from_civil), so no timegm/Foundation is needed.
static int64_t days_from_civil(int64_t y, unsigned m, unsigned d) {
    y -= m <= 2 ? 1 : 0;
    int64_t era = (y >= 0 ? y : y - 399) / 400;
    unsigned yoe = (unsigned)(y - era * 400);
    unsigned mp = m > 2 ? m - 3 : m + 9;
    unsigned doy = (153 * mp + 2) / 5 + d - 1;
    unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + (int64_t)doe - 719468;
}

static bool parse_timestamp(const char *p, const char *end, int64_t *epoch,
                            const char **after) {
    unsigned hour, minute, day, year;

    if (!read_uint(&p, end, 1, 2, &hour) || hour < 1 || hour > 12) {
        return false;
    }
    if (p >= end || *p != ':') {
        return false;
    }
    p++;
    if (!read_uint(&p, end, 2, 2, &minute) || minute > 59) {
        return false;
    }

    skip_ws(&p, end);
    bool pm;
    if (mime_starts_with_ci(p, end, "am")) {
        pm = false;
    } else if (mime_starts_with_ci(p, end, "pm")) {
        pm = true;
    } else {
        return false;
    }
    p += 2;

    skip_ws(&p, end);
    if (!mime_starts_with_ci(p, end, "ist")) {
        return false;
    }
    p += 3;
    skip_ws(&p, end);
    if (p >= end || *p != ',') {
        return false;
    }
    p++;

    skip_ws(&p, end);
    if (!read_uint(&p, end, 1, 2, &day)) {
        return false;
    }
    skip_ws(&p, end);

    const char *word = p;
    while (p < end && is_alpha(*p)) {
        p++;
    }
    unsigned month = month_from_word(word, (size_t)(p - word));
    if (month == 0) {
        return false;
    }

    skip_ws(&p, end);
    if (!read_uint(&p, end, 4, 4, &year)) {
        return false;
    }
    if (day < 1 || day > days_in_month(year, month)) {
        return false;
    }

    int64_t hour24 = (int64_t)(hour % 12) + (pm ? 12 : 0);
    *epoch = days_from_civil(year, month, day) * 86400 + hour24 * 3600 +
             (int64_t)minute * 60 - IST_OFFSET_SECONDS;
    *after = p;
    return true;
}

/* ------------------------------------------------------------------------ */
/* Sentence parsing                                                         */
/* ------------------------------------------------------------------------ */

// t is the whitespace-collapsed text, e.g.
//   "Hey X, You have successfully paid ₹1.00 to NAME at 10:34 AM IST,
//    02 December 2026 with transaction ID FMPU... . If this was not ..."
// Returns NULL on success, or a static error message.
static const char *extract_fields(Span t, Fields *f) {
    const char *end = t.ptr + t.len;
    const char *p;
    const char *prep; // "to " for paid, "from " for received

    const char *hit =
        mime_find_bytes(t, LIT("you have successfully paid"), true);
    if (hit) {
        f->type = UPI_PAID;
        p = hit + sizeof("you have successfully paid") - 1;
        prep = "to ";
    } else {
        hit = mime_find_bytes(t, LIT("you have successfully received"), true);
        if (!hit) {
            return "unable to determine transaction type";
        }
        f->type = UPI_RECEIVED;
        p = hit + sizeof("you have successfully received") - 1;
        prep = "from ";
    }

    // The first amount after the phrase is the transaction amount; the
    // "updated balance" one comes later in the received email.
    if (!parse_amount(p, end, &p, f->amount, &f->paise)) {
        return "no amount found in email";
    }

    skip_ws(&p, end);
    if (!mime_starts_with_ci(p, end, prep)) {
        return "merchant name not found";
    }
    p += strlen(prep);

    // The merchant runs up to the " at " that is followed by a valid
    // timestamp. Trying each " at " in turn keeps names like "Cafe at Mall"
    // intact.
    const char *name_start = p;
    const char *scan = p;
    for (;;) {
        const char *at = mime_find_bytes((Span){scan, (size_t)(end - scan)},
                                         LIT(" at "), false);
        if (!at) {
            return "date not found in email";
        }
        const char *after;
        if (parse_timestamp(at + 4, end, &f->timestamp, &after)) {
            f->merchant = (Span){name_start, (size_t)(at - name_start)};
            p = after;
            break;
        }
        scan = at + 1;
    }
    if (f->merchant.len == 0) {
        return "merchant name not found";
    }

    // "with transaction ID FMPU01a2...-....", "with transaction id FMPIB71...."
    hit = mime_find_bytes((Span){p, (size_t)(end - p)}, LIT("transaction id"),
                          true);
    if (!hit) {
        return "transaction id not found";
    }
    p = hit + sizeof("transaction id") - 1;
    while (p < end && (*p == ' ' || *p == ':')) {
        p++;
    }
    const char *id_start = p;
    while (p < end &&
           (is_digit(*p) || is_alpha(*p) || *p == '-' || *p == '_')) {
        p++; // stops at the sentence-ending '.'
    }
    if (p == id_start) {
        return "transaction id not found";
    }
    f->txn_id = (Span){id_start, (size_t)(p - id_start)};
    return NULL;
}

/* ------------------------------------------------------------------------ */
/* Public API                                                               */
/* ------------------------------------------------------------------------ */

static bool make_string(const char *src, size_t len, String *out) {
    char *tmp = malloc(len + 1);
    if (!tmp) {
        return false;
    }
    if (len > 0) {
        memcpy(tmp, src, len);
    }
    tmp[len] = '\0';
    String s = string.new(tmp);
    free(tmp);
    // string.new reports allocation failure as data == NULL with len > 0.
    if (s.data == NULL && s.len > 0) {
        return false;
    }
    *out = s;
    return true;
}

void famapp_destroy(UPITransaction *tx) {
    if (!tx) {
        return;
    }
    if (tx->merchant.data) {
        string.destroy(&tx->merchant);
    }
    if (tx->amount.data) {
        string.destroy(&tx->amount);
    }
    if (tx->transaction_id.data) {
        string.destroy(&tx->transaction_id);
    }
    free(tx);
}

Result famapp_parse(const String raw) {
    if (raw.data == NULL || raw.len == 0) {
        return result.err("empty email");
    }

    Span body;
    MimeEncoding enc;
    if (!mime_locate_part((Span){raw.data, raw.len}, "text/plain", &body,
                          &enc)) {
        return result.err("no text/plain part found");
    }

    size_t len = 0;
    char *text = mime_decode_body(body, enc, &len);
    if (!text) {
        return result.err("failed to allocate text buffer");
    }
    len = collapse_ws(text, len);

    Fields f;
    const char *problem = extract_fields((Span){text, len}, &f);
    if (problem) {
        free(text);
        return result.err(problem);
    }

    UPITransaction *tx = calloc(1, sizeof *tx);
    if (!tx) {
        free(text);
        return result.err("failed to allocate transaction");
    }
    tx->type = f.type;
    tx->amount_paise = f.paise;
    tx->timestamp = f.timestamp;

    // f.merchant and f.txn_id point into `text`, so copy before freeing it.
    bool ok = make_string(f.amount, strlen(f.amount), &tx->amount) &&
              make_string(f.merchant.ptr, f.merchant.len, &tx->merchant) &&
              make_string(f.txn_id.ptr, f.txn_id.len, &tx->transaction_id);
    free(text);
    if (!ok) {
        famapp_destroy(tx);
        return result.err("failed to allocate transaction fields");
    }
    return result.ok_ptr(tx);
}
