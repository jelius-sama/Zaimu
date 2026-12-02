/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import EmbeddedGlibc
import Shim

extension String: Loggable {
    var logDescription: Swift.String {
        String.into(self)
    }
}

extension String: @retroactive Hashable {
    public static func == (lhs: String, rhs: String) -> Bool {
        return withUnsafePointer(to: lhs) { l in
            withUnsafePointer(to: rhs) { r in
                string.equals(UnsafeMutablePointer(mutating: l), UnsafeMutablePointer(mutating: r))
            }
        }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(self.len)
        if let data = self.data, self.len > 0 {
            let buffer = UnsafeRawBufferPointer(start: data, count: Int(self.len))
            hasher.combine(bytes: buffer)
        }
    }

    static func into(_ str: String) -> Swift.String {
        guard let data = str.data, str.len > 0 else {
            return ""
        }
        let buffer = UnsafeRawBufferPointer(start: data, count: Int(str.len))
        return Swift.String(decoding: buffer, as: UTF8.self)
    }
}

protocol CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String)
}

extension String: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append(String.into(self))
    }
}

extension Swift.String: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append(self)
    }
}

extension Int: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append("\(self)")
    }
}

extension Int32: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append("\(self)")
    }
}

extension Int64: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append("\(self)")
    }
}

extension UInt: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append("\(self)")
    }
}

extension UInt32: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append("\(self)")
    }
}

extension UInt64: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append("\(self)")
    }
}

extension Double: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append("\(self)")
    }
}

extension Float: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append("\(self)")
    }
}

extension Bool: CutilFormatArg {
    func appendFormatted(specifier: UInt8, to out: inout Swift.String) {
        out.append(self ? "true" : "false")
    }
}

// FIXME: Not supported yet by embedded swift but likely to be supported in the future
#if false
    extension cutil_string_namespace {
        private func format<each T: CutilFormatArg>(
            _ fmt: Swift.String,
            _ args: repeat each T
        ) -> Swift.String {
            var result = ""
            let bytes = Array(fmt.utf8)
            var i = 0

            func consumeNext(_ arg: some CutilFormatArg) {
                while i < bytes.count {
                    if bytes[i] == 0x25 /* '%' */, i + 1 < bytes.count {
                        let spec = bytes[i + 1]
                        i += 2
                        if spec == 0x25 /* '%%' */ {
                            result.append("%")
                            continue
                        }
                        arg.appendFormatted(specifier: spec, to: &result)
                        return
                    }
                    result.append(Character(UnicodeScalar(bytes[i])))
                    i += 1
                }
            }

            repeat consumeNext(each args)

            while i < bytes.count {
                if bytes[i] == 0x25, i + 1 < bytes.count, bytes[i + 1] == 0x25 {
                    result.append("%")
                    i += 2
                } else {
                    result.append(Character(UnicodeScalar(bytes[i])))
                    i += 1
                }
            }

            return result
        }

        func sprint<each T: CutilFormatArg>(_ fmt: Swift.String, _ args: repeat each T) -> String {
            let formatted = format(fmt, repeat each args)
            return formatted.withCString { cstr in
                // Swap with your cutil non-variadic string constructor if named differently
                string.new(cstr)
            }
        }

        func fprint<each T: CutilFormatArg>(
            _ stream: Optional<UnsafeMutablePointer<FILE>>,
            _ fmt: Swift.String,
            _ args: repeat each T
        ) {
            guard let stream = stream else { return }
            var formatted = format(fmt, repeat each args)
            formatted.withUTF8 { buf in
                if let base = buf.baseAddress, buf.count > 0 {
                    _ = fwrite(base, 1, buf.count, stream)
                }
            }
        }

        func print<each T: CutilFormatArg>(_ fmt: Swift.String, _ args: repeat each T) {
            fprint(stdout, fmt, repeat each args)
        }
    }

#else

    private struct CutilFormatter {
        private let bytes: Array<UInt8>
        private var i = 0
        private var result: Swift.String = ""

        init(_ fmt: Swift.String) {
            self.bytes = Array(fmt.utf8)
        }

        mutating func next<T: CutilFormatArg>(_ arg: T) {
            while i < bytes.count {
                if bytes[i] == 0x25 /* '%' */, i + 1 < bytes.count {
                    let spec = bytes[i + 1]
                    i += 2
                    if spec == 0x25 /* '%%' */ {
                        result.append("%")
                        continue
                    }
                    arg.appendFormatted(specifier: spec, to: &result)
                    return
                }
                result.append(Character(UnicodeScalar(bytes[i])))
                i += 1
            }
        }

        mutating func finish() -> Swift.String {
            while i < bytes.count {
                if bytes[i] == 0x25, i + 1 < bytes.count, bytes[i + 1] == 0x25 {
                    result.append("%")
                    i += 2
                } else {
                    result.append(Character(UnicodeScalar(bytes[i])))
                    i += 1
                }
            }
            return result
        }
    }

    extension cutil_string_namespace {
        private func writeFormatted(
            _ stream: Optional<UnsafeMutablePointer<FILE>>,
            _ formatted: Swift.String
        ) {
            guard let stream = stream else { return }
            var text = formatted
            text.withUTF8 { buf in
                if let base = buf.baseAddress, buf.count > 0 {
                    _ = fwrite(base, 1, buf.count, stream)
                }
            }
        }

        private func makeCutilString(_ formatted: Swift.String) -> String {
            formatted.withCString { cstr in
                string.new(cstr)
            }
        }

        // 0 args
        func sprint(_ fmt: Swift.String) -> String {
            var f = CutilFormatter(fmt)
            return makeCutilString(f.finish())
        }
        func fprint(_ stream: Optional<UnsafeMutablePointer<FILE>>, _ fmt: Swift.String) {
            var f = CutilFormatter(fmt)
            writeFormatted(stream, f.finish())
        }
        func print(_ fmt: Swift.String) { fprint(stdout, fmt) }

        // 1 arg
        func sprint<T0: CutilFormatArg>(_ fmt: Swift.String, _ a0: T0) -> String {
            var f = CutilFormatter(fmt); f.next(a0)
            return makeCutilString(f.finish())
        }
        func fprint<T0: CutilFormatArg>(
            _ stream: Optional<UnsafeMutablePointer<FILE>>, _ fmt: Swift.String, _ a0: T0
        ) {
            var f = CutilFormatter(fmt); f.next(a0)
            writeFormatted(stream, f.finish())
        }
        func print<T0: CutilFormatArg>(_ fmt: Swift.String, _ a0: T0) { fprint(stdout, fmt, a0) }

        // 2 args
        func sprint<T0: CutilFormatArg, T1: CutilFormatArg>(_ fmt: Swift.String, _ a0: T0, _ a1: T1)
            -> String
        {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1)
            return makeCutilString(f.finish())
        }
        func fprint<T0: CutilFormatArg, T1: CutilFormatArg>(
            _ stream: Optional<UnsafeMutablePointer<FILE>>, _ fmt: Swift.String, _ a0: T0, _ a1: T1
        ) {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1)
            writeFormatted(stream, f.finish())
        }
        func print<T0: CutilFormatArg, T1: CutilFormatArg>(_ fmt: Swift.String, _ a0: T0, _ a1: T1)
        {
            fprint(stdout, fmt, a0, a1)
        }

        // 3 args
        func sprint<T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg>(
            _ fmt: Swift.String, _ a0: T0, _ a1: T1, _ a2: T2
        ) -> String {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1); f.next(a2)
            return makeCutilString(f.finish())
        }
        func fprint<T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg>(
            _ stream: Optional<UnsafeMutablePointer<FILE>>, _ fmt: Swift.String, _ a0: T0, _ a1: T1,
            _ a2: T2
        ) {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1); f.next(a2)
            writeFormatted(stream, f.finish())
        }
        func print<T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg>(
            _ fmt: Swift.String, _ a0: T0, _ a1: T1, _ a2: T2
        ) { fprint(stdout, fmt, a0, a1, a2) }

        // 4 args
        func sprint<T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg, T3: CutilFormatArg>(
            _ fmt: Swift.String, _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3
        ) -> String {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1); f.next(a2); f.next(a3)
            return makeCutilString(f.finish())
        }
        func fprint<T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg, T3: CutilFormatArg>(
            _ stream: Optional<UnsafeMutablePointer<FILE>>, _ fmt: Swift.String, _ a0: T0, _ a1: T1,
            _ a2: T2, _ a3: T3
        ) {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1); f.next(a2); f.next(a3)
            writeFormatted(stream, f.finish())
        }
        func print<T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg, T3: CutilFormatArg>(
            _ fmt: Swift.String, _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3
        ) { fprint(stdout, fmt, a0, a1, a2, a3) }

        // 5 args
        func sprint<
            T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg, T3: CutilFormatArg,
            T4: CutilFormatArg
        >(_ fmt: Swift.String, _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4) -> String {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1); f.next(a2); f.next(a3); f.next(a4)
            return makeCutilString(f.finish())
        }
        func fprint<
            T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg, T3: CutilFormatArg,
            T4: CutilFormatArg
        >(
            _ stream: Optional<UnsafeMutablePointer<FILE>>, _ fmt: Swift.String, _ a0: T0, _ a1: T1,
            _ a2: T2, _ a3: T3, _ a4: T4
        ) {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1); f.next(a2); f.next(a3); f.next(a4)
            writeFormatted(stream, f.finish())
        }
        func print<
            T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg, T3: CutilFormatArg,
            T4: CutilFormatArg
        >(_ fmt: Swift.String, _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4) {
            fprint(stdout, fmt, a0, a1, a2, a3, a4)
        }

        // 6 args
        func sprint<
            T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg, T3: CutilFormatArg,
            T4: CutilFormatArg, T5: CutilFormatArg
        >(_ fmt: Swift.String, _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5) -> String
        {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1); f.next(a2); f.next(a3); f.next(a4);
            f.next(a5)
            return makeCutilString(f.finish())
        }
        func fprint<
            T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg, T3: CutilFormatArg,
            T4: CutilFormatArg, T5: CutilFormatArg
        >(
            _ stream: Optional<UnsafeMutablePointer<FILE>>, _ fmt: Swift.String, _ a0: T0, _ a1: T1,
            _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5
        ) {
            var f = CutilFormatter(fmt); f.next(a0); f.next(a1); f.next(a2); f.next(a3); f.next(a4);
            f.next(a5)
            writeFormatted(stream, f.finish())
        }
        func print<
            T0: CutilFormatArg, T1: CutilFormatArg, T2: CutilFormatArg, T3: CutilFormatArg,
            T4: CutilFormatArg, T5: CutilFormatArg
        >(_ fmt: Swift.String, _ a0: T0, _ a1: T1, _ a2: T2, _ a3: T3, _ a4: T4, _ a5: T5) {
            fprint(stdout, fmt, a0, a1, a2, a3, a4, a5)
        }
    }
#endif
