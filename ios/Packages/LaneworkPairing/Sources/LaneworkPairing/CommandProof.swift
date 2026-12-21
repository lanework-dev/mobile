import CryptoKit
import Foundation
import LaneworkProtocol

/// Builds the `proof` member of a mutating command's request frame.
///
/// Spec: `src/mobile/ticket.ts` (`CommandProofHeader`, `CommandProofPayload`) in the contracts
/// repo, tag `v0.10.1`. The proof is a compact JWS, ES256 (signature `r || s`, 64 bytes), over
/// `base64url(header) + "." + base64url(payload)` as ASCII. It signs one command: `method`, the
/// `clientId` (`cid`) and a hash of the params (`ph`), so another command cannot borrow it.
public struct CommandProofBuilder: Sendable {
    private let key: any DeviceSigningKey
    private let deviceId: String
    private let now: @Sendable () -> Date
    private let makeJTI: @Sendable () -> String

    /// - Parameters:
    ///   - deviceId: the id the desktop returned from `POST /v1/pair`. It is `kid` and `did`.
    ///   - now: the clock, injectable for tests.
    ///   - makeJTI: a fresh unique id per proof, injectable for tests. Defaults to 128 random bits.
    public init(
        key: any DeviceSigningKey, deviceId: String,
        now: @escaping @Sendable () -> Date = { Date() },
        makeJTI: @escaping @Sendable () -> String = TicketProofBuilder.randomJTI
    ) {
        self.key = key
        self.deviceId = deviceId
        self.now = now
        self.makeJTI = makeJTI
    }

    /// `ph`: base64url of the SHA-256 of `params` as canonical JSON (RFC 8785), 43 characters.
    public static func paramsHash(_ params: JSONValue) throws -> String {
        Base64URL.encode(Data(SHA256.hash(data: try params.canonicalJSON())))
    }

    /// The header JSON, exactly `{"alg":"ES256","typ":"lw-command+jwt","kid":"<deviceId>"}`.
    func headerJSON() throws -> Data {
        Data(#"{"alg":"ES256","typ":"lw-command+jwt","kid":\#(try Self.quoted(deviceId))}"#.utf8)
    }

    /// The payload JSON in the order `htm, htu, iat, jti, did, jkt, method, cid, ph`, no whitespace.
    func payloadJSON(method: String, clientId: String, paramsHash: String) throws -> Data {
        let iat = Int(now().timeIntervalSince1970)
        let members: [(String, String)] = [
            ("htm", try Self.quoted("WS")), ("htu", try Self.quoted("/v1/socket")),
            ("iat", String(iat)), ("jti", try Self.quoted(makeJTI())),
            ("did", try Self.quoted(deviceId)), ("jkt", try Self.quoted(key.publicKey.thumbprint)),
            ("method", try Self.quoted(method)), ("cid", try Self.quoted(clientId)),
            ("ph", try Self.quoted(paramsHash)),
        ]
        let body = members.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",")
        return Data("{\(body)}".utf8)
    }

    private static func quoted(_ text: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard let json = String(bytes: try encoder.encode(text), encoding: .utf8) else {
            throw PairingError.signingFailed
        }
        return json
    }

    /// The compact JWS for one command. Call it when the command is sent, never earlier: `iat`
    /// must be within 60 seconds of the desktop's clock and `jti` is single use.
    public func jws(method: String, clientId: String, params: JSONValue) async throws -> String {
        let payload = try payloadJSON(
            method: method, clientId: clientId, paramsHash: Self.paramsHash(params))
        let signingInput = Base64URL.encode(try headerJSON()) + "." + Base64URL.encode(payload)
        let signature = try await key.sign(Data(signingInput.utf8))
        return signingInput + "." + Base64URL.encode(signature)
    }
}
