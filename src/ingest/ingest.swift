/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Shim

protocol IngestNamespace {
    static func ingestFamApp(_ emlBuffer: UnsafeBufferPointer<Swift.UInt8>) -> UdsStatus
    static func ingestSBINetBanking(_ emlBuffer: UnsafeBufferPointer<Swift.UInt8>) -> UdsStatus
}

enum Ingest: IngestNamespace {}
