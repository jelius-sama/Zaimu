/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import Shim
import SQLite

// Helper function to determine health status and diagnostic details
private enum HealthStatus {
    case healthy
    case degraded
    case unhealthy
}

/// Health check handler that verifies SQLite database connectivity via a lightweight read query.
///
/// - Parameter r: Pointer to the request object containing context and other metadata.
/// - Returns: Result with plain text health status and diagnostic information.
@c internal func health_check(r: Optional<UnsafeMutableRawPointer>) -> Result {
    // Validate request pointer
    guard let r else {
        return result.err("health check failed: empty request pointer received")
    }

    let req = r.assumingMemoryBound(to: Request.self).pointee

    // Validate database connection handle
    guard let conn = Database.conn else {
        return result.err("health check failed: database connection is nil (invalid/uninitialized)")
    }

    let healthState: (state: HealthStatus, detail: Swift.String) = evaluateDatabaseHealth(conn)

    // Map health state to appropriate HTTP status and response
    switch healthState.state {
    case .healthy:
        Server.text(req.Context, 200, "status: healthy\ndatabase: ok\n")
        return result.ok_ptr(nil)

    case .degraded:
        Server.text(req.Context, 503, "status: degraded\n\(healthState.detail)\n")
        return result.ok_ptr(nil)

    case .unhealthy:
        Server.text(req.Context, 503, "status: down\n\(healthState.detail)\n")
        return result.err(nil)
    }
}

/// Evaluates the health state of the database connection using a lightweight read query.
///
/// - Parameter conn: SQLite database connection handle (treated as nullable).
/// - Returns: Tuple containing the health status enum and diagnostic detail string.
private func evaluateDatabaseHealth(_ conn: OpaquePointer) -> (
    state: HealthStatus, detail: Swift.String
) {
    var stmt: Optional<OpaquePointer> = nil
    defer {
        if let s = stmt {
            sqlite3_finalize(s)
        }
    }

    let prepResult = sqlite3_prepare_v2(conn, "SELECT 1;", -1, &stmt, nil)
    if prepResult == SQLITE_BUSY || prepResult == SQLITE_LOCKED {
        return (state: .degraded, detail: "database is busy or locked during prepare")
    }
    guard prepResult == SQLITE_OK else {
        if let errPtr = sqlite3_errmsg(conn) {
            return (
                state: .unhealthy,
                detail: "database prepare error: \(Swift.String(cString: errPtr))"
            )
        }
        return (state: .unhealthy, detail: "unable to prepare health check query")
    }

    let stepResult = sqlite3_step(stmt)
    if stepResult == SQLITE_BUSY || stepResult == SQLITE_LOCKED {
        return (state: .degraded, detail: "database is busy or locked during query")
    }
    if stepResult == SQLITE_DONE {
        return (state: .degraded, detail: "health check query returned no rows")
    }
    guard stepResult == SQLITE_ROW else {
        if let errPtr = sqlite3_errmsg(conn) {
            return (
                state: .unhealthy,
                detail: "database execution error: \(Swift.String(cString: errPtr))"
            )
        }
        return (state: .unhealthy, detail: "database query execution failed")
    }

    let columnValue: Swift.Int32 = sqlite3_column_int(stmt, 0)
    guard columnValue == 1 else {
        return (
            state: .degraded, detail: "database query returned unexpected value \(columnValue)"
        )
    }

    return (state: .healthy, detail: "database: ok")
}
