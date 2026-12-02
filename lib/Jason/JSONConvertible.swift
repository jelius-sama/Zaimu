/// A type that can be encoded into a ``JSONValue`` without Foundation `Codable`.
///
/// Prefer this protocol when you need a minimal surface for Embedded/WASM or
/// when you do not want the size and flexibility of a full `Encoder`.
///
/// Built-in conformances cover `Bool`, fixed-width integers, `Float`/`Double`,
/// `String`, `Array`, `Dictionary` (String keys), `Optional`, and ``JSONValue``.
public protocol JSONEncodable: Sendable {
    /// Returns the JSON representation of this value.
    func encodeToJSON() -> JSONValue
}

/// A type that can be constructed from a ``JSONValue``.
public protocol JSONDecodable: Sendable {
    /// Creates an instance from `json`, or throws if the shape is incompatible.
    ///
    /// - Parameter json: Source value.
    init(json: JSONValue) throws
}

// MARK: - Built-in encodables

extension JSONValue: JSONEncodable, JSONDecodable {
    /// Identity encoding.
    @inline(__always)
    public func encodeToJSON() -> JSONValue { self }

    /// Identity decoding.
    @inline(__always)
    public init(json: JSONValue) { self = json }
}

extension Bool: JSONEncodable {
    @inline(__always)
    public func encodeToJSON() -> JSONValue { .bool(self) }
}

extension Int: JSONEncodable {
    @inline(__always)
    public func encodeToJSON() -> JSONValue { .integer(Int64(self)) }
}

extension Int64: JSONEncodable {
    @inline(__always)
    public func encodeToJSON() -> JSONValue { .integer(self) }
}

extension UInt: JSONEncodable {
    @inline(__always)
    public func encodeToJSON() -> JSONValue { JSONValue(UInt64(self)) }
}

extension UInt64: JSONEncodable {
    @inline(__always)
    public func encodeToJSON() -> JSONValue { JSONValue(self) }
}

extension Double: JSONEncodable {
    @inline(__always)
    public func encodeToJSON() -> JSONValue { .float(self) }
}

extension Float: JSONEncodable {
    @inline(__always)
    public func encodeToJSON() -> JSONValue { .float(Double(self)) }
}

extension String: JSONEncodable {
    @inline(__always)
    public func encodeToJSON() -> JSONValue { .string(self) }
}

extension Array: JSONEncodable where Element: JSONEncodable {
    /// Encodes each element in order.
    @inline(__always)
    public func encodeToJSON() -> JSONValue {
        .array(map { $0.encodeToJSON() })
    }
}

extension Dictionary: JSONEncodable where Key == String, Value: JSONEncodable {
    /// Encodes each entry; key order follows the dictionary's iteration order.
    @inline(__always)
    public func encodeToJSON() -> JSONValue {
        var out = [String: JSONValue](minimumCapacity: count)
        for (k, v) in self { out[k] = v.encodeToJSON() }
        return .object(out)
    }
}

extension Optional: JSONEncodable where Wrapped: JSONEncodable {
    /// Encodes `.none` as ``JSONValue/null`` and `.some` via the wrapped type.
    @inline(__always)
    public func encodeToJSON() -> JSONValue {
        switch self {
        case .none: return .null
        case .some(let v): return v.encodeToJSON()
        }
    }
}

// MARK: - Encode helpers on JSON

extension JSON {
    /// Encodes any ``JSONEncodable`` value to UTF-8 JSON bytes.
    ///
    /// - Parameters:
    ///   - value: Value to encode.
    ///   - options: Serialization options.
    /// - Returns: UTF-8 JSON text as bytes (no trailing newline).
    @inline(__always)
    public static func encode(
        _ value: some JSONEncodable,
        options: JSONSerializeOptions = .default
    ) -> [UInt8] {
        serialize(value.encodeToJSON(), options: options)
    }

    /// Encodes any ``JSONEncodable`` value to a JSON string.
    ///
    /// - Parameters:
    ///   - value: Value to encode.
    ///   - options: Serialization options.
    /// - Returns: UTF-8 JSON text.
    @inline(__always)
    public static func encodeString(
        _ value: some JSONEncodable,
        options: JSONSerializeOptions = .default
    ) -> String {
        serializeString(value.encodeToJSON(), options: options)
    }

#if !hasFeature(Embedded)  // Embedded Swift: SILGen crashes on these async wrappers.
    /// Async variant of ``encode(_:options:)``.
    public static func encodeAsync(
        _ value: some JSONEncodable,
        options: JSONSerializeOptions = .default
    ) async -> [UInt8] {
        encode(value, options: options)
    }

    /// Async variant of ``encodeString(_:options:)``.
    public static func encodeStringAsync(
        _ value: some JSONEncodable,
        options: JSONSerializeOptions = .default
    ) async -> String {
        encodeString(value, options: options)
    }
#endif  // !hasFeature(Embedded)
}
