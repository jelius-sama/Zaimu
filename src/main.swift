/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import Shim
import Handler
import SQLite
import Util

func handleRequest(req: Optional<OpaquePointer>, method: String, path: String, body: String) {
    var routingResult = Route(req: req, method: method, path: path, body: body)
    if result.is_err(&routingResult) {
        string.print("%S\n", routingResult.error)
        string.destroy(&routingResult.error)
    }
    result.destroy(&routingResult)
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
    Server.start("0.0.0.0", 8080, handleRequest)

    logInfo("Cleaning up server state, opened connections, etc...")
    destroyRouteRegistry()
    Util.mime.cleanup()
    Database.close()

    Logger.shared.removeCallback(fileHandle)
    Logger.shared.shutdown()

    return 0
}
