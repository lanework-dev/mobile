import CryptoKit
import Foundation
import LaneworkProtocol
import Testing

@testable import LaneworkPairing

/// The command proof layout of contracts `v0.10.1` (`src/mobile/ticket.ts`, `CommandProof`,
/// `fixtures/mobile/CommandProof.json`). Public, fake values only. The signed vector
/// (`command-proof-v1.json`) is checked in `CommandProofVectorTests`; here the claims are compared
/// with that fixture and the signature is verified with the key that made it.
@Suite("Command proof")
struct CommandProofTests {
    // Fixture `CommandProof.json`: header kid and did, iat, jti, method, cid.
    private let deviceId = "ZGVmZ2hpamtsbW5vcHFycw"
    private let jti = "AAECAwQFBgcICQoLDA0ODw"
    private let iat = 1_797_413_400
    private let clientId = "6F1C2B7E-3D4A-4E5B-9C8D-1A2B3C4D5E6F"

    // The params of `MobileEnvelope.request.json` (`sessions.send`).
    private let params: JSONValue = .object([
        "clientId": .string("6F1C2B7E-3D4A-4E5B-9C8D-1A2B3C4D5E6F"),
        "project": .string("lanework-public"),
        "conversation": .string("c8f2a4d0-1b3e-4c5d-8e7f-0a1b2c3d4e5f"),
        "text": .string("Go on."),
    ])

    private func builder(key: SoftwareDeviceKey) -> CommandProofBuilder {
        let iat = self.iat
        let jti = self.jti
        return CommandProofBuilder(
            key: key, deviceId: deviceId,
            now: { Date(timeIntervalSince1970: TimeInterval(iat)) }, makeJTI: { jti })
    }

    private func text(_ data: Data) -> String { String(bytes: data, encoding: .utf8) ?? "" }

    private struct Parts {
        let header: Data
        let payload: Data
        let signature: Data
    }

    private func parts(_ jws: String) throws -> Parts {
        let pieces = jws.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        try #require(pieces.count == 3)
        return Parts(
            header: try #require(Base64URL.decode(pieces[0])),
            payload: try #require(Base64URL.decode(pieces[1])),
            signature: try #require(Base64URL.decode(pieces[2])))
    }

    @Test func headerAndClaimsMatchTheContractsLayout() async throws {
        let key = SoftwareDeviceKey()
        let jws = try await builder(key: key).jws(method: "sessions.send", clientId: clientId, params: params)
        let parsedParts = try parts(jws)
        let (header, payload, signature) = (parsedParts.header, parsedParts.payload, parsedParts.signature)

        #expect(
            text(header)
                == #"{"alg":"ES256","typ":"lw-command+jwt","kid":"ZGVmZ2hpamtsbW5vcHFycw"}"#)

        let hash = try CommandProofBuilder.paramsHash(params)
        #expect(
            text(payload)
                == #"{"htm":"WS","htu":"/v1/socket","iat":1797413400,"jti":"AAECAwQFBgcICQoLDA0ODw","#
                + #""did":"ZGVmZ2hpamtsbW5vcHFycw","jkt":"\#(key.publicKey.thumbprint)","#
                + #""method":"sessions.send","cid":"6F1C2B7E-3D4A-4E5B-9C8D-1A2B3C4D5E6F","ph":"\#(hash)"}"#)
        #expect(key.publicKey.thumbprint.count == 43 && hash.count == 43)
        #expect(signature.count == 64)
    }

    @Test func signatureVerifiesWithThePublicKeyOverTheSigningInput() async throws {
        let key = SoftwareDeviceKey()
        let jws = try await builder(key: key).jws(method: "sessions.send", clientId: clientId, params: params)
        let signingInput = String(jws.prefix(upTo: try #require(jws.lastIndex(of: "."))))
        let signature = try parts(jws).signature

        let publicKey = try P256.Signing.PublicKey(x963Representation: key.publicKey.x963)
        let parsed = try P256.Signing.ECDSASignature(rawRepresentation: signature)
        #expect(publicKey.isValidSignature(parsed, for: Data(signingInput.utf8)))
        #expect(!publicKey.isValidSignature(parsed, for: Data((signingInput + "x").utf8)))
    }

    @Test func paramsHashIsSHA256OfCanonicalJSON() throws {
        // Members sorted by name, no whitespace.
        let canonical =
            #"{"clientId":"6F1C2B7E-3D4A-4E5B-9C8D-1A2B3C4D5E6F","#
            + #""conversation":"c8f2a4d0-1b3e-4c5d-8e7f-0a1b2c3d4e5f","#
            + #""project":"lanework-public","text":"Go on."}"#
        #expect(text(try params.canonicalJSON()) == canonical)
        #expect(
            try CommandProofBuilder.paramsHash(params)
                == Base64URL.encode(Data(SHA256.hash(data: Data(canonical.utf8)))))
    }

    @Test func eachProofGetsAFreshJTIAndIAT() async throws {
        let key = SoftwareDeviceKey()
        let counter = Counter()
        let builder = CommandProofBuilder(
            key: key, deviceId: deviceId,
            now: { Date(timeIntervalSince1970: TimeInterval(1_797_413_400 + counter.next())) },
            makeJTI: { "jti-\(counter.value)" })
        let first = try await builder.jws(method: "sessions.stop", clientId: clientId, params: params)
        let second = try await builder.jws(method: "sessions.stop", clientId: clientId, params: params)
        #expect(first != second)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}
