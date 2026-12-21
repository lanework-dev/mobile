import CryptoKit
import Foundation
import LaneworkProtocol

/// A paired phone as the mock's desktop stores it: the id and the public key.
struct RegisteredDevice: Sendable {
    let id: String
    let name: String
    let x: Data
    let y: Data

    /// RFC 7638 thumbprint (`jkt`).
    var thumbprint: String {
        let json = #"{"crv":"P-256","kty":"EC","x":"\#(Base64URL.encode(x))","y":"\#(Base64URL.encode(y))"}"#
        return Base64URL.encode(Data(SHA256.hash(data: Data(json.utf8))))
    }

    var publicKey: P256.Signing.PublicKey? {
        try? P256.Signing.PublicKey(x963Representation: Data([0x04]) + x + y)
    }
}

/// What the desktop checks on a ticket proof (`POST /v1/ticket`) and on a command proof (the
/// `proof` of a mutating request), written from `docs/pairing-and-auth.md` and not from the
/// builders in `LaneworkPairing`, so a builder bug cannot hide behind its own verifier.
/// The golden vector `command-proof-v1.json` runs through it in `MockSelfCheckTests`.
struct ProofVerifier {
    let device: RegisteredDevice
    /// Seconds an `iat` may differ from `now`. Nil skips the `iat` check (the golden vectors
    /// carry a fixed, old one).
    var maxSkew: Int? = 60
    var now: Date = Date()

    /// The `jti` of a proof that passed, so the caller can refuse a second use.
    struct Verified { let jti: String }

    func ticket(authorization: String) -> Verified? {
        let prefix = "Lanework-Proof "
        guard authorization.hasPrefix(prefix),
            let parts = Self.parts(String(authorization.dropFirst(prefix.count))),
            parts.header == ["alg": "ES256", "typ": "lw-ticket+jwt", "kid": device.id],
            Set(parts.payload.keys) == ["htm", "htu", "iat", "jti", "did", "jkt"],
            parts.payload["htm"] == .string("POST"), parts.payload["htu"] == .string("/v1/ticket"),
            common(parts.payload), signatureIsValid(parts)
        else { return nil }
        return Verified(jti: Self.string(parts.payload["jti"]) ?? "")
    }

    func command(compact: String, method: String, params: JSONValue) -> Verified? {
        guard let parts = Self.parts(compact),
            parts.header == ["alg": "ES256", "typ": "lw-command+jwt", "kid": device.id],
            Set(parts.payload.keys)
                == ["htm", "htu", "iat", "jti", "did", "jkt", "method", "cid", "ph"],
            parts.payload["htm"] == .string("WS"), parts.payload["htu"] == .string("/v1/socket"),
            parts.payload["method"] == .string(method),
            parts.payload["cid"] == params["clientId"],
            let canonical = try? params.canonicalJSON(),
            parts.payload["ph"] == .string(Base64URL.encode(Data(SHA256.hash(data: canonical)))),
            common(parts.payload), signatureIsValid(parts)
        else { return nil }
        return Verified(jti: Self.string(parts.payload["jti"]) ?? "")
    }

    // MARK: Pieces

    private struct Parts {
        let header: [String: String]
        let payload: [String: JSONValue]
        let signingInput: Data
        let signature: Data
    }

    private static func parts(_ compact: String) -> Parts? {
        let pieces = compact.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard pieces.count == 3, let headerData = Base64URL.decode(pieces[0]),
            let payloadData = Base64URL.decode(pieces[1]), let signature = Base64URL.decode(pieces[2]),
            signature.count == 64,
            let header = try? JSONDecoder().decode([String: String].self, from: headerData),
            let payload = try? JSONDecoder().decode([String: JSONValue].self, from: payloadData)
        else { return nil }
        return Parts(
            header: header, payload: payload, signingInput: Data((pieces[0] + "." + pieces[1]).utf8),
            signature: signature)
    }

    /// `iat`, `jti` shape, `did` and `jkt`, the same for both proofs.
    private func common(_ payload: [String: JSONValue]) -> Bool {
        guard case .int(let issued)? = payload["iat"],
            let jti = Self.string(payload["jti"]), jti.count == 22,
            payload["did"] == .string(device.id), payload["jkt"] == .string(device.thumbprint)
        else { return false }
        if let maxSkew { return abs(Int(now.timeIntervalSince1970) - issued) <= maxSkew }
        return true
    }

    private func signatureIsValid(_ parts: Parts) -> Bool {
        guard let key = device.publicKey,
            let signature = try? P256.Signing.ECDSASignature(rawRepresentation: parts.signature)
        else { return false }
        return key.isValidSignature(signature, for: parts.signingInput)
    }

    private static func string(_ value: JSONValue?) -> String? {
        if case .string(let text)? = value { return text }
        return nil
    }
}

extension JSONValue {
    /// Reads or sets one member of a JSON object; anything else reads as nil and ignores writes.
    subscript(key: String) -> JSONValue? {
        get {
            if case .object(let members) = self { return members[key] }
            return nil
        }
        set {
            guard case .object(var members) = self else { return }
            members[key] = newValue
            self = .object(members)
        }
    }
}
