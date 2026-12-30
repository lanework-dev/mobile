/// A string enum that never fails to decode: a value this build does not know
/// becomes `.unknown(raw)`, so an older phone and a newer desktop (or the
/// reverse) degrade instead of failing.
public protocol WireEnum: Codable, Hashable, Sendable {
    /// Every known case, without `.unknown`.
    static var known: [Self] { get }
    /// The case for a string this build does not know.
    static func unknown(_ raw: String) -> Self
    /// The string as it travels.
    var wire: String { get }
}

extension WireEnum {
    /// Maps a wire string to its case, or to `.unknown`.
    public init(wire: String) {
        self = Self.known.first { $0.wire == wire } ?? Self.unknown(wire)
    }

    /// Decodes a string; an unknown one becomes `.unknown`.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self.init(wire: raw)
    }

    /// Encodes the wire string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wire)
    }
}
