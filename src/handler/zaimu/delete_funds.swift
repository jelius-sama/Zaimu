/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim
import Parser

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct IstMonthBounds {
    var current: Swift.String
    var next: Swift.String
}

private func sqliteErrorMessage(_ db: OpaquePointer) -> Swift.String {
    if let errPtr = sqlite3_errmsg(db) {
        return Swift.String(cString: errPtr)
    }
    return "unknown sqlite error"
}

private func escapeJSON(_ s: Swift.String) -> Swift.String {
    var out: Swift.String = ""
    out.reserveCapacity(s.utf8.count)
    for scalar in s.unicodeScalars {
        switch scalar.value {
        case 0x22:
            out.append("\\\"")
        case 0x5C:
            out.append("\\\\")
        case 0x08:
            out.append("\\b")
        case 0x0C:
            out.append("\\f")
        case 0x0A:
            out.append("\\n")
        case 0x0D:
            out.append("\\r")
        case 0x09:
            out.append("\\t")
        case 0x00..<0x20:
            let hex: Swift.String = Swift.String(scalar.value, radix: 16, uppercase: false)
            if hex.utf8.count == 1 {
                out.append("\\u000\(hex)")
            } else {
                out.append("\\u00\(hex)")
            }
        default:
            out.unicodeScalars.append(scalar)
        }
    }
    return out
}

private func sendError(_ ctx: OpaquePointer, status: Swift.UInt16, message: Swift.String) {
    let body: Swift.String = "{\"error\":\"\(escapeJSON(message))\"}"
    body.withCString { ptr in
        Server.json(ctx, status, ptr, body.utf8.count)
    }
}

private func getPathParamId(_ req: Request) -> Optional<Swift.Int64> {
    guard let params = req.Params else {
        return nil
    }
    let rawId = PathParam.get(Unmanaged.passUnretained(params).toOpaque(), "id")
    guard let data = rawId.data, rawId.len > 0 else {
        return nil
    }
    let ptr = UnsafeRawPointer(data).assumingMemoryBound(to: Swift.UInt8.self)
    let buf = UnsafeBufferPointer(start: ptr, count: Swift.Int(rawId.len))
    let idStr = Swift.String(decoding: buf, as: UTF8.self)
    guard let id = Swift.Int64(idStr), id > 0 else {
        return nil
    }
    return id
}

private func getQueryParam(_ ctx: OpaquePointer, _ key: Swift.String) -> Optional<Swift.String> {
    var raw = key.withCString { ptr in
        Server.query(ctx, ptr)
    }
    guard let data = raw.data else {
        return nil
    }
    defer {
        string.destroy(&raw)
    }
    if raw.len == 0 {
        return ""
    }
    let ptr = UnsafeRawPointer(data).assumingMemoryBound(to: Swift.UInt8.self)
    let buf = UnsafeBufferPointer(start: ptr, count: Swift.Int(raw.len))
    return Swift.String(decoding: buf, as: UTF8.self)
}

private func isValidYearMonth(_ s: Swift.String) -> Swift.Bool {
    let bytes: Array<Swift.UInt8> = Array(s.utf8)
    guard bytes.count == 7 else {
        return false
    }
    guard bytes[4] == 0x2D else {  // '-'
        return false
    }
    for i in 0..<4 {
        if bytes[i] < 0x30 || bytes[i] > 0x39 {
            return false
        }
    }
    let m0 = bytes[5]
    let m1 = bytes[6]
    if m0 < 0x30 || m0 > 0x39 || m1 < 0x30 || m1 > 0x39 {
        return false
    }
    let month: Swift.Int = Swift.Int(m0 - 0x30) * 10 + Swift.Int(m1 - 0x30)
    return month >= 1 && month <= 12
}

private func columnText(_ stmt: OpaquePointer, _ index: Swift.Int32) -> Swift.String {
    if let ptr = sqlite3_column_text(stmt, index) {
        let rawPtr = UnsafeRawPointer(ptr).assumingMemoryBound(to: CChar.self)
        return Swift.String(cString: rawPtr)
    }
    return ""
}

private func queryIstMonthBounds(
    _ db: OpaquePointer,
    outError: inout Swift.String
) -> Optional<IstMonthBounds> {
    let sql: Swift.String = """
        SELECT
            strftime('%Y-%m', 'now', '+5 hours', '+30 minutes'),
            strftime('%Y-%m', date(strftime('%Y-%m', 'now', '+5 hours', '+30 minutes') || '-01', '+1 month'));
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "ist_month_bounds prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "ist_month_bounds prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outError = "ist_month_bounds step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    return IstMonthBounds(
        current: columnText(validStmt, 0),
        next: columnText(validStmt, 1)
    )
}

private func deleteFundMonthRow(
    _ db: OpaquePointer,
    fundId: Swift.Int64,
    month: Swift.String,
    outFound: inout Swift.Bool,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = "DELETE FROM fund_months WHERE fund_id = ?1 AND month = ?2;"

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "fund_month_delete prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "fund_month_delete prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = sqlite3_bind_int64(validStmt, 1, fundId)
    let b2 = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 2, ptr, -1, sqliteTransient)
    }
    guard b1 == SQLITE_OK && b2 == SQLITE_OK else {
        outError = "fund_month_delete bind failed: \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError = "fund_month_delete step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }

    outFound = sqlite3_changes(db) > 0
    return true
}

private func cleanupOrphanFund(
    _ db: OpaquePointer,
    fundId: Swift.Int64,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = """
        DELETE FROM funds
        WHERE id = ?1
          AND NOT EXISTS (SELECT 1 FROM fund_months WHERE fund_id = ?1);
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "fund_orphan_cleanup prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "fund_orphan_cleanup prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = sqlite3_bind_int64(validStmt, 1, fundId)
    guard bindResult == SQLITE_OK else {
        outError = "fund_orphan_cleanup bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError = "fund_orphan_cleanup step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }

    return true
}

@c internal func api_funds_delete(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let fundId = getPathParamId(req) else {
        sendError(ctx, status: 404, message: "fund not found")
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    var serverErr: Swift.String = ""
    guard let bounds = queryIstMonthBounds(db, outError: &serverErr) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_delete: \(serverErr)")
    }

    let month: Swift.String
    if let rawMonth = getQueryParam(ctx, "month"), rawMonth.utf8.count > 0 {
        guard isValidYearMonth(rawMonth) && rawMonth <= bounds.next else {
            sendError(
                ctx,
                status: 400,
                message: "month must be YYYY-MM and not later than next month"
            )
            return result.ok_ptr(nil)
        }
        month = rawMonth
    } else {
        month = bounds.current
    }

    guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_delete: BEGIN failed: \(msg)")
    }

    var found: Swift.Bool = false
    guard
        deleteFundMonthRow(
            db,
            fundId: fundId,
            month: month,
            outFound: &found,
            outError: &serverErr
        )
    else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_delete: \(serverErr)")
    }

    guard found else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 404, message: "fund not found")
        return result.ok_ptr(nil)
    }

    guard cleanupOrphanFund(db, fundId: fundId, outError: &serverErr) else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_delete: \(serverErr)")
    }

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_delete: COMMIT failed: \(msg)")
    }

    Server.text(ctx, 204, "")
    return result.ok_ptr(nil)
}
