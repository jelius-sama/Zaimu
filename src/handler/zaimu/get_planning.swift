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

private func queryPlanningSettings(
    _ db: OpaquePointer,
    outError: inout Swift.String
) -> Optional<Swift.Int64> {
    let sql: Swift.String = "SELECT monthly_income_minor FROM planning_settings WHERE id = 1;"

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "planning_settings prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "planning_settings prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let stepResult = sqlite3_step(validStmt)
    if stepResult == SQLITE_ROW {
        return sqlite3_column_int64(validStmt, 0)
    } else if stepResult == SQLITE_DONE {
        return 0
    } else {
        outError = "planning_settings step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }
}

private func querySipPlans(
    _ db: OpaquePointer,
    outError: inout Swift.String
) -> Optional<Swift.String> {
    let sql: Swift.String = """
        SELECT id, name, instrument, monthly_minor, step_up_pct, expected_return_pct, current_value_minor
        FROM sip_plans
        ORDER BY id;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "sip_plans prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "sip_plans prepared statement is nil"
        return nil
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
            let instrument = escapeJSON(columnText(validStmt, 2))
            let monthlyMinor = sqlite3_column_int64(validStmt, 3)
            let stepUpPct: Swift.Double = sqlite3_column_double(validStmt, 4)
            let expectedReturnPct: Swift.Double = sqlite3_column_double(validStmt, 5)
            let currentValueMinor = sqlite3_column_int64(validStmt, 6)

            rows.append(
                "{\"id\":\"\(id)\",\"name\":\"\(name)\",\"instrument\":\"\(instrument)\",\"monthly_minor\":\(monthlyMinor),\"step_up_pct\":\(stepUpPct),\"expected_return_pct\":\(expectedReturnPct),\"current_value_minor\":\(currentValueMinor)}"
            )
        } else if stepResult == SQLITE_DONE {
            break
        } else {
            outError = "sip_plans step failed (\(stepResult)): \(sqliteErrorMessage(db))"
            return nil
        }
    }

    return "[\(rows.joined(separator: ","))]"
}

private func queryGoals(
    _ db: OpaquePointer,
    outError: inout Swift.String
) -> Optional<Swift.String> {
    let sql: Swift.String = """
        SELECT id, name, target_minor, target_date, current_minor, monthly_minor, expected_return_pct
        FROM goals
        ORDER BY id;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "goals prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "goals prepared statement is nil"
        return nil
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
            let targetMinor = sqlite3_column_int64(validStmt, 2)
            let targetDate = escapeJSON(columnText(validStmt, 3))
            let currentMinor = sqlite3_column_int64(validStmt, 4)
            let monthlyMinor = sqlite3_column_int64(validStmt, 5)
            let expectedReturnPct: Swift.Double = sqlite3_column_double(validStmt, 6)

            rows.append(
                "{\"id\":\"\(id)\",\"name\":\"\(name)\",\"target_minor\":\(targetMinor),\"target_date\":\"\(targetDate)\",\"current_minor\":\(currentMinor),\"monthly_minor\":\(monthlyMinor),\"expected_return_pct\":\(expectedReturnPct)}"
            )
        } else if stepResult == SQLITE_DONE {
            break
        } else {
            outError = "goals step failed (\(stepResult)): \(sqliteErrorMessage(db))"
            return nil
        }
    }

    return "[\(rows.joined(separator: ","))]"
}

@c internal func api_planning_get(r: Optional<UnsafeMutableRawPointer>) -> Result {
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

    var errMsg: Swift.String = ""

    guard let monthlyIncomeMinor = queryPlanningSettings(db, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_get: \(errMsg)")
    }

    guard let plansJSON = querySipPlans(db, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_get: \(errMsg)")
    }

    guard let goalsJSON = queryGoals(db, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_get: \(errMsg)")
    }

    let responseBody: Swift.String =
        "{\"settings\":{\"monthly_income_minor\":\(monthlyIncomeMinor)},\"plans\":\(plansJSON),\"goals\":\(goalsJSON)}"

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
