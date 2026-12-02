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
        withUnsafePointer(to: lhs) { l in
            withUnsafePointer(to: rhs) { r in
                string.equals(
                    UnsafeMutablePointer(mutating: l),
                    UnsafeMutablePointer(mutating: r)
                )
            }
        }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(len)
        if let data, len > 0 {
            hasher.combine(bytes: UnsafeRawBufferPointer(start: data, count: Int(len)))
        }
    }

    static func into(_ str: String) -> Swift.String {
        guard let data = str.data, str.len > 0 else { return "" }
        let buffer = UnsafeRawBufferPointer(start: data, count: Int(str.len))
        return Swift.String(decoding: buffer, as: UTF8.self)
    }
}

// representation of a printf argument
enum PrintfArg {
    case signed(Int64)
    case unsigned(UInt64)
    case float(Double)
    case cString(Optional<UnsafePointer<CChar>>)
    case cutilString(String)
    case swiftString(Swift.String)
    case pointer(Optional<UnsafeRawPointer>)
    case char(UInt32)

    var asInt: Int {
        switch self {
        case .signed(let v): Int(v)
        case .unsigned(let v): Int(v)
        case .char(let v): Int(v)
        default: 0
        }
    }
}

protocol CutilFormatArg {
    var printfArg: PrintfArg { get }
}

extension String: CutilFormatArg { var printfArg: PrintfArg { .cutilString(self) } }
extension Swift.String: CutilFormatArg { var printfArg: PrintfArg { .swiftString(self) } }
extension Int: CutilFormatArg { var printfArg: PrintfArg { .signed(Int64(self)) } }
extension Int8: CutilFormatArg { var printfArg: PrintfArg { .signed(Int64(self)) } }
extension Int16: CutilFormatArg { var printfArg: PrintfArg { .signed(Int64(self)) } }
extension Int32: CutilFormatArg { var printfArg: PrintfArg { .signed(Int64(self)) } }
extension Int64: CutilFormatArg { var printfArg: PrintfArg { .signed(self) } }
extension UInt: CutilFormatArg { var printfArg: PrintfArg { .unsigned(UInt64(self)) } }
extension UInt8: CutilFormatArg { var printfArg: PrintfArg { .unsigned(UInt64(self)) } }
extension UInt16: CutilFormatArg { var printfArg: PrintfArg { .unsigned(UInt64(self)) } }
extension UInt32: CutilFormatArg { var printfArg: PrintfArg { .unsigned(UInt64(self)) } }
extension UInt64: CutilFormatArg { var printfArg: PrintfArg { .unsigned(self) } }
extension Double: CutilFormatArg { var printfArg: PrintfArg { .float(self) } }
extension Float: CutilFormatArg { var printfArg: PrintfArg { .float(Double(self)) } }
extension Bool: CutilFormatArg { var printfArg: PrintfArg { .signed(self ? 1 : 0) } }
extension Character: CutilFormatArg {
    var printfArg: PrintfArg { .char(unicodeScalars.first?.value ?? 0) }
}
extension UnicodeScalar: CutilFormatArg { var printfArg: PrintfArg { .char(value) } }

extension UnsafePointer: CutilFormatArg {
    var printfArg: PrintfArg {
        if Pointee.self == CChar.self {
            return .cString(UnsafeRawPointer(self).assumingMemoryBound(to: CChar.self))
        }
        return .pointer(UnsafeRawPointer(self))
    }
}

extension UnsafeMutablePointer: CutilFormatArg {
    var printfArg: PrintfArg {
        if Pointee.self == CChar.self {
            return .cString(UnsafeRawPointer(self).assumingMemoryBound(to: CChar.self))
        }
        return .pointer(UnsafeRawPointer(self))
    }
}

extension UnsafeRawPointer: CutilFormatArg { var printfArg: PrintfArg { .pointer(self) } }
extension UnsafeMutableRawPointer: CutilFormatArg { var printfArg: PrintfArg { .pointer(self) } }

extension Optional: CutilFormatArg where Wrapped: CutilFormatArg {
    var printfArg: PrintfArg {
        switch self {
        case .some(let value): value.printfArg
        case .none: .cString(nil)
        }
    }
}

extension cutil_string_namespace {
    private func format<each T: CutilFormatArg>(
        _ fmt: Swift.String,
        _ args: repeat each T
    ) -> Swift.String {
        var packed: Array<PrintfArg> = Array.init()
        repeat packed.append((each args).printfArg)

        var result = ""
        let utf8 = fmt.utf8
        var i = utf8.startIndex
        var chunkStart = i
        var argIdx = 0

        func flush(upTo end: Swift.String.Index) {
            if chunkStart < end {
                result.append(contentsOf: fmt[chunkStart..<end])
            }
        }

        func nextArg() -> Optional<PrintfArg> {
            guard argIdx < packed.count else { return nil }
            defer { argIdx += 1 }
            return packed[argIdx]
        }

        while i < utf8.endIndex {
            guard utf8[i] == 0x25 /* '%' */ else {
                i = utf8.index(after: i)
                continue
            }

            flush(upTo: i)
            i = utf8.index(after: i)
            guard i < utf8.endIndex else {
                chunkStart = i
                break
            }

            if utf8[i] == 0x25 /* '%%' */ {
                result.append("%")
                i = utf8.index(after: i)
                chunkStart = i
                continue
            }

            // 1. Flags
            var leftAlign = false
            var forceSign = false
            var spaceSign = false
            var altForm = false
            var zeroPad = false

            flagLoop: while i < utf8.endIndex {
                switch utf8[i] {
                case 0x2D /* '-' */: leftAlign = true
                case 0x2B /* '+' */: forceSign = true
                case 0x20 /* ' ' */: spaceSign = true
                case 0x23 /* '#' */: altForm = true
                case 0x30 /* '0' */: zeroPad = true
                default: break flagLoop
                }
                i = utf8.index(after: i)
            }

            // 2. Width
            var width = 0
            if i < utf8.endIndex, utf8[i] == 0x2A /* '*' */ {
                i = utf8.index(after: i)
                let w = nextArg()?.asInt ?? 0
                if w < 0 {
                    leftAlign = true
                    width = -w
                } else {
                    width = w
                }
            } else {
                while i < utf8.endIndex, utf8[i] >= 0x30, utf8[i] <= 0x39 {
                    width = width * 10 + Int(utf8[i] - 0x30)
                    i = utf8.index(after: i)
                }
            }

            // 3. Precision
            var precision: Optional<Int> = nil
            if i < utf8.endIndex, utf8[i] == 0x2E /* '.' */ {
                i = utf8.index(after: i)
                if i < utf8.endIndex, utf8[i] == 0x2A /* '*' */ {
                    i = utf8.index(after: i)
                    let p = nextArg()?.asInt ?? 0
                    precision = p >= 0 ? p : nil
                } else {
                    var p = 0
                    while i < utf8.endIndex, utf8[i] >= 0x30, utf8[i] <= 0x39 {
                        p = p * 10 + Int(utf8[i] - 0x30)
                        i = utf8.index(after: i)
                    }
                    precision = p
                }
            }

            // 4. Length modifiers (consumed; PrintfArg already widens to 64-bit)
            while i < utf8.endIndex {
                let b = utf8[i]
                if b == 0x68 /* h */ || b == 0x6C /* l */ || b == 0x7A /* z */
                    || b == 0x74 /* t */ || b == 0x6A /* j */ || b == 0x4C /* L */
                {
                    i = utf8.index(after: i)
                } else {
                    break
                }
            }

            guard i < utf8.endIndex else {
                chunkStart = i
                break
            }

            // 5. Conversion specifier
            let spec = utf8[i]
            i = utf8.index(after: i)
            chunkStart = i

            guard let arg = nextArg() else { continue }

            let formatted = formatSpecifier(
                spec: spec,
                arg: arg,
                leftAlign: leftAlign,
                forceSign: forceSign,
                spaceSign: spaceSign,
                altForm: altForm,
                zeroPad: zeroPad && !leftAlign,
                width: width,
                precision: precision
            )
            result.append(formatted)
        }

        flush(upTo: utf8.endIndex)
        return result
    }

    private func formatSpecifier(
        spec: UInt8,
        arg: PrintfArg,
        leftAlign: Bool,
        forceSign: Bool,
        spaceSign: Bool,
        altForm: Bool,
        zeroPad: Bool,
        width: Int,
        precision: Optional<Int>
    ) -> Swift.String {
        switch spec {
        case 0x53 /* 'S' — String */:
            let str: Swift.String
            if case .cutilString(let s) = arg {
                if let data = s.data, s.len > 0 {
                    let count = precision.map { min($0, Int(s.len)) } ?? Int(s.len)
                    str = Swift.String(
                        decoding: UnsafeRawBufferPointer(start: data, count: count),
                        as: UTF8.self
                    )
                } else {
                    str = ""
                }
            } else {
                str = ""
            }
            return pad(str, width: width, leftAlign: leftAlign, padChar: " ")

        case 0x73 /* 's' — null-terminated or precision-bounded C string / Swift.String */:
            let str: Swift.String
            switch arg {
            case .cString(let ptr):
                if let ptr {
                    if let maxLen = precision {
                        let len = strnlen(ptr, maxLen)
                        str = Swift.String(
                            decoding: UnsafeRawBufferPointer(start: ptr, count: len),
                            as: UTF8.self
                        )
                    } else {
                        str = Swift.String(cString: ptr)
                    }
                } else {
                    str = "(null)"
                }
            case .swiftString(let s):
                if let maxLen = precision {
                    str = Swift.String(s.utf8.prefix(maxLen)) ?? ""
                } else {
                    str = s
                }
            case .cutilString(let s):
                let full = String.into(s)
                if let maxLen = precision {
                    str = Swift.String(full.utf8.prefix(maxLen)) ?? ""
                } else {
                    str = full
                }
            default:
                str = "(null)"
            }
            return pad(str, width: width, leftAlign: leftAlign, padChar: " ")

        case 0x63 /* 'c' */:
            let scalarValue: UInt32
            switch arg {
            case .char(let c): scalarValue = c
            case .signed(let v): scalarValue = UInt32(truncatingIfNeeded: v) & 0xFF
            case .unsigned(let v): scalarValue = UInt32(truncatingIfNeeded: v) & 0xFF
            default: scalarValue = 0
            }
            let str = UnicodeScalar(scalarValue).map { Swift.String($0) } ?? ""
            return pad(str, width: width, leftAlign: leftAlign, padChar: " ")

        case 0x64 /* 'd' */, 0x69 /* 'i' */:
            let val: Int64
            switch arg {
            case .signed(let v): val = v
            case .unsigned(let v): val = Int64(bitPattern: v)
            case .char(let v): val = Int64(v)
            default: val = 0
            }
            let prefix = val < 0 ? "-" : (forceSign ? "+" : (spaceSign ? " " : ""))
            let digits = Swift.String(val.magnitude, radix: 10)
            return padNumber(
                prefix: prefix, digits: digits, width: width, precision: precision,
                leftAlign: leftAlign, zeroPad: zeroPad)

        case 0x75 /* 'u' */, 0x78 /* 'x' */, 0x58 /* 'X' */, 0x6F /* 'o' */:
            let val: UInt64
            switch arg {
            case .unsigned(let v): val = v
            case .signed(let v): val = UInt64(bitPattern: v)
            case .char(let v): val = UInt64(v)
            default: val = 0
            }
            let radix = (spec == 0x75) ? 10 : (spec == 0x6F ? 8 : 16)
            let digits = Swift.String(val, radix: radix, uppercase: spec == 0x58)
            var prefix = ""
            if altForm && val != 0 {
                if spec == 0x78 {
                    prefix = "0x"
                } else if spec == 0x58 {
                    prefix = "0X"
                } else if spec == 0x6F {
                    prefix = "0"
                }
            }
            return padNumber(
                prefix: prefix, digits: digits, width: width, precision: precision,
                leftAlign: leftAlign, zeroPad: zeroPad)

        case 0x70 /* 'p' */:
            let addr: UInt
            switch arg {
            case .pointer(let p): addr = UInt(bitPattern: p)
            case .cString(let p): addr = UInt(bitPattern: p)
            case .unsigned(let v): addr = UInt(truncatingIfNeeded: v)
            case .signed(let v): addr = UInt(bitPattern: Int(truncatingIfNeeded: v))
            default: addr = 0
            }
            let str = addr == 0 ? "(nil)" : "0x" + Swift.String(addr, radix: 16)
            return pad(str, width: width, leftAlign: leftAlign, padChar: " ")

        case 0x66 /* 'f' */, 0x46 /* 'F' */:
            let val: Double
            switch arg {
            case .float(let v): val = v
            case .signed(let v): val = Double(v)
            case .unsigned(let v): val = Double(v)
            default: val = 0
            }
            let (prefix, body, isFinite) = formatFixedFloat(
                val,
                precision: precision ?? 6,
                forceSign: forceSign,
                spaceSign: spaceSign,
                altForm: altForm,
                uppercase: spec == 0x46
            )
            return padNumber(
                prefix: prefix,
                digits: body,
                width: width,
                precision: nil,
                leftAlign: leftAlign,
                zeroPad: zeroPad && isFinite
            )

        default:
            return ""
        }
    }

    private func pad(
        _ s: Swift.String,
        width: Int,
        leftAlign: Bool,
        padChar: Character
    ) -> Swift.String {
        let count = s.count
        guard width > count else { return s }
        let padding = Swift.String(repeating: padChar, count: width - count)
        return leftAlign ? (s + padding) : (padding + s)
    }

    private func padNumber(
        prefix: Swift.String,
        digits: Swift.String,
        width: Int,
        precision: Optional<Int>,
        leftAlign: Bool,
        zeroPad: Bool
    ) -> Swift.String {
        var body = digits
        if let precision {
            if precision == 0 && digits == "0" {
                body = ""
            } else if precision > body.count {
                body = Swift.String(repeating: "0", count: precision - body.count) + body
            }
        }
        let total = prefix.count + body.count
        guard width > total else { return prefix + body }
        let padCount = width - total
        if leftAlign {
            return prefix + body + Swift.String(repeating: " ", count: padCount)
        } else if zeroPad && precision == nil {
            return prefix + Swift.String(repeating: "0", count: padCount) + body
        } else {
            return Swift.String(repeating: " ", count: padCount) + prefix + body
        }
    }

    private func formatFixedFloat(
        _ value: Double,
        precision: Int,
        forceSign: Bool,
        spaceSign: Bool,
        altForm: Bool,
        uppercase: Bool
    ) -> (prefix: Swift.String, body: Swift.String, isFinite: Bool) {
        let isNeg = value.sign == .minus
        let prefix = isNeg ? "-" : (forceSign ? "+" : (spaceSign ? " " : ""))
        if value.isNaN { return (prefix, uppercase ? "NAN" : "nan", false) }
        if value.isInfinite { return (prefix, uppercase ? "INF" : "inf", false) }

        let absVal = isNeg ? -value : value
        var intVal = absVal.rounded(.towardZero)
        var rem = absVal - intVal

        if precision == 0 {
            if rem >= 0.5 {
                intVal += 1.0
            }
            let intStr = formatIntegralDouble(intVal)
            return (prefix, altForm ? (intStr + ".") : intStr, true)
        }

        // Extract fractional digits iteratively to support arbitrary precision without UInt64 overflow
        var fracDigits = Array<UInt8>(repeating: 0, count: precision)
        for idx in 0..<precision {
            rem *= 10.0
            let d = rem.rounded(.towardZero)
            fracDigits[idx] = UInt8(d)
            rem -= d
        }

        // Round and propagate carry into the integer part if needed
        if rem >= 0.5 {
            var carry = true
            var idx = precision - 1
            while idx >= 0 && carry {
                if fracDigits[idx] == 9 {
                    fracDigits[idx] = 0
                } else {
                    fracDigits[idx] += 1
                    carry = false
                }
                idx -= 1
            }
            if carry {
                intVal += 1.0
            }
        }

        var body = formatIntegralDouble(intVal)
        body.append(".")
        for d in fracDigits {
            body.append(Character(UnicodeScalar(0x30 + d)))
        }
        return (prefix, body, true)
    }

    private func formatIntegralDouble(_ value: Double) -> Swift.String {
        // Fast path: any Double strictly less than 2^64 fits in UInt64 without trapping
        if value < 0x1p64 {
            return Swift.String(UInt64(value))
        }

        // Large finite Double (>= 2^64): extract decimal digits without UInt64 overflow
        var v = value
        var revDigits: Array<UInt8> = Array.init()
        while v >= 1.0 {
            let q = (v / 10.0).rounded(.towardZero)
            let r = v - q * 10.0
            let digit = Int(r.rounded(.toNearestOrEven))
            revDigits.append(UInt8(max(0, min(9, digit))))
            v = q
        }

        var result = ""
        result.reserveCapacity(revDigits.count)
        for d in revDigits.reversed() {
            result.append(Character(UnicodeScalar(0x30 + d)))
        }
        return result.isEmpty ? "0" : result
    }

    func sprint<each T: CutilFormatArg>(_ fmt: Swift.String, _ args: repeat each T) -> String {
        let formatted = format(fmt, repeat each args)
        return formatted.withCString { string.new($0) }
    }

    func fprint<each T: CutilFormatArg>(
        _ stream: Optional<UnsafeMutablePointer<FILE>>,
        _ fmt: Swift.String,
        _ args: repeat each T
    ) {
        guard let stream else { return }
        var formatted = format(fmt, repeat each args)
        formatted.withUTF8 { buf in
            if let base = buf.baseAddress, !buf.isEmpty {
                _ = fwrite(base, 1, buf.count, stream)
            }
        }
    }

    func print<each T: CutilFormatArg>(_ fmt: Swift.String, _ args: repeat each T) {
        fprint(stdout, fmt, repeat each args)
    }
}
