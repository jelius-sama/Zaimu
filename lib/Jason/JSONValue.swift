/// A JSON value.
///
/// The representation is a `@frozen` enum so switch exhaustiveness is stable
/// across library versions and so the compiler can specialize call sites.
///
/// Number policy:
/// - Integers that fit in `Int64` are stored as ``integer(_:)``.
/// - All other numeric forms (fractions, exponents, out-of-range integers) are
///   stored as ``float(_:)`` (`Double`).
///
/// Containers use standard library collections (`Array` / `Dictionary`). Object
/// key order is not preserved; JSON object order is not significant per RFC 8259.
///
/// ## Example
///
/// ```swift
/// let value: JSONValue = [
///     "name": "Jason",
///     "age": 13,
///     "tags": ["hockey", "mask"],
/// ]
/// print(value["name"]?.stringValue ?? "")
/// ```
@frozen
public enum JSONValue: Sendable, Hashable {
    /// JSON `null`.
    case null
    /// JSON `true` / `false`.
    case bool(Bool)
    /// A JSON number stored as a signed 64-bit integer.
    case integer(Int64)
    /// A JSON number stored as an IEEE-754 binary64 value.
    case float(Double)
    /// A JSON string (Unicode scalar sequence).
    case string(String)
    /// A JSON array.
    case array([JSONValue])
    /// A JSON object. Duplicate keys are not represented; last write wins at parse time.
    case object([String: JSONValue])
}

// MARK: - Type queries & accessors

extension JSONValue {
    /// `true` when this value is ``null``.
    @inline(__always)
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// The wrapped `Bool` when this is ``bool(_:)``; otherwise `nil`.
    @inline(__always)
    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    /// Integer contents when this is ``integer(_:)``, or when this is a whole
    /// ``float(_:)`` that fits in `Int64`.
    @inline(__always)
    public var int64Value: Int64? {
        switch self {
        case .integer(let v): return v
        case .float(let d)
        where d.rounded() == d
            && d >= Double(Int64.min) && d <= Double(Int64.max):
            return Int64(d)
        default: return nil
        }
    }

    /// Platform `Int` view of ``int64Value`` when the conversion is exact.
    @inline(__always)
    public var intValue: Int? {
        guard let v = int64Value, let i = Int(exactly: v) else { return nil }
        return i
    }

    /// Numeric value as `Double` for ``integer(_:)`` or ``float(_:)``.
    @inline(__always)
    public var doubleValue: Double? {
        switch self {
        case .integer(let v): return Double(v)
        case .float(let d): return d
        default: return nil
        }
    }

    /// The wrapped `String` when this is ``string(_:)``; otherwise `nil`.
    @inline(__always)
    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    /// The wrapped array when this is ``array(_:)``; otherwise `nil`.
    @inline(__always)
    public var arrayValue: [JSONValue]? {
        if case .array(let v) = self { return v }
        return nil
    }

    /// The wrapped dictionary when this is ``object(_:)``; otherwise `nil`.
    @inline(__always)
    public var objectValue: [String: JSONValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    /// Element count for arrays and objects; `nil` for scalars.
    @inline(__always)
    public var count: Int? {
        switch self {
        case .array(let a): return a.count
        case .object(let o): return o.count
        default: return nil
        }
    }

    /// Array subscript. Returns `nil` when this is not an array or the index is out of range.
    public subscript(index: Int) -> JSONValue? {
        @inline(__always)
        get {
            guard case .array(let a) = self, a.indices.contains(index) else { return nil }
            return a[index]
        }
    }

    /// Object subscript by key. Returns `nil` when this is not an object or the key is absent.
    public subscript(key: String) -> JSONValue? {
        @inline(__always)
        get {
            guard case .object(let o) = self else { return nil }
            return o[key]
        }
    }
}

// MARK: - ExpressibleBy* (zero-cost construction from literals)

extension JSONValue: ExpressibleByNilLiteral {
    /// Creates ``null``.
    @inline(__always)
    public init(nilLiteral: ()) { self = .null }
}

extension JSONValue: ExpressibleByBooleanLiteral {
    /// Creates ``bool(_:)``.
    @inline(__always)
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension JSONValue: ExpressibleByIntegerLiteral {
    /// Creates ``integer(_:)`` from an integer literal.
    @inline(__always)
    public init(integerLiteral value: Int64) { self = .integer(value) }
}

extension JSONValue: ExpressibleByFloatLiteral {
    /// Creates ``float(_:)`` from a floating-point literal.
    @inline(__always)
    public init(floatLiteral value: Double) { self = .float(value) }
}

extension JSONValue: ExpressibleByStringLiteral {
    /// Creates ``string(_:)``.
    @inline(__always)
    public init(stringLiteral value: String) { self = .string(value) }
}

extension JSONValue: ExpressibleByArrayLiteral {
    /// Creates ``array(_:)`` from an array literal of `JSONValue` elements.
    @inline(__always)
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
}

extension JSONValue: ExpressibleByDictionaryLiteral {
    /// Creates ``object(_:)`` from a dictionary literal. Later keys overwrite earlier ones.
    @inline(__always)
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        var dict = [String: JSONValue](minimumCapacity: elements.count)
        for (k, v) in elements { dict[k] = v }
        self = .object(dict)
    }
}

// MARK: - Lossless conversions from common Swift types

extension JSONValue {
    /// Wraps a `Bool` as ``bool(_:)``.
    @inline(__always)
    public init(_ value: Bool) { self = .bool(value) }

    /// Wraps an `Int64` as ``integer(_:)``.
    @inline(__always)
    public init(_ value: Int64) { self = .integer(value) }

    /// Wraps an `Int` as ``integer(_:)``.
    @inline(__always)
    public init(_ value: Int) { self = .integer(Int64(value)) }

    /// Wraps a `UInt64` as ``integer(_:)`` when it fits, otherwise ``float(_:)``.
    @inline(__always)
    public init(_ value: UInt64) {
        if value <= UInt64(Int64.max) {
            self = .integer(Int64(value))
        } else {
            self = .float(Double(value))
        }
    }

    /// Wraps a `Double` as ``float(_:)``.
    @inline(__always)
    public init(_ value: Double) { self = .float(value) }

    /// Wraps a `Float` as ``float(_:)``.
    @inline(__always)
    public init(_ value: Float) { self = .float(Double(value)) }

    /// Wraps a `String` as ``string(_:)``.
    @inline(__always)
    public init(_ value: String) { self = .string(value) }

    /// Wraps an array as ``array(_:)``.
    @inline(__always)
    public init(_ value: [JSONValue]) { self = .array(value) }

    /// Wraps a dictionary as ``object(_:)``.
    @inline(__always)
    public init(_ value: [String: JSONValue]) { self = .object(value) }
}

// MARK: - CustomStringConvertible / Debug

extension JSONValue: CustomStringConvertible {
    /// Compact JSON text for this value (same as ``encodedString(options:)`` with default options).
    public var description: String {
        JSON.serializeString(self)
    }
}

extension JSONValue: CustomDebugStringConvertible {
    /// A non-JSON debug dump that names each case explicitly.
    public var debugDescription: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return "bool(\(b))"
        case .integer(let i): return "integer(\(i))"
        case .float(let d): return "float(\(d))"
        case .string(let s): return "string(\(s.debugDescription))"
        // Built by hand (rather than `a.debugDescription`) so the conformance
        // also compiles under Embedded Swift, where Array/Dictionary do not
        // expose `debugDescription`. Output is equivalent.
        case .array(let a):
            var out = "array(["
            var first = true
            for element in a {
                if !first { out += ", " }
                out += element.debugDescription
                first = false
            }
            return out + "])"
        case .object(let o):
            var out = "object(["
            var first = true
            for (key, value) in o {
                if !first { out += ", " }
                out += key.debugDescription + ": " + value.debugDescription
                first = false
            }
            return out + "])"
        }
    }
}
