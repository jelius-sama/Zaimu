/// Namespace for parse and serialize entry points.
///
/// **No Foundation.** This module never imports Foundation, even when it is
/// present in the toolchain (Apple, Linux corelibs, WASM with Foundation, etc.).
/// `canImport(Foundation)` is intentionally not used: that condition is true
/// whenever Foundation is *available*, not when the app chose to link it.
///
/// Inputs and outputs are stdlib types only: `String`, `[UInt8]`,
/// `ArraySlice<UInt8>`, and `UnsafeBufferPointer<UInt8>`.
///
/// When building with **Swift 6.2+**, additional overloads accept `Span<UInt8>`
/// and `RawSpan` (see `JSON+Span.swift`, entire file under
/// `#if compiler(>=6.2)`). They forward to the `UnsafeBufferPointer<UInt8>`
/// parse overload and are omitted entirely on older compilers.
///
/// If you hold `Foundation.Data` in the app, convert at the boundary:
///
/// ```swift
/// // App code (imports Foundation) → library (does not)
/// try data.withUnsafeBytes { raw in
///     let buf = raw.bindMemory(to: UInt8.self)
///     return try JSON.parse(utf8: UnsafeBufferPointer(start: buf.baseAddress, count: buf.count))
/// }
/// // or: try JSON.parse(utf8: Array(data))
/// ```
public enum JSON: Sendable {
    // MARK: - Parse (sync)

    /// Parses a complete JSON document from a UTF-8 byte buffer.
    ///
    /// - Parameters:
    ///   - bytes: Contiguous UTF-8 input. Must remain valid for the duration of the call.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input, depth overflow, or trailing garbage.
    @inline(__always)
    public static func parse(
        utf8 bytes: UnsafeBufferPointer<UInt8>,
        options: JSONParseOptions = .default
    ) throws(JSONError) -> JSONValue {
        guard let base = bytes.baseAddress else {
            throw JSONError.unexpectedEndOfInput
        }
        var parser = JSONParser(base: base, count: bytes.count, options: options)
        return try parser.parseValue()
    }

    /// Non-throwing parse used by the `[UInt8]` / `String` / `Span` entry points.
    ///
    /// The stdlib buffer-accessor closures (`withUnsafeBufferPointer`, `withUTF8`,
    /// `withUnsafeBytes`) are untyped `rethrows`, so throwing across them yields
    /// `any Error` — which Embedded Swift forbids. Catching here, inside a
    /// non-throwing function, lets `catch` bind the typed `JSONError`; callers
    /// rethrow it after the closure returns.
    @inline(__always)
    static func parseCapturing(
        utf8 buffer: UnsafeBufferPointer<UInt8>,
        options: JSONParseOptions
    ) -> (value: JSONValue?, error: JSONError?) {
        do {
            return (try parse(utf8: buffer, options: options), nil)
        } catch {
            return (nil, error)
        }
    }

    /// Parses a complete JSON document from `[UInt8]`.
    ///
    /// - Parameters:
    ///   - bytes: UTF-8 input.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input.
    @inline(__always)
    public static func parse(
        utf8 bytes: [UInt8],
        options: JSONParseOptions = .default
    ) throws(JSONError) -> JSONValue {
        var value: JSONValue?
        var failure: JSONError?
        bytes.withUnsafeBufferPointer { buffer in
            (value, failure) = parseCapturing(utf8: buffer, options: options)
        }
        if let failure { throw failure }
        return value!
    }

    /// Parses a complete JSON document from `ArraySlice<UInt8>`.
    ///
    /// - Parameters:
    ///   - bytes: UTF-8 input slice.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input.
    @inline(__always)
    public static func parse(
        utf8 bytes: ArraySlice<UInt8>,
        options: JSONParseOptions = .default
    ) throws(JSONError) -> JSONValue {
        var value: JSONValue?
        var failure: JSONError?
        bytes.withUnsafeBufferPointer { buffer in
            (value, failure) = parseCapturing(utf8: buffer, options: options)
        }
        if let failure { throw failure }
        return value!
    }

    /// Parses a complete JSON document from a `String`.
    ///
    /// Uses the string's UTF-8 view; no intermediate byte-buffer copy when contiguous.
    ///
    /// - Parameters:
    ///   - string: JSON text.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input.
    @inline(__always)
    public static func parse(
        _ string: String,
        options: JSONParseOptions = .default
    ) throws(JSONError) -> JSONValue {
        var s = string
        var value: JSONValue?
        var failure: JSONError?
        s.withUTF8 { buffer in
            (value, failure) = parseCapturing(utf8: buffer, options: options)
        }
        if let failure { throw failure }
        return value!
    }

    /// Parses a complete JSON document from a `Substring`.
    ///
    /// - Parameters:
    ///   - substring: JSON text slice.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input.
    @inline(__always)
    public static func parse(
        _ substring: Substring,
        options: JSONParseOptions = .default
    ) throws(JSONError) -> JSONValue {
        var s = substring
        var value: JSONValue?
        var failure: JSONError?
        s.withUTF8 { buffer in
            (value, failure) = parseCapturing(utf8: buffer, options: options)
        }
        if let failure { throw failure }
        return value!
    }

#if !hasFeature(Embedded)  // Embedded Swift: AsyncSequence is absent and SILGen crashes on these async wrappers.
    // MARK: - Parse (async wrappers)

    /// Async parse of a `String`.
    ///
    /// Shares the sync implementation; provided so call sites can use a uniform
    /// `async throws` surface alongside chunked stream APIs.
    ///
    /// - Parameters:
    ///   - string: JSON text.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input.
    public static func parseAsync(
        _ string: String,
        options: JSONParseOptions = .default
    ) async throws -> JSONValue {
        try parse(string, options: options)
    }

    /// Async parse of UTF-8 bytes.
    ///
    /// - Parameters:
    ///   - bytes: UTF-8 input.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input.
    public static func parseAsync(
        utf8 bytes: [UInt8],
        options: JSONParseOptions = .default
    ) async throws -> JSONValue {
        try parse(utf8: bytes, options: options)
    }

    // MARK: - Parse AsyncSequence chunks

    /// Parses JSON assembled from asynchronous UTF-8 byte chunks.
    ///
    /// Chunks are concatenated into one contiguous buffer, then parsed. Networking
    /// and file I/O remain the caller's responsibility.
    ///
    /// - Parameters:
    ///   - chunks: Async sequence of bytes.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` or errors from the async sequence.
    public static func parse<S: AsyncSequence>(
        utf8Chunks chunks: S,
        options: JSONParseOptions = .default
    ) async throws -> JSONValue where S.Element == UInt8 {
        var buffer: [UInt8] = []
        buffer.reserveCapacity(1024)
        for try await byte in chunks {
            buffer.append(byte)
        }
        return try parse(utf8: buffer, options: options)
    }

    /// Parses JSON assembled from asynchronous UTF-8 buffer chunks.
    ///
    /// - Parameters:
    ///   - chunks: Async sequence of byte arrays.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` or errors from the async sequence.
    public static func parse<S: AsyncSequence>(
        utf8Chunks chunks: S,
        options: JSONParseOptions = .default
    ) async throws -> JSONValue where S.Element == [UInt8] {
        var buffer: [UInt8] = []
        buffer.reserveCapacity(1024)
        for try await chunk in chunks {
            buffer.append(contentsOf: chunk)
        }
        return try parse(utf8: buffer, options: options)
    }

    /// Parses JSON assembled from asynchronous `ArraySlice<UInt8>` chunks.
    ///
    /// - Parameters:
    ///   - chunks: Async sequence of byte slices.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` or errors from the async sequence.
    public static func parse<S: AsyncSequence>(
        utf8Chunks chunks: S,
        options: JSONParseOptions = .default
    ) async throws -> JSONValue where S.Element == ArraySlice<UInt8> {
        var buffer: [UInt8] = []
        buffer.reserveCapacity(1024)
        for try await chunk in chunks {
            buffer.append(contentsOf: chunk)
        }
        return try parse(utf8: buffer, options: options)
    }

    /// Parses JSON assembled from asynchronous `String` chunks.
    ///
    /// - Parameters:
    ///   - chunks: Async sequence of string fragments.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` or errors from the async sequence.
    public static func parse<S: AsyncSequence>(
        stringChunks chunks: S,
        options: JSONParseOptions = .default
    ) async throws -> JSONValue where S.Element == String {
        var buffer: [UInt8] = []
        buffer.reserveCapacity(1024)
        for try await chunk in chunks {
            buffer.append(contentsOf: chunk.utf8)
        }
        return try parse(utf8: buffer, options: options)
    }
#endif  // !hasFeature(Embedded)

    // MARK: - Serialize

    /// Serializes `value` to a UTF-8 byte array.
    ///
    /// - Parameters:
    ///   - value: Value to write.
    ///   - options: Serialization options.
    /// - Returns: UTF-8 JSON text as bytes (no trailing newline).
    @inline(__always)
    public static func serialize(
        _ value: JSONValue,
        options: JSONSerializeOptions = .default
    ) -> [UInt8] {
        var serializer = JSONSerializer(options: options, capacity: estimatedUTF8Capacity(value))
        serializer.serialize(value)
        return serializer.finish()
    }

    /// Rough UTF-8 size guess used to pre-size the serialize buffer.
    @inline(__always)
    static func estimatedUTF8Capacity(_ value: JSONValue) -> Int {
        switch value {
        case .null, .bool: return 8
        case .integer, .float: return 24
        case .string(let s): return s.utf8.count &+ 2 &+ (s.utf8.count >> 3)
        case .array(let a):
            var n = 2
            for e in a { n &+= estimatedUTF8Capacity(e) &+ 1 }
            return max(n, 16)
        case .object(let o):
            var n = 2
            for (k, v) in o {
                n &+= k.utf8.count &+ 4 &+ estimatedUTF8Capacity(v)
            }
            return max(n, 16)
        }
    }

    /// Serializes `value` to a `String`.
    ///
    /// - Parameters:
    ///   - value: Value to write.
    ///   - options: Serialization options.
    /// - Returns: UTF-8 JSON text.
    @inline(__always)
    public static func serializeString(
        _ value: JSONValue,
        options: JSONSerializeOptions = .default
    ) -> String {
        let bytes = serialize(value, options: options)
        return String(decoding: bytes, as: UTF8.self)
    }

#if !hasFeature(Embedded)  // Embedded Swift: SILGen crashes on these async wrappers.
    /// Async variant of ``serialize(_:options:)``.
    public static func serializeAsync(
        _ value: JSONValue,
        options: JSONSerializeOptions = .default
    ) async -> [UInt8] {
        serialize(value, options: options)
    }

    /// Async variant of ``serializeString(_:options:)``.
    public static func serializeStringAsync(
        _ value: JSONValue,
        options: JSONSerializeOptions = .default
    ) async -> String {
        serializeString(value, options: options)
    }
#endif  // !hasFeature(Embedded)
}

// MARK: - Convenience on JSONValue

extension JSONValue {
    /// Parses JSON text into a value.
    ///
    /// - Parameters:
    ///   - string: JSON text.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input.
    @inline(__always)
    public static func parse(_ string: String, options: JSONParseOptions = .default) throws(JSONError) -> JSONValue {
        try JSON.parse(string, options: options)
    }

    /// Encodes this value as a JSON string.
    ///
    /// - Parameter options: Serialization options.
    /// - Returns: UTF-8 JSON text.
    @inline(__always)
    public func encodedString(options: JSONSerializeOptions = .default) -> String {
        JSON.serializeString(self, options: options)
    }

    /// Encodes this value as UTF-8 bytes.
    ///
    /// - Parameter options: Serialization options.
    /// - Returns: UTF-8 JSON text as bytes.
    @inline(__always)
    public func encodedUTF8(options: JSONSerializeOptions = .default) -> [UInt8] {
        JSON.serialize(self, options: options)
    }
}
