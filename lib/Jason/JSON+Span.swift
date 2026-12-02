// Span / RawSpan entry points.
//
// Gated on the compiler so older toolchains never see these symbols, and so the
// bulk of the library (parser, serializer) stays free of non-escapable types.
//
// When building with Swift 6.2+, these are thin `@inline(__always)` wrappers
// over `parse(utf8: UnsafeBufferPointer<UInt8>)`. Call sites that never use
// them are dead-stripped at final link; they do not pull Foundation.
//
// Availability on the methods matches stdlib back-deployment for core Span /
// RawSpan (macOS 10.14.4 / iOS 12.2 / …). That is independent of `Array.span`
// or `UTF8Span`, which the SDK may restrict to newer OS versions.

#if compiler(>=6.2)

extension JSON {
    /// Parses a complete JSON document from a `Span` of UTF-8 bytes.
    ///
    /// Prefer this when the caller already holds a lifetime-bound span (for
    /// example from contiguous storage on a Swift 6.2+ stdlib). The span must
    /// remain valid for the duration of the call.
    ///
    /// Implementation: `bytes.withUnsafeBufferPointer` then the
    /// `UnsafeBufferPointer<UInt8>` parse overload. Same ``JSONError`` and
    /// ``JSONParseOptions`` as every other parse entry point.
    ///
    /// - Parameters:
    ///   - bytes: Contiguous UTF-8 code units.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input.
    ///
    /// - Note: Core `Span` is back-deployed to macOS 10.14.4 / iOS 12.2 and
    ///   peers. Convenience properties such as `Array.span` may require a newer
    ///   OS; construct a span from an `UnsafeBufferPointer` when needed:
    ///
    ///   ```swift
    ///   try bytes.withUnsafeBufferPointer { buffer in
    ///       try JSON.parse(utf8: Span(_unsafeElements: buffer))
    ///   }
    ///   ```
    ///
    /// - SeeAlso: `JSON.parse(utf8Bytes:options:)`
    @available(macOS 10.14.4, iOS 12.2, watchOS 5.2, tvOS 12.2, visionOS 1.0, *)
    @inline(__always)
    public static func parse(
        utf8 bytes: Span<UInt8>,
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

    /// Parses a complete JSON document from a `RawSpan` of UTF-8 bytes.
    ///
    /// Use when the producer exposes untyped bytes (for example a raw buffer
    /// view) rather than a typed `Span<UInt8>`.
    ///
    /// Implementation: `bytes.withUnsafeBytes`, bind to `UInt8`, then the
    /// classic unsafe-buffer parse. No copy of the payload is required when the
    /// raw span already aliases contiguous storage.
    ///
    /// - Parameters:
    ///   - bytes: Contiguous UTF-8 bytes.
    ///   - options: Parse options.
    /// - Returns: The decoded top-level value.
    /// - Throws: ``JSONError`` on malformed input.
    ///
    /// - SeeAlso: `JSON.parse(utf8:options:)` where `bytes` is `Span<UInt8>`
    @available(macOS 10.14.4, iOS 12.2, watchOS 5.2, tvOS 12.2, visionOS 1.0, *)
    @inline(__always)
    public static func parse(
        utf8Bytes bytes: RawSpan,
        options: JSONParseOptions = .default
    ) throws(JSONError) -> JSONValue {
        var value: JSONValue?
        var failure: JSONError?
        bytes.withUnsafeBytes { raw in
            let typed = raw.bindMemory(to: UInt8.self)
            (value, failure) = parseCapturing(
                utf8: UnsafeBufferPointer(start: typed.baseAddress, count: typed.count),
                options: options
            )
        }
        if let failure { throw failure }
        return value!
    }
}

#endif

