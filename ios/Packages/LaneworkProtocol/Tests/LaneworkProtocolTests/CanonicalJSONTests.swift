import Foundation
import Testing

@testable import LaneworkProtocol

@Suite("Canonical JSON (RFC 8785)")
struct CanonicalJSONTests {
    private func text(_ value: JSONValue) throws -> String {
        String(bytes: try value.canonicalJSON(), encoding: .utf8) ?? ""
    }

    @Test func sortsMembersAndDropsWhitespace() throws {
        let value: JSONValue = .object([
            "b": .array([.int(1), .bool(true), .null]), "a": .object(["z": .int(0), "y": .string("x")]),
        ])
        #expect(try text(value) == #"{"a":{"y":"x","z":0},"b":[1,true,null]}"#)
    }

    @Test func sortsKeysByUTF16CodeUnits() throws {
        // U+1F600 is the surrogate pair D83D DE00, so it sorts before U+FF5E (a single unit FF5E).
        let value: JSONValue = .object(["\u{FF5E}": .int(1), "\u{1F600}": .int(2), "a": .int(3)])
        #expect(try text(value) == "{\"a\":3,\"\u{1F600}\":2,\"\u{FF5E}\":1}")
    }

    @Test func escapesOnlyWhatTheRFCSays() throws {
        let value: JSONValue = .string("q\"b\\s/ \u{08}\t\n\u{0C}\r\u{01}\u{1F}é\u{7F}")
        #expect(try text(value) == "\"q\\\"b\\\\s/ \\b\\t\\n\\f\\r\\u0001\\u001fé\u{7F}\"")
    }

    @Test func wholeNumbersPrintWithoutFraction() throws {
        #expect(try text(.array([.int(-5), .double(3), .double(-0.0)])) == "[-5,3,0]")
    }

    @Test func fractionsAreRefused() {
        #expect(throws: CanonicalJSONError.unsupportedNumber) { try JSONValue.double(1.5).canonicalJSON() }
        #expect(throws: CanonicalJSONError.unsupportedNumber) { try JSONValue.double(.nan).canonicalJSON() }
    }
}
