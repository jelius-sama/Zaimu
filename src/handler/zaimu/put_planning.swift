/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import SQLite
import Shim
import Parser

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

@c internal func api_planning_settings_put(r: Optional<UnsafeMutableRawPointer>) -> Result {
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

    guard
        let incomeVal = dict["monthly_income_minor"],
        case .integer(let rawIncome) = incomeVal
    else {
        sendError(ctx, status: 400, message: "missing or invalid field: monthly_income_minor")
        return result.ok_ptr(nil)
    }

    let monthlyIncomeMinor = Swift.Int64(rawIncome)
    guard monthlyIncomeMinor >= 0 else {
        sendError(ctx, status: 400, message: "monthly_income_minor must be at least 0")
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    let sql: Swift.String = """
        INSERT INTO planning_settings (id, monthly_income_minor)
        VALUES (1, ?1)
        ON CONFLICT (id) DO UPDATE SET monthly_income_minor = excluded.monthly_income_minor;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        if let stmt {
            sqlite3_finalize(stmt)
        }
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_settings_put: prepare failed (\(prepResult)): \(msg)")
    }
    guard let validStmt = stmt else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_settings_put: prepared statement is nil")
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let bindResult = sqlite3_bind_int64(validStmt, 1, monthlyIncomeMinor)
    guard bindResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_settings_put: bind failed (\(bindResult)): \(msg)")
    }

    let stepResult = sqlite3_step(validStmt)
    guard stepResult == SQLITE_DONE else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_settings_put: step failed (\(stepResult)): \(msg)")
    }

    let responseBody: Swift.String = "{\"monthly_income_minor\":\(monthlyIncomeMinor)}"
    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct SipPlanInput {
    var name: Swift.String
    var instrument: Swift.String
    var monthlyMinor: Swift.Int64
    var stepUpPct: Swift.Double
    var expectedReturnPct: Swift.Double
    var currentValueMinor: Swift.Int64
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

private func isValidInstrument(_ s: Swift.String) -> Swift.Bool {
    switch s {
    case "index_fund", "equity_mf", "stock", "debt", "gold", "ppf", "fd", "other":
        return true
    default:
        return false
    }
}

private func extractDouble(_ val: JSONValue) -> Optional<Swift.Double> {
    switch val {
    case .float(let d):
        if d.isFinite {
            return d
        }
        return nil
    case .integer(let i):
        return Swift.Double(i)
    default:
        return nil
    }
}

private func parseSipPlanInput(
    _ dict: Dictionary<Swift.String, JSONValue>,
    outError: inout Swift.String
) -> Optional<SipPlanInput> {
    guard let nameVal = dict["name"], case .string(let name) = nameVal else {
        outError = "missing or invalid field: name"
        return nil
    }
    let trimmedName = trimASCIIWhitespace(name)
    guard trimmedName.count >= 1 && name.count <= 120 else {
        outError = "name must be non-empty and at most 120 characters"
        return nil
    }

    guard let instVal = dict["instrument"], case .string(let instrument) = instVal else {
        outError = "missing or invalid field: instrument"
        return nil
    }
    guard isValidInstrument(instrument) else {
        outError = "invalid instrument"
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

    var stepUpPct: Swift.Double = 0
    if let stepVal = dict["step_up_pct"] {
        guard let parsedStep = extractDouble(stepVal) else {
            outError = "invalid field: step_up_pct"
            return nil
        }
        guard parsedStep >= 0 && parsedStep <= 100 else {
            outError = "step_up_pct must be between 0 and 100"
            return nil
        }
        stepUpPct = parsedStep
    }

    guard let retVal = dict["expected_return_pct"], let expectedReturnPct = extractDouble(retVal)
    else {
        outError = "missing or invalid field: expected_return_pct"
        return nil
    }
    guard expectedReturnPct >= -50 && expectedReturnPct <= 100 else {
        outError = "expected_return_pct must be between -50 and 100"
        return nil
    }

    var currentValueMinor: Swift.Int64 = 0
    if let currVal = dict["current_value_minor"] {
        guard case .integer(let rawCurr) = currVal else {
            outError = "invalid field: current_value_minor"
            return nil
        }
        let parsedCurr = Swift.Int64(rawCurr)
        guard parsedCurr >= 0 else {
            outError = "current_value_minor must be at least 0"
            return nil
        }
        currentValueMinor = parsedCurr
    }

    return SipPlanInput(
        name: name,
        instrument: instrument,
        monthlyMinor: monthlyMinor,
        stepUpPct: stepUpPct,
        expectedReturnPct: expectedReturnPct,
        currentValueMinor: currentValueMinor
    )
}

@c internal func api_planning_plans_put(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let planId = getPathParamId(req) else {
        sendError(ctx, status: 404, message: "sip plan not found")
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
    guard let input = parseSipPlanInput(dict, outError: &parseErr) else {
        sendError(ctx, status: 400, message: parseErr)
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    let sql: Swift.String = """
        UPDATE sip_plans SET
            name = ?1,
            instrument = ?2,
            monthly_minor = ?3,
            step_up_pct = ?4,
            expected_return_pct = ?5,
            current_value_minor = ?6
        WHERE id = ?7
        RETURNING id;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        if let stmt {
            sqlite3_finalize(stmt)
        }
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_plans_put: prepare failed (\(prepResult)): \(msg)")
    }
    guard let validStmt = stmt else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_plans_put: prepared statement is nil")
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = input.name.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    let b2 = input.instrument.withCString { ptr in
        sqlite3_bind_text(validStmt, 2, ptr, -1, sqliteTransient)
    }
    let b3 = sqlite3_bind_int64(validStmt, 3, input.monthlyMinor)
    let b4 = sqlite3_bind_double(validStmt, 4, input.stepUpPct)
    let b5 = sqlite3_bind_double(validStmt, 5, input.expectedReturnPct)
    let b6 = sqlite3_bind_int64(validStmt, 6, input.currentValueMinor)
    let b7 = sqlite3_bind_int64(validStmt, 7, planId)

    guard
        b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK
            && b4 == SQLITE_OK && b5 == SQLITE_OK && b6 == SQLITE_OK && b7 == SQLITE_OK
    else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_plans_put: bind failed: \(msg)")
    }

    let stepResult = sqlite3_step(validStmt)
    if stepResult == SQLITE_DONE {
        sendError(ctx, status: 404, message: "sip plan not found")
        return result.ok_ptr(nil)
    }
    guard stepResult == SQLITE_ROW else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_plans_put: step failed (\(stepResult)): \(msg)")
    }

    let updatedId = sqlite3_column_int64(validStmt, 0)
    let responseBody: Swift.String =
        "{\"id\":\"\(updatedId)\",\"name\":\"\(escapeJSON(input.name))\",\"instrument\":\"\(escapeJSON(input.instrument))\",\"monthly_minor\":\(input.monthlyMinor),\"step_up_pct\":\(input.stepUpPct),\"expected_return_pct\":\(input.expectedReturnPct),\"current_value_minor\":\(input.currentValueMinor)}"

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}

private struct GoalInput {
    var name: Swift.String
    var targetMinor: Swift.Int64
    var targetDate: Swift.String
    var currentMinor: Swift.Int64
    var monthlyMinor: Swift.Int64
    var expectedReturnPct: Swift.Double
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

private func parseGoalInput(
    _ dict: Dictionary<Swift.String, JSONValue>,
    outError: inout Swift.String
) -> Optional<GoalInput> {
    guard let nameVal = dict["name"], case .string(let name) = nameVal else {
        outError = "missing or invalid field: name"
        return nil
    }
    let trimmedName = trimASCIIWhitespace(name)
    guard trimmedName.count >= 1 && name.count <= 120 else {
        outError = "name must be non-empty and at most 120 characters"
        return nil
    }

    guard let targetVal = dict["target_minor"], case .integer(let rawTarget) = targetVal else {
        outError = "missing or invalid field: target_minor"
        return nil
    }
    let targetMinor = Swift.Int64(rawTarget)
    guard targetMinor > 0 else {
        outError = "target_minor must be greater than 0"
        return nil
    }

    guard let dateVal = dict["target_date"], case .string(let targetDate) = dateVal else {
        outError = "missing or invalid field: target_date"
        return nil
    }
    guard isValidYearMonth(targetDate) else {
        outError = "invalid target_date format, expected YYYY-MM"
        return nil
    }

    var currentMinor: Swift.Int64 = 0
    if let currVal = dict["current_minor"] {
        guard case .integer(let rawCurr) = currVal else {
            outError = "invalid field: current_minor"
            return nil
        }
        let parsedCurr = Swift.Int64(rawCurr)
        guard parsedCurr >= 0 else {
            outError = "current_minor must be at least 0"
            return nil
        }
        currentMinor = parsedCurr
    }

    var monthlyMinor: Swift.Int64 = 0
    if let monthlyVal = dict["monthly_minor"] {
        guard case .integer(let rawMonthly) = monthlyVal else {
            outError = "invalid field: monthly_minor"
            return nil
        }
        let parsedMonthly = Swift.Int64(rawMonthly)
        guard parsedMonthly >= 0 else {
            outError = "monthly_minor must be at least 0"
            return nil
        }
        monthlyMinor = parsedMonthly
    }

    guard let retVal = dict["expected_return_pct"], let expectedReturnPct = extractDouble(retVal)
    else {
        outError = "missing or invalid field: expected_return_pct"
        return nil
    }
    guard expectedReturnPct >= -50 && expectedReturnPct <= 100 else {
        outError = "expected_return_pct must be between -50 and 100"
        return nil
    }

    return GoalInput(
        name: name,
        targetMinor: targetMinor,
        targetDate: targetDate,
        currentMinor: currentMinor,
        monthlyMinor: monthlyMinor,
        expectedReturnPct: expectedReturnPct
    )
}

@c internal func api_planning_goals_put(r: Optional<UnsafeMutableRawPointer>) -> Result {
    guard let r else {
        return result.err("empty request pointer received")
    }
    let req = r.assumingMemoryBound(to: Request.self).pointee

    guard let ctx = req.Context else {
        return result.err("empty request context received")
    }

    guard let goalId = getPathParamId(req) else {
        sendError(ctx, status: 404, message: "goal not found")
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
    guard let input = parseGoalInput(dict, outError: &parseErr) else {
        sendError(ctx, status: 400, message: parseErr)
        return result.ok_ptr(nil)
    }

    guard let db = Database.conn else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("database connection is nil")
    }

    let sql: Swift.String = """
        UPDATE goals SET
            name = ?1,
            target_minor = ?2,
            target_date = ?3,
            current_minor = ?4,
            monthly_minor = ?5,
            expected_return_pct = ?6
        WHERE id = ?7
        RETURNING id;
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        if let stmt {
            sqlite3_finalize(stmt)
        }
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_goals_put: prepare failed (\(prepResult)): \(msg)")
    }
    guard let validStmt = stmt else {
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_goals_put: prepared statement is nil")
    }
    defer {
        sqlite3_finalize(validStmt)
    }

    let b1 = input.name.withCString { ptr in
        sqlite3_bind_text(validStmt, 1, ptr, -1, sqliteTransient)
    }
    let b2 = sqlite3_bind_int64(validStmt, 2, input.targetMinor)
    let b3 = input.targetDate.withCString { ptr in
        sqlite3_bind_text(validStmt, 3, ptr, -1, sqliteTransient)
    }
    let b4 = sqlite3_bind_int64(validStmt, 4, input.currentMinor)
    let b5 = sqlite3_bind_int64(validStmt, 5, input.monthlyMinor)
    let b6 = sqlite3_bind_double(validStmt, 6, input.expectedReturnPct)
    let b7 = sqlite3_bind_int64(validStmt, 7, goalId)

    guard
        b1 == SQLITE_OK && b2 == SQLITE_OK && b3 == SQLITE_OK
            && b4 == SQLITE_OK && b5 == SQLITE_OK && b6 == SQLITE_OK && b7 == SQLITE_OK
    else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_goals_put: bind failed: \(msg)")
    }

    let stepResult = sqlite3_step(validStmt)
    if stepResult == SQLITE_DONE {
        sendError(ctx, status: 404, message: "goal not found")
        return result.ok_ptr(nil)
    }
    guard stepResult == SQLITE_ROW else {
        let msg = sqliteErrorMessage(db)
        sendError(ctx, status: 500, message: "internal server error")
        return result.err("api_planning_goals_put: step failed (\(stepResult)): \(msg)")
    }

    let updatedId = sqlite3_column_int64(validStmt, 0)
    let responseBody: Swift.String =
        "{\"id\":\"\(updatedId)\",\"name\":\"\(escapeJSON(input.name))\",\"target_minor\":\(input.targetMinor),\"target_date\":\"\(input.targetDate)\",\"current_minor\":\(input.currentMinor),\"monthly_minor\":\(input.monthlyMinor),\"expected_return_pct\":\(input.expectedReturnPct)}"

    responseBody.withCString { ptr in
        Server.json(ctx, 200, ptr, responseBody.utf8.count)
    }

    return result.ok_ptr(nil)
}
