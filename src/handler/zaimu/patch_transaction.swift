/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim
import Parser

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct PatchTransactionInput {
    var setMerchant: Swift.Bool
    var merchant: Swift.String

    var setCategory: Swift.Bool
    var category: Optional<Swift.String>

    var setDescription: Swift.Bool
    var description: Swift.String

    var setTags: Swift.Bool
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

private func parsePatchInput(
    _ dict: Dictionary<Swift.String, JSONValue>,
    outError: inout Swift.String
) -> Optional<PatchTransactionInput> {
    guard dict.count > 0 else {
        outError = "request body must contain at least one editable field"
        return nil
    }

    for (key, _) in dict {
        if key != "merchant" && key != "category" && key != "description" && key != "tags" {
            outError = "field is not editable: \(key)"
            return nil
        }
    }

    var input = PatchTransactionInput(
        setMerchant: false,
        merchant: "",
        setCategory: false,
        category: nil,
        setDescription: false,
        description: "",
        setTags: false,
        tags: Array.init()
    )

    if let merchVal = dict["merchant"] {
        guard case .string(let merchStr) = merchVal else {
            outError = "invalid field: merchant"
            return nil
        }
        let trimmed = trimASCIIWhitespace(merchStr)
        guard trimmed.count > 0 && merchStr.count <= 120 else {
            outError = "merchant must be non-empty and at most 120 characters"
            return nil
        }
        input.setMerchant = true
        input.merchant = merchStr
    }

    if let catVal = dict["category"] {
        input.setCategory = true
        switch catVal {
        case .null:
            input.category = nil
        case .string(let catStr):
            let trimmed = trimASCIIWhitespace(catStr)
            if trimmed.count == 0 {
                input.category = nil
            } else {
                guard trimmed.count <= 60 else {
                    outError = "category must be at most 60 characters"
                    return nil
                }
                input.category = trimmed
            }
        default:
            outError = "invalid field: category"
            return nil
        }
    }

    if let descVal = dict["description"] {
        guard case .string(let descStr) = descVal else {
            outError = "invalid field: description"
            return nil
        }
        guard descStr.count <= 2000 else {
            outError = "description must be at most 2000 characters"
            return nil
        }
        input.setDescription = true
        input.description = descStr
    }

    if let tagsVal = dict["tags"] {
        guard case .array(let rawTags) = tagsVal else {
            outError = "invalid field: tags"
            return nil
        }
        guard rawTags.count <= 20 else {
            outError = "at most 20 tags are allowed"
            return nil
        }
        var parsedTags: Array<Swift.String> = Array.init()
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
            parsedTags.append(tag)
        }
        input.setTags = true
        input.tags = parsedTags
    }

    return input
}

private func transactionExists(
    _ db: OpaquePointer,
    id: Swift.Int64,
    outFound: inout Swift.Bool,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = "SELECT 1 FROM transactions WHERE id = ?1;"
    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "transactionExists prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "transactionExists prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = sqlite3_bind_int64(validStmt, 1, id)
    guard bindResult == SQLITE_OK else {
        outError = "transactionExists bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    if stepResult == SQLITE_ROW {
        outFound = true
        return true
    } else if stepResult == SQLITE_DONE {
        outFound = false
        return true
    } else {
        outError = "transactionExists step failed (\(stepResult)): \(sqliteErrorMessage(db))"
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

private func patchTransactionRow(
    _ db: OpaquePointer,
    id: Swift.Int64,
    input: PatchTransactionInput,
    categoryId: Optional<Swift.Int64>,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = """
        UPDATE transactions SET
            merchant    = CASE WHEN ?1 THEN ?2 ELSE merchant    END,
            description = CASE WHEN ?3 THEN ?4 ELSE description END,
            category_id = CASE WHEN ?5 THEN ?6 ELSE category_id END
        WHERE id = ?7;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "transaction_patch prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "transaction_patch prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = sqlite3_bind_int(validStmt, 1, input.setMerchant ? 1 : 0)
    let b2 = input.merchant.withCString { ptr in
        sqlite3_bind_text(validStmt, 2, ptr, -1, sqliteTransient)
    }
    let b3 = sqlite3_bind_int(validStmt, 3, input.setDescription ? 1 : 0)
    let b4 = input.description.withCString { ptr in
        sqlite3_bind_text(validStmt, 4, ptr, -1, sqliteTransient)
    }
    let b5 = sqlite3_bind_int(validStmt, 5, input.setCategory ? 1 : 0)
    let b6: Swift.Int32
    if let catId = categoryId {
        b6 = sqlite3_bind_int64(validStmt, 6, catId)
    } else {
        b6 = sqlite3_bind_null(validStmt, 6)
    }
    let b7 = sqlite3_bind_int64(validStmt, 7, id)

    guard
        b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK && b4 == SQLITE_OK
            && b5 == SQLITE_OK && b6 == SQLITE_OK && b7 == SQLITE_OK
    else {
        outError = "transaction_patch bind failed: \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError = "transaction_patch step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }

    return true
}

private func clearTransactionTags(
    _ db: OpaquePointer,
    transactionId: Swift.Int64,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = "DELETE FROM transaction_tags WHERE transaction_id = ?1;"
    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError =
            "transaction_tags_clear prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "transaction_tags_clear prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = sqlite3_bind_int64(validStmt, 1, transactionId)
    guard bindResult == SQLITE_OK else {
        outError = "transaction_tags_clear bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError = "transaction_tags_clear step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }

    return true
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

@c internal func api_transactions_patch(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let txId = getPathParamId(req) else {
        sendError(ctx, status: 404, message: "transaction not found")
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
    guard let input = parsePatchInput(dict, outError: &parseErr) else {
        sendError(ctx, status: 400, message: parseErr)
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_patch: BEGIN failed: \(msg)")
    }

    var serverErr: Swift.String = ""
    var found: Swift.Bool = false
    guard transactionExists(db, id: txId, outFound: &found, outError: &serverErr) else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_patch: \(serverErr)")
    }

    guard found else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 404, message: "transaction not found")
        return result.ok_ptr(nil)
    }

    var categoryId: Optional<Swift.Int64> = nil
    if input.setCategory {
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
                return result.err("api_transactions_patch: \(serverErr)")
            }
            categoryId = cid
        }
    }

    if input.setMerchant || input.setDescription || input.setCategory {
        guard
            patchTransactionRow(
                db,
                id: txId,
                input: input,
                categoryId: categoryId,
                outError: &serverErr
            )
        else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_transactions_patch: \(serverErr)")
        }
    }

    if input.setTags {
        guard clearTransactionTags(db, transactionId: txId, outError: &serverErr) else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_transactions_patch: \(serverErr)")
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
                return result.err("api_transactions_patch: \(serverErr)")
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
                return result.err("api_transactions_patch: \(serverErr)")
            }
            pos += 1
        }
    }

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_patch: COMMIT failed: \(msg)")
    }

    guard let responseBody = fetchTransactionJSON(db, id: txId, outError: &serverErr) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_transactions_patch: \(serverErr)")
    }

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
