import Foundation
import LaneworkPairing
import LaneworkProtocol
import LocalAuthentication

/// Signs ticket proofs with a key that was authorised once for this app launch.
///
/// The Secure Enclave key asks for Face ID, Touch ID or the passcode on every signature unless
/// it is bound to an authenticated `LAContext`. `provider` returns such a key (the app builds
/// it from one `LAContext`); this actor asks it once and keeps the answer, so retries, backoff
/// attempts and endpoint fallbacks never prompt again. A cancelled prompt throws
/// ``TransportError/authenticationCancelled`` and caches nothing, so the next call asks again
/// (that is what ``LaneworkClient/resume()`` does).
///
/// It also signs command proofs (``commandProof(method:clientId:params:)``) with the same key, so a
/// send, stop, answer or revoke asks for nothing more.
public actor LaunchSigner {
    public typealias Provider = @Sendable () async throws -> any DeviceSigningKey

    private let deviceId: String
    private let provider: Provider
    private var key: (any DeviceSigningKey)?
    private var loading: Task<any DeviceSigningKey, any Error>?

    public init(deviceId: String, provider: @escaping Provider) {
        self.deviceId = deviceId
        self.provider = provider
    }

    /// The `Authorization` header value for `POST /v1/ticket`.
    public func ticketAuthorization() async throws -> String {
        let key = try await authorizedKey()
        do {
            return try await TicketProofBuilder(key: key, deviceId: deviceId).ticketAuthorization()
        } catch PairingError.signingFailed where key.protection == .secureEnclave {
            // An enclave key that cannot sign was most likely refused by the user. Ask again next time.
            self.key = nil
            throw TransportError.authenticationCancelled
        }
    }

    /// The `proof` member of a mutating command's frame (contracts `CommandProof`). Signed at
    /// send time with the key authorised at launch: no extra prompt. A refused signature throws
    /// ``TransportError/authenticationCancelled``.
    public func commandProof(
        method: MobileMethod, clientId: String, params: JSONValue
    ) async throws -> String {
        let key = try await authorizedKey()
        do {
            return try await CommandProofBuilder(key: key, deviceId: deviceId)
                .jws(method: method.wire, clientId: clientId, params: params)
        } catch PairingError.signingFailed where key.protection == .secureEnclave {
            self.key = nil
            throw TransportError.authenticationCancelled
        }
    }

    /// Forgets the authorised key, so the next call prompts again.
    public func forget() {
        key = nil
        loading = nil
    }

    private func authorizedKey() async throws -> any DeviceSigningKey {
        if let key { return key }
        let task: Task<any DeviceSigningKey, any Error>
        if let loading {
            task = loading
        } else {
            let provider = self.provider
            task = Task { try await provider() }
            loading = task
        }
        do {
            let loaded = try await task.value
            key = loaded
            loading = nil
            return loaded
        } catch {
            loading = nil
            throw Self.mapped(error)
        }
    }

    private static func mapped(_ error: any Error) -> any Error {
        let cancelCodes: [LAError.Code] = [.userCancel, .systemCancel, .appCancel]
        if let laError = error as? LAError, cancelCodes.contains(laError.code) {
            return TransportError.authenticationCancelled
        }
        return error
    }
}
