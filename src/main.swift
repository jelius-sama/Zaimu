/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import Shim
import Handler
import SQLite
import Util
import EmbeddedGlibc

private func handleRequest(req: Optional<OpaquePointer>, method: String, path: String, body: String)
{
    var routingResult = Route(req: req, method: method, path: path, body: body)
    if result.is_err(&routingResult) {
        logError("[REQ] \(String.into(routingResult.error))")
        string.destroy(&routingResult.error)
    }
    result.destroy(&routingResult)
}

private func handleUDS(header: ZaimuUdsHeader, payload: Optional<UnsafeRawPointer>, len: Swift.Int)
    -> UdsStatus
{
    guard header.domain == UDS_DOMAIN_INGEST.rawValue else {
        logDebug("[UDS] unsupported domain \(header.domain)")
        return UDS_STATUS_IGNORED
    }

    guard let rawPayload = payload, len > 0 else {
        logDebug("[UDS] empty payload received")
        return UDS_STATUS_ERR
    }

    let bytePtr = rawPayload.assumingMemoryBound(to: Swift.UInt8.self)
    let emlBuffer = UnsafeBufferPointer<Swift.UInt8>(start: bytePtr, count: len)

    return udpMultiplexer(identifier: header.identifier, emlBuffer: emlBuffer)
}

private func registerScheduledTasks() {
    let twelveHoursMs: Swift.UInt64 = 12 * 60 * 60 * 1000
    Server.periodicSchedular(twelveHoursMs) {
        var migrationRes = Handler.zaimu.debitRecurringMandates()
        if result.is_err(&migrationRes) {
            logError("\(String.into(migrationRes.error))")
            string.destroy(&migrationRes.error)
        }
        result.destroy(&migrationRes)
    }
}

@c public func main() -> Int {
    Logger.shared.setLevel(.debug)

    let logDir = "/logs"
    let logFile = "/Zaimu.log"
    let dataDirCount = strlen(Zaimu.dataDir)
    let logDirCount = logDir.utf8.count
    let logFileCount = logFile.utf8.count
    let logTotalCount = dataDirCount + logDirCount + logFileCount + 1  // +1 for '\0'
    var logPathBuf = InlineArray<128, CChar>(repeating: 0)

    guard logTotalCount <= logPathBuf.count else {
        fatalError("Log path exceeds 128-byte stack buffer")
    }

    var logSpan = logPathBuf.mutableSpan

    logSpan.withUnsafeMutableBufferPointer { buffer in
        guard let base = buffer.baseAddress else {
            fatalError("nil pointer referencing log path buffer")
        }

        // Build "<dataDir>/logs\0" in the stack buffer
        memcpy(base, Zaimu.dataDir, dataDirCount)
        memcpy(base + dataDirCount, logDir, logDirCount + 1)  // Includes '\0'
        ensureDirectoryExists(Swift.String(cString: base))  // creates the directory

        // Overwrite the '\0' after "/logs" with "/Zaimu.log\0"
        memcpy(base + dataDirCount + logDirCount, logFile, logFileCount + 1)
    }

    let _ = consume logSpan

    let fileHandle = logPathBuf.span.withUnsafeBufferPointer { buffer in
        guard let base = buffer.baseAddress else {
            fatalError("nil pointer referencing log path")
        }
        let logPath = Swift.String(cString: base)
        guard
            let handle = Logger.shared.addFile(
                path: logPath,
                level: .info,
                config: FileLogConfig(maxFileSize: 5 * 1024 * 1024)
            )
        else {
            fatalError("Could not open \(logPath)")
        }
        return handle
    }

    logOk(
        "Zaimu version \(Zaimu.version.major).\(Zaimu.version.minor).\(Zaimu.version.patch) \(Zaimu.build == Release ? "release" : "debug") build"
    )

    Database.open()
    Database.applyMigrations()
    registerScheduledTasks()

    Handler.initialize()

    let udsDir = "/uds"
    let sockFile = "/zaimu.sock"
    let udsDirCount = udsDir.utf8.count
    let sockFileCount = sockFile.utf8.count
    let udsTotalCount = dataDirCount + udsDirCount + sockFileCount + 1  // +1 for '\0'
    var udsPathBuf = InlineArray<128, CChar>(repeating: 0)

    guard udsTotalCount <= udsPathBuf.count else {
        logFatal("Socket path exceeds 128-byte stack buffer")
    }

    var udsSpan = udsPathBuf.mutableSpan

    udsSpan.withUnsafeMutableBufferPointer { buffer in
        guard let base = buffer.baseAddress else {
            logFatal("nil pointer referencing uds socket path buffer")
        }

        // Build "<dataDir>/uds\0" in the stack buffer
        memcpy(base, Zaimu.dataDir, dataDirCount)
        memcpy(base + dataDirCount, udsDir, udsDirCount + 1)  // Includes '\0'
        ensureDirectoryExists(Swift.String(cString: base))  // creates the directory

        // Overwrite the '\0' after "/uds" with "/zaimu.sock\0"
        memcpy(base + dataDirCount + udsDirCount, sockFile, sockFileCount + 1)
    }

    let _ = consume udsSpan

    udsPathBuf.span.withUnsafeBufferPointer { buffer in
        guard let base = buffer.baseAddress else {
            logFatal("nil pointer referencing uds socket path")
        }
        Server.udsStart(base, handleUDS)
    }

    Server.start("127.0.0.1", 5500, handleRequest)

    logInfo("Cleaning up server state, opened connections, etc...")
    destroyRouteRegistry()
    Util.mime.cleanup()
    Database.close()

    Logger.shared.removeCallback(fileHandle)
    Logger.shared.shutdown()

    return 0
}
