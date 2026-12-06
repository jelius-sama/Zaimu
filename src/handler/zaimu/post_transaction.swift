/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct CreateTransactionInput {
    var occurredAt: Swift.String
    var amountMinor: Swift.Int64
    var direction: Swift.String
    var merchant: Swift.String
    var category: Optional<Swift.String>
    var description: Swift.String
    var method: Swift.String
    var tags: Array<Swift.String>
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

private func parseCreateInput(
    _ dict: Dictionary<Swift.String, JSONValue>,
    outError: inout Swift.String
) -> Optional<CreateTransactionInput> {
    guard let occurredVal = dict["occurred_at"], case .string(let occurredAt) = occurredVal else {
        outError = "missing or invalid field: occurred_at"
        return nil
    }

    guard let amountVal = dict["amount_minor"], case .integer(let rawAmount) = amountVal else {
        outError = "missing or invalid field: amount_minor"
        return nil
    }
    let amountMinor = Swift.Int64(rawAmount)
    guard amountMinor > 0 else {
        outError = "amount_minor must be a positive integer"
        return nil
    }

    guard let dirVal = dict["direction"], case .string(let direction) = dirVal else {
        outError = "missing or invalid field: direction"
        return nil
    }
    guard isValidDirection(direction) else {
        outError = "invalid direction, expected expense or income"
        return nil
    }

    guard let merchVal = dict["merchant"], case .string(let merchant) = merchVal else {
        outError = "missing or invalid field: merchant"
        return nil
    }
    let trimmedMerchant = trimASCIIWhitespace(merchant)
    guard trimmedMerchant.count > 0 && merchant.count <= 120 else {
        outError = "merchant must be non-empty and at most 120 characters"
        return nil
    }

    var category: Optional<Swift.String> = nil
    if let catVal = dict["category"] {
        switch catVal {
        case .null:
            category = nil
        case .string(let catStr):
            let trimmedCat = trimASCIIWhitespace(catStr)
            if trimmedCat.count > 0 {
                guard trimmedCat.count <= 60 else {
                    outError = "category must be at most 60 characters"
                    return nil
                }
                category = trimmedCat
            }
        default:
            outError = "invalid field: category"
            return nil
        }
    }

    var description: Swift.String = ""
    if let descVal = dict["description"] {
        guard case .string(let descStr) = descVal else {
            outError = "invalid field: description"
            return nil
        }
        guard descStr.count <= 2000 else {
            outError = "description must be at most 2000 characters"
            return nil
        }
        description = descStr
    }

    guard let methodVal = dict["method"], case .string(let method) = methodVal else {
        outError = "missing or invalid field: method"
        return nil
    }
    guard isValidMethod(method) else {
        outError = "invalid payment method"
        return nil
    }

    var tags: Array<Swift.String> = Array.init()
    if let tagsVal = dict["tags"] {
        guard case .array(let rawTags) = tagsVal else {
            outError = "invalid field: tags"
            return nil
        }
        guard rawTags.count <= 20 else {
            outError = "at most 20 tags are allowed"
            return nil
        }
        for item in rawTags {
            guard case .string(let rawTag) = item else {
                outError = "each tag must be a string"
                return nil
            }
            let tag = trimASCIIWhitespace(rawTag)
            guard tag.count >= 1 && tag.count <= 40 else {
                outError = "each tag must be between 1 and 40 characters"
                return nil
            }
            if tag.contains(",") {
                outError = "tags cannot contain commas"
                return nil
            }
            tags.append(tag)
        }
    }

    return CreateTransactionInput(
        occurredAt: occurredAt,
        amountMinor: amountMinor,
        direction: direction,
        merchant: merchant,
        category: category,
        description: description,
        method: method,
        tags: tags
    )
}

private func validateOccurredAt(
    _ db: OpaquePointer,
    _ occurredAt: Swift.String,
    outClientError: inout Swift.String,
    outServerError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = """
        SELECT CASE
            WHEN julianday(?1) IS NULL THEN 0
            WHEN ?1 NOT LIKE '%Z' THEN 0
            WHEN julianday(?1) > julianday('now') THEN -1
            ELSE 1
        END;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outServerError =
            "validateOccurredAt prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outServerError = "validateOccurredAt prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = occurredAt.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    guard bindResult == SQLITE_OK else {
        outServerError = "validateOccurredAt bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outServerError = "validateOccurredAt step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }

    let code = sqlite3_column_int(validStmt, 0)
    if code == 1 {
        return true
    } else if code == -1 {
        outClientError = "occurred_at cannot be in the future"
        return false
    } else {
        outClientError = "invalid occurred_at timestamp, expected ISO-8601 UTC ending in Z"
        return false
    }
}

private func upsertNamedId(
    _ db: OpaquePointer,
    sql: Swift.String,
    name: Swift.String,
    label: Swift.String,
    outError: inout Swift.String
) -> Optional<Swift.Int64> {
    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "\(label) prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "\(label) prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = name.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    guard bindResult == SQLITE_OK else {
        outError = "\(label) bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outError = "\(label) step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    return sqlite3_column_int64(validStmt, 0)
}

private func insertTransactionRow(
    _ db: OpaquePointer,
    input: CreateTransactionInput,
    categoryId: Optional<Swift.Int64>,
    outError: inout Swift.String
) -> Optional<Swift.Int64> {
    let sql: Swift.String = """
        INSERT INTO transactions
            (occurred_at, amount_minor, direction, method, source, ref, merchant, category_id, description)
        VALUES
            (?1, ?2, ?3, ?4, 'manual', NULL, ?5, ?6, ?7)
        RETURNING id;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "transaction_insert prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "transaction_insert prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = input.occurredAt.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    let b2 = sqlite3_bind_int64(validStmt, 2, input.amountMinor)
    let b3 = input.direction.withCString { ptr in
        sqlite3_bind_text(validStmt, 3, ptr, -1, sqliteTransient)
    }
    let b4 = input.method.withCString { ptr in
        sqlite3_bind_text(validStmt, 4, ptr, -1, sqliteTransient)
    }
    let b5 = input.merchant.withCString { ptr in
        sqlite3_bind_text(validStmt, 5, ptr, -1, sqliteTransient)
    }
    let b6: Swift.Int32
    if let catId = categoryId {
        b6 = sqlite3_bind_int64(validStmt, 6, catId)
    } else {
        b6 = sqlite3_bind_null(validStmt, 6)
    }
    let b7 = input.description.withCString { ptr in
        sqlite3_bind_text(validStmt, 7, ptr, -1, sqliteTransient)
    }

    guard
        b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK && b4 == SQLITE_OK
            && b5 == SQLITE_OK && b6 == SQLITE_OK && b7 == SQLITE_OK
    else {
        outError = "transaction_insert bind failed: \(sqliteErrorMessage(db))"
        return nil
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outError = "transaction_insert step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    return sqlite3_column_int64(validStmt, 0)
}

private func linkTransactionTag(
    _ db: OpaquePointer,
    transactionId: Swift.Int64,
    tagId: Swift.Int64,
    position: Swift.Int64,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = """
        INSERT OR IGNORE INTO transaction_tags (transaction_id, tag_id, position)
        VALUES (?1, ?2, ?3);
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "transaction_tag_link prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "transaction_tag_link prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = sqlite3_bind_int64(validStmt, 1, transactionId)
    let b2 = sqlite3_bind_int64(validStmt, 2, tagId)
    let b3 = sqlite3_bind_int64(validStmt, 3, position)
    guard b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK else {
        outError = "transaction_tag_link bind failed: \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError = "transaction_tag_link step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }

    return true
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

private func fetchTransactionJSON(
    _ db: OpaquePointer,
    id: Swift.Int64,
    outError: inout Swift.String
) -> Optional<Swift.String> {
    let sql: Swift.String = """
        SELECT
            t.id, t.occurred_at, t.amount_minor, t.direction, t.merchant,
            c.name AS category, t.description, t.method, t.source, t.ref,
            (SELECT json_group_array(g.name ORDER BY tt.position)
               FROM transaction_tags tt JOIN tags g ON g.id = tt.tag_id
              WHERE tt.transaction_id = t.id) AS tags
        FROM transactions t
        LEFT JOIN categories c ON c.id = t.category_id
        WHERE t.id = ?1;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "transaction_get prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "transaction_get prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = sqlite3_bind_int64(validStmt, 1, id)
    guard bindResult == SQLITE_OK else {
        outError = "transaction_get bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outError = "transaction_get step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    let rowId = sqlite3_column_int64(validStmt, 0)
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

    return
        "{\"id\":\"\(rowId)\",\"occurred_at\":\"\(occurredAt)\",\"amount_minor\":\(amountMinor),\"direction\":\"\(direction)\",\"merchant\":\"\(merchant)\",\"category\":\(categoryJSON),\"description\":\"\(description)\",\"method\":\"\(method)\",\"source\":\"\(source)\",\"tags\":\(tagsJSON),\"ref\":\(refJSON)}"
}

@c internal func api_transactions_post(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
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
    guard let input = parseCreateInput(dict, outError: &parseErr) else {
        sendError(ctx, status: 400, message: parseErr)
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    var clientErr: Swift.String = ""
    var serverErr: Swift.String = ""
    guard
        validateOccurredAt(
            db,
            input.occurredAt,
            outClientError: &clientErr,
            outServerError: &serverErr
        )
    else {
        if clientErr.utf8.count > 0 {
            sendError(ctx, status: 400, message: clientErr)
            return result.ok_ptr(nil)
        }
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_post: \(serverErr)")
    }

    guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_post: BEGIN failed: \(msg)")
    }

    var categoryId: Optional<Swift.Int64> = nil
    if let catName = input.category {
        let catSQL: Swift.String = """
            INSERT INTO categories (name) VALUES (?1)
            ON CONFLICT (name) DO UPDATE SET name = name
            RETURNING id;
            """
        guard
            let cid = upsertNamedId(
                db,
                sql: catSQL,
                name: catName,
                label: "category_upsert",
                outError: &serverErr
            )
        else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_transactions_post: \(serverErr)")
        }
        categoryId = cid
    }

    guard
        let txId = insertTransactionRow(
            db,
            input: input,
            categoryId: categoryId,
            outError: &serverErr
        )
    else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_post: \(serverErr)")
    }

    let tagSQL: Swift.String = """
        INSERT INTO tags (name) VALUES (?1)
        ON CONFLICT (name) DO UPDATE SET name = name
        RETURNING id;
        """
    var pos: Swift.Int64 = 0
    for tagName in input.tags {
        guard
            let tagId = upsertNamedId(
                db,
                sql: tagSQL,
                name: tagName,
                label: "tag_upsert",
                outError: &serverErr
            )
        else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_transactions_post: \(serverErr)")
        }

        guard
            linkTransactionTag(
                db,
                transactionId: txId,
                tagId: tagId,
                position: pos,
                outError: &serverErr
            )
        else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_transactions_post: \(serverErr)")
        }
        pos += 1
    }

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_post: COMMIT failed: \(msg)")
    }

    guard let responseBody = fetchTransactionJSON(db, id: txId, outError: &serverErr) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_post: \(serverErr)")
    }

    responseBody.withCString { ptr in
        Server.json(ctx, 201, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
