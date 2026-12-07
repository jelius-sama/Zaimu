/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim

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

private func columnOptionalText(_ stmt: OpaquePointer, _ index: Swift.Int32) -> Optional<
    Swift.String
> {
    if sqlite3_column_type(stmt, index) == SQLITE_NULL {
        return nil
    }
    return columnText(stmt, index)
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

private func execMonthBoundStatement(
    _ db: OpaquePointer,
    sql: Swift.String,
    month: Swift.String,
    label: Swift.String,
    outError: inout Swift.String
) -> Swift.Bool {
    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "\(label) prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "\(label) prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    guard bindResult == SQLITE_OK else {
        outError = "\(label) bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError = "\(label) step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }

    return true
}

private func ensureFundMonthPlan(
    _ db: OpaquePointer,
    month: Swift.String,
    outError: inout Swift.String
) -> Swift.Bool {
    let copyFundsSQL: Swift.String = """
        INSERT INTO fund_months (fund_id, month, name, monthly_minor, rollover, position)
        SELECT fund_id, ?1, name, monthly_minor, rollover, position
        FROM fund_months
        WHERE month = (SELECT MAX(month) FROM fund_months WHERE month < ?1)
          AND NOT EXISTS (SELECT 1 FROM fund_months WHERE month = ?1);
        """

    let copyCategoriesSQL: Swift.String = """
        INSERT INTO fund_month_categories (month, category_id, fund_id, position)
        SELECT ?1, category_id, fund_id, position
        FROM fund_month_categories fmc
        WHERE fmc.month = (SELECT MAX(month) FROM fund_months WHERE month < ?1)
          AND EXISTS (SELECT 1 FROM fund_months WHERE fund_id = fmc.fund_id AND month = ?1)
          AND NOT EXISTS (SELECT 1 FROM fund_month_categories WHERE month = ?1);
        """

    guard
        execMonthBoundStatement(
            db,
            sql: copyFundsSQL,
            month: month,
            label: "fund_month_copy_funds",
            outError: &outError
        )
    else {
        return false
    }

    if sqlite3_changes(db) > 0 {
        guard
            execMonthBoundStatement(
                db,
                sql: copyCategoriesSQL,
                month: month,
                label: "fund_month_copy_categories",
                outError: &outError
            )
        else {
            return false
        }
    }

    return true
}

private func queryFundsMonthList(
    _ db: OpaquePointer,
    month: Swift.String,
    outError: inout Swift.String
) -> Optional<Swift.String> {
    let sql: Swift.String = """
        WITH RECURSIVE
        spent AS (
            SELECT fmc.fund_id, fmc.month, SUM(t.amount_minor) AS spent_minor
            FROM fund_month_categories fmc
            JOIN transactions t
              ON t.category_id = fmc.category_id AND t.local_month = fmc.month AND t.direction = 'expense'
            WHERE fmc.month <= ?1
            GROUP BY fmc.fund_id, fmc.month
        ),
        base AS (
            SELECT fm.fund_id, fm.month, fm.monthly_minor, fm.rollover, COALESCE(s.spent_minor, 0) AS spent_minor
            FROM fund_months fm
            LEFT JOIN spent s ON s.fund_id = fm.fund_id AND s.month = fm.month
            WHERE fm.month <= ?1
        ),
        chain(fund_id, month, rollover, spent_minor, carry_in_minor, remaining_minor) AS (
            SELECT b.fund_id, b.month, b.rollover, b.spent_minor, 0, b.monthly_minor - b.spent_minor
            FROM base b
            WHERE NOT EXISTS (
                SELECT 1 FROM base p
                WHERE p.fund_id = b.fund_id AND p.month = strftime('%Y-%m', b.month || '-01', '-1 month'))
            UNION ALL
            SELECT b.fund_id, b.month, b.rollover, b.spent_minor,
                   CASE WHEN c.rollover = 1 THEN MAX(0, c.remaining_minor) ELSE 0 END,
                   b.monthly_minor - b.spent_minor + CASE WHEN c.rollover = 1 THEN MAX(0, c.remaining_minor) ELSE 0 END
            FROM chain c
            JOIN base b ON b.fund_id = c.fund_id AND b.month = strftime('%Y-%m', c.month || '-01', '+1 month')
        )
        SELECT
            fm.fund_id AS id, fm.name, fm.monthly_minor, fm.rollover,
            (SELECT json_group_array(c.name ORDER BY fmc.position)
               FROM fund_month_categories fmc JOIN categories c ON c.id = fmc.category_id
              WHERE fmc.fund_id = fm.fund_id AND fmc.month = fm.month) AS categories,
            ch.spent_minor, ch.carry_in_minor, ch.remaining_minor
        FROM fund_months fm
        JOIN chain ch ON ch.fund_id = fm.fund_id AND ch.month = fm.month
        WHERE fm.month = ?1
        ORDER BY fm.position, fm.fund_id;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "funds_month_list prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "funds_month_list prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    guard bindResult == SQLITE_OK else {
        outError = "funds_month_list bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    var rows: Array<Swift.String> = Array.init()
    while true {
        let stepResult = sqlite3_step(validStmt)
        if stepResult == SQLITE_ROW {
            let id = sqlite3_column_int64(validStmt, 0)
            let name = escapeJSON(columnText(validStmt, 1))
            let monthlyMinor = sqlite3_column_int64(validStmt, 2)
            let rolloverBool: Swift.String =
                sqlite3_column_int(validStmt, 3) != 0 ? "true" : "false"

            let categoriesJSON: Swift.String
            if let rawCategories = columnOptionalText(validStmt, 4) {
                categoriesJSON = rawCategories
            } else {
                categoriesJSON = "[]"
            }

            let spentMinor = sqlite3_column_int64(validStmt, 5)
            let carryInMinor = sqlite3_column_int64(validStmt, 6)
            let remainingMinor = sqlite3_column_int64(validStmt, 7)

            rows.append(
                "{\"id\":\"\(id)\",\"name\":\"\(name)\",\"monthly_minor\":\(monthlyMinor),\"rollover\":\(rolloverBool),\"categories\":\(categoriesJSON),\"spent_minor\":\(spentMinor),\"carry_in_minor\":\(carryInMinor),\"remaining_minor\":\(remainingMinor)}"
            )
        } else if stepResult == SQLITE_DONE {
            break
        } else {
            outError = "funds_month_list step failed (\(stepResult)): \(sqliteErrorMessage(db))"
            return nil
        }
    }

    return "[\(rows.joined(separator: ","))]"
}

private func queryFundsMonthUnfunded(
    _ db: OpaquePointer,
    month: Swift.String,
    outError: inout Swift.String
) -> Optional<Swift.String> {
    let sql: Swift.String = """
        SELECT COALESCE(c.name, 'Uncategorized') AS category, SUM(t.amount_minor) AS amount_minor, COUNT(*) AS count
        FROM transactions t
        LEFT JOIN categories c ON c.id = t.category_id
        WHERE t.local_month = ?1 AND t.direction = 'expense'
          AND NOT EXISTS (
              SELECT 1 FROM fund_month_categories fmc
              WHERE fmc.month = t.local_month AND fmc.category_id = t.category_id)
        GROUP BY t.category_id
        ORDER BY amount_minor DESC, category;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "funds_month_unfunded prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "funds_month_unfunded prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    guard bindResult == SQLITE_OK else {
        outError = "funds_month_unfunded bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    var rows: Array<Swift.String> = Array.init()
    while true {
        let stepResult = sqlite3_step(validStmt)
        if stepResult == SQLITE_ROW {
            let category = escapeJSON(columnText(validStmt, 0))
            let amountMinor = sqlite3_column_int64(validStmt, 1)
            let count = sqlite3_column_int64(validStmt, 2)
            rows.append(
                "{\"category\":\"\(category)\",\"amount_minor\":\(amountMinor),\"count\":\(count)}"
            )
        } else if stepResult == SQLITE_DONE {
            break
        } else {
            outError = "funds_month_unfunded step failed (\(stepResult)): \(sqliteErrorMessage(db))"
            return nil
        }
    }

    return "[\(rows.joined(separator: ","))]"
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

    var errMsg: Swift.String = ""
    guard let bounds = queryIstMonthBounds(db, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_get: \(errMsg)")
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
        return result.err("api_funds_get: BEGIN failed: \(msg)")
    }

    guard ensureFundMonthPlan(db, month: month, outError: &errMsg) else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_get: \(errMsg)")
    }

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_get: COMMIT failed: \(msg)")
    }

    guard let fundsJSON = queryFundsMonthList(db, month: month, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_get: \(errMsg)")
    }

    guard let unfundedJSON = queryFundsMonthUnfunded(db, month: month, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_get: \(errMsg)")
    }

    let responseBody: Swift.String =
        "{\"month\":\"\(month)\",\"funds\":\(fundsJSON),\"unfunded\":\(unfundedJSON)}"

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
