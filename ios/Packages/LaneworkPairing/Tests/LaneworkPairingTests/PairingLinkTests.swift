import Foundation
import Testing

@testable import LaneworkPairing

@Suite("Pairing link parsing")
struct PairingLinkTests {
    @Test func parsesAFullLink() throws {
        let link = try PairingLink(parsing: Fixtures.link())
        #expect(link.host == "mac.example.ts.net")
        #expect(link.port == 38842)
        #expect(link.name == "Test Mac")
        #expect(link.codeId == Fixtures.codeId)
        #expect(link.code.rawValue == Fixtures.code)
        #expect(link.pin.bytes == Fixtures.pinBytes)
        #expect(link.desktopId == Fixtures.desktopId)
    }

    @Test func parsesFromAURLAndTrimsPastedWhitespace() throws {
        let padded = "  \n" + Fixtures.link() + " \n"
        #expect(try PairingLink(parsing: padded).port == 38842)
        let url = try #require(URL(string: Fixtures.link()))
        #expect(try PairingLink(parsing: url).desktopId == Fixtures.desktopId)
    }

    @Test func nameIsOptionalAndUnknownFieldsAreIgnored() throws {
        let text = Fixtures.link(
            query: "v=1&id=\(Fixtures.codeId)&h=10.0.0.5&p=1&x=1",
            fragment: "c=\(Fixtures.code)&k=\(Fixtures.pin)&d=\(Fixtures.desktopId)&z=9")
        let link = try PairingLink(parsing: text)
        #expect(link.name == nil)
        #expect(PinnedDesktop(link: link).name == "10.0.0.5")
    }

    @Test func codeIsCaseInsensitive() throws {
        let text = Fixtures.link(
            fragment: "c=\(Fixtures.code.lowercased())&k=\(Fixtures.pin)&d=\(Fixtures.desktopId)")
        #expect(try PairingLink(parsing: text).code.rawValue == Fixtures.code)
    }

    @Test(arguments: [
        "",
        "hello",
        "https://pair?v=1",
        "lanework://other?v=1&h=a&p=1",
        "lanework://pair/extra?v=1&h=a&p=1",
    ])
    func rejectsNonPairingLinks(text: String) {
        #expect(throws: PairingError.notAPairingLink) { try PairingLink(parsing: text) }
    }

    @Test func rejectsAWrongVersion() {
        let text = Fixtures.link(query: "v=2&id=\(Fixtures.codeId)&h=a&p=1")
        #expect(throws: PairingError.unsupportedVersion(2)) { try PairingLink(parsing: text) }
        let junk = Fixtures.link(query: "v=one&id=\(Fixtures.codeId)&h=a&p=1")
        #expect(throws: PairingError.invalidField(.version)) { try PairingLink(parsing: junk) }
    }

    @Test func reportsMissingFields() {
        struct Case {
            let query: String
            let fragment: String?
            let field: PairingLink.Field
        }
        let cases = [
            Case(query: "id=\(Fixtures.codeId)&h=a&p=1", fragment: nil, field: .version),
            Case(query: "v=1&h=a&p=1", fragment: nil, field: .codeId),
            Case(query: "v=1&id=\(Fixtures.codeId)&p=1", fragment: nil, field: .host),
            Case(query: "v=1&id=\(Fixtures.codeId)&h=a", fragment: nil, field: .port),
            Case(
                query: "v=1&id=\(Fixtures.codeId)&h=a&p=1",
                fragment: "k=\(Fixtures.pin)&d=\(Fixtures.desktopId)", field: .code),
            Case(
                query: "v=1&id=\(Fixtures.codeId)&h=a&p=1",
                fragment: "c=\(Fixtures.code)&d=\(Fixtures.desktopId)", field: .pin),
            Case(
                query: "v=1&id=\(Fixtures.codeId)&h=a&p=1", fragment: "c=\(Fixtures.code)&k=\(Fixtures.pin)",
                field: .desktopId),
        ]
        for item in cases {
            let text = Fixtures.link(query: item.query, fragment: item.fragment)
            #expect(throws: PairingError.missingField(item.field)) { try PairingLink(parsing: text) }
        }
    }

    @Test func aLinkWithoutAFragmentLacksTheCode() {
        #expect(throws: PairingError.missingField(.code)) {
            try PairingLink(parsing: "lanework://pair?v=1&id=\(Fixtures.codeId)&h=a&p=1")
        }
    }

    @Test(arguments: ["0", "70000", "-1", "abc", ""])
    func rejectsBadPorts(port: String) {
        let text = Fixtures.link(query: "v=1&id=\(Fixtures.codeId)&h=a&p=\(port)")
        #expect(throws: PairingError.self) { try PairingLink(parsing: text) }
    }

    @Test func rejectsDuplicateFields() {
        let text = Fixtures.link(query: "v=1&id=\(Fixtures.codeId)&h=a&h=b&p=1")
        #expect(throws: PairingError.duplicateField(.host)) { try PairingLink(parsing: text) }
    }

    @Test func rejectsASecretInTheQueryInsteadOfTheFragment() {
        let text =
            "lanework://pair?v=1&id=\(Fixtures.codeId)&h=a&p=1&c=\(Fixtures.code)"
            + "&k=\(Fixtures.pin)&d=\(Fixtures.desktopId)"
        #expect(throws: PairingError.missingField(.code)) { try PairingLink(parsing: text) }
    }

    @Test func descriptionNeverShowsTheSecrets() throws {
        let link = try PairingLink(parsing: Fixtures.link())
        let shown = "\(link) \(link.code) \(link.pin)" + String(reflecting: link.code)
        #expect(!shown.contains(Fixtures.code))
        #expect(!shown.contains(Fixtures.pin))
    }
}

@Suite("Malformed, tampered and expired codes")
struct CodeTests {
    @Test(arguments: [
        "SHORT",
        "ABCDEFGHIJKLMNOPQRSTUVWXY",  // 25
        "ABCDEFGHIJKLMNOPQRSTUVWXYZA",  // 27
        "ABCDEFGHIJKLMNOPQRSTUVWX01",  // 0 and 1 are not base32
        "ABCDEFGHIJKLMNOPQRSTUVWX-Z",
    ])
    func rejectsMalformedCodes(code: String) {
        let text = Fixtures.link(fragment: "c=\(code)&k=\(Fixtures.pin)&d=\(Fixtures.desktopId)")
        #expect(throws: PairingError.invalidField(.code)) { try PairingLink(parsing: text) }
    }

    @Test func tamperedFragmentFieldsAreRejected() {
        let truncatedPin = String(Fixtures.pin.dropLast(4))
        let bad: [(String, PairingLink.Field)] = [
            ("c=\(Fixtures.code)&k=\(truncatedPin)&d=\(Fixtures.desktopId)", .pin),
            ("c=\(Fixtures.code)&k=not+base64!&d=\(Fixtures.desktopId)", .pin),
            ("c=\(Fixtures.code)&k=\(Fixtures.pin)&d=a/b", .desktopId),
            ("c=\(Fixtures.code)&k=\(Fixtures.pin)&d=short", .desktopId),
            ("c=\(Fixtures.code)&k=\(Fixtures.pin)&d=\(Fixtures.desktopId)A", .desktopId),
            ("c=\(Fixtures.code)&k=\(Fixtures.pin)&d=", .desktopId),
            ("c=&k=\(Fixtures.pin)&d=\(Fixtures.desktopId)", .code),
        ]
        for (fragment, field) in bad {
            let text = Fixtures.link(fragment: fragment)
            #expect(throws: PairingError.invalidField(field)) { try PairingLink(parsing: text) }
        }
    }

    @Test(arguments: ["", "short", "ZGVmZ2hpamtsbW5vcHFycwA", "ZGVmZ2hpamtsbW5vcHF+cw"])
    func rejectsABadCodeId(codeId: String) {
        let text = Fixtures.link(query: "v=1&id=\(codeId)&h=a&p=1")
        #expect(throws: PairingError.invalidField(.codeId)) { try PairingLink(parsing: text) }
    }

    @Test func aTamperedButWellFormedPinIsCaughtByThePinCheck() throws {
        let link = try PairingLink(parsing: Fixtures.link())
        try link.pin.verify(serverSPKIHash: Fixtures.pinBytes)
        let other = Data(repeating: 0x08, count: 32)
        #expect(throws: PairingError.pinMismatch) { try link.pin.verify(serverSPKIHash: other) }
    }

    @Test func aCodeExpiresAfterFifteenMinutes() throws {
        let link = try PairingLink(parsing: Fixtures.link())
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let attempt = PairingAttempt(link: link, openedAt: start)
        try attempt.checkNotExpired(at: start.addingTimeInterval(899))
        #expect(throws: PairingError.expiredCode) {
            try attempt.checkNotExpired(at: start.addingTimeInterval(900))
        }
    }
}
