/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim
import Parser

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

@c internal func api_planning_plans_delete(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let planId = getPathParamId(req) else {
        sendError(ctx, status: 404, message: "sip plan not found")
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    let sql: Swift.String = "DELETE FROM sip_plans WHERE id = ?1 RETURNING id;"

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        if let stmt {
            sqlite3_finalize(stmt)
        }
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_plans_delete: prepare failed (\(prepResult)): \(msg)")
    }
    guard let validStmt = stmt else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_plans_delete: prepared statement is nil")
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = sqlite3_bind_int64(validStmt, 1, planId)
    guard bindResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_plans_delete: bind failed (\(bindResult)): \(msg)")
    }

    let stepResult = sqlite3_step(validStmt)
    if stepResult == SQLITE_DONE {
        sendError(ctx, status: 404, message: "sip plan not found")
        return result.ok_ptr(nil)
    }
    guard stepResult == SQLITE_ROW else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_plans_delete: step failed (\(stepResult)): \(msg)")
    }

    Server.text(ctx, 204, "")
    return result.ok_ptr(nil)
}

@c internal func api_planning_goals_delete(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let goalId = getPathParamId(req) else {
        sendError(ctx, status: 404, message: "goal not found")
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    let sql: Swift.String = "DELETE FROM goals WHERE id = ?1 RETURNING id;"

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        if let stmt {
            sqlite3_finalize(stmt)
        }
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_goals_delete: prepare failed (\(prepResult)): \(msg)")
    }
    guard let validStmt = stmt else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_goals_delete: prepared statement is nil")
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = sqlite3_bind_int64(validStmt, 1, goalId)
    guard bindResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_goals_delete: bind failed (\(bindResult)): \(msg)")
    }

    let stepResult = sqlite3_step(validStmt)
    if stepResult == SQLITE_DONE {
        sendError(ctx, status: 404, message: "goal not found")
        return result.ok_ptr(nil)
    }
    guard stepResult == SQLITE_ROW else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_goals_delete: step failed (\(stepResult)): \(msg)")
    }

    Server.text(ctx, 204, "")
    return result.ok_ptr(nil)
}
