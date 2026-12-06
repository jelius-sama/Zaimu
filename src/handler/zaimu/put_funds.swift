/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim
import Parser

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct FundInput {
    var name: Swift.String
    var monthlyMinor: Swift.Int64
    var categories: Array<Swift.String>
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

private func parseFundInput(
    _ dict: Dictionary<Swift.String, JSONValue>,
    outError: inout Swift.String
) -> Optional<FundInput> {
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

    return FundInput(
        name: name,
        monthlyMinor: monthlyMinor,
        categories: categories
    )
}

private func updateFundRow(
    _ db: OpaquePointer,
    id: Swift.Int64,
    input: FundInput,
    outFound: inout Swift.Bool,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = """
        UPDATE funds SET
            name = ?1,
            monthly_minor = ?2
        WHERE id = ?3
        RETURNING id;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "fund_update prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "fund_update prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = input.name.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    let b2 = sqlite3_bind_int64(validStmt, 2, input.monthlyMinor)
    let b3 = sqlite3_bind_int64(validStmt, 3, id)
    guard b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK else {
        outError = "fund_update bind failed: \(sqliteErrorMessage(db))"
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
        outError = "fund_update step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return false
    }
}

private func clearFundCategories(
    _ db: OpaquePointer,
    fundId: Swift.Int64,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = "DELETE FROM fund_categories WHERE fund_id = ?1;"

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "fund_categories_clear prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "fund_categories_clear prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = sqlite3_bind_int64(validStmt, 1, fundId)
    guard bindResult == SQLITE_OK else {
        outError = "fund_categories_clear bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError = "fund_categories_clear step failed (\(stepResult)): \(sqliteErrorMessage(db))"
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

private func linkFundCategory(
    _ db: OpaquePointer,
    fundId: Swift.Int64,
    categoryId: Swift.Int64,
    position: Swift.Int64,
    outError: inout Swift.String
) -> Swift.Bool {
    let sql: Swift.String = """
        INSERT OR IGNORE INTO fund_categories (fund_id, category_id, position)
        VALUES (?1, ?2, ?3);
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "fund_category_link prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return false
    }
    guard let validStmt = stmt else {
        outError = "fund_category_link prepared statement is nil"
        return false
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = sqlite3_bind_int64(validStmt, 1, fundId)
    let b2 = sqlite3_bind_int64(validStmt, 2, categoryId)
    let b3 = sqlite3_bind_int64(validStmt, 3, position)
    guard b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK else {
        outError = "fund_category_link bind failed: \(sqliteErrorMessage(db))"
        return false
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        outError = "fund_category_link step failed (\(stepResult)): \(sqliteErrorMessage(db))"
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

private func fetchFundJSON(
    _ db: OpaquePointer,
    id: Swift.Int64,
    outError: inout Swift.String
) -> Optional<Swift.String> {
    let sql: Swift.String = """
        SELECT
            f.id, f.name, f.monthly_minor,
            (SELECT json_group_array(c.name ORDER BY fc.position)
               FROM fund_categories fc JOIN categories c ON c.id = fc.category_id
              WHERE fc.fund_id = f.id) AS categories
        FROM funds f
        WHERE f.id = ?1;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        outError = "fund_get prepare failed (\(prepResult)): \(sqliteErrorMessage(db))"
        if let stmt {
            sqlite3_finalize(stmt)
        }
        return nil
    }
    guard let validStmt = stmt else {
        outError = "fund_get prepared statement is nil"
        return nil
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = sqlite3_bind_int64(validStmt, 1, id)
    guard bindResult == SQLITE_OK else {
        outError = "fund_get bind failed (\(bindResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_ROW else {
        outError = "fund_get step failed (\(stepResult)): \(sqliteErrorMessage(db))"
        return nil
    }

    let rowId = sqlite3_column_int64(validStmt, 0)
    let name = escapeJSON(columnText(validStmt, 1))
    let monthlyMinor = sqlite3_column_int64(validStmt, 2)

    let categoriesJSON: Swift.String
    if let rawCategories = columnOptionalText(validStmt, 3) {
        categoriesJSON = rawCategories
    } else {
        categoriesJSON = "[]"
    }

    return
        "{\"id\":\"\(rowId)\",\"name\":\"\(name)\",\"monthly_minor\":\(monthlyMinor),\"categories\":\(categoriesJSON)}"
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
    guard let input = parseFundInput(dict, outError: &parseErr) else {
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
        return result.err("api_funds_put: BEGIN failed: \(msg)")
    }

    var serverErr: Swift.String = ""
    var found: Swift.Bool = false
    guard updateFundRow(db, id: fundId, input: input, outFound: &found, outError: &serverErr) else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_put: \(serverErr)")
    }

    guard found else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 404, message: "fund not found")
        return result.ok_ptr(nil)
    }

    guard clearFundCategories(db, fundId: fundId, outError: &serverErr) else {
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

        guard
            linkFundCategory(
                db,
                fundId: fundId,
                categoryId: catId,
                position: pos,
                outError: &serverErr
            )
        else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            sendError(ctx, status: 500, message: "internal server error")
            return result.err("api_funds_put: \(serverErr)")
        }
        pos += 1
    }

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_put: COMMIT failed: \(msg)")
    }

    guard let responseBody = fetchFundJSON(db, id: fundId, outError: &serverErr) else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_funds_put: \(serverErr)")
    }

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
