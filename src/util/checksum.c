/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include <openssl/evp.h>
#include <stddef.h>
#include <stdint.h>

// Writes 64 lowercase hex chars + NUL into out_hex (must be >= 65 bytes).
// Returns 1 on success, 0 on failure.
int sha256_hex(const uint8_t *data, size_t len, char out_hex[65]) {
    unsigned char digest[EVP_MAX_MD_SIZE];
    unsigned int digest_len = 0;

    if (EVP_Digest(data, len, digest, &digest_len, EVP_sha256(), NULL) != 1) {
        return 0;
    }

    static const char hex[] = "0123456789abcdef";
    for (unsigned int i = 0; i < digest_len; i++) {
        out_hex[i * 2] = hex[digest[i] >> 4];
        out_hex[i * 2 + 1] = hex[digest[i] & 0x0F];
    }
    out_hex[digest_len * 2] = '\0';
    return 1;
}
