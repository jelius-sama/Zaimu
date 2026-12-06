/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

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

private func escapeLikePattern(_ q: Swift.String) -> Swift.String {
    var out: Swift.String = "%"
    out.reserveCapacity(q.utf8.count + 2)
    for scalar in q.unicodeScalars {
        if scalar.value == 0x5C || scalar.value == 0x25 || scalar.value == 0x5F {  // \, %, _
            out.append("\\")
        }
        out.unicodeScalars.append(scalar)
    }
    out.append("%")
    return out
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

private func bindOptionalText(
    _ stmt: OpaquePointer,
    _ index: Swift.Int32,
    _ value: Optional<Swift.String>
) -> Swift.Int32 {
    if let v = value {
        return v.withCString { ptr in
            sqlite3_bind_text(stmt, index, ptr, -1, sqliteTransient)
        }
    }
    return sqlite3_bind_null(stmt, index)
}

private func queryTransactionsCount(
    _ db: OpaquePointer,
    month: Optional<Swift.String>,
    qLike: Optional<Swift.String>,
    outError: inout Swift.String
) -> Optional<Swift.Int64> {
    let sql: Swift.String = """
        SELECT COUNT(*) AS total
        FROM transactions t
        LEFT JOIN categories c ON c.id = t.category_id
        WHERE (?1 IS NULL OR t.local_month = ?1)
          AND (?2 IS NULL OR (
                t.merchant    LIKE ?2 ESCAPE '\\'
             OR t.description LIKE ?2 ESCAPE '\\'
             OR c.name        LIKE ?2 ESCAPE '\\'
             OR t.method      LIKE ?2 ESCAPE '\\'
             OR t.ref         LIKE ?2 ESCAPE '\\'
             OR printf('%.2f', t.amount_minor / 100.0) LIKE ?2 ESCAPE '\\'
             OR EXISTS (SELECT 1 FROM transaction_tags tt JOIN tags g ON g.id = tt.tag_id
                         WHERE tt.transaction_id = t.id AND g.name LIKE ?2 ESCAPE '\\')));
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "transactions_count prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "transactions_count prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = bindOptionalText(validStmt, 1, month)
    let b2 = bindOptionalText(validStmt, 2, qLike)
    guard b1 == SQLITE_OK && b2 == SQLITE_OK else {
        outError = "transactions_count bind failed: \(sqliteErrorMessage(db))"
        return nil
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outError = "transactions_count step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    return sqlite3_column_int64(validStmt, 0)
}

private func queryTransactionsFeed(
    _ db: OpaquePointer,
    month: Optional<Swift.String>,
    qLike: Optional<Swift.String>,
    orderByClause: Swift.String,
    limit: Swift.Int64,
    offset: Swift.Int64,
    outError: inout Swift.String
) -> Optional<Array<Swift.String>> {
    let sql: Swift.String = """
        SELECT
            t.id, t.occurred_at, t.amount_minor, t.direction, t.merchant,
            c.name AS category, t.description, t.method, t.source, t.ref,
            (SELECT json_group_array(g.name ORDER BY tt.position)
               FROM transaction_tags tt JOIN tags g ON g.id = tt.tag_id
              WHERE tt.transaction_id = t.id) AS tags
        FROM transactions t
        LEFT JOIN categories c ON c.id = t.category_id
        WHERE (?1 IS NULL OR t.local_month = ?1)
          AND (?2 IS NULL OR (
                t.merchant    LIKE ?2 ESCAPE '\\'
             OR t.description LIKE ?2 ESCAPE '\\'
             OR c.name        LIKE ?2 ESCAPE '\\'
             OR t.method      LIKE ?2 ESCAPE '\\'
             OR t.ref         LIKE ?2 ESCAPE '\\'
             OR printf('%.2f', t.amount_minor / 100.0) LIKE ?2 ESCAPE '\\'
             OR EXISTS (SELECT 1 FROM transaction_tags tt JOIN tags g ON g.id = tt.tag_id
                         WHERE tt.transaction_id = t.id AND g.name LIKE ?2 ESCAPE '\\')))
        ORDER BY \(orderByClause)
        LIMIT ?3 OFFSET ?4;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "transactions_feed prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "transactions_feed prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = bindOptionalText(validStmt, 1, month)
    let b2 = bindOptionalText(validStmt, 2, qLike)
    let b3 = sqlite3_bind_int64(validStmt, 3, limit)
    let b4 = sqlite3_bind_int64(validStmt, 4, offset)
    guard b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK && b4 == SQLITE_OK else {
        outError = "transactions_feed bind failed: \(sqliteErrorMessage(db))"
        return nil
    }

    var items: Array<Swift.String> = Array.init()
    while true {
        let stepResult = sqlite3_step(validStmt)
        if stepResult == SQLITE_ROW {
            let id = sqlite3_column_int64(validStmt, 0)
            let occurredAt = escapeJSON(columnText(validStmt, 1))
            let amountMinor = sqlite3_column_int64(validStmt, 2)
            let direction = escapeJSON(columnText(validStmt, 3))
            let merchant = escapeJSON(columnText(validStmt, 4))

            let categoryJSON: Swift.String
            if let cat = columnOptionalText(validStmt, 5) {
                categoryJSON = "\"\(escapeJSON(cat))\""
            } else {
                categoryJSON = "null"
            }

            let description = escapeJSON(columnText(validStmt, 6))
            let method = escapeJSON(columnText(validStmt, 7))
            let source = escapeJSON(columnText(validStmt, 8))

            let refJSON: Swift.String
            if let refVal = columnOptionalText(validStmt, 9) {
                refJSON = "\"\(escapeJSON(refVal))\""
            } else {
                refJSON = "null"
            }

            let tagsJSON: Swift.String
            if let rawTags = columnOptionalText(validStmt, 10) {
                tagsJSON = rawTags
            } else {
                tagsJSON = "[]"
            }

            let item: Swift.String =
                "{\"id\":\"\(id)\",\"occurred_at\":\"\(occurredAt)\",\"amount_minor\":\(amountMinor),\"direction\":\"\(direction)\",\"merchant\":\"\(merchant)\",\"category\":\(categoryJSON),\"description\":\"\(description)\",\"method\":\"\(method)\",\"source\":\"\(source)\",\"tags\":\(tagsJSON),\"ref\":\(refJSON)}"
            items.append(item)
        } else if stepResult == SQLITE_DONE {
            break
        } else {
            outError = "transactions_feed step failed (\(stepResult)): \(sqliteErrorMessage(db))"
            return nil
        }
    }

    return items
}

@c internal func api_transactions_get(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    var monthFilter: Optional<Swift.String> = nil
    if let rawMonth = getQueryParam(ctx, "month"), rawMonth.utf8.count > 0 {
        guard isValidYearMonth(rawMonth) else {
            sendError(ctx, status: 400, message: "invalid month format, expected YYYY-MM")
            return result.ok_ptr(nil)
        }
        monthFilter = rawMonth
    }

    var qLike: Optional<Swift.String> = nil
    if let rawQ = getQueryParam(ctx, "q"), rawQ.utf8.count > 0 {
        qLike = escapeLikePattern(rawQ)
    }

    let orderByClause: Swift.String
    if let rawSort = getQueryParam(ctx, "sort"), rawSort.utf8.count > 0 {
        switch rawSort {
        case "date_desc":
            orderByClause = "t.local_month DESC, t.occurred_at DESC, t.id DESC"
        case "date_asc":
            orderByClause = "t.local_month ASC, t.occurred_at ASC, t.id ASC"
        case "amount_desc":
            orderByClause = "t.local_month DESC, t.amount_minor DESC, t.occurred_at DESC, t.id DESC"
        case "amount_asc":
            orderByClause = "t.local_month DESC, t.amount_minor ASC, t.occurred_at DESC, t.id DESC"
        default:
            sendError(ctx, status: 400, message: "invalid sort parameter")
            return result.ok_ptr(nil)
        }
    } else {
        orderByClause = "t.local_month DESC, t.occurred_at DESC, t.id DESC"
    }

    var offset: Swift.Int64 = 0
    if let rawCursor = getQueryParam(ctx, "cursor"), rawCursor.utf8.count > 0 {
        guard let parsedOffset = Swift.Int64(rawCursor), parsedOffset >= 0 else {
            sendError(ctx, status: 400, message: "invalid cursor parameter")
            return result.ok_ptr(nil)
        }
        offset = parsedOffset
    }

    var limit: Swift.Int64 = 100
    if let rawLimit = getQueryParam(ctx, "limit"), rawLimit.utf8.count > 0 {
        guard let parsedLimit = Swift.Int64(rawLimit), parsedLimit >= 1 && parsedLimit <= 500 else {
            sendError(ctx, status: 400, message: "invalid limit parameter, expected 1..500")
            return result.ok_ptr(nil)
        }
        limit = parsedLimit
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    var errMsg: Swift.String = ""

    guard
        let total = queryTransactionsCount(db, month: monthFilter, qLike: qLike, outError: &errMsg)
    else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_get: \(errMsg)")
    }

    guard
        let items = queryTransactionsFeed(
            db,
            month: monthFilter,
            qLike: qLike,
            orderByClause: orderByClause,
            limit: limit,
            offset: offset,
            outError: &errMsg
        )
    else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_get: \(errMsg)")
    }

    let nextOffset = offset + Swift.Int64(items.count)
    let nextCursorJSON: Swift.String
    if nextOffset < total && items.count > 0 {
        nextCursorJSON = "\"\(nextOffset)\""
    } else {
        nextCursorJSON = "null"
    }

    let responseBody: Swift.String =
        "{\"items\":[\(items.joined(separator: ","))],\"next_cursor\":\(nextCursorJSON),\"total\":\(total)}"

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
