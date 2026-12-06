/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import EmbeddedGlibc
import SQLite
import Cutil

private func ensureDirectoryExists(_ dirPath: Swift.String) {
    var st = stat()
    if stat(dirPath, &st) == 0 {
        return
    }

    let created = mkdir(dirPath, 0o755) == 0
    let err = zaimu_errno()

    guard created || err == EEXIST else {
        let errStr = Swift.String(cString: strerror(err))
        fatalError("Failed to create database directory at \(dirPath): \(errStr)")
    }
}

private func resolveWorkingDirectory() -> Swift.String {
    var buf: Array<CChar> = Array.init(repeating: 0, count: 4096)
    guard getcwd(&buf, buf.count) != nil else {
        let errStr = Swift.String(cString: strerror(zaimu_errno()))
        fatalError("Failed to get current working directory: \(errStr)")
    }
    return Swift.String(cString: buf)
}

private func configureDatabase(_ db: OpaquePointer) {
    sqlite3_busy_timeout(db, 5000)

    // Apply performance & integrity PRAGMAs
    let pragmas: Array<Swift.String> = [
        "PRAGMA journal_mode = WAL;",
        "PRAGMA synchronous = NORMAL;",
        "PRAGMA foreign_keys = ON;",
        "PRAGMA cache_size = -64000;",
        "PRAGMA temp_store = MEMORY;",
        "PRAGMA mmap_size = 268435456;",
    ]

    for sql in pragmas {
        let execResult = sqlite3_exec(db, sql, nil, nil, nil)
        guard execResult == SQLITE_OK else {
            let errMsg: Swift.String
            if let errPtr = sqlite3_errmsg(db) {
                errMsg = Swift.String(cString: errPtr)
            } else {
                errMsg = "Unknown SQLite error"
            }
            fatalError("Failed to apply \(sql) (code \(execResult)): \(errMsg)")
        }
    }
}

// TODO: Handle migrations automatically so that I don't have to manually manage the database
@c private func initDatabase() {
    if Database.conn != nil {
        return
    }

    if let versionPtr = sqlite3_libversion() {
        logOk("SQLite version: \(Swift.String(cString: versionPtr))")
    }

    let baseDir: Swift.String
    if Zaimu.build == Debug {
        baseDir = resolveWorkingDirectory()
    } else {
        baseDir = Swift.String(cString: Zaimu.dataDir)
    }

    let dbDir: Swift.String
    if baseDir.hasSuffix("/") {
        dbDir = "\(baseDir)db"
    } else {
        dbDir = "\(baseDir)/db"
    }

    ensureDirectoryExists(dbDir)

    let dbPath = "\(dbDir)/zaimu.sqlite"

    var db: Optional<OpaquePointer> = nil
    let openResult = sqlite3_open(dbPath, &db)

    guard openResult == SQLITE_OK, let validDb = db else {
        let errorMessage: Swift.String
        if let db, let errPtr = sqlite3_errmsg(db) {
            errorMessage = Swift.String(cString: errPtr)
        } else {
            errorMessage = "Unknown error"
        }

        if let db {
            sqlite3_close(db)
        }
        fatalError(
            "Failed to open SQLite database at \(dbPath) (code \(openResult)): \(errorMessage)")
    }

    configureDatabase(validDb)
    Database.conn = validDb

    logInfo("Database initialized successfully at \(dbPath)!")
}

@c private func closeDatabase() {
    guard let validDb = Database.conn else {
        return
    }

    // Updates query planner statistics for indexes used during the session
    _ = sqlite3_exec(validDb, "PRAGMA optimize;", nil, nil, nil)

    // Truncates the -wal file back into the main .sqlite file on clean shutdown
    sqlite3_wal_checkpoint_v2(validDb, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)

    sqlite3_close(validDb)
    Database.conn = nil
}

var Database = DatabaseNamespace(
    open: initDatabase,
    close: closeDatabase,
    conn: nil  // will be set when database is opened
)
