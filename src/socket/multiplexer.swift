/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Shim

public func udpMultiplexer(identifier: Swift.UInt16, emlBuffer: UnsafeBufferPointer<Swift.UInt8>)
    -> UdsStatus
{
    switch identifier {
    case UDS_IDENT_FAMAPP_EML.rawValue:
        logInfo("Zaimu UDS Request @ FamApp Ingest Event")
        return Ingest.ingestFamApp(emlBuffer)

    case UDS_IDENT_SBI_NETBANKING_EML.rawValue:
        logInfo("Zaimu UDS Request @ SBI NetBanking Event")
        return Ingest.ingestSBINetBanking(emlBuffer)

    default:
        logInfo("Zaimu UDS Request @ Unknown Event")
        return UDS_STATUS_IGNORED
    }
}
