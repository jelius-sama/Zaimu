/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim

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

private func columnText(_ stmt: OpaquePointer, _ index: Swift.Int32) -> Swift.String {
    if let ptr = sqlite3_column_text(stmt, index) {
        let rawPtr = UnsafeRawPointer(ptr).assumingMemoryBound(to: CChar.self)
        return Swift.String(cString: rawPtr)
    }
    return ""
}

private func columnOptionalText(_ stmt: OpaquePointer, _ index: Swift.Int32) -> Optional<
    Swift.String
> {
    if sqlite3_column_type(stmt, index) == SQLITE_NULL {
        return nil
    }
    return columnText(stmt, index)
}

@c internal func api_funds_get(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    let sql: Swift.String = """
        SELECT
            f.id, f.name, f.monthly_minor,
            (SELECT json_group_array(c.name ORDER BY fc.position)
               FROM fund_categories fc JOIN categories c ON c.id = fc.category_id
              WHERE fc.fund_id = f.id) AS categories
        FROM funds f
        ORDER BY f.position, f.id;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        if let stmt {
            sqlite3_finalize(stmt)
        }
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_get: prepare failed (\(prepResult)): \(msg)")
    }
    guard let validStmt = stmt else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_get: prepared statement is nil")
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    var rows: Array<Swift.String> = Array.init()
    while true {
        let stepResult = sqlite3_step(validStmt)
        if stepResult == SQLITE_ROW {
            let id = sqlite3_column_int64(validStmt, 0)
            let name = escapeJSON(columnText(validStmt, 1))
            let monthlyMinor = sqlite3_column_int64(validStmt, 2)

            let categoriesJSON: Swift.String
            if let rawCategories = columnOptionalText(validStmt, 3) {
                categoriesJSON = rawCategories
            } else {
                categoriesJSON = "[]"
            }

            rows.append(
                "{\"id\":\"\(id)\",\"name\":\"\(name)\",\"monthly_minor\":\(monthlyMinor),\"categories\":\(categoriesJSON)}"
            )
        } else if stepResult == SQLITE_DONE {
            break
        } else {
            let msg = sqliteErrorMessage(db)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_funds_get: step failed (\(stepResult)): \(msg)")
        }
    }

    let responseBody: Swift.String = "{\"funds\":[\(rows.joined(separator: ","))]}"
    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
