import Foundation
import Testing

@testable import LaneworkProtocol

/// The desktop's signed command-proof vector, `fixtures/mobile/vectors/command-proof-v1.json`
/// (contracts `v0.10.1`). Here: the canonical JSON of `params`, byte for byte. Vector 2 carries
/// the hard text (quote, backslash, slash, control characters, DEL, accents, CJK, emoji, U+2028).
@Suite("Command proof vector, canonical params")
struct CommandProofVectorTests {
    private struct Vector: Decodable {
        let name: String
        let params: JSONValue
        let canonical: String
    }

    private struct File: Decodable { let vectors: [Vector] }

    private func vectors() throws -> [Vector] {
        try Fixture.decode(File.self, "command-proof-v1").vectors
    }

    @Test func fileHoldsBothVectors() throws {
        #expect(try vectors().count == 2)
    }

    @Test(arguments: [0, 1])
    func canonicalParamsMatchByteForByte(index: Int) throws {
        let vector = try vectors()[index]
        let ours = try vector.params.canonicalJSON()
        #expect(Array(ours) == Array(vector.canonical.utf8), "\(vector.name)")
    }
}
