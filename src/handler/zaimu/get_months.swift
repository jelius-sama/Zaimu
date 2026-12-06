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

private func sendInternalError(_ ctx: OpaquePointer) {
    let body: Swift.String = "{\"error\":\"internal server error\"}"
    body.withCString { ptr in
        Server.json(ctx, 500, ptr, body.utf8.count)
    }
}

@c internal func api_months_get(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let db = Database.conn else {
        sendInternalError(ctx)
        return result.err("database connection is nil")
    }

    let sql: Swift.String = """
        WITH cur(month) AS (SELECT strftime('%Y-%m', 'now', '+5 hours', '+30 minutes'))
        SELECT m.month AS month, COALESCE(t.n, 0) AS transaction_count
        FROM (SELECT local_month AS month FROM transactions UNION SELECT month FROM cur) AS m
        LEFT JOIN (SELECT local_month, COUNT(*) AS n FROM transactions GROUP BY local_month) AS t
               ON t.local_month = m.month
        ORDER BY m.month DESC;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        if let stmt {
            sqlite3_finalize(stmt)
        }
        sendInternalError(ctx)
        return result.err("api_months_get: prepare failed (\(prepResult)): \(msg)")
    }

    guard let validStmt = stmt else {
        sendInternalError(ctx)
        return result.err("api_months_get: prepared statement is nil")
    }

    defer {
        sqlite3_finalize(validStmt)
    }

    var rows: Array<Swift.String> = Array.init()

    while true {
        let stepResult = sqlite3_step(validStmt)
        if stepResult == SQLITE_ROW {
            let month: Swift.String
            if let monthPtr = sqlite3_column_text(validStmt, 0) {
                let rawPtr = UnsafeRawPointer(monthPtr).assumingMemoryBound(to: CChar.self)
                month = Swift.String(cString: rawPtr)
            } else {
                month = ""
            }
            let count = sqlite3_column_int64(validStmt, 1)
            rows.append("{\"month\":\"\(month)\",\"transaction_count\":\(count)}")
        } else if stepResult == SQLITE_DONE {
            break
        } else {
            let msg = sqliteErrorMessage(db)
            sendInternalError(ctx)
            return result.err("api_months_get: step failed (\(stepResult)): \(msg)")
        }
    }

    let responseBody: Swift.String = "[\(rows.joined(separator: ","))]"
    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
