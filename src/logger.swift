/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import EmbeddedGlibc

private final class PthreadMutex<Value> {
    private let lock: UnsafeMutablePointer<pthread_mutex_t>
    private var value: Value

    init(_ value: Value) {
        self.value = value
        self.lock = .allocate(capacity: 1)
        pthread_mutex_init(self.lock, nil)
    }

    deinit {
        pthread_mutex_destroy(self.lock)
        self.lock.deallocate()
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        pthread_mutex_lock(lock)
        defer { pthread_mutex_unlock(lock) }
        return body(&value)
    }
}

private func monotonicNowNs() -> UInt64 {
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC, &ts)
    return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
}

struct LogDuration: Comparable {
    let nanoseconds: UInt64

    static func nanoseconds(_ ns: UInt64) -> LogDuration { LogDuration(nanoseconds: ns) }
    static func milliseconds(_ ms: UInt64) -> LogDuration {
        LogDuration(nanoseconds: ms * 1_000_000)
    }
    static func seconds(_ s: UInt64) -> LogDuration { LogDuration(nanoseconds: s * 1_000_000_000) }

    static func < (lhs: LogDuration, rhs: LogDuration) -> Bool {
        lhs.nanoseconds < rhs.nanoseconds
    }
}

enum LogLevel: Int, Comparable, CaseIterable {
    case trace = 0
    case debug
    case info
    case warn
    case error
    case fatal

    static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var name: String {
        switch self {
        case .trace: "TRACE"
        case .debug: "DEBUG"
        case .info: "INFO"
        case .warn: "WARN"
        case .error: "ERROR"
        case .fatal: "FATAL"
        }
    }

    var colorCode: String {
        switch self {
        case .trace: "\u{001B}[94m"  // bright blue
        case .debug: "\u{001B}[36m"  // cyan
        case .info: "\u{001B}[32m"  // green
        case .warn: "\u{001B}[33m"  // yellow
        case .error: "\u{001B}[31m"  // red
        case .fatal: "\u{001B}[35m"  // magenta
        }
    }
}

struct LogEvent {
    let message: String
    let file: String
    let line: Int
    let level: LogLevel
}

struct CallbackFrequency {
    let count: Int
    let window: LogDuration

    init(count: Int, window: LogDuration) {
        precondition(count > 0, "Callback frequency count must be positive")
        precondition(window.nanoseconds > 0, "Callback frequency window must be positive")
        self.count = count
        self.window = window
    }
}

struct FileLogConfig {
    let maxFileSize: Int
    let maxBackups: Int

    init(maxFileSize: Int = 2 * 1024 * 1024, maxBackups: Int = 0) {
        precondition(maxFileSize > 0, "maxFileSize must be positive")
        precondition(maxBackups >= 0, "maxBackups must not be negative")
        self.maxFileSize = maxFileSize
        self.maxBackups = maxBackups
    }
}

typealias LogCallback = (LogEvent) -> Void

final class CallbackHandle {
    private let lock: UnsafeMutablePointer<pthread_mutex_t>
    private let cond: UnsafeMutablePointer<pthread_cond_t>
    private var inFlight = 0
    private var closed = false
    private var cleanupDone = false
    private let cleanup: Optional<() -> Void>

    fileprivate init(cleanup: Optional<() -> Void>) {
        self.cleanup = cleanup
        self.lock = .allocate(capacity: 1)
        self.cond = .allocate(capacity: 1)
        pthread_mutex_init(self.lock, nil)
        pthread_cond_init(self.cond, nil)
    }

    deinit {
        pthread_cond_destroy(self.cond)
        pthread_mutex_destroy(self.lock)
        self.cond.deallocate()
        self.lock.deallocate()
    }

    fileprivate func begin() -> Bool {
        pthread_mutex_lock(lock)
        defer { pthread_mutex_unlock(lock) }
        guard !closed else { return false }
        inFlight += 1
        return true
    }

    fileprivate func end() {
        pthread_mutex_lock(lock)
        inFlight -= 1
        if closed && inFlight == 0 {
            pthread_cond_broadcast(cond)
        }
        pthread_mutex_unlock(lock)
    }

    fileprivate func close() {
        pthread_mutex_lock(lock)
        closed = true
        while inFlight > 0 {
            pthread_cond_wait(cond, lock)
        }
        let shouldRunCleanup = !cleanupDone
        cleanupDone = true
        pthread_mutex_unlock(lock)

        if shouldRunCleanup {
            cleanup?()
        }
    }
}

private final class AsyncDispatcher {
    private struct Job {
        let callback: LogCallback
        let handle: CallbackHandle
        let event: LogEvent
    }

    private let lock: UnsafeMutablePointer<pthread_mutex_t>
    private let cond: UnsafeMutablePointer<pthread_cond_t>
    private var queue: Array<Job> = Array.init()
    private var thread: pthread_t = pthread_t()
    private var stopped = false

    init() {
        self.lock = .allocate(capacity: 1)
        self.cond = .allocate(capacity: 1)
        pthread_mutex_init(self.lock, nil)
        pthread_cond_init(self.cond, nil)

        let rawSelf = Unmanaged.passUnretained(self).toOpaque()
        pthread_create(
            &self.thread,
            nil,
            { ctx in
                let dispatcher = Unmanaged<AsyncDispatcher>.fromOpaque(ctx!).takeUnretainedValue()
                dispatcher.runLoop()
                return nil
            },
            rawSelf
        )
    }

    func shutdown() {
        pthread_mutex_lock(lock)
        guard !stopped else {
            pthread_mutex_unlock(lock)
            return
        }
        stopped = true
        pthread_cond_signal(cond)
        pthread_mutex_unlock(lock)
        pthread_join(thread, nil)
    }

    func enqueue(_ callback: @escaping LogCallback, handle: CallbackHandle, event: LogEvent) {
        pthread_mutex_lock(lock)
        queue.append(Job(callback: callback, handle: handle, event: event))
        pthread_cond_signal(cond)
        pthread_mutex_unlock(lock)
    }

    private func runLoop() {
        while true {
            pthread_mutex_lock(lock)
            while queue.isEmpty && !stopped {
                pthread_cond_wait(cond, lock)
            }
            if queue.isEmpty && stopped {
                pthread_mutex_unlock(lock)
                break
            }
            let job = queue.removeFirst()
            pthread_mutex_unlock(lock)

            job.callback(job.event)
            job.handle.end()
        }
    }
}

private struct CallSite: Hashable {
    let file: String
    let line: Int
}

private struct FrequencyState {
    var windowStartedNs: UInt64
    var count: Int
    var hasTriggered: Bool
}

private struct CallbackEntry {
    let handle: CallbackHandle
    let callback: LogCallback
    let level: LogLevel
    let frequency: Optional<CallbackFrequency>
    var counters: Dictionary<CallSite, FrequencyState> = Dictionary.init()
}

private struct LoggerState {
    var level: LogLevel = .trace
    var quiet = false
    var callbacks: Array<CallbackEntry> = Array.init()
}

private final class FileSink {
    private struct FileState {
        var file: Optional<UnsafeMutablePointer<FILE>>
        var size: Int
    }

    private let path: String
    private let config: FileLogConfig
    private let state: PthreadMutex<FileState>

    init?(path: String, config: FileLogConfig) {
        guard let file = fopen(path, "a") else { return nil }

        fseek(file, 0, SEEK_END)
        let existing = ftell(file)

        self.path = path
        self.config = config
        self.state = PthreadMutex(FileState(file: file, size: existing > 0 ? existing : 0))
    }

    func write(_ event: LogEvent) {
        let line = "\(event.level.name) \(event.file):\(event.line): \(event.message)\n"
        let bytes = Array(line.utf8)

        state.withLock { state in
            guard state.file != nil else { return }

            if state.size > 0, state.size + bytes.count > config.maxFileSize {
                rotate(&state)
                guard state.file != nil else { return }
            }

            guard let file = state.file else { return }
            let written = bytes.withUnsafeBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return 0 }
                return fwrite(base, 1, buffer.count, file)
            }
            _ = fflush(file)
            state.size += written
        }
    }

    func close() {
        state.withLock { state in
            if let file = state.file {
                fclose(file)
                state.file = nil
            }
        }
    }

    private func rotate(_ state: inout FileState) {
        if let file = state.file {
            fclose(file)
            state.file = nil
        }

        if config.maxBackups > 0 {
            _ = unlink("\(path).\(config.maxBackups)")
            var index = config.maxBackups - 1
            while index >= 1 {
                _ = rename("\(path).\(index)", "\(path).\(index + 1)")
                index -= 1
            }
            _ = rename(path, "\(path).1")
        } else {
            _ = unlink(path)
        }

        state.file = fopen(path, "a")
        state.size = 0
    }
}

final class Logger {
    static let shared = Logger()

    private let mutex = PthreadMutex(LoggerState())
    private let dispatcher = AsyncDispatcher()

    private init() {}

    func setLevel(_ level: LogLevel) {
        mutex.withLock { state in
            state.level = level
        }
    }

    func setQuiet(_ quiet: Bool) {
        mutex.withLock { state in
            state.quiet = quiet
        }
    }

    func shutdown() { dispatcher.shutdown() }

    @discardableResult
    func addCallback(
        level: LogLevel = .trace,
        frequency: Optional<CallbackFrequency> = nil,
        onRemove: Optional<() -> Void> = nil,
        _ callback: @escaping LogCallback
    ) -> CallbackHandle {
        let handle = CallbackHandle(cleanup: onRemove)

        mutex.withLock { state in
            state.callbacks.append(
                CallbackEntry(
                    handle: handle,
                    callback: callback,
                    level: level,
                    frequency: frequency
                )
            )
        }

        return handle
    }

    func removeCallback(_ handle: CallbackHandle) {
        mutex.withLock { state in
            state.callbacks.removeAll { $0.handle === handle }
        }
        handle.close()
    }

    fileprivate func log(
        _ level: LogLevel,
        file: String,
        line: Int,
        message: String
    ) {
        let event = LogEvent(
            message: message,
            file: file,
            line: line,
            level: level
        )

        let callbacksToRun: Array<(LogCallback, CallbackHandle)> = mutex.withLock { state in
            if !state.quiet && level >= state.level {
                let reset = "\u{001B}[0m"
                print("\(level.colorCode)\(level.name)\(reset) \(file):\(line): \(message)")
            }

            let now = monotonicNowNs()
            var selected: Array<(LogCallback, CallbackHandle)> = Array.init()

            for index in state.callbacks.indices {
                guard level >= state.callbacks[index].level else {
                    continue
                }

                if shouldTrigger(
                    entry: &state.callbacks[index],
                    event: event,
                    now: now
                ), state.callbacks[index].handle.begin() {
                    selected.append(
                        (state.callbacks[index].callback, state.callbacks[index].handle))
                }
            }

            return selected
        }

        for (callback, handle) in callbacksToRun {
            dispatcher.enqueue(callback, handle: handle, event: event)
        }
    }

    private func shouldTrigger(
        entry: inout CallbackEntry,
        event: LogEvent,
        now: UInt64
    ) -> Bool {
        guard let frequency = entry.frequency else {
            return true
        }

        let site = CallSite(file: event.file, line: event.line)

        guard var counter = entry.counters[site] else {
            entry.counters[site] = FrequencyState(
                windowStartedNs: now,
                count: 1,
                hasTriggered: frequency.count <= 1
            )
            return frequency.count <= 1
        }

        if now &- counter.windowStartedNs >= frequency.window.nanoseconds {
            counter = FrequencyState(
                windowStartedNs: now,
                count: 1,
                hasTriggered: frequency.count <= 1
            )
            entry.counters[site] = counter
            return frequency.count <= 1
        }

        counter.count += 1

        guard !counter.hasTriggered, counter.count >= frequency.count else {
            entry.counters[site] = counter
            return false
        }

        counter.hasTriggered = true
        entry.counters[site] = counter
        return true
    }

    @discardableResult
    func addFile(
        path: String,
        level: LogLevel = .trace,
        config: FileLogConfig = FileLogConfig()
    ) -> Optional<CallbackHandle> {
        guard let sink = FileSink(path: path, config: config) else {
            return nil
        }

        return addCallback(
            level: level,
            onRemove: { sink.close() }
        ) { event in
            sink.write(event)
        }
    }
}

// NOTE: Not supported yet by embedded swift but likely to be supported in the future
#if false
    protocol Loggable {
        var logDescription: String { get }
    }

    extension Loggable where Self: CustomStringConvertible {
        var logDescription: String { description }
    }

    extension String: Loggable {}
    extension Substring: Loggable {}
    extension Int: Loggable {}
    extension Int8: Loggable {}
    extension Int16: Loggable {}
    extension Int32: Loggable {}
    extension Int64: Loggable {}
    extension UInt: Loggable {}
    extension UInt8: Loggable {}
    extension UInt16: Loggable {}
    extension UInt32: Loggable {}
    extension UInt64: Loggable {}
    extension Float: Loggable {}
    extension Double: Loggable {}
    extension Bool: Loggable {}

    extension LogLevel: Loggable {
        var logDescription: String { name }
    }

    extension Optional: Loggable where Wrapped: Loggable {
        var logDescription: String {
            switch self {
            case .some(let value): value.logDescription
            case .none: "nil"
            }
        }
    }

    private func formatLogItems<each T: Loggable>(_ items: repeat each T) -> String {
        var result = ""
        var isFirst = true

        func appendItem(_ item: some Loggable) {
            if !isFirst {
                result.append(" ")
            }
            isFirst = false
            result.append(item.logDescription)
        }

        repeat appendItem(each items)
        return result
    }

    func log<each T: Loggable>(
        _ level: LogLevel,
        _ items: repeat each T,
        file: String = #fileID,
        line: Int = #line
    ) {
        Logger.shared.log(level, file: file, line: line, message: formatLogItems(repeat each items))
    }

    func logTrace<each T: Loggable>(
        _ items: repeat each T, file: String = #fileID, line: Int = #line
    ) {
        Logger.shared.log(
            .trace, file: file, line: line, message: formatLogItems(repeat each items))
    }

    func logDebug<each T: Loggable>(
        _ items: repeat each T, file: String = #fileID, line: Int = #line
    ) {
        Logger.shared.log(
            .debug, file: file, line: line, message: formatLogItems(repeat each items))
    }

    func logInfo<each T: Loggable>(
        _ items: repeat each T, file: String = #fileID, line: Int = #line
    ) {
        Logger.shared.log(.info, file: file, line: line, message: formatLogItems(repeat each items))
    }

    func logWarn<each T: Loggable>(
        _ items: repeat each T, file: String = #fileID, line: Int = #line
    ) {
        Logger.shared.log(.warn, file: file, line: line, message: formatLogItems(repeat each items))
    }

    func logError<each T: Loggable>(
        _ items: repeat each T, file: String = #fileID, line: Int = #line
    ) {
        Logger.shared.log(
            .error, file: file, line: line, message: formatLogItems(repeat each items))
    }

    func logFatal<each T: Loggable>(
        _ items: repeat each T, file: String = #fileID, line: Int = #line
    ) {
        Logger.shared.log(
            .fatal, file: file, line: line, message: formatLogItems(repeat each items))
    }

#else

    protocol Loggable {
        var logDescription: String { get }
    }

    extension String: Loggable { var logDescription: String { self } }
    extension Substring: Loggable { var logDescription: String { String(self) } }
    extension Int: Loggable { var logDescription: String { "\(self)" } }
    extension Int8: Loggable { var logDescription: String { "\(self)" } }
    extension Int16: Loggable { var logDescription: String { "\(self)" } }
    extension Int32: Loggable { var logDescription: String { "\(self)" } }
    extension Int64: Loggable { var logDescription: String { "\(self)" } }
    extension UInt: Loggable { var logDescription: String { "\(self)" } }
    extension UInt8: Loggable { var logDescription: String { "\(self)" } }
    extension UInt16: Loggable { var logDescription: String { "\(self)" } }
    extension UInt32: Loggable { var logDescription: String { "\(self)" } }
    extension UInt64: Loggable { var logDescription: String { "\(self)" } }
    extension Float: Loggable { var logDescription: String { "\(self)" } }
    extension Double: Loggable { var logDescription: String { "\(self)" } }
    extension Bool: Loggable { var logDescription: String { self ? "true" : "false" } }
    extension LogLevel: Loggable { var logDescription: String { name } }

    extension Optional: Loggable where Wrapped: Loggable {
        var logDescription: String {
            switch self {
            case .some(let value): value.logDescription
            case .none: "nil"
            }
        }
    }

    // 1 arg
    func log<T0: Loggable>(_ level: LogLevel, _ a0: T0, file: String = #fileID, line: Int = #line) {
        Logger.shared.log(level, file: file, line: line, message: a0.logDescription)
    }
    func logTrace<T0: Loggable>(_ a0: T0, file: String = #fileID, line: Int = #line) {
        log(.trace, a0, file: file, line: line)
    }
    func logDebug<T0: Loggable>(_ a0: T0, file: String = #fileID, line: Int = #line) {
        log(.debug, a0, file: file, line: line)
    }
    func logInfo<T0: Loggable>(_ a0: T0, file: String = #fileID, line: Int = #line) {
        log(.info, a0, file: file, line: line)
    }
    func logWarn<T0: Loggable>(_ a0: T0, file: String = #fileID, line: Int = #line) {
        log(.warn, a0, file: file, line: line)
    }
    func logError<T0: Loggable>(_ a0: T0, file: String = #fileID, line: Int = #line) {
        log(.error, a0, file: file, line: line)
    }
    func logFatal<T0: Loggable>(_ a0: T0, file: String = #fileID, line: Int = #line) {
        log(.fatal, a0, file: file, line: line)
    }

    // 2 args
    func log<T0: Loggable, T1: Loggable>(
        _ level: LogLevel, _ a0: T0, _ a1: T1, file: String = #fileID, line: Int = #line
    ) {
        Logger.shared.log(
            level, file: file, line: line, message: "\(a0.logDescription) \(a1.logDescription)")
    }
    func logTrace<T0: Loggable, T1: Loggable>(
        _ a0: T0, _ a1: T1, file: String = #fileID, line: Int = #line
    ) { log(.trace, a0, a1, file: file, line: line) }
    func logDebug<T0: Loggable, T1: Loggable>(
        _ a0: T0, _ a1: T1, file: String = #fileID, line: Int = #line
    ) { log(.debug, a0, a1, file: file, line: line) }
    func logInfo<T0: Loggable, T1: Loggable>(
        _ a0: T0, _ a1: T1, file: String = #fileID, line: Int = #line
    ) { log(.info, a0, a1, file: file, line: line) }
    func logWarn<T0: Loggable, T1: Loggable>(
        _ a0: T0, _ a1: T1, file: String = #fileID, line: Int = #line
    ) { log(.warn, a0, a1, file: file, line: line) }
    func logError<T0: Loggable, T1: Loggable>(
        _ a0: T0, _ a1: T1, file: String = #fileID, line: Int = #line
    ) { log(.error, a0, a1, file: file, line: line) }
    func logFatal<T0: Loggable, T1: Loggable>(
        _ a0: T0, _ a1: T1, file: String = #fileID, line: Int = #line
    ) { log(.fatal, a0, a1, file: file, line: line) }

    // 3 args
    func log<T0: Loggable, T1: Loggable, T2: Loggable>(
        _ level: LogLevel, _ a0: T0, _ a1: T1, _ a2: T2, file: String = #fileID, line: Int = #line
    ) {
        Logger.shared.log(
            level, file: file, line: line,
            message: "\(a0.logDescription) \(a1.logDescription) \(a2.logDescription)")
    }
    func logTrace<T0: Loggable, T1: Loggable, T2: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, file: String = #fileID, line: Int = #line
    ) { log(.trace, a0, a1, a2, file: file, line: line) }
    func logDebug<T0: Loggable, T1: Loggable, T2: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, file: String = #fileID, line: Int = #line
    ) { log(.debug, a0, a1, a2, file: file, line: line) }
    func logInfo<T0: Loggable, T1: Loggable, T2: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, file: String = #fileID, line: Int = #line
    ) { log(.info, a0, a1, a2, file: file, line: line) }
    func logWarn<T0: Loggable, T1: Loggable, T2: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, file: String = #fileID, line: Int = #line
    ) { log(.warn, a0, a1, a2, file: file, line: line) }
    func logError<T0: Loggable, T1: Loggable, T2: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, file: String = #fileID, line: Int = #line
    ) { log(.error, a0, a1, a2, file: file, line: line) }
    func logFatal<T0: Loggable, T1: Loggable, T2: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, file: String = #fileID, line: Int = #line
    ) { log(.fatal, a0, a1, a2, file: file, line: line) }

    // 4 args
    func log<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable>(
        _ level: LogLevel, _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, file: String = #fileID,
        line: Int = #line
    ) {
        Logger.shared.log(
            level, file: file, line: line,
            message:
                "\(a0.logDescription) \(a1.logDescription) \(a2.logDescription) \(a3.logDescription)"
        )
    }
    func logTrace<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, file: String = #fileID, line: Int = #line
    ) { log(.trace, a0, a1, a2, a3, file: file, line: line) }
    func logDebug<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, file: String = #fileID, line: Int = #line
    ) { log(.debug, a0, a1, a2, a3, file: file, line: line) }
    func logInfo<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, file: String = #fileID, line: Int = #line
    ) { log(.info, a0, a1, a2, a3, file: file, line: line) }
    func logWarn<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, file: String = #fileID, line: Int = #line
    ) { log(.warn, a0, a1, a2, a3, file: file, line: line) }
    func logError<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, file: String = #fileID, line: Int = #line
    ) { log(.error, a0, a1, a2, a3, file: file, line: line) }
    func logFatal<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, file: String = #fileID, line: Int = #line
    ) { log(.fatal, a0, a1, a2, a3, file: file, line: line) }

    // 5 args
    func log<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable>(
        _ level: LogLevel, _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, file: String = #fileID,
        line: Int = #line
    ) {
        Logger.shared.log(
            level, file: file, line: line,
            message:
                "\(a0.logDescription) \(a1.logDescription) \(a2.logDescription) \(a3.logDescription) \(a4.logDescription)"
        )
    }
    func logTrace<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, file: String = #fileID, line: Int = #line
    ) { log(.trace, a0, a1, a2, a3, a4, file: file, line: line) }
    func logDebug<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, file: String = #fileID, line: Int = #line
    ) { log(.debug, a0, a1, a2, a3, a4, file: file, line: line) }
    func logInfo<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, file: String = #fileID, line: Int = #line
    ) { log(.info, a0, a1, a2, a3, a4, file: file, line: line) }
    func logWarn<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, file: String = #fileID, line: Int = #line
    ) { log(.warn, a0, a1, a2, a3, a4, file: file, line: line) }
    func logError<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, file: String = #fileID, line: Int = #line
    ) { log(.error, a0, a1, a2, a3, a4, file: file, line: line) }
    func logFatal<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable>(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, file: String = #fileID, line: Int = #line
    ) { log(.fatal, a0, a1, a2, a3, a4, file: file, line: line) }

    // 6 args
    func log<T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable, T5: Loggable>(
        _ level: LogLevel, _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5,
        file: String = #fileID, line: Int = #line
    ) {
        Logger.shared.log(
            level, file: file, line: line,
            message:
                "\(a0.logDescription) \(a1.logDescription) \(a2.logDescription) \(a3.logDescription) \(a4.logDescription) \(a5.logDescription)"
        )
    }
    func logTrace<
        T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable, T5: Loggable
    >(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5, file: String = #fileID,
        line: Int = #line
    ) { log(.trace, a0, a1, a2, a3, a4, a5, file: file, line: line) }
    func logDebug<
        T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable, T5: Loggable
    >(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5, file: String = #fileID,
        line: Int = #line
    ) { log(.debug, a0, a1, a2, a3, a4, a5, file: file, line: line) }
    func logInfo<
        T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable, T5: Loggable
    >(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5, file: String = #fileID,
        line: Int = #line
    ) { log(.info, a0, a1, a2, a3, a4, a5, file: file, line: line) }
    func logWarn<
        T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable, T5: Loggable
    >(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5, file: String = #fileID,
        line: Int = #line
    ) { log(.warn, a0, a1, a2, a3, a4, a5, file: file, line: line) }
    func logError<
        T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable, T5: Loggable
    >(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5, file: String = #fileID,
        line: Int = #line
    ) { log(.error, a0, a1, a2, a3, a4, a5, file: file, line: line) }
    func logFatal<
        T0: Loggable, T1: Loggable, T2: Loggable, T3: Loggable, T4: Loggable, T5: Loggable
    >(
        _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5, file: String = #fileID,
        line: Int = #line
    ) { log(.fatal, a0, a1, a2, a3, a4, a5, file: file, line: line) }
#endif
