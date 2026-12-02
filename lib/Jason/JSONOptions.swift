/// Parse-time configuration.
///
/// Defaults favor correctness and a bounded nesting depth suitable for
/// untrusted input on Embedded or server hosts.
@frozen
public struct JSONParseOptions: Sendable, Hashable {
    /// Maximum nesting depth for arrays and objects.
    ///
    /// Each nested `[` or `{` increments depth. Exceeding this limit throws
    /// ``JSONError/depthLimitExceeded(offset:)``. Default is `512`.
    public var maxDepth: Int

    /// When `true`, reject duplicate keys in objects with
    /// ``JSONError/duplicateKey(_:offset:)``.
    ///
    /// When `false` (default, RFC 8259), the last value for a key wins.
    public var rejectDuplicateKeys: Bool

    /// Creates parse options.
    ///
    /// - Parameters:
    ///   - maxDepth: Maximum container nesting. Must be positive for useful parsing.
    ///   - rejectDuplicateKeys: Enable strict duplicate-key rejection.
    @inline(__always)
    public init(maxDepth: Int = 512, rejectDuplicateKeys: Bool = false) {
        self.maxDepth = maxDepth
        self.rejectDuplicateKeys = rejectDuplicateKeys
    }

    /// Default options: depth 512, duplicate keys allowed (last wins).
    public static let `default` = JSONParseOptions()
}

/// Serialize-time configuration.
@frozen
public struct JSONSerializeOptions: Sendable, Hashable {
    /// When `true`, emit newlines and two-space indentation.
    public var prettyPrinted: Bool

    /// When `true`, emit object keys in lexicographic order for deterministic output.
    public var sortedKeys: Bool

    /// When `true`, escape solidus `/` as `\/`. Rarely required.
    public var escapeSolidus: Bool

    /// When `true`, whole-number floats (for example `3.0`) are written without a
    /// fractional part. Defaults to `false` so ``JSONValue/float(_:)`` and
    /// ``JSONValue/integer(_:)`` round-trip with stable case tags.
    ///
    /// ``JSONValue/integer(_:)`` values are always written as integers.
    public var writeWholeFloatsAsIntegers: Bool

    /// Creates serialize options.
    ///
    /// - Parameters:
    ///   - prettyPrinted: Enable multi-line indented output.
    ///   - sortedKeys: Sort object keys lexicographically.
    ///   - escapeSolidus: Escape `/` as `\/`.
    ///   - writeWholeFloatsAsIntegers: Collapse whole floats to integer spelling.
    @inline(__always)
    public init(
        prettyPrinted: Bool = false,
        sortedKeys: Bool = false,
        escapeSolidus: Bool = false,
        writeWholeFloatsAsIntegers: Bool = false
    ) {
        self.prettyPrinted = prettyPrinted
        self.sortedKeys = sortedKeys
        self.escapeSolidus = escapeSolidus
        self.writeWholeFloatsAsIntegers = writeWholeFloatsAsIntegers
    }

    /// Compact output, unsorted keys, floats preserved.
    public static let `default` = JSONSerializeOptions()

    /// Pretty-printed output with sorted keys.
    public static let pretty = JSONSerializeOptions(prettyPrinted: true, sortedKeys: true)
}
