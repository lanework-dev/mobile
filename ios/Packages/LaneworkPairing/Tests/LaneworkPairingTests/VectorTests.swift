import CryptoKit
import Foundation
import Testing

@testable import LaneworkPairing

/// The desktop's test vector, `fixtures/mobile/vectors/auth-v1.json` on the
/// contracts branch `feat/mobile-protocol-v1`. Public data only: the private key
/// was thrown away, so the signatures below are checked, not recomputed.
private enum Vector {
    static let x = "8utZ8sHtFasV7_F94MlUb0gIq8i_v-H2t4nhzTdvM-o"
    static let y = "ujnNZuPuT3ZhdQ_DzyStxJ5vrHAXMD2hTAD1GH1Dy7s"
    static let linkURL =
        "lanework://pair?v=1&id=ZGVmZ2hpamtsbW5vcHFycw&h=100.101.102.103&p=47610"
        + "&n=pp-mbp.tail1234.ts.net#c=ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        + "&k=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8&d=AAECAwQFBgcICQoLDA0ODw"
    static let secret = "JBSWY3DPEHPK3PXPJBSWY3DPEE"
    static let nonce = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
    static let pin = "-1y9ZOo6XrtI22pybR5gp9pwf9YRAFzFG268Nf855IE"
    static let signedHex =
        "6c772d706169722d76314a425357593344504548504b335058504a425357593344504545"
        + "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
        + "f2eb59f2c1ed15ab15eff17de0c9546f4808abc8bfbfe1f6b789e1cd376f33ea"
        + "ba39cd66e3ee4f7661750fc3cf24adc49e6fac7017303da14c00f5187d43cbbb"
    static let pairSignature =
        "d93oiU65IFJnKDuR3kVYV54sri_1seJoTQwfH4p-diekrty3WOmbJu6KFrIwhNtLoN2TdMGCprGhCIVhYP2wcA"
    static let digestHex = "a302a4db21c19ed7df3c8e0ed60c709c80f5144f82eed36ab59c8cc5388b7dfb"
    static let jkt = "qlr29G1jsYAzCHeWP8eAgUYXesv5aHv8Otn1Jl1tWUA"
    static let deviceId = "dGVzdC1kZXZpY2UtMDAwMQ"
    static let iat = 1_797_379_200
    static let jti = "AAECAwQFBgcICQoLDA0ODw"
    static let compact =
        "eyJhbGciOiJFUzI1NiIsInR5cCI6Imx3LXRpY2tldCtqd3QiLCJraWQiOiJkR1Z6ZEMxa1pYWnBZMlV0TURBd01RIn0"
        + ".eyJodG0iOiJQT1NUIiwiaHR1IjoiL3YxL3RpY2tldCIsImlhdCI6MTc5NzM3OTIwMCwianRpIjoiQUFF"
        + "Q0F3UUZCZ2NJQ1FvTERBME9EdyIsImRpZCI6ImRHVnpkQzFrWlhacFkyVXRNREF3TVEiLCJqa3QiOiJx"
        + "bHIyOUcxanNZQXpDSGVXUDhlQWdVWVhlc3Y1YUh2OE90bjFKbDF0V1VBIn0"
        + ".kATlz5Lraj13Stp3Fy_GTI1upgXBa8lYBQOiyPIwU3ozWRoNVhTFGPs8Qfx0U7TyFl-NC1I6SKr_vqd4XwLDMQ"

    static func publicKey() throws -> DevicePublicKey {
        let x = try #require(Base64URL.decode(Self.x))
        let y = try #require(Base64URL.decode(Self.y))
        return try DevicePublicKey(x963: Data([4]) + x + y)
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    static func verifies(_ signature: Data, over message: Data) throws -> Bool {
        let key = try P256.Signing.PublicKey(x963Representation: publicKey().x963)
        let parsed = try P256.Signing.ECDSASignature(rawRepresentation: signature)
        return key.isValidSignature(parsed, for: message)
    }
}

/// Answers with the vector's signature, so the JWS can be compared byte for byte.
private struct VectorKey: DeviceSigningKey {
    let publicKey: DevicePublicKey
    let signature: Data
    var protection: DeviceKeyProtection { .keychain }
    func sign(_ message: Data) async throws -> Data { signature }
}

@Suite("Desktop test vector")
struct VectorTests {
    private struct Inputs {
        let code: PairingCode
        let nonce: Data
        let key: DevicePublicKey
        let pin: SPKIPin
    }

    private func inputs() throws -> Inputs {
        Inputs(
            code: try PairingCode(Vector.secret), nonce: try #require(Base64URL.decode(Vector.nonce)),
            key: try Vector.publicKey(), pin: try SPKIPin(encoded: Vector.pin))
    }

    @Test func pairSignedDataMatchesByteForByte() throws {
        let input = try inputs()
        let (code, nonce, key) = (input.code, input.nonce, input.key)
        let message = PairProof.message(code: code, serverNonce: nonce, devicePublicKey: key)
        #expect(message.count == 132)
        #expect(Vector.hex(message) == Vector.signedHex)
    }

    @Test func theContractsQRLinkParses() throws {
        let link = try PairingLink(parsing: Vector.linkURL)
        #expect(link.codeId == "ZGVmZ2hpamtsbW5vcHFycw")
        #expect(link.desktopId == "AAECAwQFBgcICQoLDA0ODw")
        #expect(link.host == "100.101.102.103")
        #expect(link.port == 47610)
        #expect(link.name == "pp-mbp.tail1234.ts.net")
    }

    @Test func pairSignatureFromTheVectorVerifies() throws {
        let input = try inputs()
        let (code, nonce, key) = (input.code, input.nonce, input.key)
        let message = PairProof.message(code: code, serverNonce: nonce, devicePublicKey: key)
        let signature = try #require(Base64URL.decode(Vector.pairSignature))
        #expect(signature.count == 64)
        #expect(try Vector.verifies(signature, over: message))
    }

    @Test func sasMatches() throws {
        let input = try inputs()
        let (code, key, pin) = (input.code, input.key, input.pin)
        let digest = ShortAuthString.digest(code: code, devicePublicKey: key, pin: pin)
        #expect(Vector.hex(digest) == Vector.digestHex)
        #expect(ShortAuthString.derive(code: code, devicePublicKey: key, pin: pin) == "859483")
        #expect(ShortAuthString.display(code: code, devicePublicKey: key, pin: pin) == "859 483")
    }

    @Test func thumbprintMatches() throws {
        #expect(try Vector.publicKey().thumbprint == Vector.jkt)
    }

    @Test func ticketProofJWSMatchesByteForByteAndVerifies() async throws {
        let publicKey = try Vector.publicKey()
        let signature = try #require(Base64URL.decode(String(Vector.compact.split(separator: ".")[2])))
        let builder = TicketProofBuilder(
            key: VectorKey(publicKey: publicKey, signature: signature),
            deviceId: Vector.deviceId,
            now: { Date(timeIntervalSince1970: TimeInterval(Vector.iat)) },
            makeJTI: { Vector.jti })

        // Everything but the random signature is deterministic, so the whole
        // compact string equals the vector when the signature is the vector's.
        let jws = try await builder.jws()
        #expect(jws == Vector.compact)
        #expect(try await builder.ticketAuthorization() == "Lanework-Proof " + Vector.compact)

        let parts = jws.split(separator: ".").map(String.init)
        let signingInput = Data("\(parts[0]).\(parts[1])".utf8)
        #expect(try Vector.verifies(signature, over: signingInput))
    }
}
