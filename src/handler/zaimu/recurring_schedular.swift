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

@c internal func debit_recurring_mandates() -> Result {
    guard let db = Database.conn else {
        return result.err("scheduler_run_generate: database connection is nil")
    }

    guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        return result.err("scheduler_run_generate: BEGIN failed: \(msg)")
    }

    let sql: Swift.String = """
        WITH RECURSIVE
        today(d) AS (SELECT date('now', '+5 hours', '+30 minutes')),
        months(m) AS (
            SELECT strftime('%Y-%m', MIN(start_date)) FROM recurring_rules WHERE active = 1
            UNION ALL
            SELECT strftime('%Y-%m', m || '-01', '+1 month') FROM months
            WHERE m < strftime('%Y-%m', (SELECT d FROM today))
        ),
        due AS (
            SELECT r.id AS rule_id, r.merchant, r.category_id, r.description, r.amount_minor, r.direction, r.method,
                   r.start_date, r.end_date, mo.m AS month, CAST(je.value AS INTEGER) AS day,
                   CAST(strftime('%d', date(mo.m || '-01', '+1 month', '-1 day')) AS INTEGER) AS dim
            FROM recurring_rules r
            JOIN months mo ON mo.m >= strftime('%Y-%m', r.start_date)
            JOIN json_each(r.days_of_month) je
            WHERE r.active = 1
        )
        INSERT OR IGNORE INTO transactions
            (occurred_at, amount_minor, direction, method, source, ref, merchant, category_id, description)
        SELECT
            strftime('%Y-%m-%dT%H:%M:%fZ', printf('%s-%02d 00:00:00', month, MIN(day, dim)), '-5 hours', '-30 minutes'),
            amount_minor, direction, method, 'scheduled',
            printf('rule:%d:%s:%d', rule_id, month, day),
            merchant, category_id, description
        FROM due
        WHERE date(printf('%s-%02d', month, MIN(day, dim))) >= start_date
          AND (end_date IS NULL OR date(printf('%s-%02d', month, MIN(day, dim))) <= end_date)
          AND date(printf('%s-%02d', month, MIN(day, dim))) <= (SELECT d FROM today);
        """

    var stmt: Optional<OpaquePointer> = nil
    let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard prepResult == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        if let stmt {
            sqlite3_finalize(stmt)
        }
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        return result.err("scheduler_run_generate: prepare failed (\(prepResult)): \(msg)")
    }
    guard let validStmt = stmt else {
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        return result.err("scheduler_run_generate: prepared statement is nil")
    }

    let stepResult = sqlite3_step(validStmt)
    sqlite3_finalize(validStmt)

    guard stepResult == SQLITE_DONE else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        return result.err("scheduler_run_generate: step failed (\(stepResult)): \(msg)")
    }

    guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
        let msg = sqliteErrorMessage(db)
        sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        return result.err("scheduler_run_generate: COMMIT failed: \(msg)")
    }

    return result.ok_ptr(nil)
}
