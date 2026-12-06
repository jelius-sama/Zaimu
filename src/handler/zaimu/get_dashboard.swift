/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct MonthTotals {
    var incomeMinor: Swift.Int64
    var expenseMinor: Swift.Int64
    var transactionCount: Swift.Int64
}

private func sqliteErrorMessage(_ db: OpaquePointer) -> Swift.String {
    if let errPtr = sqlite3_errmsg(db) {
        return Swift.String(cString: errPtr)
    }
    return "unknown sqlite error"
}

private func sendError(_ ctx: OpaquePointer, status: Swift.UInt16, message: Swift.String) {
    let body: Swift.String = "{\"error\":\"\(escapeJSON(message))\"}"
    body.withCString { ptr in
        Server.json(ctx, status, ptr, body.utf8.count)
    }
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

private func columnText(_ stmt: OpaquePointer, _ index: Swift.Int32) -> Swift.String {
    if let ptr = sqlite3_column_text(stmt, index) {
        let rawPtr = UnsafeRawPointer(ptr).assumingMemoryBound(to: CChar.self)
        return Swift.String(cString: rawPtr)
    }
    return ""
}

private func parseYearMonth(_ s: Swift.String) -> Optional<(year: Swift.Int, month: Swift.Int)> {
    let bytes: Array<Swift.UInt8> = Array(s.utf8)
    guard bytes.count == 7 else {
        return nil
    }
    guard bytes[4] == 0x2D else {  // '-'
        return nil
    }

    var year: Swift.Int = 0
    for i in 0..<4 {
        let b = bytes[i]
        guard b >= 0x30 && b <= 0x39 else {
            return nil
        }
        year = year * 10 + Swift.Int(b - 0x30)
    }

    let m0 = bytes[5]
    let m1 = bytes[6]
    guard m0 >= 0x30 && m0 <= 0x39 && m1 >= 0x30 && m1 <= 0x39 else {
        return nil
    }
    let month: Swift.Int = Swift.Int(m0 - 0x30) * 10 + Swift.Int(m1 - 0x30)
    guard month >= 1 && month <= 12 else {
        return nil
    }

    return (year: year, month: month)
}

private func previousYearMonth(year: Swift.Int, month: Swift.Int) -> Swift.String {
    let prevYear: Swift.Int
    let prevMonth: Swift.Int
    if month == 1 {
        prevYear = year - 1
        prevMonth = 12
    } else {
        prevYear = year
        prevMonth = month - 1
    }

    let yStr: Swift.String
    if prevYear < 10 {
        yStr = "000\(prevYear)"
    } else if prevYear < 100 {
        yStr = "00\(prevYear)"
    } else if prevYear < 1000 {
        yStr = "0\(prevYear)"
    } else {
        yStr = "\(prevYear)"
    }

    let mStr: Swift.String
    if prevMonth < 10 {
        mStr = "0\(prevMonth)"
    } else {
        mStr = "\(prevMonth)"
    }

    return "\(yStr)-\(mStr)"
}

private func queryTotals(
    _ db: OpaquePointer,
    month: Swift.String,
    outError: inout Swift.String
) -> Optional<MonthTotals> {
    let sql: Swift.String = """
        SELECT
            COALESCE(SUM(CASE WHEN direction = 'income'  THEN amount_minor END), 0) AS income_minor,
            COALESCE(SUM(CASE WHEN direction = 'expense' THEN amount_minor END), 0) AS expense_minor,
            COUNT(*)                                                                AS transaction_count
        FROM transactions
        WHERE local_month = ?1;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "dashboard_totals prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "dashboard_totals prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    guard bindResult == SQLITE_OK else {
        outError = "dashboard_totals bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outError = "dashboard_totals step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    return MonthTotals(
        incomeMinor: sqlite3_column_int64(validStmt, 0),
        expenseMinor: sqlite3_column_int64(validStmt, 1),
        transactionCount: sqlite3_column_int64(validStmt, 2)
    )
}

private func queryDaily(
    _ db: OpaquePointer,
    month: Swift.String,
    outError: inout Swift.String
) -> Optional<Swift.String> {
    let sql: Swift.String = """
        WITH RECURSIVE days(d) AS (
            SELECT ?1 || '-01'
            UNION ALL
            SELECT date(d, '+1 day') FROM days WHERE date(d, '+1 day') < date(?1 || '-01', '+1 month')
        )
        SELECT
            days.d AS date,
            COALESCE(SUM(CASE WHEN t.direction = 'income'  THEN t.amount_minor END), 0) AS income_minor,
            COALESCE(SUM(CASE WHEN t.direction = 'expense' THEN t.amount_minor END), 0) AS expense_minor
        FROM days
        LEFT JOIN transactions t ON t.local_day = days.d
        GROUP BY days.d
        ORDER BY days.d;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "dashboard_daily prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "dashboard_daily prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    guard bindResult == SQLITE_OK else {
        outError = "dashboard_daily bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    var rows: Array<Swift.String> = Array.init()
    while true {
        let stepResult = sqlite3_step(validStmt)
        if stepResult == SQLITE_ROW {
            let date = columnText(validStmt, 0)
            let income = sqlite3_column_int64(validStmt, 1)
            let expense = sqlite3_column_int64(validStmt, 2)
            rows.append(
                "{\"date\":\"\(date)\",\"income_minor\":\(income),\"expense_minor\":\(expense)}"
            )
        } else if stepResult == SQLITE_DONE {
            break
        } else {
            outError = "dashboard_daily step failed (\(stepResult)): \(sqliteErrorMessage(db))"
            return nil
        }
    }

    return "[\(rows.joined(separator: ","))]"
}

private func queryBreakdown(
    _ db: OpaquePointer,
    sql: Swift.String,
    month: Swift.String,
    keyName: Swift.String,
    queryLabel: Swift.String,
    outError: inout Swift.String
) -> Optional<Swift.String> {
    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "\(queryLabel) prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "\(queryLabel) prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    guard bindResult == SQLITE_OK else {
        outError = "\(queryLabel) bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    var rows: Array<Swift.String> = Array.init()
    while true {
        let stepResult = sqlite3_step(validStmt)
        if stepResult == SQLITE_ROW {
            let label = escapeJSON(columnText(validStmt, 0))
            let amount = sqlite3_column_int64(validStmt, 1)
            let count = sqlite3_column_int64(validStmt, 2)
            rows.append(
                "{\"\(keyName)\":\"\(label)\",\"amount_minor\":\(amount),\"count\":\(count)}"
            )
        } else if stepResult == SQLITE_DONE {
            break
        } else {
            outError = "\(queryLabel) step failed (\(stepResult)): \(sqliteErrorMessage(db))"
            return nil
        }
    }

    return "[\(rows.joined(separator: ","))]"
}

@c internal func api_dashboard_get(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    var monthParam = Server.query(ctx, "month")
    guard let monthData = monthParam.data, monthParam.len > 0 else {
        if monthParam.data != nil {
            string.destroy(&monthParam)
        }
        sendError(ctx, status: 400, message: "missing required query parameter: month")
        return result.ok_ptr(nil)
    }
    defer {
        string.destroy(&monthParam)
    }

    let monthPtr = UnsafeRawPointer(monthData).assumingMemoryBound(to: Swift.UInt8.self)
    let monthBuf = UnsafeBufferPointer(start: monthPtr, count: Swift.Int(monthParam.len))
    let month = Swift.String(decoding: monthBuf, as: UTF8.self)

    guard let ym = parseYearMonth(month) else {
        sendError(ctx, status: 400, message: "invalid month format, expected YYYY-MM")
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    let prevMonth = previousYearMonth(year: ym.year, month: ym.month)
    var errMsg: Swift.String = ""

    guard let totals = queryTotals(db, month: month, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_dashboard_get: \(errMsg)")
    }

    guard let prevTotals = queryTotals(db, month: prevMonth, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_dashboard_get (prev): \(errMsg)")
    }

    guard let dailyJSON = queryDaily(db, month: month, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_dashboard_get: \(errMsg)")
    }

    let byCategorySQL: Swift.String = """
        SELECT
            COALESCE(c.name, 'Uncategorized') AS category,
            SUM(t.amount_minor)               AS amount_minor,
            COUNT(*)                          AS count
        FROM transactions t
        LEFT JOIN categories c ON c.id = t.category_id
        WHERE t.local_month = ?1 AND t.direction = 'expense'
        GROUP BY t.category_id
        ORDER BY amount_minor DESC, category;
        """
    guard
        let byCategoryJSON = queryBreakdown(
            db,
            sql: byCategorySQL,
            month: month,
            keyName: "category",
            queryLabel: "dashboard_by_category",
            outError: &errMsg
        )
    else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_dashboard_get: \(errMsg)")
    }

    let byMethodSQL: Swift.String = """
        SELECT method, SUM(amount_minor) AS amount_minor, COUNT(*) AS count
        FROM transactions
        WHERE local_month = ?1 AND direction = 'expense'
        GROUP BY method
        ORDER BY amount_minor DESC, method;
        """
    guard
        let byMethodJSON = queryBreakdown(
            db,
            sql: byMethodSQL,
            month: month,
            keyName: "method",
            queryLabel: "dashboard_by_method",
            outError: &errMsg
        )
    else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_dashboard_get: \(errMsg)")
    }

    let byMerchantSQL: Swift.String = """
        SELECT merchant, SUM(amount_minor) AS amount_minor, COUNT(*) AS count
        FROM transactions
        WHERE local_month = ?1 AND direction = 'expense'
        GROUP BY merchant
        ORDER BY amount_minor DESC, merchant;
        """
    guard
        let byMerchantJSON = queryBreakdown(
            db,
            sql: byMerchantSQL,
            month: month,
            keyName: "merchant",
            queryLabel: "dashboard_by_merchant",
            outError: &errMsg
        )
    else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_dashboard_get: \(errMsg)")
    }

    let netMinor = totals.incomeMinor - totals.expenseMinor
    let totalsJSON: Swift.String =
        "{\"income_minor\":\(totals.incomeMinor),\"expense_minor\":\(totals.expenseMinor),\"net_minor\":\(netMinor),\"transaction_count\":\(totals.transactionCount),\"prev\":{\"income_minor\":\(prevTotals.incomeMinor),\"expense_minor\":\(prevTotals.expenseMinor)}}"

    let responseBody: Swift.String =
        "{\"month\":\"\(month)\",\"totals\":\(totalsJSON),\"daily\":\(dailyJSON),\"by_category\":\(byCategoryJSON),\"by_method\":\(byMethodJSON),\"by_merchant\":\(byMerchantJSON)}"

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
