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

private struct FundMonthUpdateInput {
    var name: Swift.String
    var monthlyMinor: Swift.Int64
    var rollover: Optional<Swift.Bool>
    var categories: Array<Swift.String>
}

private enum CategoryLinkOutcome {
    case ok
    case conflict
    case error(Swift.String)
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

private func trimASCIIWhitespace(_ s: Swift.String) -> Swift.String {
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

private func columnOptionalText(_ stmt: OpaquePointer, _ index: Swift.Int32) -> Optional<
    Swift.String
> {
    if sqlite3_column_type(stmt, index) == SQLITE_NULL {
        return nil
    }
    return columnText(stmt, index)
}

private func parseFundMonthUpdateInput(
    _ dict: Dictionary<Swift.String, JSONValue>,
    outError: inout Swift.String
) -> Optional<FundMonthUpdateInput> {
    guard let nameVal = dict["name"], case .string(let name) = nameVal else {
        outError = "missing or invalid field: name"
        return nil
    }
    let trimmedName = trimASCIIWhitespace(name)
    guard trimmedName.count >= 1 && name.count <= 120 else {
        outError = "name must be non-empty and at most 120 characters"
        return nil
    }

    guard let monthlyVal = dict["monthly_minor"], case .integer(let rawMonthly) = monthlyVal else {
        outError = "missing or invalid field: monthly_minor"
        return nil
    }
    let monthlyMinor = Swift.Int64(rawMonthly)
    guard monthlyMinor >= 0 else {
        outError = "monthly_minor must be at least 0"
        return nil
    }

    var rollover: Optional<Swift.Bool> = nil
    if let rollVal = dict["rollover"] {
        guard case .bool(let b) = rollVal else {
            outError = "invalid field: rollover"
            return nil
        }
        rollover = b
    }

    var categories: Array<Swift.String> = Array.init()
    if let catsVal = dict["categories"] {
        guard case .array(let rawCats) = catsVal else {
            outError = "invalid field: categories"
            return nil
        }
        for item in rawCats {
            guard case .string(let rawCat) = item else {
                outError = "each category must be a string"
                return nil
            }
            let trimmedCat = trimASCIIWhitespace(rawCat)
            guard trimmedCat.count >= 1 && trimmedCat.count <= 60 else {
                outError = "each category must be between 1 and 60 characters"
                return nil
            }
            categories.append(trimmedCat)
        }
    }

    return FundMonthUpdateInput(
        name: name,
        monthlyMinor: monthlyMinor,
        rollover: rollover,
        categories: categories
    )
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

private func updateFundMonthRow(
    _ db: OpaquePointer,
    fundId: Swift.Int64,
    month: Swift.String,
    input: FundMonthUpdateInput,
    outFound: inout Swift.Bool,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = """
        UPDATE fund_months
        SET name = ?1,
            monthly_minor = ?2,
            rollover = COALESCE(?3, rollover)
        WHERE fund_id = ?4 AND month = ?5;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "fund_month_update prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "fund_month_update prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = input.name.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    let b2 = sqlite3_bind_int64(validStmt, 2, input.monthlyMinor)
    let b3: Swift.Int32
    if let roll = input.rollover {
        b3 = sqlite3_bind_int(validStmt, 3, roll ? 1 : 0)
    } else {
        b3 = sqlite3_bind_null(validStmt, 3)
    }
    let b4 = sqlite3_bind_int64(validStmt, 4, fundId)
    let b5 = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 5, ptr, -1, sqliteTransient)
    }

    guard
        b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK && b4 == SQLITE_OK && b5 == SQLITE_OK
    else {
        outError = "fund_month_update bind failed: \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError = "fund_month_update step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }

    outFound = sqlite3_changes(db) > 0
    return true
}

private func clearFundMonthCategories(
    _ db: OpaquePointer,
    fundId: Swift.Int64,
    month: Swift.String,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = "DELETE FROM fund_month_categories WHERE fund_id = ?1 AND month = ?2;"

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError =
            "fund_month_categories_clear prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "fund_month_categories_clear prepared statement is nil"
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
        outError = "fund_month_categories_clear bind failed: \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError =
            "fund_month_categories_clear step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }

    return true
}

private func upsertCategoryId(
    _ db: OpaquePointer,
    name: Swift.String,
    outError: inout Swift.String
) -> Optional<Swift.Int64> {
    let sql: Swift.String = """
        INSERT INTO categories (name) VALUES (?1)
        ON CONFLICT (name) DO UPDATE SET name = name
        RETURNING id;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "category_upsert prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "category_upsert prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = name.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    guard bindResult == SQLITE_OK else {
        outError = "category_upsert bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outError = "category_upsert step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    return sqlite3_column_int64(validStmt, 0)
}

private func linkFundMonthCategory(
    _ db: OpaquePointer,
    month: Swift.String,
    categoryId: Swift.Int64,
    fundId: Swift.Int64,
    position: Swift.Int64
) -> CategoryLinkOutcome {
    let sql: Swift.String = """
        INSERT INTO fund_month_categories (month, category_id, fund_id, position)
        VALUES (?1, ?2, ?3, ?4);
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        let msg =
            "fund_month_category_link prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return .error(msg)
    }
    guard let validStmt = stmt else {
        return .error("fund_month_category_link prepared statement is nil")
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    let b2 = sqlite3_bind_int64(validStmt, 2, categoryId)
    let b3 = sqlite3_bind_int64(validStmt, 3, fundId)
    let b4 = sqlite3_bind_int64(validStmt, 4, position)

    guard b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK && b4 == SQLITE_OK else {
        return .error("fund_month_category_link bind failed: \(sqliteErrorMessage(db))")
    }

    let stepResult = sqlite3_step(validStmt)
    if stepResult == SQLITE_DONE {
        return .ok
    }
    if stepResult == SQLITE_CONSTRAINT {
        return .conflict
    }
    return .error("fund_month_category_link step failed (\(stepResult)): \(sqliteErrorMessage(db))")
}

private func queryFundMonthCategoryOwner(
    _ db: OpaquePointer,
    month: Swift.String,
    categoryId: Swift.Int64
) -> Optional<Swift.String> {
    let sql: Swift.String = """
        SELECT fm.name
        FROM fund_month_categories fmc
        JOIN fund_months fm ON fm.fund_id = fmc.fund_id AND fm.month = fmc.month
        WHERE fmc.month = ?1 AND fmc.category_id = ?2;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK, let validStmt = stmt else {
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    let b2 = sqlite3_bind_int64(validStmt, 2, categoryId)
    guard b1 == SQLITE_OK && b2 == SQLITE_OK else {
        return nil
    }

    if sqlite3_step(validStmt) == SQLITE_ROW {
        return columnText(validStmt, 0)
    }
    return nil
}

private func queryFundMonthItem(
    _ db: OpaquePointer,
    month: Swift.String,
    fundId: Swift.Int64,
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
        WHERE fm.month = ?1 AND fm.fund_id = ?2;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "funds_month_item prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "funds_month_item prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = month.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    let b2 = sqlite3_bind_int64(validStmt, 2, fundId)
    guard b1 == SQLITE_OK && b2 == SQLITE_OK else {
        outError = "funds_month_item bind failed: \(sqliteErrorMessage(db))"
        return nil
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outError = "funds_month_item step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    let id = sqlite3_column_int64(validStmt, 0)
    let name = escapeJSON(columnText(validStmt, 1))
    let monthlyMinor = sqlite3_column_int64(validStmt, 2)
    let rolloverBool: Swift.String = sqlite3_column_int(validStmt, 3) != 0 ? "true" : "false"

    let categoriesJSON: Swift.String
    if let rawCategories = columnOptionalText(validStmt, 4) {
        categoriesJSON = rawCategories
    } else {
        categoriesJSON = "[]"
    }

    let spentMinor = sqlite3_column_int64(validStmt, 5)
    let carryInMinor = sqlite3_column_int64(validStmt, 6)
    let remainingMinor = sqlite3_column_int64(validStmt, 7)

    return
        "{\"id\":\"\(id)\",\"name\":\"\(name)\",\"monthly_minor\":\(monthlyMinor),\"rollover\":\(rolloverBool),\"categories\":\(categoriesJSON),\"spent_minor\":\(spentMinor),\"carry_in_minor\":\(carryInMinor),\"remaining_minor\":\(remainingMinor)}"
}

@c internal func api_funds_put(r: Optional<UnsafeMutableRawPointer>) -> Result {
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

    guard let rawData = req.Body.data, req.Body.len > 0 else {
        sendError(ctx, status: 400, message: "missing request body")
        return result.ok_ptr(nil)
    }

    let ptr = UnsafeRawPointer(rawData).assumingMemoryBound(to: Swift.UInt8.self)
    let utf8Buffer = UnsafeBufferPointer(start: ptr, count: Swift.Int(req.Body.len))

    let parsed: JSONValue
    do {
        parsed = try JSON.parse(utf8: utf8Buffer)
    } catch {
        sendError(ctx, status: 400, message: "invalid JSON payload")
        return result.ok_ptr(nil)
    }

    guard case .object(let dict) = parsed else {
        sendError(ctx, status: 400, message: "expected JSON object")
        return result.ok_ptr(nil)
    }

    var parseErr: Swift.String = ""
    guard let input = parseFundMonthUpdateInput(dict, outError: &parseErr) else {
        sendError(ctx, status: 400, message: parseErr)
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    var serverErr: Swift.String = ""
    guard let bounds = queryIstMonthBounds(db, outError: &serverErr) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_put: \(serverErr)")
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
        return result.err("api_funds_put: BEGIN failed: \(msg)")
    }

    guard ensureFundMonthPlan(db, month: month, outError: &serverErr) else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_put: \(serverErr)")
    }

    var found: Swift.Bool = false
    guard
        updateFundMonthRow(
            db,
            fundId: fundId,
            month: month,
            input: input,
            outFound: &found,
            outError: &serverErr
        )
    else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_put: \(serverErr)")
    }

    guard found else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 404, message: "fund not found")
        return result.ok_ptr(nil)
    }

    guard clearFundMonthCategories(db, fundId: fundId, month: month, outError: &serverErr) else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_put: \(serverErr)")
    }

    var pos: Swift.Int64 = 0
    for catName in input.categories {
        guard let catId = upsertCategoryId(db, name: catName, outError: &serverErr) else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_funds_put: \(serverErr)")
        }

        let outcome = linkFundMonthCategory(
            db,
            month: month,
            categoryId: catId,
            fundId: fundId,
            position: pos
        )
        switch outcome {
        case .ok:
            pos += 1
        case .conflict:
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            if let ownerName = queryFundMonthCategoryOwner(db, month: month, categoryId: catId) {
                sendError(
                    ctx,
                    status: 409,
                    message: "category '\(catName)' is already in '\(ownerName)' for \(month)"
                )
            } else {
                sendError(
                    ctx,
                    status: 400,
                    message: "duplicate category '\(catName)' in request"
                )
            }
            return result.ok_ptr(nil)
        case .error(let msg):
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_funds_put: \(msg)")
        }
    }

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_put: COMMIT failed: \(msg)")
    }

    guard
        let responseBody = queryFundMonthItem(
            db, month: month, fundId: fundId, outError: &serverErr)
    else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_put: \(serverErr)")
    }

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
