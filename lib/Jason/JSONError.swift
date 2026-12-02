/// Errors thrown while parsing JSON.
///
/// All cases are `Sendable` and `Hashable` so they can be stored, compared, and
/// passed across concurrency domains without bridging.
///
/// Offsets are UTF-8 byte indices into the original input buffer (zero-based).
@frozen
public enum JSONError: Error, Sendable, Hashable, CustomStringConvertible {
    /// Input ended before a complete JSON value was produced.
    case unexpectedEndOfInput

    /// Encountered an unexpected byte at `offset`.
    ///
    /// - Parameters:
    ///   - UInt8: The unexpected byte value.
    ///   - offset: UTF-8 index of the byte.
    case unexpectedByte(UInt8, offset: Int)

    /// A string contained an invalid escape sequence at `offset`.
    case invalidEscape(offset: Int)

    /// A `\u` escape was not four hexadecimal digits at `offset`.
    case invalidUnicodeEscape(offset: Int)

    /// A Unicode escape sequence formed an invalid code point or unpaired surrogate at `offset`.
    case invalidUnicodeScalar(offset: Int)

    /// A number was malformed at `offset`.
    case invalidNumber(offset: Int)

    /// Non-whitespace content remained after a complete top-level value at `offset`.
    case trailingGarbage(offset: Int)

    /// Nesting depth exceeded ``JSONParseOptions/maxDepth`` at `offset`.
    case depthLimitExceeded(offset: Int)

    /// An object contained a duplicate key while ``JSONParseOptions/rejectDuplicateKeys`` was enabled.
    ///
    /// - Parameters:
    ///   - String: The duplicated key.
    ///   - offset: UTF-8 index near the second occurrence.
    case duplicateKey(String, offset: Int)

    /// A stable, human-readable summary suitable for logs.
    public var description: String {
        switch self {
        case .unexpectedEndOfInput:
            return "Unexpected end of JSON input"
        case .unexpectedByte(let b, let offset):
            return "Unexpected byte 0x\(Self.hex2(b)) at offset \(offset)"
        case .invalidEscape(let offset):
            return "Invalid escape sequence at offset \(offset)"
        case .invalidUnicodeEscape(let offset):
            return "Invalid Unicode escape at offset \(offset)"
        case .invalidUnicodeScalar(let offset):
            return "Invalid Unicode scalar at offset \(offset)"
        case .invalidNumber(let offset):
            return "Invalid number at offset \(offset)"
        case .trailingGarbage(let offset):
            return "Trailing garbage at offset \(offset)"
        case .depthLimitExceeded(let offset):
            return "Nesting depth limit exceeded at offset \(offset)"
        case .duplicateKey(let key, let offset):
            return "Duplicate key \(key.debugDescription) at offset \(offset)"
        }
    }

    @inline(__always)
    private static func hex2(_ b: UInt8) -> String {
        let hi = Int(b >> 4)
        let lo = Int(b & 0xF)
        let table: [Character] = [
            "0", "1", "2", "3", "4", "5", "6", "7",
            "8", "9", "a", "b", "c", "d", "e", "f",
        ]
        return String([table[hi], table[lo]])
    }
}
