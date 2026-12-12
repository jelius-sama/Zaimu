/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim

private let recurringSqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct RecurringRuleRow {
    var id: Swift.Int64
    var merchant: Swift.String
    var categoryId: Optional<Swift.Int64>
    var categoryName: Optional<Swift.String>
    var description: Swift.String
    var amountMinor: Swift.Int64
    var direction: Swift.String
    var method: Swift.String
    var daysOfMonthRaw: Swift.String
    var startDate: Swift.String
    var endDate: Optional<Swift.String>
    var active: Swift.Bool
    var bookedCount: Swift.Int64
    var createdAt: Swift.String
    var updatedAt: Swift.String
}

private func sendError(_ ctx: OpaquePointer, status: Swift.UInt16, message: Swift.String) {
    let body = "{\"error\":\"\(escapeJSON(message))\"}"
    Server.json(ctx, status, body, body.utf8.count)
}

private func getQueryParam(_ ctx: OpaquePointer, _ key: Swift.String) -> Optional<Swift.String> {
    var raw = Server.query(ctx, key)
    defer {
        if raw.data != nil {
            string.destroy(&raw)
        }
    }
    guard raw.data != nil && raw.len != 0 else {
        return nil
    }
    return String.into(raw)
}

private func extractPathId(_ req: Request) -> Optional<Swift.Int64> {
    guard let params = req.Params else {
        return nil
    }
    var key = string.new("id")
    defer { string.destroy(&key) }
    guard let rawVal = params.hashmap[key] else {
        return nil
    }
    let str = String.into(rawVal)
    guard let id = Swift.Int64(str), id > 0 else {
        return nil
    }
    return id
}

private func sqliteErrorMessage(_ db: OpaquePointer) -> Swift.String {
    if let errPtr = sqlite3_errmsg(db) {
        return Swift.String(cString: errPtr)
    }
    return "unknown sqlite error"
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
    guard sqlite3_column_type(stmt, index) != SQLITE_NULL else {
        return nil
    }
    return columnText(stmt, index)
}

private func trimASCII(_ s: Swift.String) -> Swift.String {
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

private func escapeJSON(_ s: Swift.String) -> Swift.String {
    let hex: Array<Swift.UInt8> = [
        0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,
        0x38, 0x39, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66,
    ]
    var out: Array<Swift.UInt8> = Array.init()
    out.reserveCapacity(s.utf8.count)
    for b in s.utf8 {
        switch b {
        case 0x22:  // '"'
            out.append(0x5C)
            out.append(0x22)
        case 0x5C:  // '\\'
            out.append(0x5C)
            out.append(0x5C)
        case 0x08:  // '\b'
            out.append(0x5C)
            out.append(0x62)
        case 0x0C:  // '\f'
            out.append(0x5C)
            out.append(0x66)
        case 0x0A:  // '\n'
            out.append(0x5C)
            out.append(0x6E)
        case 0x0D:  // '\r'
            out.append(0x5C)
            out.append(0x72)
        case 0x09:  // '\t'
            out.append(0x5C)
            out.append(0x74)
        case 0x00..<0x20:
            out.append(0x5C)
            out.append(0x75)
            out.append(0x30)
            out.append(0x30)
            out.append(hex[Swift.Int((b >> 4) & 0x0F)])
            out.append(hex[Swift.Int(b & 0x0F)])
        default:
            out.append(b)
        }
    }
    return Swift.String(decoding: out, as: UTF8.self)
}

private func serializeRule(_ r: RecurringRuleRow) -> Swift.String {
    let catJSON =
        r.categoryName != nil ? "\"\(escapeJSON(r.categoryName!))\"" : "null"
    let endDateJSON =
        r.endDate != nil ? "\"\(escapeJSON(r.endDate!))\"" : "null"
    let activeJSON = r.active ? "true" : "false"
    let lockedJSON = r.bookedCount > 0 ? "true" : "false"

    return """
        {"id":\(r.id),"merchant":"\(escapeJSON(r.merchant))","category":\(catJSON),"description":"\(escapeJSON(r.description))","amount_minor":\(r.amountMinor),"direction":"\(escapeJSON(r.direction))","method":"\(escapeJSON(r.method))","days_of_month":\(r.daysOfMonthRaw),"start_date":"\(escapeJSON(r.startDate))","end_date":\(endDateJSON),"active":\(activeJSON),"booked_count":\(r.bookedCount),"schedule_locked":\(lockedJSON),"created_at":"\(escapeJSON(r.createdAt))","updated_at":"\(escapeJSON(r.updatedAt))"}
        """
}

private func isValidDirection(_ s: Swift.String) -> Swift.Bool {
    return s == "expense" || s == "income"
}

private func isValidMethod(_ s: Swift.String) -> Swift.Bool {
    switch s {
    case "UPI", "CARD", "NETBANKING", "NEFT", "IMPS", "ATM", "WALLET", "CASH", "OTHER":
        return true
    default:
        return false
    }
}

private func isValidISODate(_ s: Swift.String) -> Swift.Bool {
    let bytes: Array<Swift.UInt8> = Array(s.utf8)
    guard bytes.count == 10, bytes[4] == 0x2D, bytes[7] == 0x2D else {
        return false
    }

    func digit(_ b: Swift.UInt8) -> Optional<Swift.Int> {
        guard b >= 0x30 && b <= 0x39 else { return nil }
        return Swift.Int(b - 0x30)
    }

    guard let y0 = digit(bytes[0]), let y1 = digit(bytes[1]),
        let y2 = digit(bytes[2]), let y3 = digit(bytes[3]),
        let m0 = digit(bytes[5]), let m1 = digit(bytes[6]),
        let d0 = digit(bytes[8]), let d1 = digit(bytes[9])
    else {
        return false
    }

    let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
    let month = m0 * 10 + m1
    let day = d0 * 10 + d1

    guard year >= 1970 && year <= 9999, month >= 1 && month <= 12 else {
        return false
    }

    let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
    let maxDay: Swift.Int
    switch month {
    case 1, 3, 5, 7, 8, 10, 12:
        maxDay = 31
    case 4, 6, 9, 11:
        maxDay = 30
    case 2:
        maxDay = isLeap ? 29 : 28
    default:
        return false
    }
    return day >= 1 && day <= maxDay
}

private func parseAndNormalizeDays(_ val: JSONValue) -> Optional<Swift.String> {
    guard case .array(let items) = val, !items.isEmpty, items.count <= 31 else {
        return nil
    }

    var seen: Array<Swift.Bool> = Array(repeating: false, count: 32)
    for item in items {
        guard case .integer(let n) = item else {
            return nil
        }
        let day = Swift.Int(n)
        guard day >= 1 && day <= 31 else {
            return nil
        }
        seen[day] = true
    }

    var parts: Array<Swift.String> = Array.init()
    for d in 1...31 {
        if seen[d] {
            parts.append("\(d)")
        }
    }
    guard !parts.isEmpty else {
        return nil
    }
    return "[\(parts.joined(separator: ","))]"
}

private func normalizeDaysRawString(_ raw: Swift.String) -> Optional<Swift.String> {
    let bytes: Array<Swift.UInt8> = Array(raw.utf8)
    let parsed: JSONValue
    do {
        parsed = try bytes.withUnsafeBufferPointer { try JSON.parse(utf8: $0) }
    } catch {
        return nil
    }
    return parseAndNormalizeDays(parsed)
}

private func parseBoolField(_ val: JSONValue) -> Optional<Swift.Bool> {
    switch val {
    case .bool(let b):
        return b
    case .integer(let n):
        if n == 0 { return false }
        if n == 1 { return true }
        return nil
    default:
        return nil
    }
}

private func parseRequestJSON(_ req: Request) -> Optional<Dictionary<Swift.String, JSONValue>> {
    guard let rawData = req.Body.data, req.Body.len > 0 else {
        return nil
    }
    let ptr = UnsafeRawPointer(rawData).assumingMemoryBound(to: Swift.UInt8.self)
    let utf8Buffer = UnsafeBufferPointer(start: ptr, count: Swift.Int(req.Body.len))
    let parsed: JSONValue
    do {
        parsed = try JSON.parse(utf8: utf8Buffer)
    } catch {
        return nil
    }
    guard case .object(let dict) = parsed else {
        return nil
    }
    return dict
}

private func queryTodayIST(_ db: OpaquePointer, outError: inout Swift.String) -> Optional<
    Swift.String
> {
    let sql: Swift.String = "SELECT date('now', '+5 hours', '+30 minutes');"
    var stmt: Optional<OpaquePointer> = nil
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
        outError = sqliteErrorMessage(db)
        if let stmt { sqlite3_finalize(stmt) }
        return nil
    }
    defer { sqlite3_finalize(validStmt) }

    guard sqlite3_step(validStmt) == SQLITE_ROW else {
        outError = sqliteErrorMessage(db)
        return nil
    }
    return columnText(validStmt, 0)
}

private func resolveOrCreateCategoryId(
    _ db: OpaquePointer,
    name: Swift.String,
    outError: inout Swift.String
) -> Optional<Swift.Int64> {
    let insertSQL: Swift.String = "INSERT OR IGNORE INTO categories (name) VALUES (?1);"
    var insertStmt: Optional<OpaquePointer> = nil
    guard sqlite3_prepare_v2(db, insertSQL, -1, &insertStmt, nil) == SQLITE_OK,
        let validInsert = insertStmt
    else {
        outError = sqliteErrorMessage(db)
        if let insertStmt { sqlite3_finalize(insertStmt) }
        return nil
    }
    _ = name.withCString { sqlite3_bind_text(validInsert, 1, $0, -1, recurringSqliteTransient) }
    let insertRc = sqlite3_step(validInsert)
    sqlite3_finalize(validInsert)
    guard insertRc == SQLITE_DONE else {
        outError = sqliteErrorMessage(db)
        return nil
    }

    let selectSQL: Swift.String = "SELECT id FROM categories WHERE name = ?1 LIMIT 1;"
    var selectStmt: Optional<OpaquePointer> = nil
    guard sqlite3_prepare_v2(db, selectSQL, -1, &selectStmt, nil) == SQLITE_OK,
        let validSelect = selectStmt
    else {
        outError = sqliteErrorMessage(db)
        if let selectStmt { sqlite3_finalize(selectStmt) }
        return nil
    }
    defer { sqlite3_finalize(validSelect) }

    _ = name.withCString { sqlite3_bind_text(validSelect, 1, $0, -1, recurringSqliteTransient) }
    guard sqlite3_step(validSelect) == SQLITE_ROW else {
        outError = "failed to resolve category id for '\(name)'"
        return nil
    }
    return sqlite3_column_int64(validSelect, 0)
}

private func readRuleRow(_ stmt: OpaquePointer) -> RecurringRuleRow {
    let categoryId: Optional<Swift.Int64> =
        sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 2)

    return RecurringRuleRow(
        id: sqlite3_column_int64(stmt, 0),
        merchant: columnText(stmt, 1),
        categoryId: categoryId,
        categoryName: columnOptionalText(stmt, 3),
        description: columnText(stmt, 4),
        amountMinor: sqlite3_column_int64(stmt, 5),
        direction: columnText(stmt, 6),
        method: columnText(stmt, 7),
        daysOfMonthRaw: columnText(stmt, 8),
        startDate: columnText(stmt, 9),
        endDate: columnOptionalText(stmt, 10),
        active: sqlite3_column_int(stmt, 11) != 0,
        bookedCount: sqlite3_column_int64(stmt, 12),
        createdAt: columnText(stmt, 13),
        updatedAt: columnText(stmt, 14)
    )
}

private func queryRuleById(
    _ db: OpaquePointer,
    id: Swift.Int64,
    outError: inout Swift.String
) -> Optional<Optional<RecurringRuleRow>> {
    let sql: Swift.String = """
        SELECT r.id, r.merchant, r.category_id, c.name, r.description,
               r.amount_minor, r.direction, r.method, r.days_of_month,
               r.start_date, r.end_date, r.active,
               (SELECT COUNT(*) FROM transactions t
                WHERE t.source = 'scheduled' AND t.ref LIKE 'rule:' || r.id || ':%'),
               r.created_at, r.updated_at
        FROM recurring_rules r
        LEFT JOIN categories c ON c.id = r.category_id
        WHERE r.id = ?1
        LIMIT 1;
        """
    var stmt: Optional<OpaquePointer> = nil
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
        outError = sqliteErrorMessage(db)
        if let stmt { sqlite3_finalize(stmt) }
        return nil
    }
    defer { sqlite3_finalize(validStmt) }

    _ = sqlite3_bind_int64(validStmt, 1, id)
    let rc = sqlite3_step(validStmt)
    if rc == SQLITE_ROW {
        return .some(readRuleRow(validStmt))
    }
    if rc == SQLITE_DONE {
        return .some(nil)
    }
    outError = sqliteErrorMessage(db)
    return nil
}

private func queryRulesList(
    _ db: OpaquePointer,
    activeFilter: Optional<Swift.Int32>,
    outError: inout Swift.String
) -> Optional<Array<RecurringRuleRow>> {
    let sql: Swift.String =
        activeFilter != nil
        ? """
        SELECT r.id, r.merchant, r.category_id, c.name, r.description,
               r.amount_minor, r.direction, r.method, r.days_of_month,
               r.start_date, r.end_date, r.active,
               (SELECT COUNT(*) FROM transactions t
                WHERE t.source = 'scheduled' AND t.ref LIKE 'rule:' || r.id || ':%'),
               r.created_at, r.updated_at
        FROM recurring_rules r
        LEFT JOIN categories c ON c.id = r.category_id
        WHERE r.active = ?1
        ORDER BY r.active DESC, r.id DESC;
        """
        : """
        SELECT r.id, r.merchant, r.category_id, c.name, r.description,
               r.amount_minor, r.direction, r.method, r.days_of_month,
               r.start_date, r.end_date, r.active,
               (SELECT COUNT(*) FROM transactions t
                WHERE t.source = 'scheduled' AND t.ref LIKE 'rule:' || r.id || ':%'),
               r.created_at, r.updated_at
        FROM recurring_rules r
        LEFT JOIN categories c ON c.id = r.category_id
        ORDER BY r.active DESC, r.id DESC;
        """

    var stmt: Optional<OpaquePointer> = nil
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
        outError = sqliteErrorMessage(db)
        if let stmt { sqlite3_finalize(stmt) }
        return nil
    }
    defer { sqlite3_finalize(validStmt) }

    if let activeFilter {
        _ = sqlite3_bind_int(validStmt, 1, activeFilter)
    }

    var rows: Array<RecurringRuleRow> = Array.init()
    while true {
        let rc = sqlite3_step(validStmt)
        if rc == SQLITE_ROW {
            rows.append(readRuleRow(validStmt))
        } else if rc == SQLITE_DONE {
            break
        } else {
            outError = sqliteErrorMessage(db)
            return nil
        }
    }
    return rows
}

private func runImmediateCatchup() {
    var genRes = debit_recurring_mandates()
    if result.is_err(&genRes) {
        logError("recurring immediate catchup failed:", String.into(genRes.error))
        string.destroy(&genRes.error)
    }
    result.destroy(&genRes)
}

@c internal func api_recurring_get(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    var activeFilter: Optional<Swift.Int32> = nil
    if let rawActive = getQueryParam(ctx, "active"), !rawActive.isEmpty {
        switch rawActive.lowercased() {
        case "1", "true":
            activeFilter = 1
        case "0", "false":
            activeFilter = 0
        default:
            sendError(
                ctx, status: 400, message: "invalid active parameter, expected 0, 1, true, or false"
            )
            return result.ok_ptr(nil)
        }
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_get: database connection is nil")
    }

    var errMsg: Swift.String = ""
    guard let rows = queryRulesList(db, activeFilter: activeFilter, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_get: \(errMsg)")
    }

    var serialized: Array<Swift.String> = Array.init()
    serialized.reserveCapacity(rows.count)
    for row in rows {
        serialized.append(serializeRule(row))
    }

    let body = "{\"items\":[\(serialized.joined(separator: ","))],\"total\":\(rows.count)}"
    Server.json(ctx, 200, body, body.utf8.count)
    return result.ok_ptr(nil)
}

@c internal func api_recurring_get_one(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let ruleId = extractPathId(req) else {
        sendError(ctx, status: 400, message: "invalid recurring rule id")
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_get_one: database connection is nil")
    }

    var errMsg: Swift.String = ""
    guard let foundOpt = queryRuleById(db, id: ruleId, outError: &errMsg) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_get_one: \(errMsg)")
    }

    guard let rule = foundOpt else {
        sendError(ctx, status: 404, message: "recurring rule not found")
        return result.ok_ptr(nil)
    }

    let serializedRule = serializeRule(rule)
    Server.json(ctx, 200, serializedRule, serializedRule.utf8.count)
    return result.ok_ptr(nil)
}

@c internal func api_recurring_post(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let dict = parseRequestJSON(req) else {
        sendError(ctx, status: 400, message: "invalid JSON payload")
        return result.ok_ptr(nil)
    }

    // merchant (required, 1..120)
    guard let merchantVal = dict["merchant"], case .string(let rawMerchant) = merchantVal else {
        sendError(ctx, status: 400, message: "merchant is required")
        return result.ok_ptr(nil)
    }
    let merchant = trimASCII(rawMerchant)
    guard !merchant.isEmpty, merchant.count <= 120 else {
        sendError(ctx, status: 400, message: "merchant must be 1..120 characters")
        return result.ok_ptr(nil)
    }

    // amount_minor (required, > 0)
    guard let amountVal = dict["amount_minor"], case .integer(let rawAmount) = amountVal else {
        sendError(ctx, status: 400, message: "amount_minor is required and must be an integer")
        return result.ok_ptr(nil)
    }
    let amountMinor = Swift.Int64(rawAmount)
    guard amountMinor > 0 else {
        sendError(ctx, status: 400, message: "amount_minor must be greater than 0")
        return result.ok_ptr(nil)
    }

    // days_of_month (required, non-empty array of integers 1..31)
    guard let daysVal = dict["days_of_month"], let daysJSON = parseAndNormalizeDays(daysVal) else {
        sendError(
            ctx, status: 400,
            message: "days_of_month must be a non-empty array of integers in 1..31")
        return result.ok_ptr(nil)
    }

    // category (optional string or null, 1..60 when non-empty)
    var categoryName: Optional<Swift.String> = nil
    if let catVal = dict["category"] {
        switch catVal {
        case .null:
            categoryName = nil
        case .string(let rawCat):
            let trimmed = trimASCII(rawCat)
            if !trimmed.isEmpty {
                guard trimmed.count <= 60 else {
                    sendError(ctx, status: 400, message: "category must be at most 60 characters")
                    return result.ok_ptr(nil)
                }
                categoryName = trimmed
            }
        default:
            sendError(ctx, status: 400, message: "category must be a string or null")
            return result.ok_ptr(nil)
        }
    }

    // description (optional, default "", <= 2000)
    var description: Swift.String = ""
    if let descVal = dict["description"] {
        switch descVal {
        case .null:
            description = ""
        case .string(let s):
            guard s.count <= 2000 else {
                sendError(ctx, status: 400, message: "description must be at most 2000 characters")
                return result.ok_ptr(nil)
            }
            description = s
        default:
            sendError(ctx, status: 400, message: "description must be a string or null")
            return result.ok_ptr(nil)
        }
    }

    // direction (optional, default "expense")
    var direction: Swift.String = "expense"
    if let dirVal = dict["direction"] {
        guard case .string(let s) = dirVal, isValidDirection(s) else {
            sendError(ctx, status: 400, message: "direction must be 'expense' or 'income'")
            return result.ok_ptr(nil)
        }
        direction = s
    }

    // method (optional, default "UPI")
    var method: Swift.String = "UPI"
    if let methodVal = dict["method"] {
        guard case .string(let s) = methodVal, isValidMethod(s) else {
            sendError(ctx, status: 400, message: "invalid payment method")
            return result.ok_ptr(nil)
        }
        method = s
    }

    // active (optional, default true)
    var active: Swift.Bool = true
    if let activeVal = dict["active"] {
        guard let parsedActive = parseBoolField(activeVal) else {
            sendError(ctx, status: 400, message: "active must be a boolean")
            return result.ok_ptr(nil)
        }
        active = parsedActive
    }

    // start_date (optional, defaults to today IST)
    var startDateOpt: Optional<Swift.String> = nil
    if let startVal = dict["start_date"] {
        guard case .string(let s) = startVal, isValidISODate(s) else {
            sendError(ctx, status: 400, message: "start_date must be a valid YYYY-MM-DD date")
            return result.ok_ptr(nil)
        }
        startDateOpt = s
    }

    // end_date (optional string or null)
    var endDateOpt: Optional<Swift.String> = nil
    if let endVal = dict["end_date"] {
        switch endVal {
        case .null:
            endDateOpt = nil
        case .string(let s):
            if !s.isEmpty {
                guard isValidISODate(s) else {
                    sendError(ctx, status: 400, message: "end_date must be a valid YYYY-MM-DD date")
                    return result.ok_ptr(nil)
                }
                endDateOpt = s
            }
        default:
            sendError(ctx, status: 400, message: "end_date must be a YYYY-MM-DD string or null")
            return result.ok_ptr(nil)
        }
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_post: database connection is nil")
    }

    var errMsg: Swift.String = ""
    let startDate: Swift.String
    if let explicitStart = startDateOpt {
        startDate = explicitStart
    } else {
        guard let today = queryTodayIST(db, outError: &errMsg) else {
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_recurring_post: today query failed: \(errMsg)")
        }
        startDate = today
    }

    if let endDate = endDateOpt, endDate < startDate {
        sendError(ctx, status: 400, message: "end_date must be on or after start_date")
        return result.ok_ptr(nil)
    }

    // Persist atomically
    guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_post: BEGIN failed: \(msg)")
    }

    var categoryId: Optional<Swift.Int64> = nil
    if let catName = categoryName {
        guard let resolvedId = resolveOrCreateCategoryId(db, name: catName, outError: &errMsg)
        else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_recurring_post: category resolve failed: \(errMsg)")
        }
        categoryId = resolvedId
    }

    let insertSQL: Swift.String = """
        INSERT INTO recurring_rules
            (merchant, category_id, description, amount_minor, direction, method,
             days_of_month, start_date, end_date, active)
        VALUES
            (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
        RETURNING id;
        """

    var stmt: Optional<OpaquePointer> = nil
    guard sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt
    else {
        let msg = sqliteErrorMessage(db)
        if let stmt { sqlite3_finalize(stmt) }
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_post: prepare failed: \(msg)")
    }

    _ = merchant.withCString { sqlite3_bind_text(validStmt, 1, $0, -1, recurringSqliteTransient) }
    if let cid = categoryId {
        _ = sqlite3_bind_int64(validStmt, 2, cid)
    } else {
        _ = sqlite3_bind_null(validStmt, 2)
    }
    _ = description.withCString {
        sqlite3_bind_text(validStmt, 3, $0, -1, recurringSqliteTransient)
    }
    _ = sqlite3_bind_int64(validStmt, 4, amountMinor)
    _ = direction.withCString { sqlite3_bind_text(validStmt, 5, $0, -1, recurringSqliteTransient) }
    _ = method.withCString { sqlite3_bind_text(validStmt, 6, $0, -1, recurringSqliteTransient) }
    _ = daysJSON.withCString { sqlite3_bind_text(validStmt, 7, $0, -1, recurringSqliteTransient) }
    _ = startDate.withCString { sqlite3_bind_text(validStmt, 8, $0, -1, recurringSqliteTransient) }
    if let endDate = endDateOpt {
        _ = endDate.withCString {
            sqlite3_bind_text(validStmt, 9, $0, -1, recurringSqliteTransient)
        }
    } else {
        _ = sqlite3_bind_null(validStmt, 9)
    }
    _ = sqlite3_bind_int(validStmt, 10, active ? 1 : 0)

    guard sqlite3_step(validStmt) == SQLITE_ROW else {
        let msg = sqliteErrorMessage(db)
        sqlite3_finalize(validStmt)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_post: insert failed: \(msg)")
    }
    let newId = sqlite3_column_int64(validStmt, 0)
    sqlite3_finalize(validStmt)

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_post: COMMIT failed: \(msg)")
    }

    // Immediately book any occurrences due on or before today (IST)
    if active {
        runImmediateCatchup()
    }

    guard let createdOpt = queryRuleById(db, id: newId, outError: &errMsg),
        let created = createdOpt
    else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_post: post-insert fetch failed: \(errMsg)")
    }

    let serializedRule = serializeRule(created)
    Server.json(ctx, 200, serializedRule, serializedRule.utf8.count)
    return result.ok_ptr(nil)
}

@c internal func api_recurring_patch(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let ruleId = extractPathId(req) else {
        sendError(ctx, status: 400, message: "invalid recurring rule id")
        return result.ok_ptr(nil)
    }

    guard let dict = parseRequestJSON(req) else {
        sendError(ctx, status: 400, message: "invalid JSON payload")
        return result.ok_ptr(nil)
    }

    guard !dict.isEmpty else {
        sendError(ctx, status: 400, message: "empty patch payload")
        return result.ok_ptr(nil)
    }

    // Parse and validate every supplied field upfront
    var patchMerchant: Optional<Swift.String> = nil
    if let val = dict["merchant"] {
        guard case .string(let raw) = val else {
            sendError(ctx, status: 400, message: "merchant must be a string")
            return result.ok_ptr(nil)
        }
        let trimmed = trimASCII(raw)
        guard !trimmed.isEmpty, trimmed.count <= 120 else {
            sendError(ctx, status: 400, message: "merchant must be 1..120 characters")
            return result.ok_ptr(nil)
        }
        patchMerchant = trimmed
    }

    var hasPatchCategory = false
    var patchCategoryName: Optional<Swift.String> = nil
    if let val = dict["category"] {
        hasPatchCategory = true
        switch val {
        case .null:
            patchCategoryName = nil
        case .string(let raw):
            let trimmed = trimASCII(raw)
            if trimmed.isEmpty {
                patchCategoryName = nil
            } else {
                guard trimmed.count <= 60 else {
                    sendError(ctx, status: 400, message: "category must be at most 60 characters")
                    return result.ok_ptr(nil)
                }
                patchCategoryName = trimmed
            }
        default:
            sendError(ctx, status: 400, message: "category must be a string or null")
            return result.ok_ptr(nil)
        }
    }

    var patchDescription: Optional<Swift.String> = nil
    if let val = dict["description"] {
        switch val {
        case .null:
            patchDescription = ""
        case .string(let s):
            guard s.count <= 2000 else {
                sendError(ctx, status: 400, message: "description must be at most 2000 characters")
                return result.ok_ptr(nil)
            }
            patchDescription = s
        default:
            sendError(ctx, status: 400, message: "description must be a string or null")
            return result.ok_ptr(nil)
        }
    }

    var patchAmountMinor: Optional<Swift.Int64> = nil
    if let val = dict["amount_minor"] {
        guard case .integer(let n) = val, Swift.Int64(n) > 0 else {
            sendError(ctx, status: 400, message: "amount_minor must be an integer greater than 0")
            return result.ok_ptr(nil)
        }
        patchAmountMinor = Swift.Int64(n)
    }

    var patchDirection: Optional<Swift.String> = nil
    if let val = dict["direction"] {
        guard case .string(let s) = val, isValidDirection(s) else {
            sendError(ctx, status: 400, message: "direction must be 'expense' or 'income'")
            return result.ok_ptr(nil)
        }
        patchDirection = s
    }

    var patchMethod: Optional<Swift.String> = nil
    if let val = dict["method"] {
        guard case .string(let s) = val, isValidMethod(s) else {
            sendError(ctx, status: 400, message: "invalid payment method")
            return result.ok_ptr(nil)
        }
        patchMethod = s
    }

    var patchDaysJSON: Optional<Swift.String> = nil
    if let val = dict["days_of_month"] {
        guard let normalized = parseAndNormalizeDays(val) else {
            sendError(
                ctx, status: 400,
                message: "days_of_month must be a non-empty array of integers in 1..31")
            return result.ok_ptr(nil)
        }
        patchDaysJSON = normalized
    }

    var patchStartDate: Optional<Swift.String> = nil
    if let val = dict["start_date"] {
        guard case .string(let s) = val, isValidISODate(s) else {
            sendError(ctx, status: 400, message: "start_date must be a valid YYYY-MM-DD date")
            return result.ok_ptr(nil)
        }
        patchStartDate = s
    }

    var hasPatchEndDate = false
    var patchEndDate: Optional<Swift.String> = nil
    if let val = dict["end_date"] {
        hasPatchEndDate = true
        switch val {
        case .null:
            patchEndDate = nil
        case .string(let s):
            if s.isEmpty {
                patchEndDate = nil
            } else {
                guard isValidISODate(s) else {
                    sendError(ctx, status: 400, message: "end_date must be a valid YYYY-MM-DD date")
                    return result.ok_ptr(nil)
                }
                patchEndDate = s
            }
        default:
            sendError(ctx, status: 400, message: "end_date must be a YYYY-MM-DD string or null")
            return result.ok_ptr(nil)
        }
    }

    var patchActive: Optional<Swift.Bool> = nil
    if let val = dict["active"] {
        guard let b = parseBoolField(val) else {
            sendError(ctx, status: 400, message: "active must be a boolean")
            return result.ok_ptr(nil)
        }
        patchActive = b
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_patch: database connection is nil")
    }

    guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_patch: BEGIN failed: \(msg)")
    }

    var errMsg: Swift.String = ""
    guard let existingOpt = queryRuleById(db, id: ruleId, outError: &errMsg) else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_patch: lookup failed: \(errMsg)")
    }
    guard let existing = existingOpt else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 404, message: "recurring rule not found")
        return result.ok_ptr(nil)
    }

    // Determine whether schedule fields actually changed (compare normalized days to avoid false triggers)
    let existingNormalizedDays =
        normalizeDaysRawString(existing.daysOfMonthRaw) ?? existing.daysOfMonthRaw
    let daysChanged = patchDaysJSON != nil && patchDaysJSON! != existingNormalizedDays
    let startDateChanged = patchStartDate != nil && patchStartDate! != existing.startDate

    if existing.bookedCount > 0 && (daysChanged || startDateChanged) {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(
            ctx,
            status: 409,
            message: "rule already has bookings: set end_date and create a new rule instead"
        )
        return result.ok_ptr(nil)
    }

    let finalMerchant = patchMerchant ?? existing.merchant
    let finalDescription = patchDescription ?? existing.description
    let finalAmountMinor = patchAmountMinor ?? existing.amountMinor
    let finalDirection = patchDirection ?? existing.direction
    let finalMethod = patchMethod ?? existing.method
    // Keep exact stored raw text when unchanged so trg_recurring_rules_schedule_locked sees OLD == NEW
    let finalDaysOfMonth = daysChanged ? patchDaysJSON! : existing.daysOfMonthRaw
    let finalStartDate = startDateChanged ? patchStartDate! : existing.startDate
    let finalEndDate = hasPatchEndDate ? patchEndDate : existing.endDate
    let finalActive = patchActive ?? existing.active

    if let endDate = finalEndDate, endDate < finalStartDate {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 400, message: "end_date must be on or after start_date")
        return result.ok_ptr(nil)
    }

    var finalCategoryId: Optional<Swift.Int64> = existing.categoryId
    if hasPatchCategory {
        if let catName = patchCategoryName {
            guard let resolvedId = resolveOrCreateCategoryId(db, name: catName, outError: &errMsg)
            else {
                sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
                sendError(ctx, status: 500, message: "internal server error")
                return result.err("api_recurring_patch: category resolve failed: \(errMsg)")
            }
            finalCategoryId = resolvedId
        } else {
            finalCategoryId = nil
        }
    }

    let updateSQL: Swift.String = """
        UPDATE recurring_rules
        SET merchant      = ?1,
            category_id   = ?2,
            description   = ?3,
            amount_minor  = ?4,
            direction     = ?5,
            method        = ?6,
            days_of_month = ?7,
            start_date    = ?8,
            end_date      = ?9,
            active        = ?10
        WHERE id = ?11;
        """

    var stmt: Optional<OpaquePointer> = nil
    guard sqlite3_prepare_v2(db, updateSQL, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt
    else {
        let msg = sqliteErrorMessage(db)
        if let stmt { sqlite3_finalize(stmt) }
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_patch: prepare failed: \(msg)")
    }

    _ = finalMerchant.withCString {
        sqlite3_bind_text(validStmt, 1, $0, -1, recurringSqliteTransient)
    }
    if let cid = finalCategoryId {
        _ = sqlite3_bind_int64(validStmt, 2, cid)
    } else {
        _ = sqlite3_bind_null(validStmt, 2)
    }
    _ = finalDescription.withCString {
        sqlite3_bind_text(validStmt, 3, $0, -1, recurringSqliteTransient)
    }
    _ = sqlite3_bind_int64(validStmt, 4, finalAmountMinor)
    _ = finalDirection.withCString {
        sqlite3_bind_text(validStmt, 5, $0, -1, recurringSqliteTransient)
    }
    _ = finalMethod.withCString {
        sqlite3_bind_text(validStmt, 6, $0, -1, recurringSqliteTransient)
    }
    _ = finalDaysOfMonth.withCString {
        sqlite3_bind_text(validStmt, 7, $0, -1, recurringSqliteTransient)
    }
    _ = finalStartDate.withCString {
        sqlite3_bind_text(validStmt, 8, $0, -1, recurringSqliteTransient)
    }
    if let endDate = finalEndDate {
        _ = endDate.withCString {
            sqlite3_bind_text(validStmt, 9, $0, -1, recurringSqliteTransient)
        }
    } else {
        _ = sqlite3_bind_null(validStmt, 9)
    }
    _ = sqlite3_bind_int(validStmt, 10, finalActive ? 1 : 0)
    _ = sqlite3_bind_int64(validStmt, 11, ruleId)

    let stepRc = sqlite3_step(validStmt)
    let extRc = sqlite3_extended_errcode(db)
    let stepMsg = sqliteErrorMessage(db)
    sqlite3_finalize(validStmt)

    guard stepRc == SQLITE_DONE else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        if extRc == SQLITE_CONSTRAINT | (7 << 8) || stepRc == SQLITE_ABORT {
            sendError(ctx, status: 409, message: stepMsg)
            return result.ok_ptr(nil)
        }
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_patch: update failed (\(stepRc)): \(stepMsg)")
    }

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_patch: COMMIT failed: \(msg)")
    }

    // Trigger catch-up if rule is active and schedule/activation/end_date changed
    let endDateExtended =
        hasPatchEndDate
        && (finalEndDate == nil
            || (existing.endDate != nil && finalEndDate! > existing.endDate!))
    let reactivated = !existing.active && finalActive
    if finalActive && (reactivated || endDateExtended || daysChanged || startDateChanged) {
        runImmediateCatchup()
    }

    guard let updatedOpt = queryRuleById(db, id: ruleId, outError: &errMsg),
        let updated = updatedOpt
    else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_patch: post-update fetch failed: \(errMsg)")
    }

    let serializedRule = serializeRule(updated)
    Server.json(ctx, 200, serializedRule, serializedRule.utf8.count)
    return result.ok_ptr(nil)
}

@c internal func api_recurring_delete(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let ruleId = extractPathId(req) else {
        sendError(ctx, status: 400, message: "invalid recurring rule id")
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_delete: database connection is nil")
    }

    guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_delete: BEGIN failed: \(msg)")
    }

    var errMsg: Swift.String = ""
    guard let existingOpt = queryRuleById(db, id: ruleId, outError: &errMsg) else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_delete: lookup failed: \(errMsg)")
    }
    guard let existing = existingOpt else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 404, message: "recurring rule not found")
        return result.ok_ptr(nil)
    }

    if existing.bookedCount > 0 {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(
            ctx,
            status: 409,
            message:
                "rule already has bookings: pause (active=false) or set end_date via PATCH instead"
        )
        return result.ok_ptr(nil)
    }

    let deleteSQL: Swift.String = "DELETE FROM recurring_rules WHERE id = ?1;"
    var stmt: Optional<OpaquePointer> = nil
    guard sqlite3_prepare_v2(db, deleteSQL, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt
    else {
        let msg = sqliteErrorMessage(db)
        if let stmt { sqlite3_finalize(stmt) }
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_delete: prepare failed: \(msg)")
    }
    _ = sqlite3_bind_int64(validStmt, 1, ruleId)
    let rc = sqlite3_step(validStmt)
    sqlite3_finalize(validStmt)

    guard rc == SQLITE_DONE else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_delete: delete failed: \(msg)")
    }

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_recurring_delete: COMMIT failed: \(msg)")
    }

    let body = "{\"deleted\":true,\"id\":\(ruleId)}"
    Server.json(ctx, 200, body, body.utf8.count)
    return result.ok_ptr(nil)
}
