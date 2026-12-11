/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import Parser
import SQLite
import Shim

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private enum IngestEventStatus: Swift.String {
    case inserted = "inserted"
    case merged = "merged"
    case duplicate = "duplicate"
    case failed = "failed"
}

private struct IngestTransaction {
    var occurredAtISO: Optional<Swift.String>
    var occurredAtUnix: Optional<Swift.Int64>
    var amountMinor: Swift.Int64
    var direction: Swift.String
    var method: Swift.String
    var source: Swift.String
    var ref: Optional<Swift.String>
    var merchant: Swift.String
    var description: Swift.String
}

extension Ingest {
    private static func sqliteErrorMessage(_ db: OpaquePointer) -> Swift.String {
        if let errPtr = sqlite3_errmsg(db) {
            return Swift.String(cString: errPtr)
        }
        return "unknown sqlite error"
    }

    private static func trimASCII(_ s: Swift.String) -> Swift.String {
        var start = s.startIndex
        var end = s.endIndex
        while start < end {
            let c = s[start]
            if c == " " || c == "\t" || c == "\n" || c == "\r" {
                start = s.index(after: start)
            } else {
                break
            }
        }
        while end > start {
            let prev = s.index(before: end)
            let c = s[prev]
            if c == " " || c == "\t" || c == "\n" || c == "\r" {
                end = prev
            } else {
                break
            }
        }
        return Swift.String(s[start..<end])
    }

    private static func truncate(_ s: Swift.String, maxChars: Swift.Int) -> Swift.String {
        if s.count <= maxChars {
            return s
        }
        return Swift.String(s.prefix(maxChars))
    }

    private static func sha256Hex(_ buf: UnsafeBufferPointer<Swift.UInt8>) -> Swift.String {
        var out = Array<CChar>(repeating: 0, count: 65)
        let ok = out.withUnsafeMutableBufferPointer { outPtr in
            Util.checksum.sha256Hex(buf.baseAddress, buf.count, outPtr.baseAddress)
        }
        guard ok == 1 else {
            return ""
        }
        return Swift.String(cString: out)
    }

    private static func monthNumber(from abbr: Swift.String) -> Optional<Swift.String> {
        switch abbr.lowercased() {
        case "jan", "january": return "01"
        case "feb", "february": return "02"
        case "mar", "march": return "03"
        case "apr", "april": return "04"
        case "may": return "05"
        case "jun", "june": return "06"
        case "jul", "july": return "07"
        case "aug", "august": return "08"
        case "sep", "sept", "september": return "09"
        case "oct", "october": return "10"
        case "nov", "november": return "11"
        case "dec", "december": return "12"
        default: return nil
        }
    }

    // Converts "Dec 03, 2026, 12:10" (or with seconds) -> "2026-12-03 12:10:00"
    private static func parseSbiTimestampToSQLiteIST(_ raw: Swift.String) -> Optional<Swift.String>
    {
        let cleaned = trimASCII(raw)
        guard !cleaned.isEmpty else {
            return nil
        }

        var tokens: Array<Swift.String> = Array.init()
        var current: Swift.String = ""
        for c in cleaned {
            if c == " " || c == "," || c == "\t" {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(c)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }

        guard tokens.count >= 4 else {
            return nil
        }
        guard let mm = monthNumber(from: tokens[0]) else {
            return nil
        }
        guard let dayInt = Swift.Int(tokens[1]), dayInt >= 1 && dayInt <= 31 else {
            return nil
        }
        guard tokens[2].count == 4, Swift.Int(tokens[2]) != nil else {
            return nil
        }

        let timeParts = tokens[3].split(separator: ":")
        guard timeParts.count == 2 || timeParts.count == 3 else {
            return nil
        }
        guard
            let hour = Swift.Int(timeParts[0]), hour >= 0 && hour <= 23,
            let minute = Swift.Int(timeParts[1]), minute >= 0 && minute <= 59
        else {
            return nil
        }
        var second: Swift.Int = 0
        if timeParts.count == 3 {
            guard let s = Swift.Int(timeParts[2]), s >= 0 && s <= 59 else {
                return nil
            }
            second = s
        }

        let dd = dayInt < 10 ? "0\(dayInt)" : "\(dayInt)"
        let hh = hour < 10 ? "0\(hour)" : "\(hour)"
        let min = minute < 10 ? "0\(minute)" : "\(minute)"
        let sec = second < 10 ? "0\(second)" : "\(second)"
        return "\(tokens[2])-\(mm)-\(dd) \(hh):\(min):\(sec)"
    }

    private static func parseRupeesToPaise(_ raw: Swift.String) -> Optional<Swift.Int64> {
        let cleaned = trimASCII(raw)
        guard !cleaned.isEmpty else {
            return nil
        }

        var rupees: Swift.Int64 = 0
        var paise: Swift.Int64 = 0
        var paiseDigits: Swift.Int = 0
        var seenDot: Swift.Bool = false
        var seenDigit: Swift.Bool = false

        for byte in cleaned.utf8 {
            if byte == 0x2C {  // ','
                continue
            } else if byte == 0x2E {  // '.'
                if seenDot {
                    return nil
                }
                seenDot = true
            } else if byte >= 0x30 && byte <= 0x39 {
                seenDigit = true
                let digit = Swift.Int64(byte - 0x30)
                if !seenDot {
                    rupees = rupees * 10 + digit
                } else if paiseDigits < 2 {
                    paise = paise * 10 + digit
                    paiseDigits += 1
                }
            } else {
                return nil
            }
        }

        guard seenDigit else {
            return nil
        }
        if paiseDigits == 1 {
            paise *= 10
        }

        let total = rupees * 100 + paise
        return total > 0 ? total : nil
    }

    private static func mapSbiDirection(_ rawType: Swift.String) -> Swift.String {
        let lower = trimASCII(rawType).lowercased()
        if lower.contains("credit") || lower == "cr" || lower.contains("received") {
            return "income"
        }
        return "expense"
    }

    private static func mapSbiMethod(_ rawChannel: Swift.String) -> Swift.String {
        let upper = trimASCII(rawChannel).uppercased()
        if upper.contains("UPI") { return "UPI" }
        if upper.contains("CARD") || upper.contains("POS") || upper.contains("ECOM") {
            return "CARD"
        }
        if upper.contains("NEFT") { return "NEFT" }
        if upper.contains("IMPS") { return "IMPS" }
        if upper.contains("ATM") { return "ATM" }
        if upper.contains("WALLET") { return "WALLET" }
        if upper.contains("CASH") { return "CASH" }
        if upper.contains("NET") || upper.contains("INB") || upper.contains("YONO") {
            return "NETBANKING"
        }
        return "NETBANKING"
    }

    private static func insertIngestEvent(
        _ db: OpaquePointer,
        source: Swift.String,
        status: IngestEventStatus,
        transactionId: Optional<Swift.Int64>,
        fingerprint: Optional<Swift.String>,
        rawPayload: Optional<Swift.String>,
        error: Optional<Swift.String>
    ) -> Swift.Bool {
        let sql: Swift.String = """
            INSERT INTO ingest_events (source, status, transaction_id, fingerprint, raw_payload, error)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6);
            """

        var stmt: Optional<OpaquePointer> = nil
        let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepResult == SQLITE_OK else {
            logError("ingest_events: prepare failed (\(prepResult)):", sqliteErrorMessage(db))
            if let stmt {
                sqlite3_finalize(stmt)
            }
            return false
        }
        guard let validStmt = stmt else {
            logError("ingest_events: prepared statement is nil")
            return false
        }
        defer {
            sqlite3_finalize(validStmt)
        }

        let b1 = source.withCString { ptr in
            sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
        }
        let b2 = status.rawValue.withCString { ptr in
            sqlite3_bind_text(validStmt, 2, ptr, -1, sqliteTransient)
        }
        let b3: Swift.Int32
        if let txId = transactionId {
            b3 = sqlite3_bind_int64(validStmt, 3, txId)
        } else {
            b3 = sqlite3_bind_null(validStmt, 3)
        }
        let b4: Swift.Int32
        if let fp = fingerprint, !fp.isEmpty {
            b4 = fp.withCString { ptr in
                sqlite3_bind_text(validStmt, 4, ptr, -1, sqliteTransient)
            }
        } else {
            b4 = sqlite3_bind_null(validStmt, 4)
        }
        let b5: Swift.Int32
        if let raw = rawPayload {
            b5 = raw.withCString { ptr in
                sqlite3_bind_text(validStmt, 5, ptr, -1, sqliteTransient)
            }
        } else {
            b5 = sqlite3_bind_null(validStmt, 5)
        }
        let b6: Swift.Int32
        if let err = error, !err.isEmpty {
            b6 = err.withCString { ptr in
                sqlite3_bind_text(validStmt, 6, ptr, -1, sqliteTransient)
            }
        } else {
            b6 = sqlite3_bind_null(validStmt, 6)
        }

        guard
            b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK
                && b4 == SQLITE_OK && b5 == SQLITE_OK && b6 == SQLITE_OK
        else {
            logError("ingest_events: bind failed:", sqliteErrorMessage(db))
            return false
        }

        let stepResult = sqlite3_step(validStmt)
        guard stepResult == SQLITE_DONE else {
            logError("ingest_events: step failed (\(stepResult)):", sqliteErrorMessage(db))
            return false
        }

        return true
    }

    private static func recordFailedEvent(
        source: Swift.String,
        fingerprint: Swift.String,
        rawPayload: Swift.String,
        error: Swift.String
    ) {
        guard let db = Database.conn else {
            return
        }
        _ = insertIngestEvent(
            db,
            source: source,
            status: .failed,
            transactionId: nil,
            fingerprint: fingerprint,
            rawPayload: rawPayload,
            error: error
        )
    }

    private static func insertToDatabase(
        _ tx: IngestTransaction,
        fingerprint: Swift.String,
        rawPayload: Swift.String
    ) -> Swift.Bool {
        guard tx.amountMinor > 0 else {
            logError("ingest: skipping transaction with non-positive amount")
            recordFailedEvent(
                source: tx.source,
                fingerprint: fingerprint,
                rawPayload: rawPayload,
                error: "non-positive amount"
            )
            return false
        }

        guard let db = Database.conn else {
            logError("ingest: database connection is nil")
            return false
        }

        guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else {
            logError("ingest: BEGIN failed:", sqliteErrorMessage(db))
            return false
        }

        let sql: Swift.String = """
            INSERT OR IGNORE INTO transactions
                (occurred_at, amount_minor, direction, method, source, ref, merchant, category_id, description)
            VALUES (
                CASE
                    WHEN ?1 IS NOT NULL THEN strftime('%Y-%m-%dT%H:%M:%fZ', ?1, 'unixepoch')
                    WHEN ?2 IS NOT NULL AND ?2 LIKE '%Z' THEN ?2
                    WHEN ?2 IS NOT NULL THEN COALESCE(
                        strftime('%Y-%m-%dT%H:%M:%fZ', ?2, '-5 hours', '-30 minutes'),
                        strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                    )
                    ELSE strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                END,
                ?3, ?4, ?5, ?6, ?7, ?8, NULL, ?9
            )
            RETURNING id;
            """

        var stmt: Optional<OpaquePointer> = nil
        let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepResult == SQLITE_OK else {
            let msg = sqliteErrorMessage(db)
            logError("ingest: prepare failed (\(prepResult)):", msg)
            if let stmt {
                sqlite3_finalize(stmt)
            }
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            recordFailedEvent(
                source: tx.source,
                fingerprint: fingerprint,
                rawPayload: rawPayload,
                error: "prepare failed: \(msg)"
            )
            return false
        }
        guard let validStmt = stmt else {
            logError("ingest: prepared statement is nil")
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return false
        }

        let b1: Swift.Int32
        if let unixTs = tx.occurredAtUnix {
            b1 = sqlite3_bind_int64(validStmt, 1, unixTs)
        } else {
            b1 = sqlite3_bind_null(validStmt, 1)
        }

        let b2: Swift.Int32
        if let isoTs = tx.occurredAtISO, !isoTs.isEmpty {
            b2 = isoTs.withCString { ptr in
                sqlite3_bind_text(validStmt, 2, ptr, -1, sqliteTransient)
            }
        } else {
            b2 = sqlite3_bind_null(validStmt, 2)
        }

        let b3 = sqlite3_bind_int64(validStmt, 3, tx.amountMinor)
        let b4 = tx.direction.withCString { ptr in
            sqlite3_bind_text(validStmt, 4, ptr, -1, sqliteTransient)
        }
        let b5 = tx.method.withCString { ptr in
            sqlite3_bind_text(validStmt, 5, ptr, -1, sqliteTransient)
        }
        let b6 = tx.source.withCString { ptr in
            sqlite3_bind_text(validStmt, 6, ptr, -1, sqliteTransient)
        }

        let b7: Swift.Int32
        if let ref = tx.ref, !ref.isEmpty {
            b7 = ref.withCString { ptr in
                sqlite3_bind_text(validStmt, 7, ptr, -1, sqliteTransient)
            }
        } else {
            b7 = sqlite3_bind_null(validStmt, 7)
        }

        let safeMerchant = truncate(tx.merchant.isEmpty ? "Unknown" : tx.merchant, maxChars: 120)
        let b8 = safeMerchant.withCString { ptr in
            sqlite3_bind_text(validStmt, 8, ptr, -1, sqliteTransient)
        }

        let safeDescription = truncate(tx.description, maxChars: 2000)
        let b9 = safeDescription.withCString { ptr in
            sqlite3_bind_text(validStmt, 9, ptr, -1, sqliteTransient)
        }

        guard
            b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK && b4 == SQLITE_OK
                && b5 == SQLITE_OK && b6 == SQLITE_OK && b7 == SQLITE_OK && b8 == SQLITE_OK
                && b9 == SQLITE_OK
        else {
            let msg = sqliteErrorMessage(db)
            logError("ingest: bind failed:", msg)
            sqlite3_finalize(validStmt)
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            recordFailedEvent(
                source: tx.source,
                fingerprint: fingerprint,
                rawPayload: rawPayload,
                error: "bind failed: \(msg)"
            )
            return false
        }

        let stepResult = sqlite3_step(validStmt)
        let eventStatus: IngestEventStatus
        let insertedTxId: Optional<Swift.Int64>

        if stepResult == SQLITE_ROW {
            insertedTxId = sqlite3_column_int64(validStmt, 0)
            eventStatus = .inserted
        } else if stepResult == SQLITE_DONE {
            insertedTxId = nil
            eventStatus = .duplicate
        } else {
            let msg = sqliteErrorMessage(db)
            logError("ingest: step failed (\(stepResult)):", msg)
            sqlite3_finalize(validStmt)
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            recordFailedEvent(
                source: tx.source,
                fingerprint: fingerprint,
                rawPayload: rawPayload,
                error: "step failed (\(stepResult)): \(msg)"
            )
            return false
        }
        sqlite3_finalize(validStmt)

        guard
            insertIngestEvent(
                db,
                source: tx.source,
                status: eventStatus,
                transactionId: insertedTxId,
                fingerprint: fingerprint,
                rawPayload: rawPayload,
                error: nil
            )
        else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return false
        }

        guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
            logError("ingest: COMMIT failed:", sqliteErrorMessage(db))
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return false
        }

        return true
    }

    private static func handleEmailIngestion(
        _ emlBuffer: UnsafeBufferPointer<Swift.UInt8>, _ type: UdsIdentifier
    )
        -> UdsStatus
    {
        if let base = emlBuffer.baseAddress {
            let eml = base.withMemoryRebound(to: CChar.self, capacity: emlBuffer.count) {
                ccharPtr in
                String(
                    data: UnsafeMutablePointer(mutating: ccharPtr),
                    len: emlBuffer.count
                )
            }
            let rawPayload = Swift.String(decoding: emlBuffer, as: UTF8.self)
            let fingerprint = sha256Hex(emlBuffer)
            var parse_res: Result

            switch type {
            case UDS_IDENT_SBI_NETBANKING_EML:
                parse_res = EmailParser.NetBanking.parse(eml)
            case UDS_IDENT_FAMAPP_EML:
                parse_res = EmailParser.UPI.parse(eml)

            default:
                return UDS_STATUS_IGNORED
            }

            if !result.is_err(&parse_res) {
                var inserted: Swift.Bool = false

                if let raw = result.unwrap_ptr(&parse_res) {
                    switch type {
                    case UDS_IDENT_SBI_NETBANKING_EML:
                        let alert = raw.assumingMemoryBound(to: TransactionAlert.self)
                        let owner = trimASCII(String.into(alert.pointee.terminal_owner))
                        let termId = trimASCII(String.into(alert.pointee.terminal_id))
                        let ts = trimASCII(String.into(alert.pointee.timestamp))
                        let txNum = trimASCII(String.into(alert.pointee.transaction_number))
                        let amountStr = String.into(alert.pointee.amount)
                        let txType = String.into(alert.pointee.transaction_type)
                        let channel = String.into(alert.pointee.channel)
                        let message = trimASCII(String.into(alert.pointee.message))
                        EmailParser.NetBanking.destroy(alert)

                        if let amountMinor = parseRupeesToPaise(amountStr) {
                            let merchant =
                                !owner.isEmpty
                                ? owner : (!termId.isEmpty ? termId : "SBI NetBanking")
                            let normalizedTs = parseSbiTimestampToSQLiteIST(ts)
                            let tx = IngestTransaction(
                                occurredAtISO: normalizedTs,
                                occurredAtUnix: nil,
                                amountMinor: amountMinor,
                                direction: mapSbiDirection(txType),
                                method: mapSbiMethod(channel),
                                source: "email",
                                ref: txNum.isEmpty ? nil : txNum,
                                merchant: merchant,
                                description: message
                            )
                            inserted = insertToDatabase(
                                tx,
                                fingerprint: fingerprint,
                                rawPayload: rawPayload
                            )
                        } else {
                            logError("ingest: failed to parse SBI amount:", amountStr)
                            recordFailedEvent(
                                source: "email",
                                fingerprint: fingerprint,
                                rawPayload: rawPayload,
                                error: "failed to parse SBI amount: \(amountStr)"
                            )
                        }

                    case UDS_IDENT_FAMAPP_EML:
                        let alert = raw.assumingMemoryBound(to: UPITransaction.self)
                        let direction: Swift.String =
                            alert.pointee.type == UPI_RECEIVED ? "income" : "expense"
                        let merchant = trimASCII(String.into(alert.pointee.merchant))
                        let amountMinor = alert.pointee.amount_paise
                        let timestamp = alert.pointee.timestamp
                        let txId = trimASCII(String.into(alert.pointee.transaction_id))

                        let tx = IngestTransaction(
                            occurredAtISO: nil,
                            occurredAtUnix: timestamp,
                            amountMinor: amountMinor,
                            direction: direction,
                            method: "UPI",
                            source: "email",
                            ref: txId.isEmpty ? nil : txId,
                            merchant: merchant.isEmpty ? "FamApp UPI" : merchant,
                            // famapp does not really have detail description going for it
                            // it is a predictable string so it is fine to hardcode it
                            description: alert.pointee.type == UPI_RECEIVED
                                ? "You have successfully received ₹\(String.into(alert.pointee.amount)) from \(String.into(alert.pointee.merchant))"
                                : "You have successfully paid ₹\(String.into(alert.pointee.amount)) to \(String.into(alert.pointee.merchant))"
                        )
                        inserted = insertToDatabase(
                            tx,
                            fingerprint: fingerprint,
                            rawPayload: rawPayload
                        )
                        EmailParser.UPI.destroy(alert)

                    default:
                        logError("this state shouldn't be possible")
                        result.destroy(&parse_res)
                        return UDS_STATUS_IGNORED
                    }
                }

                result.destroy(&parse_res)
                return inserted ? UDS_STATUS_OK : UDS_STATUS_IGNORED
            } else {
                let errStr = String.into(parse_res.error)
                logError("Failed to parse email:", errStr)
                recordFailedEvent(
                    source: "email",
                    fingerprint: fingerprint,
                    rawPayload: rawPayload,
                    error: "parse failed: \(errStr)"
                )
                result.destroy(&parse_res)
                return UDS_STATUS_IGNORED
            }
        }

        return UDS_STATUS_IGNORED
    }

    static func ingestFamApp(_ emlBuffer: UnsafeBufferPointer<Swift.UInt8>) -> UdsStatus {
        return handleEmailIngestion(emlBuffer, UDS_IDENT_FAMAPP_EML)
    }

    static func ingestSBINetBanking(_ emlBuffer: UnsafeBufferPointer<Swift.UInt8>) -> UdsStatus {
        return handleEmailIngestion(emlBuffer, UDS_IDENT_SBI_NETBANKING_EML)
    }
}
