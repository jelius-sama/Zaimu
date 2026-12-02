/// JSON serializer (internal).
///
/// Emits UTF-8 into a pre-sized `[UInt8]` buffer. Integers are written from a
/// stack digit buffer; strings are scanned for escapes in contiguous UTF-8.
/// `~Copyable` prevents accidental buffer duplication.
@usableFromInline
struct JSONSerializer: ~Copyable {
    @usableFromInline
    var buffer: [UInt8]
    @usableFromInline
    let options: JSONSerializeOptions
    @usableFromInline
    var depth: Int

    @inline(__always)
    init(options: JSONSerializeOptions, capacity: Int = 256) {
        self.buffer = []
        self.buffer.reserveCapacity(capacity)
        self.options = options
        self.depth = 0
    }

    @inline(__always)
    mutating func serialize(_ value: JSONValue) {
        writeValue(value)
    }

    @inline(__always)
    consuming func finish() -> [UInt8] {
        buffer
    }

    @inline(__always)
    mutating func writeValue(_ value: JSONValue) {
        switch value {
        case .null:
            appendLiteral4(0x6E, 0x75, 0x6C, 0x6C) // null
        case .bool(true):
            appendLiteral4(0x74, 0x72, 0x75, 0x65) // true
        case .bool(false):
            appendLiteral5(0x66, 0x61, 0x6C, 0x73, 0x65) // false
        case .integer(let i):
            writeInt64(i)
        case .float(let d):
            writeDouble(d)
        case .string(let s):
            writeString(s)
        case .array(let a):
            writeArray(a)
        case .object(let o):
            writeObject(o)
        }
    }

    // MARK: - Fast bulk appends

    @inline(__always)
    mutating func appendLiteral4(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) {
        buffer.append(a)
        buffer.append(b)
        buffer.append(c)
        buffer.append(d)
    }

    @inline(__always)
    mutating func appendLiteral5(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8, _ e: UInt8) {
        buffer.append(a)
        buffer.append(b)
        buffer.append(c)
        buffer.append(d)
        buffer.append(e)
    }

    @inline(__always)
    mutating func writeByte(_ b: UInt8) {
        buffer.append(b)
    }

    // MARK: - Numbers

    @inline(__always)
    mutating func writeInt64(_ value: Int64) {
        if value == 0 {
            buffer.append(0x30)
            return
        }
        if value == Int64.min {
            // Fixed 20-byte literal; avoid general path.
            let lit: [UInt8] = [
                0x2D, 0x39, 0x32, 0x32, 0x33, 0x33, 0x37, 0x32,
                0x30, 0x33, 0x36, 0x38, 0x35, 0x34, 0x37, 0x37,
                0x35, 0x38, 0x30, 0x38,
            ]
            buffer.append(contentsOf: lit)
            return
        }

        var v = value
        var negative = false
        if v < 0 {
            negative = true
            v = -v
        }

        // Digits into a stack buffer, least-significant first.
        var tmp = (
            UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
            UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
            UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
            UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0)
        )
        var n = 0
        withUnsafeMutableBytes(of: &tmp) { raw in
            let digits = raw.bindMemory(to: UInt8.self)
            var x = UInt64(v)
            while x > 0 {
                digits[n] = UInt8(x % 10) &+ 0x30
                n &+= 1
                x /= 10
            }
        }

        if negative {
            buffer.append(0x2D)
        }
        // Reserve once then write reverse.
        buffer.reserveCapacity(buffer.count + n)
        withUnsafeBytes(of: tmp) { raw in
            let digits = raw.bindMemory(to: UInt8.self)
            var i = n
            while i > 0 {
                i &-= 1
                buffer.append(digits[i])
            }
        }
    }

    @inline(__always)
    mutating func writeDouble(_ value: Double) {
        if value.isNaN || value.isInfinite {
            appendLiteral4(0x6E, 0x75, 0x6C, 0x6C)
            return
        }
        if options.writeWholeFloatsAsIntegers,
           value.rounded() == value,
           value >= Double(Int64.min),
           value <= Double(Int64.max),
           abs(value) < 1e15
        {
            writeInt64(Int64(value))
            return
        }
        // Finite Double.description is JSON-compatible.
        let text = String(value)
        if text == "nan" || text == "inf" || text == "-inf" {
            appendLiteral4(0x6E, 0x75, 0x6C, 0x6C)
            return
        }
        buffer.append(contentsOf: text.utf8)
    }

    // MARK: - String

    @inline(__always)
    mutating func writeString(_ string: String) {
        buffer.append(0x22) // "
        var s = string
        s.withUTF8 { utf8 in
            writeStringUTF8(utf8)
        }
        buffer.append(0x22) // "
    }

    @inline(__always)
    mutating func writeStringUTF8(_ utf8: UnsafeBufferPointer<UInt8>) {
        guard let base = utf8.baseAddress else { return }
        let count = utf8.count
        var i = 0
        var chunkStart = 0

        @inline(__always)
        func flush(_ end: Int) {
            if chunkStart < end {
                buffer.append(contentsOf: UnsafeBufferPointer(start: base + chunkStart, count: end - chunkStart))
            }
        }

        while i < count {
            let b = base[i]
            switch b {
            case 0x22: // "
                flush(i)
                buffer.append(0x5C)
                buffer.append(0x22)
                i &+= 1
                chunkStart = i
            case 0x5C: // \
                flush(i)
                buffer.append(0x5C)
                buffer.append(0x5C)
                i &+= 1
                chunkStart = i
            case 0x2F where options.escapeSolidus:
                flush(i)
                buffer.append(0x5C)
                buffer.append(0x2F)
                i &+= 1
                chunkStart = i
            case 0x08:
                flush(i)
                buffer.append(0x5C)
                buffer.append(0x62)
                i &+= 1
                chunkStart = i
            case 0x0C:
                flush(i)
                buffer.append(0x5C)
                buffer.append(0x66)
                i &+= 1
                chunkStart = i
            case 0x0A:
                flush(i)
                buffer.append(0x5C)
                buffer.append(0x6E)
                i &+= 1
                chunkStart = i
            case 0x0D:
                flush(i)
                buffer.append(0x5C)
                buffer.append(0x72)
                i &+= 1
                chunkStart = i
            case 0x09:
                flush(i)
                buffer.append(0x5C)
                buffer.append(0x74)
                i &+= 1
                chunkStart = i
            case 0x00...0x1F:
                flush(i)
                writeUnicodeEscape(UInt16(b))
                i &+= 1
                chunkStart = i
            default:
                i &+= 1
            }
        }
        flush(count)
    }

    @inline(__always)
    mutating func writeUnicodeEscape(_ unit: UInt16) {
        buffer.append(0x5C) // \
        buffer.append(0x75) // u
        buffer.append(Self.hexDigits[Int((unit >> 12) & 0xF)])
        buffer.append(Self.hexDigits[Int((unit >> 8) & 0xF)])
        buffer.append(Self.hexDigits[Int((unit >> 4) & 0xF)])
        buffer.append(Self.hexDigits[Int(unit & 0xF)])
    }

    static let hexDigits: [UInt8] = [
        0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,
        0x38, 0x39, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66,
    ]

    // MARK: - Containers

    @inline(never)
    mutating func writeArray(_ array: [JSONValue]) {
        writeByte(0x5B) // [
        if array.isEmpty {
            writeByte(0x5D)
            return
        }
        // Heuristic capacity boost: ~8 bytes per element average.
        buffer.reserveCapacity(buffer.count + array.count * 8)
        depth &+= 1
        var first = true
        for element in array {
            if !first { writeByte(0x2C) }
            first = false
            if options.prettyPrinted {
                writePrettyNewline()
            }
            writeValue(element)
        }
        depth &-= 1
        if options.prettyPrinted {
            writePrettyNewline()
        }
        writeByte(0x5D) // ]
    }

    @inline(never)
    mutating func writeObject(_ object: [String: JSONValue]) {
        writeByte(0x7B) // {
        if object.isEmpty {
            writeByte(0x7D)
            return
        }
        buffer.reserveCapacity(buffer.count + object.count * 16)
        depth &+= 1
        if options.sortedKeys {
            writeObjectSorted(object)
        } else {
            // Direct dictionary iteration — no intermediate key array.
            var first = true
            for (key, value) in object {
                if !first { writeByte(0x2C) }
                first = false
                if options.prettyPrinted {
                    writePrettyNewline()
                }
                writeString(key)
                writeByte(0x3A) // :
                if options.prettyPrinted {
                    writeByte(0x20)
                }
                writeValue(value)
            }
        }
        depth &-= 1
        if options.prettyPrinted {
            writePrettyNewline()
        }
        writeByte(0x7D) // }
    }

    @inline(__always)
    mutating func writeObjectSorted(_ object: [String: JSONValue]) {
        let keys = object.keys.sorted()
        var first = true
        for key in keys {
            guard let value = object[key] else { continue }
            if !first { writeByte(0x2C) }
            first = false
            if options.prettyPrinted {
                writePrettyNewline()
            }
            writeString(key)
            writeByte(0x3A) // :
            if options.prettyPrinted {
                writeByte(0x20)
            }
            writeValue(value)
        }
    }

    @inline(__always)
    mutating func writePrettyNewline() {
        buffer.append(0x0A)
        let spaces = depth * 2
        if spaces > 0 {
            buffer.append(contentsOf: repeatElement(UInt8(0x20), count: spaces))
        }
    }
}
