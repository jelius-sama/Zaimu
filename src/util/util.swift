/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Util

@_silgen_name("sha256_hex")
func sha256Hex(
    _ data: Optional<UnsafePointer<UInt8>>, _ len: Int,
    _ out_hex: Optional<UnsafeMutablePointer<CChar>>
) -> Int32

let Util = UtilNamespace(
    mime: Mime(
        detect: detect_mime_type,
        cleanup: cleanup_mime_types,
    ),
    checksum: Checksum(
        sha256Hex: sha256Hex,
    )
)
