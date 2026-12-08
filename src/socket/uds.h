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

typedef enum : uint16_t {
    UDS_DOMAIN_INGEST = 1,
    UDS_DOMAIN_CONTROL = 2, // currently does nothing, new plans for future
} UdsDomain;

typedef enum : uint16_t {
    UDS_IDENT_UNKNOWN = 0,
    UDS_IDENT_FAMAPP_EML = 1,
    UDS_IDENT_SBI_NETBANKING_EML = 2,
} UdsIdentifier;

typedef enum : uint8_t {
    UDS_STATUS_OK = 0,      // perfect!
    UDS_STATUS_IGNORED = 1, // soft error, don't retry
    UDS_STATUS_ERR = 2,     // hard error, certainly retry
} UdsStatus;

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
