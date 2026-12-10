/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef UDS_H_
#define UDS_H_

#include <stddef.h>
#include <stdint.h>

#define UDS_PROTOCOL_VERSION 1
#define UDS_MAX_PAYLOAD_SIZE (16U * 1024U * 1024U) // 16 MiB

#if (defined(__STDC_VERSION__) && __STDC_VERSION__ >= 202311L) ||              \
    defined(__clang__)
#define UDS_FIXED_ENUM_BEGIN(name, type) typedef enum : type {
#define UDS_FIXED_ENUM_END(name)                                               \
    }                                                                          \
    name;
#else
#define UDS_FIXED_ENUM_BEGIN(name, type)                                       \
    typedef type name;                                                         \
    enum {
#define UDS_FIXED_ENUM_END(name)                                               \
    }                                                                          \
    ;
#endif

UDS_FIXED_ENUM_BEGIN(UdsDomain, uint16_t)
UDS_DOMAIN_INGEST = 1,
    UDS_DOMAIN_CONTROL = 2, // currently does nothing, new plans for future
    UDS_FIXED_ENUM_END(UdsDomain)

        UDS_FIXED_ENUM_BEGIN(UdsIdentifier, uint16_t) UDS_IDENT_UNKNOWN = 0,
    UDS_IDENT_FAMAPP_EML = 1, UDS_IDENT_SBI_NETBANKING_EML = 2,
    UDS_FIXED_ENUM_END(UdsIdentifier)

        UDS_FIXED_ENUM_BEGIN(UdsStatus, uint8_t) UDS_STATUS_OK = 0, // perfect!
    UDS_STATUS_IGNORED = 1, // soft error, don't retry
    UDS_STATUS_ERR = 2,     // hard error, certainly retry
    UDS_FIXED_ENUM_END(UdsStatus)

#undef UDS_FIXED_ENUM_BEGIN
#undef UDS_FIXED_ENUM_END

        _Static_assert(sizeof(UdsDomain) == 2, "UdsDomain must be 2 bytes");
_Static_assert(sizeof(UdsIdentifier) == 2, "UdsIdentifier must be 2 bytes");
_Static_assert(sizeof(UdsStatus) == 1, "UdsStatus must be 1 byte");

typedef struct {
    uint8_t magic[4];     // {'Z', 'M', 'U', 0x01}
    uint16_t version;     // UDS_PROTOCOL_VERSION
    uint16_t domain;      // UdsDomain
    uint16_t identifier;  // UdsIdentifier
    uint16_t flags;       // Bitmask for future extensions
    uint32_t payload_len; // Exact byte length of the following raw .eml
    uint8_t reserved[48]; // Zero-filled padding
} ZaimuUdsHeader;

_Static_assert(sizeof(ZaimuUdsHeader) == 64,
               "ZaimuUdsHeader must be exactly 64 bytes");

typedef UdsStatus (*UdsIngestHandler)(ZaimuUdsHeader header,
                                      const void *payload, size_t len);

void uds_listen(const char *socket_path, UdsIngestHandler handler);

#endif // UDS_H_
