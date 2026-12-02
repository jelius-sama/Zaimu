// C `strtod` for IEEE-correct float conversion. Available via the platform C library
// on Apple, Linux (glibc/musl), Android (Bionic), Windows (ucrt), and WASI.
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#elseif canImport(Android)
    import Android
#elseif canImport(WASILibc)
    import WASILibc
#elseif os(Windows)
    import ucrt
#else
    import EmbeddedGlibc
#endif

/// UTF-8 JSON parser (internal).
///
/// Single-pass recursive descent over a contiguous buffer. Hot helpers use
/// `@inline(__always)`; larger recursive frames use `@inline(never)` to keep
/// stack usage predictable. The type is `~Copyable` so the cursor cannot be
/// accidentally duplicated.
@usableFromInline
struct JSONParser: ~Copyable {
    @usableFromInline
    let base: UnsafePointer<UInt8>
    @usableFromInline
    let count: Int
    @usableFromInline
    var index: Int
    @usableFromInline
    var depth: Int
    @usableFromInline
    let options: JSONParseOptions

    @inline(__always)
    init(base: UnsafePointer<UInt8>, count: Int, options: JSONParseOptions) {
        self.base = base
        self.count = count
        self.index = 0
        self.depth = 0
        self.options = options
    }

    // MARK: - Entry

    @inline(__always)
    mutating func parseValue() throws(JSONError) -> JSONValue {
        try skipWhitespace()
        let value = try parseValueUnpadded()
        try skipWhitespace()
        if index != count {
            throw JSONError.trailingGarbage(offset: index)
        }
        return value
    }

    @inline(__always)
    mutating func parseValueUnpadded() throws(JSONError) -> JSONValue {
        guard index < count else { throw JSONError.unexpectedEndOfInput }
        let b = base[index]
        switch b {
        case 0x7B:  // {
            return try parseObject()
        case 0x5B:  // [
            return try parseArray()
        case 0x22:  // "
            return .string(try parseString())
        case 0x74:  // t
            try expectLiteral(0x74, 0x72, 0x75, 0x65)
            return .bool(true)
        case 0x66:  // f
            try expectLiteral(0x66, 0x61, 0x6C, 0x73, 0x65)
            return .bool(false)
        case 0x6E:  // n
            try expectLiteral(0x6E, 0x75, 0x6C, 0x6C)
            return .null
        case 0x2D, 0x30...0x39:  // - or digit
            return try parseNumber()
        default:
            throw JSONError.unexpectedByte(b, offset: index)
        }
    }

    // MARK: - Whitespace

    /// RFC 8259 whitespace: space, tab, LF, CR.
    @inline(__always)
    mutating func skipWhitespace() throws(JSONError) {
        var i = index
        let end = count
        let p = base
        while i < end {
            switch p[i] {
            case 0x20, 0x09, 0x0A, 0x0D:
                i &+= 1
            default:
                index = i
                return
            }
        }
        index = i
    }

    // MARK: - Literals

    @inline(__always)
    mutating func expectLiteral(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8)
        throws(JSONError)
    {
        let i = index
        guard i &+ 4 <= count else { throw JSONError.unexpectedEndOfInput }
        let p = base
        // Unrolled compare — branchless-friendly on modern CPUs.
        if p[i] != b0 || p[i &+ 1] != b1 || p[i &+ 2] != b2 || p[i &+ 3] != b3 {
            throw JSONError.unexpectedByte(p[i], offset: i)
        }
        index = i &+ 4
    }

    @inline(__always)
    mutating func expectLiteral(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8, _ b4: UInt8)
        throws(JSONError)
    {
        let i = index
        guard i &+ 5 <= count else { throw JSONError.unexpectedEndOfInput }
        let p = base
        if p[i] != b0 || p[i &+ 1] != b1 || p[i &+ 2] != b2 || p[i &+ 3] != b3 || p[i &+ 4] != b4 {
            throw JSONError.unexpectedByte(p[i], offset: i)
        }
        index = i &+ 5
    }

    // MARK: - Object

    @inline(never)  // keep stack frames predictable; body not tiny
    mutating func parseObject() throws(JSONError) -> JSONValue {
        // consume '{'
        index &+= 1
        depth &+= 1
        if depth > options.maxDepth {
            throw JSONError.depthLimitExceeded(offset: index)
        }

        try skipWhitespace()
        // empty object
        if index < count, base[index] == 0x7D {
            index &+= 1
            depth &-= 1
            return .object([:])
        }

        var dict = [String: JSONValue]()
        // Heuristic capacity: most JSON objects are small.
        dict.reserveCapacity(8)

        while true {
            try skipWhitespace()
            guard index < count else { throw JSONError.unexpectedEndOfInput }
            guard base[index] == 0x22 else {
                throw JSONError.unexpectedByte(base[index], offset: index)
            }
            let keyStart = index
            let key = try parseString()
            if options.rejectDuplicateKeys, dict[key] != nil {
                throw JSONError.duplicateKey(key, offset: keyStart)
            }

            try skipWhitespace()
            guard index < count else { throw JSONError.unexpectedEndOfInput }
            guard base[index] == 0x3A else {  // :
                throw JSONError.unexpectedByte(base[index], offset: index)
            }
            index &+= 1

            try skipWhitespace()
            let value = try parseValueUnpadded()
            dict[key] = value

            try skipWhitespace()
            guard index < count else { throw JSONError.unexpectedEndOfInput }
            let sep = base[index]
            if sep == 0x2C {  // ,
                index &+= 1
                continue
            }
            if sep == 0x7D {  // }
                index &+= 1
                depth &-= 1
                return .object(dict)
            }
            throw JSONError.unexpectedByte(sep, offset: index)
        }
    }

    // MARK: - Array

    @inline(never)
    mutating func parseArray() throws(JSONError) -> JSONValue {
        // consume '['
        index &+= 1
        depth &+= 1
        if depth > options.maxDepth {
            throw JSONError.depthLimitExceeded(offset: index)
        }

        try skipWhitespace()
        // empty array
        if index < count, base[index] == 0x5D {
            index &+= 1
            depth &-= 1
            return .array([])
        }

        var elements = [JSONValue]()
        elements.reserveCapacity(8)

        while true {
            try skipWhitespace()
            elements.append(try parseValueUnpadded())

            try skipWhitespace()
            guard index < count else { throw JSONError.unexpectedEndOfInput }
            let sep = base[index]
            if sep == 0x2C {  // ,
                index &+= 1
                continue
            }
            if sep == 0x5D {  // ]
                index &+= 1
                depth &-= 1
                return .array(elements)
            }
            throw JSONError.unexpectedByte(sep, offset: index)
        }
    }

    // MARK: - String

    /// Parse a JSON string starting at the opening quote.
    @inline(__always)
    mutating func parseString() throws(JSONError) -> String {
        // consume opening quote
        index &+= 1
        let start = index
        var i = index
        let end = count
        let p = base
        var hasEscape = false

        // Fast scan for closing quote / escape / control.
        while i < end {
            let c = p[i]
            if c == 0x22 {  // "
                if !hasEscape {
                    // Zero-copy decode of unescaped UTF-8 slice.
                    let s = String(
                        decoding: UnsafeBufferPointer(start: p + start, count: i - start),
                        as: UTF8.self)
                    index = i &+ 1
                    return s
                }
                break
            }
            if c == 0x5C {  // \
                hasEscape = true
                i &+= 1
                if i >= end { throw JSONError.unexpectedEndOfInput }
                // Skip one escape payload byte (or start of \uXXXX); full validation in slow path.
                if p[i] == 0x75 {  // u
                    i &+= 5  // u + 4 hex (may overrun; slow path revalidates)
                    if i > end { throw JSONError.unexpectedEndOfInput }
                    continue
                }
                i &+= 1
                continue
            }
            // Unescaped control characters are illegal (0x00...0x1F).
            if c < 0x20 {
                throw JSONError.unexpectedByte(c, offset: i)
            }
            i &+= 1
        }

        if !hasEscape {
            throw JSONError.unexpectedEndOfInput
        }

        // Slow path: build with escapes.
        index = start
        return try parseStringEscaped(startHint: start)
    }

    @inline(never)
    mutating func parseStringEscaped(startHint: Int) throws(JSONError) -> String {
        var out = [UInt8]()
        // Hint: most escaped strings are not huge; grow from distance to end.
        let remaining = count &- index
        out.reserveCapacity(min(remaining, 64))

        let p = base
        let end = count

        while index < end {
            let c = p[index]
            if c == 0x22 {  // "
                index &+= 1
                return String(decoding: out, as: UTF8.self)
            }
            if c == 0x5C {  // \
                index &+= 1
                guard index < end else { throw JSONError.unexpectedEndOfInput }
                let e = p[index]
                index &+= 1
                switch e {
                case 0x22, 0x5C, 0x2F:  // " \ /
                    out.append(e)
                case 0x62:  // b
                    out.append(0x08)
                case 0x66:  // f
                    out.append(0x0C)
                case 0x6E:  // n
                    out.append(0x0A)
                case 0x72:  // r
                    out.append(0x0D)
                case 0x74:  // t
                    out.append(0x09)
                case 0x75:  // u
                    try appendUnicodeEscape(into: &out)
                default:
                    throw JSONError.invalidEscape(offset: index &- 1)
                }
                continue
            }
            if c < 0x20 {
                throw JSONError.unexpectedByte(c, offset: index)
            }
            // Copy run of non-special bytes.
            let runStart = index
            index &+= 1
            while index < end {
                let b = p[index]
                if b == 0x22 || b == 0x5C || b < 0x20 { break }
                index &+= 1
            }
            out.append(
                contentsOf: UnsafeBufferPointer(start: p + runStart, count: index - runStart))
        }
        throw JSONError.unexpectedEndOfInput
    }

    @inline(__always)
    mutating func appendUnicodeEscape(into out: inout [UInt8]) throws(JSONError) {
        let unit = try readHex4()
        // High surrogate?
        if unit >= 0xD800 && unit <= 0xDBFF {
            // Expect \u low surrogate
            guard index &+ 6 <= count,
                base[index] == 0x5C,
                base[index &+ 1] == 0x75
            else {
                throw JSONError.invalidUnicodeScalar(offset: index)
            }
            index &+= 2
            let low = try readHex4()
            guard low >= 0xDC00 && low <= 0xDFFF else {
                throw JSONError.invalidUnicodeScalar(offset: index &- 4)
            }
            let codepoint =
                0x10000
                + (UInt32(unit - 0xD800) &<< 10)
                + UInt32(low - 0xDC00)
            appendUTF8(codepoint, into: &out)
            return
        }
        if unit >= 0xDC00 && unit <= 0xDFFF {
            throw JSONError.invalidUnicodeScalar(offset: index &- 4)
        }
        appendUTF8(UInt32(unit), into: &out)
    }

    @inline(__always)
    mutating func readHex4() throws(JSONError) -> UInt16 {
        guard index &+ 4 <= count else { throw JSONError.unexpectedEndOfInput }
        var v: UInt16 = 0
        for _ in 0..<4 {
            let b = base[index]
            index &+= 1
            let nibble: UInt16
            switch b {
            case 0x30...0x39: nibble = UInt16(b &- 0x30)
            case 0x41...0x46: nibble = UInt16(b &- 0x41 &+ 10)
            case 0x61...0x66: nibble = UInt16(b &- 0x61 &+ 10)
            default:
                throw JSONError.invalidUnicodeEscape(offset: index &- 1)
            }
            v = (v &<< 4) | nibble
        }
        return v
    }

    @inline(__always)
    func appendUTF8(_ scalar: UInt32, into out: inout [UInt8]) {
        switch scalar {
        case 0..<0x80:
            out.append(UInt8(scalar))
        case 0x80..<0x800:
            out.append(0xC0 | UInt8(scalar >> 6))
            out.append(0x80 | UInt8(scalar & 0x3F))
        case 0x800..<0x10000:
            out.append(0xE0 | UInt8(scalar >> 12))
            out.append(0x80 | UInt8((scalar >> 6) & 0x3F))
            out.append(0x80 | UInt8(scalar & 0x3F))
        default:
            out.append(0xF0 | UInt8(scalar >> 18))
            out.append(0x80 | UInt8((scalar >> 12) & 0x3F))
            out.append(0x80 | UInt8((scalar >> 6) & 0x3F))
            out.append(0x80 | UInt8(scalar & 0x3F))
        }
    }

    // MARK: - Number

    @inline(__always)
    mutating func parseNumber() throws(JSONError) -> JSONValue {
        let start = index
        let p = base
        let end = count
        var i = index
        var isFloat = false
        var negative = false

        if p[i] == 0x2D {  // -
            negative = true
            i &+= 1
            if i >= end { throw JSONError.invalidNumber(offset: start) }
        }

        // Integer part
        if p[i] == 0x30 {  // 0
            i &+= 1
        } else if p[i] >= 0x31 && p[i] <= 0x39 {
            i &+= 1
            while i < end, p[i] >= 0x30 && p[i] <= 0x39 {
                i &+= 1
            }
        } else {
            throw JSONError.invalidNumber(offset: start)
        }

        // Fraction
        if i < end, p[i] == 0x2E {  // .
            isFloat = true
            i &+= 1
            guard i < end, p[i] >= 0x30 && p[i] <= 0x39 else {
                throw JSONError.invalidNumber(offset: start)
            }
            i &+= 1
            while i < end, p[i] >= 0x30 && p[i] <= 0x39 {
                i &+= 1
            }
        }

        // Exponent
        if i < end, p[i] == 0x65 || p[i] == 0x45 {  // e/E
            isFloat = true
            i &+= 1
            if i < end, p[i] == 0x2B || p[i] == 0x2D {  // +/-
                i &+= 1
            }
            guard i < end, p[i] >= 0x30 && p[i] <= 0x39 else {
                throw JSONError.invalidNumber(offset: start)
            }
            i &+= 1
            while i < end, p[i] >= 0x30 && p[i] <= 0x39 {
                i &+= 1
            }
        }

        let length = i &- start
        index = i

        if !isFloat {
            // Fast Int64 path.
            if let intVal = parseInt64(start: start, length: length, negative: negative) {
                return .integer(intVal)
            }
        }

        // IEEE-correct decimal conversion: null-terminated stack copy + platform strtod.
        guard let d = parseDoubleStrtod(start: start, length: length), d.isFinite else {
            throw JSONError.invalidNumber(offset: start)
        }
        return .float(d)
    }

    @inline(__always)
    func parseDoubleStrtod(start: Int, length: Int) -> Double? {
        // JSON numbers are short; 64 bytes covers even extreme exponents.
        let cap = length &+ 1
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: max(cap, 1)) { buf in
            _ = buf.initialize(
                fromContentsOf: UnsafeBufferPointer(start: base + start, count: length))
            buf[length] = 0
            var endptr: UnsafeMutablePointer<CChar>?
            let d = buf.withMemoryRebound(to: CChar.self) { cbuf in
                strtod(cbuf.baseAddress!, &endptr)
            }
            // Ensure the whole token was consumed.
            if let end = endptr {
                let consumed = buf.baseAddress!.withMemoryRebound(to: CChar.self, capacity: cap) {
                    startPtr in
                    startPtr.distance(to: end)
                }
                guard consumed == length else { return nil as Double? }
            }
            return d
        }
    }

    /// Parse an integer in range `Int64.min...Int64.max` from the already-validated digit run.
    @inline(__always)
    func parseInt64(start: Int, length: Int, negative: Bool) -> Int64? {
        let p = base
        var i = start
        if negative { i &+= 1 }
        // Skip leading zeros already validated as single 0 or no leading zero.
        var value: Int64 = 0
        let end = start &+ length
        if !negative {
            while i < end {
                let digit = Int64(p[i] &- 0x30)
                // value * 10 + digit overflow check
                if value > (Int64.max &- digit) / 10 {
                    return nil
                }
                value = value * 10 + digit
                i &+= 1
            }
            return value
        } else {
            // Accumulate as negative to handle Int64.min.
            while i < end {
                let digit = Int64(p[i] &- 0x30)
                if value < (Int64.min &+ digit) / 10 {
                    return nil
                }
                value = value * 10 - digit
                i &+= 1
            }
            return value
        }
    }
}
