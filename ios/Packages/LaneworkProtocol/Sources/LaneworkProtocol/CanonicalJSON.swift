import Foundation

/// Why a value has no canonical form.
public enum CanonicalJSONError: Error, Equatable, Sendable {
    /// A number that is not a whole number in the safe integer range. No wire params hold one.
    case unsupportedNumber
}

extension JSONValue {
    /// The value as canonical JSON (RFC 8785, JCS): no whitespace, object members sorted by
    /// their UTF-16 code units, strings escaped as the RFC says and everything else as UTF-8.
    ///
    /// The command proof hashes `params` in this form (contracts `ticket.ts`, `ph`). Numbers
    /// are whole: wire params carry no fractions, so a fraction throws rather than guess at
    /// the ECMAScript number format.
    public func canonicalJSON() throws -> Data {
        var out = Data()
        try appendCanonical(to: &out)
        return out
    }

    private func appendCanonical(to out: inout Data) throws {
        switch self {
        case .null: out.append(contentsOf: Array("null".utf8))
        case .bool(let value): out.append(contentsOf: Array((value ? "true" : "false").utf8))
        case .int(let value): try Self.appendWhole(value, to: &out)
        case .double(let value):
            guard value.isFinite, value == value.rounded() else { throw CanonicalJSONError.unsupportedNumber }
            // Negative zero prints as "0" in ECMAScript.
            try Self.appendWhole(value == 0 ? 0 : Int(exactly: value), to: &out)
        case .string(let value): Self.appendString(value, to: &out)
        case .array(let items): try Self.appendArray(items, to: &out)
        case .object(let fields): try Self.appendObject(fields, to: &out)
        }
    }

    private static func appendArray(_ items: [JSONValue], to out: inout Data) throws {
        out.append(UInt8(ascii: "["))
        for (index, item) in items.enumerated() {
            if index > 0 { out.append(UInt8(ascii: ",")) }
            try item.appendCanonical(to: &out)
        }
        out.append(UInt8(ascii: "]"))
    }

    private static func appendObject(_ fields: [String: JSONValue], to out: inout Data) throws {
        out.append(UInt8(ascii: "{"))
        let keys = fields.keys.sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }
        for (index, key) in keys.enumerated() {
            if index > 0 { out.append(UInt8(ascii: ",")) }
            appendString(key, to: &out)
            out.append(UInt8(ascii: ":"))
            try fields[key]?.appendCanonical(to: &out)
        }
        out.append(UInt8(ascii: "}"))
    }

    private static let maxSafeInteger = 9_007_199_254_740_991

    /// Beyond 2^53 an ECMAScript number loses digits; the contracts bound every integer far below.
    private static func appendWhole(_ value: Int?, to out: inout Data) throws {
        guard let value, abs(value) <= maxSafeInteger else { throw CanonicalJSONError.unsupportedNumber }
        out.append(contentsOf: Array(String(value).utf8))
    }

    private static func appendString(_ text: String, to out: inout Data) {
        out.append(UInt8(ascii: "\""))
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out.append(contentsOf: Array(#"\""#.utf8))
            case "\\": out.append(contentsOf: Array(#"\\"#.utf8))
            case "\u{08}": out.append(contentsOf: Array(#"\b"#.utf8))
            case "\u{09}": out.append(contentsOf: Array(#"\t"#.utf8))
            case "\u{0A}": out.append(contentsOf: Array(#"\n"#.utf8))
            case "\u{0C}": out.append(contentsOf: Array(#"\f"#.utf8))
            case "\u{0D}": out.append(contentsOf: Array(#"\r"#.utf8))
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                out.append(
                    contentsOf: Array((#"\u"# + String(repeating: "0", count: 4 - hex.count) + hex).utf8))
            default:
                out.append(contentsOf: Array(String(scalar).utf8))
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}
