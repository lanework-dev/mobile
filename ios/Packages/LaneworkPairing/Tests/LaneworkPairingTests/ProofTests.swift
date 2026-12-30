import CryptoKit
import Foundation
import Testing

@testable import LaneworkPairing

private func verifies(_ signature: Data, over message: Data, key: DevicePublicKey) throws -> Bool {
    let publicKey = try P256.Signing.PublicKey(x963Representation: key.x963)
    let parsed = try P256.Signing.ECDSASignature(rawRepresentation: signature)
    return publicKey.isValidSignature(parsed, for: message)
}

@Suite("Proofs")
struct ProofTests {
    private let code = try? PairingCode(Fixtures.code)

    @Test func pairProofSignsLabelCodeNonceAndCoordinates() async throws {
        let key = SoftwareDeviceKey()
        let code = try #require(code)
        let nonce = Data(repeating: 3, count: 32)
        let signature = try await PairProof.signature(code: code, serverNonce: nonce, key: key)
        #expect(signature.count == 64)

        let message = PairProof.message(code: code, serverNonce: nonce, devicePublicKey: key.publicKey)
        #expect(message.count == 132)
        #expect(message.prefix(10) == Data("lw-pair-v1".utf8))
        #expect(message.dropFirst(10).prefix(26) == Data(Fixtures.code.utf8))
        #expect(message.suffix(64) == key.publicKey.x963.dropFirst())
        #expect(try verifies(signature, over: message, key: key.publicKey))

        let otherNonce = PairProof.message(
            code: code, serverNonce: Data(repeating: 4, count: 32), devicePublicKey: key.publicKey)
        #expect(try !verifies(signature, over: otherNonce, key: key.publicKey))
    }

    @Test func encodedSignatureIsBase64URLOf64Bytes() async throws {
        let key = SoftwareDeviceKey()
        let text = try await PairProof.encodedSignature(
            code: try #require(code), serverNonce: Data(repeating: 1, count: 32), key: key)
        #expect(text.count == 86)
        #expect(Base64URL.decode(text)?.count == 64)
    }

    @Test func publicKeyJWK() throws {
        let key = SoftwareDeviceKey()
        let jwk = key.publicKey.jwk
        #expect(jwk.kty == "EC" && jwk.crv == "P-256")
        let x = try #require(Base64URL.decode(jwk.x))
        let y = try #require(Base64URL.decode(jwk.y))
        #expect(Data([4]) + x + y == key.publicKey.x963)
        #expect(key.publicKey.thumbprint.count == 43)
        #expect(throws: PairingError.keyUnavailable) { try DevicePublicKey(x963: Data([4, 1, 2])) }
    }

    @Test func pairingCodeUppercasesTypedInput() throws {
        let typed = try PairingCode("  jbswy3dpehpk3pxpjbswy3dpee\n")
        #expect(typed.rawValue == "JBSWY3DPEHPK3PXPJBSWY3DPEE")
        #expect(throws: PairingError.invalidField(.code)) { try PairingCode("JBSWY3DPEHPK3PXPJBSWY3DPE") }
        #expect(throws: PairingError.invalidField(.code)) { try PairingCode("JBSWY3DPEHPK3PXPJBSWY3DPE1") }
    }

    @Test func sasIsSixDigitsAndStable() throws {
        let key = SoftwareDeviceKey()
        let code = try #require(code)
        let pin = try SPKIPin(bytes: Fixtures.pinBytes)
        let first = ShortAuthString.derive(code: code, devicePublicKey: key.publicKey, pin: pin)
        let second = ShortAuthString.derive(code: code, devicePublicKey: key.publicKey, pin: pin)
        #expect(first == second)
        #expect(first.count == 6 && first.allSatisfy(\.isNumber))
        let shown = ShortAuthString.display(code: code, devicePublicKey: key.publicKey, pin: pin)
        #expect(shown.count == 7 && shown.dropFirst(3).first == " ")

        let samples = (0..<20).map { _ in
            ShortAuthString.derive(code: code, devicePublicKey: SoftwareDeviceKey().publicKey, pin: pin)
        }
        #expect(Set(samples).count > 1)
    }

    @Test func sasZeroPads() {
        #expect(ShortAuthString.digits(fromDigest: Data([0, 0, 0, 7])) == "000007")
        #expect(ShortAuthString.grouped("000007") == "000 007")
    }

    @Test func ticketProofHasTheRightShapeAndSignature() async throws {
        let key = SoftwareDeviceKey()
        let builder = TicketProofBuilder(
            key: key, deviceId: "dev-1",
            now: { Date(timeIntervalSince1970: 1_800_000_123.9) }, makeJTI: { "jti-1" })
        let header = try await builder.ticketAuthorization()
        #expect(header.hasPrefix("Lanework-Proof "))

        let jws = String(header.dropFirst("Lanework-Proof ".count))
        let parts = jws.split(separator: ".").map(String.init)
        #expect(parts.count == 3)

        let head = try #require(Base64URL.decode(parts[0]))
        #expect(
            String(bytes: head, encoding: .utf8)
                == #"{"alg":"ES256","typ":"lw-ticket+jwt","kid":"dev-1"}"#)
        let payload = try #require(Base64URL.decode(parts[1]))
        let jkt = key.publicKey.thumbprint
        #expect(
            String(bytes: payload, encoding: .utf8)
                == #"{"htm":"POST","htu":"/v1/ticket","iat":1800000123,"jti":"jti-1","#
                + #""did":"dev-1","jkt":"\#(jkt)"}"#)

        let signature = try #require(Base64URL.decode(parts[2]))
        #expect(signature.count == 64)
        let signingInput = Data("\(parts[0]).\(parts[1])".utf8)
        #expect(try verifies(signature, over: signingInput, key: key.publicKey))
        #expect(try !verifies(signature, over: Data("x".utf8), key: key.publicKey))
    }

    @Test func eachProofGetsAFreshJTIByDefault() {
        let builder = TicketProofBuilder(key: SoftwareDeviceKey(), deviceId: "dev-1")
        let first = builder.claims()
        let second = builder.claims()
        #expect(first.jti != second.jti)
        #expect(first.htm == "POST" && first.htu == "/v1/ticket")
        #expect(first.jti.count == 22)
        #expect(Base64URL.decode(first.jti)?.count == 16)
    }
}

@Suite("Stores")
struct StoreTests {
    @Test func inMemoryKeyStoreCreatesReusesAndDeletes() async throws {
        let store = InMemoryDeviceKeyStore()
        #expect(try await store.existingKey() == nil)
        let created = try await store.loadOrCreateKey()
        let again = try await store.loadOrCreateKey()
        #expect(created.publicKey == again.publicKey)
        try await store.deleteKey()
        #expect(try await store.existingKey() == nil)
    }

    @Test func pinnedDesktopStoreRoundTrips() async throws {
        let link = try PairingLink(parsing: Fixtures.link())
        let desktop = PinnedDesktop(link: link)
        let store = InMemoryPinnedDesktopStore()
        await store.save(desktop)
        #expect(await store.desktop(id: Fixtures.desktopId) == desktop)
        #expect(await store.all() == [desktop])
        await store.remove(id: Fixtures.desktopId)
        #expect(await store.desktop(id: Fixtures.desktopId) == nil)
    }

    @Test func pinnedDesktopEncodesThePinAsText() throws {
        let desktop = PinnedDesktop(link: try PairingLink(parsing: Fixtures.link()))
        let data = try JSONEncoder().encode(desktop)
        #expect(try JSONDecoder().decode(PinnedDesktop.self, from: data) == desktop)
    }
}
