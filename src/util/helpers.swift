/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import EmbeddedGlibc

public func resolveWorkingDirectory() -> Swift.String {
    var buf: Array<CChar> = Array.init(repeating: 0, count: 4096)
    guard getcwd(&buf, buf.count) != nil else {
        let errStr = Swift.String(cString: strerror(zaimu_errno()))
        fatalError("Failed to get current working directory: \(errStr)")
    }
    return Swift.String(cString: buf)
}

public func ensureDirectoryExists(_ dirPath: Swift.String) {
    var st = stat()
    if stat(dirPath, &st) == 0 {
        return
    }

    let created = mkdir(dirPath, 0o755) == 0
    let err = zaimu_errno()

    guard created || err == EEXIST else {
        let errStr = Swift.String(cString: strerror(err))
        fatalError("Failed to create directory at \(dirPath): \(errStr)")
    }
}
