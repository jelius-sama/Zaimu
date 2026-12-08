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
        string.print("%S\n", routingResult.error)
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

    guard
        let fileHandle = Logger.shared.addFile(
            path: "/tmp/Zaimu.log",
            level: .info,
            config: FileLogConfig(maxFileSize: 5 * 1024 * 1024)
        )
    else {
        fatalError("Could not open /tmp/Zaimu.log")
    }

    logOk(
        "Zaimu version \(Zaimu.version.major).\(Zaimu.version.minor).\(Zaimu.version.patch) \(Zaimu.build == Release ? "release" : "debug") build"
    )

    Database.open()
    Database.applyMigrations()
    registerScheduledTasks()

    Handler.initialize()

    if Zaimu.build == Release {
        let subDir = "/uds"
        let sockFile = "/zaimu.sock"
        let dirCount = strlen(Zaimu.dataDir)
        let subDirCount = subDir.utf8.count
        let sockFileCount = sockFile.utf8.count
        let totalCount = dirCount + subDirCount + sockFileCount + 1  // +1 for '\0'
        var pathBuf = InlineArray<128, CChar>(repeating: 0)

        guard totalCount <= pathBuf.count else {
            fatalError("Socket path exceeds 128-byte stack buffer")
        }

        var span = pathBuf.mutableSpan

        span.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else {
                fatalError("nil pointer referencing uds socket path buffer")
            }

            // Build "<dataDir>/uds\0" in the stack buffer
            memcpy(base, Zaimu.dataDir, dirCount)
            memcpy(base + dirCount, subDir, subDirCount + 1)  // Includes '\0'
            ensureDirectoryExists(Swift.String(cString: base))  // creates the directory

            // Overwrite the '\0' after "/uds" with "/zaimu.sock\0"
            memcpy(base + dirCount + subDirCount, sockFile, sockFileCount + 1)
        }

        let _ = consume span

        pathBuf.span.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else {
                fatalError("nil pointer referencing uds socket path")
            }
            Server.udsStart(base, handleUDS)
        }
    } else {
        let cwd = resolveWorkingDirectory()
        ensureDirectoryExists(cwd + "/uds")
        Server.udsStart(cwd + "/uds/zaimu.sock", handleUDS)
    }

    Server.start("0.0.0.0", 8080, handleRequest)

    logInfo("Cleaning up server state, opened connections, etc...")
    destroyRouteRegistry()
    Util.mime.cleanup()
    Database.close()

    Logger.shared.removeCallback(fileHandle)
    Logger.shared.shutdown()

    return 0
}
