import CryptoKit
import Foundation
import LaneworkProtocol
import Testing

@testable import LaneworkPairing

/// The desktop's signed command-proof vector, `fixtures/mobile/vectors/command-proof-v1.json`
/// (contracts `v0.10.1`), copied into the test bundle. It holds a published TEST key. Vector 2
/// carries the hard text (quote, backslash, slash, control characters, DEL, accents, CJK, emoji,
/// U+2028), so a byte that differs here is an escape bug on the Swift side.
private struct VectorKey: Decodable {
    let x: String
    let y: String
    let scalar: String

    private enum CodingKeys: String, CodingKey {
        case x, y
        case scalar = "d"
    }
}

private struct VectorCase: Decodable {
    let name: String
    let method: String
    let params: JSONValue
    let canonical: String
    let paramsHash: String
    let payload: JSONValue
    let headerJson: String
    let payloadJson: String
    let signingInput: String
    let signature: String
    let compact: String

    private enum CodingKeys: String, CodingKey {
        case name, method, params, canonical, payload, headerJson, payloadJson
        case signingInput, signature, compact
        case paramsHash = "ph"
    }
}

private struct VectorFile: Decodable {
    let key: VectorKey
    let jkt: String
    let deviceId: String
    let vectors: [VectorCase]
}

@Suite("Command proof vector")
struct CommandProofVectorTests {
    private func file() throws -> VectorFile {
        let url = try #require(
            Bundle.module.url(
                forResource: "command-proof-v1", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(VectorFile.self, from: Data(contentsOf: url))
    }

    private func publicKey(_ file: VectorFile) throws -> DevicePublicKey {
        let x = try #require(Base64URL.decode(file.key.x))
        let y = try #require(Base64URL.decode(file.key.y))
        return try DevicePublicKey(x963: Data([4]) + x + y)
    }

    private func verifies(
        _ signature: Data, over message: Data, key: DevicePublicKey
    ) throws -> Bool {
        let publicKey = try P256.Signing.PublicKey(x963Representation: key.x963)
        let parsed = try P256.Signing.ECDSASignature(rawRepresentation: signature)
        return publicKey.isValidSignature(parsed, for: message)
    }

    private func claim(_ payload: JSONValue, _ name: String) -> JSONValue? {
        guard case .object(let fields) = payload else { return nil }
        return fields[name]
    }

    @Test func thumbprintMatchesTheVector() throws {
        let file = try file()
        #expect(try publicKey(file).thumbprint == file.jkt)
    }

    @Test(arguments: [0, 1])
    func canonicalParamsAndHashMatchByteForByte(index: Int) throws {
        let vector = try file().vectors[index]
        #expect(Array(try vector.params.canonicalJSON()) == Array(vector.canonical.utf8))
        #expect(try CommandProofBuilder.paramsHash(vector.params) == vector.paramsHash)
    }

    @Test(arguments: [0, 1])
    func headerPayloadAndSigningInputMatchByteForByte(index: Int) async throws {
        let file = try file()
        let vector = file.vectors[index]
        let iat = try #require(claim(vector.payload, "iat"))
        let jti = try #require(claim(vector.payload, "jti"))
        guard case .int(let seconds) = iat, case .string(let jtiText) = jti else {
            Issue.record("iat or jti has the wrong type")
            return
        }
        let key = SoftwareDeviceKey(privateKey: try testKey(file))
        let builder = CommandProofBuilder(
            key: key, deviceId: file.deviceId,
            now: { Date(timeIntervalSince1970: TimeInterval(seconds)) }, makeJTI: { jtiText })
        let clientId = try #require(claim(vector.params, "clientId"))
        guard case .string(let cid) = clientId else {
            Issue.record("clientId is not a string")
            return
        }

        let header = try builder.headerJSON()
        let payload = try builder.payloadJSON(
            method: vector.method, clientId: cid, paramsHash: vector.paramsHash)
        #expect(Array(header) == Array(vector.headerJson.utf8))
        #expect(Array(payload) == Array(vector.payloadJson.utf8))

        let signingInput = Base64URL.encode(header) + "." + Base64URL.encode(payload)
        #expect(Array(signingInput.utf8) == Array(vector.signingInput.utf8))
        #expect(vector.compact == vector.signingInput + "." + vector.signature)
    }

    @Test(arguments: [0, 1])
    func theVectorSignatureVerifies(index: Int) throws {
        let file = try file()
        let vector = file.vectors[index]
        let signature = try #require(Base64URL.decode(vector.signature))
        #expect(signature.count == 64)
        #expect(
            try verifies(signature, over: Data(vector.signingInput.utf8), key: try publicKey(file)))
        // A flipped byte in the signing input must not verify.
        var tampered = Data(vector.signingInput.utf8)
        tampered[0] ^= 0x01
        #expect(try !verifies(signature, over: tampered, key: try publicKey(file)))
    }

    @Test(arguments: [0, 1])
    func signingWithTheTestKeyProducesAProofThatVerifies(index: Int) async throws {
        let file = try file()
        let vector = file.vectors[index]
        guard case .int(let seconds) = try #require(claim(vector.payload, "iat")),
            case .string(let jtiText) = try #require(claim(vector.payload, "jti")),
            case .string(let cid) = try #require(claim(vector.params, "clientId"))
        else {
            Issue.record("claims have the wrong type")
            return
        }
        let builder = CommandProofBuilder(
            key: SoftwareDeviceKey(privateKey: try testKey(file)), deviceId: file.deviceId,
            now: { Date(timeIntervalSince1970: TimeInterval(seconds)) }, makeJTI: { jtiText })

        // ES256 is randomised, so the signature differs; everything before it must not.
        let jws = try await builder.jws(method: vector.method, clientId: cid, params: vector.params)
        let pieces = jws.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        try #require(pieces.count == 3)
        #expect(pieces[0] + "." + pieces[1] == vector.signingInput)
        let signature = try #require(Base64URL.decode(pieces[2]))
        #expect(
            try verifies(signature, over: Data(vector.signingInput.utf8), key: try publicKey(file)))
    }

    private func testKey(_ file: VectorFile) throws -> P256.Signing.PrivateKey {
        let scalar = try #require(Base64URL.decode(file.key.scalar))
        return try P256.Signing.PrivateKey(rawRepresentation: scalar)
    }
}
