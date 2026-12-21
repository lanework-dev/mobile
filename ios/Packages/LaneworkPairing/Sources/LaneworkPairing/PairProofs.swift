import CryptoKit
import Foundation

/// The proof of possession sent to `POST /v1/pair`.
///
/// Spec: `src/mobile/pairing.ts` (`PAIR_PROOF_LAYOUT`) in the contracts repo,
/// vector in `fixtures/mobile/vectors/auth-v1.json`, `pairing`.
public enum PairProof {
    /// The domain label, 10 ASCII bytes, so the signature cannot pass as another proof.
    public static let label = "lw-pair-v1"

    /// The bytes that are signed, 132 in all, plain concatenation with no
    /// separator and no length prefix:
    ///
    /// - `"lw-pair-v1"`: 10 bytes ASCII;
    /// - the code: 26 bytes ASCII, upper case;
    /// - the nonce: 32 raw bytes (`PublicHello.nonce` of `GET /v1/hello`, base64url-decoded);
    /// - `x` then `y`: 32 bytes each (the X9.63 point without its leading `0x04`).
    public static func message(
        code: PairingCode, serverNonce: Data, devicePublicKey: DevicePublicKey
    ) -> Data {
        Data(label.utf8) + Data(code.rawValue.utf8) + serverNonce + devicePublicKey.coordinates
    }

    /// ES256 over `message`, in the JOSE form `r || s` (64 bytes, never DER).
    public static func signature(
        code: PairingCode, serverNonce: Data, key: any DeviceSigningKey
    ) async throws -> Data {
        try await key.sign(message(code: code, serverNonce: serverNonce, devicePublicKey: key.publicKey))
    }

    /// Like ``encodedSignature(code:serverNonce:key:)``, with the nonce as the desktop sent it
    /// (`PublicHello.nonce`, base64url text). Throws when it is not 32 bytes of base64url.
    public static func encodedSignature(
        code: PairingCode, serverNonceText: String, key: any DeviceSigningKey
    ) async throws -> String {
        guard let nonce = Base64URL.decode(serverNonceText), nonce.count == 32 else {
            throw PairingError.invalidField(.code)
        }
        return try await encodedSignature(code: code, serverNonce: nonce, key: key)
    }

    /// The same signature as unpadded base64url (86 characters), for the JSON body.
    public static func encodedSignature(
        code: PairingCode, serverNonce: Data, key: any DeviceSigningKey
    ) async throws -> String {
        Base64URL.encode(try await signature(code: code, serverNonce: serverNonce, key: key))
    }
}

/// The 6-digit short authentication string both screens show.
///
/// Spec: `src/mobile/pairing.ts` (`SAS_LAYOUT`), vector in
/// `fixtures/mobile/vectors/auth-v1.json`, `sas`.
public enum ShortAuthString {
    /// The domain label, 9 ASCII bytes.
    public static let label = "lw-sas-v1"
    public static let digitCount = 6

    /// `SHA-256("lw-sas-v1" || code || x || y || pin)`: 9 bytes ASCII, 26 bytes
    /// ASCII, 32, 32, and the 32 raw bytes of the pin (not its base64url text).
    public static func digest(
        code: PairingCode, devicePublicKey: DevicePublicKey, pin: SPKIPin
    ) -> Data {
        let input =
            Data(label.utf8) + Data(code.rawValue.utf8) + devicePublicKey.coordinates + pin.bytes
        return Data(SHA256.hash(data: input))
    }

    /// The first 4 digest bytes as a big-endian `UInt32`, modulo 1 000 000,
    /// zero-padded to 6 digits, without the space.
    public static func derive(
        code: PairingCode, devicePublicKey: DevicePublicKey, pin: SPKIPin
    ) -> String {
        digits(
            fromDigest: digest(code: code, devicePublicKey: devicePublicKey, pin: pin))
    }

    /// Shown to the user as `123 456`.
    public static func display(
        code: PairingCode, devicePublicKey: DevicePublicKey, pin: SPKIPin
    ) -> String {
        grouped(derive(code: code, devicePublicKey: devicePublicKey, pin: pin))
    }

    static func digits(fromDigest digest: Data) -> String {
        let number = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let text = String(number % 1_000_000)
        return String(repeating: "0", count: digitCount - text.count) + text
    }

    static func grouped(_ digits: String) -> String {
        digits.prefix(3) + " " + digits.dropFirst(3)
    }
}

/// Builds the `Authorization: Lanework-Proof <JWS>` header that mints a ticket.
///
/// Spec: `src/mobile/ticket.ts` (`TicketProofHeader`, `TicketProofPayload`),
/// vector in `fixtures/mobile/vectors/auth-v1.json`, `ticketProof`.
public struct TicketProofBuilder: Sendable {
    /// The six payload members, and no others: the desktop refuses unknown ones.
    public struct Claims: Equatable, Sendable {
        public let htm: String
        public let htu: String
        public let iat: Int
        public let jti: String
        public let did: String
        public let jkt: String
    }

    private let key: any DeviceSigningKey
    private let deviceId: String
    private let now: @Sendable () -> Date
    private let makeJTI: @Sendable () -> String

    /// - Parameters:
    ///   - deviceId: the id the desktop returned from `POST /v1/pair`. It is `kid` and `did`.
    ///   - now: the clock, injectable for tests.
    ///   - makeJTI: a fresh unique id per proof, injectable for tests. Defaults to 128 random bits.
    public init(
        key: any DeviceSigningKey,
        deviceId: String,
        now: @escaping @Sendable () -> Date = { Date() },
        makeJTI: @escaping @Sendable () -> String = TicketProofBuilder.randomJTI
    ) {
        self.key = key
        self.deviceId = deviceId
        self.now = now
        self.makeJTI = makeJTI
    }

    /// 128 random bits as base64url (22 characters).
    public static func randomJTI() -> String {
        Base64URL.encode(SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) })
    }

    /// The claims for one call. `iat` is whole seconds since the epoch.
    public func claims(method: String = "POST", path: String = "/v1/ticket") -> Claims {
        Claims(
            htm: method.uppercased(), htu: path, iat: Int(now().timeIntervalSince1970),
            jti: makeJTI(), did: deviceId, jkt: key.publicKey.thumbprint)
    }

    /// The header JSON, exactly `{"alg":"ES256","typ":"lw-ticket+jwt","kid":"<deviceId>"}`.
    func headerJSON() throws -> Data {
        Data(
            """
            {"alg":"ES256","typ":"lw-ticket+jwt","kid":\(try Self.quoted(deviceId))}
            """.utf8)
    }

    /// The payload JSON in the order `htm, htu, iat, jti, did, jkt`, no whitespace.
    func payloadJSON(_ claims: Claims) throws -> Data {
        Data(
            """
            {"htm":\(try Self.quoted(claims.htm)),"htu":\(try Self.quoted(claims.htu)),\
            "iat":\(claims.iat),"jti":\(try Self.quoted(claims.jti)),\
            "did":\(try Self.quoted(claims.did)),"jkt":\(try Self.quoted(claims.jkt))}
            """.utf8)
    }

    private static func quoted(_ text: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard let json = String(bytes: try encoder.encode(text), encoding: .utf8) else {
            throw PairingError.signingFailed
        }
        return json
    }

    /// The compact JWS: `header.payload.signature`, each part base64url. The
    /// signature is ES256 over the first two parts with the dot, as ASCII, in
    /// the JOSE form `r || s` (64 bytes).
    public func jws() async throws -> String {
        let payload = try payloadJSON(claims())
        let signingInput = Base64URL.encode(try headerJSON()) + "." + Base64URL.encode(payload)
        let signature = try await key.sign(Data(signingInput.utf8))
        return signingInput + "." + Base64URL.encode(signature)
    }

    /// The full header value for `POST /v1/ticket` (sent with an empty body).
    public func ticketAuthorization() async throws -> String {
        "Lanework-Proof " + (try await jws())
    }
}
