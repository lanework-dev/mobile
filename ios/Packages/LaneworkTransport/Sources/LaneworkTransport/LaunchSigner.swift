import Foundation
import LaneworkPairing
import LaneworkProtocol
import LocalAuthentication

/// Signs ticket proofs with a key that was authorised once and kept until the app goes to the
/// background.
///
/// The Secure Enclave key asks for Face ID, Touch ID or the passcode on every signature unless
/// it is bound to an authenticated `LAContext`. `provider` returns such a key (the app builds
/// it from one `LAContext`); this actor asks it once and keeps the answer, so retries, backoff
/// attempts and endpoint fallbacks never prompt again. A cancelled prompt throws
/// ``TransportError/authenticationCancelled`` and caches nothing, so the next call asks again
/// (that is what ``LaneworkClient/resume()`` does). ``forget()`` drops the key and invalidates
/// its authorisation; the app calls it when the scene goes to the background.
///
/// It also signs command proofs (``commandProof(method:clientId:params:)``) with the same key, so a
/// send, stop, deny, question answer or revoke asks for nothing more. The one exception is
/// `permission.answer` with `allow_once` and no answers (it lets a tool run on the Mac): with a
/// ``StepUp`` it is signed with a key from a fresh check made just before the signature, and that
/// authorisation is invalidated right after.
public actor LaunchSigner {
    public typealias Provider = @Sendable () async throws -> any DeviceSigningKey

    /// A fresh authorisation for one signature.
    public struct StepUp: Sendable {
        /// Whether ``authorize`` shows a prompt (false for a software key, which has nothing to ask).
        public let willPrompt: @Sendable () -> Bool
        /// Returns a key bound to a check made now. Never a cached one.
        public let authorize: Provider

        public init(willPrompt: @escaping @Sendable () -> Bool, authorize: @escaping Provider) {
            self.willPrompt = willPrompt
            self.authorize = authorize
        }
    }

    private let deviceId: String
    private let provider: Provider
    private let stepUp: StepUp?
    private var key: (any DeviceSigningKey)?
    private var loading: Task<any DeviceSigningKey, any Error>?
    /// Bumped by ``forget()``, so a load that was in flight then is not kept.
    private var generation = 0

    public init(deviceId: String, stepUp: StepUp? = nil, provider: @escaping Provider) {
        self.deviceId = deviceId
        self.stepUp = stepUp
        self.provider = provider
    }

    /// Whether Allow once asks for Face ID (or the passcode) right before it is signed.
    public nonisolated var stepsUpAllowOnce: Bool { stepUp?.willPrompt() ?? false }

    /// The `Authorization` header value for `POST /v1/ticket`.
    public func ticketAuthorization() async throws -> String {
        let key = try await authorizedKey()
        do {
            return try await TicketProofBuilder(key: key, deviceId: deviceId).ticketAuthorization()
        } catch PairingError.signingFailed where key.protection == .secureEnclave {
            // An enclave key that cannot sign was most likely refused by the user. Ask again next time.
            drop(key)
            throw TransportError.authenticationCancelled
        }
    }

    /// The `proof` member of a mutating command's frame (contracts `CommandProof`). Signed at
    /// send time with the key already authorised: no extra prompt, except for Allow once with a
    /// ``StepUp`` (see the type's notes). A refused signature throws
    /// ``TransportError/authenticationCancelled``.
    public func commandProof(
        method: MobileMethod, clientId: String, params: JSONValue
    ) async throws -> String {
        if let stepUp, Self.isAllowOnce(method: method, params: params) {
            return try await steppedUpProof(stepUp, method: method, clientId: clientId, params: params)
        }
        let key = try await authorizedKey()
        do {
            return try await CommandProofBuilder(key: key, deviceId: deviceId)
                .jws(method: method.wire, clientId: clientId, params: params)
        } catch PairingError.signingFailed where key.protection == .secureEnclave {
            drop(key)
            throw TransportError.authenticationCancelled
        }
    }

    /// Forgets the authorised key and invalidates its authorisation, so the next call prompts again.
    public func forget() {
        key?.invalidateAuthorization()
        key = nil
        loading = nil
        generation += 1
    }

    /// `permission.answer` that allows a tool call. A question answer (it carries `answers`) and a
    /// deny are not: they stay one tap.
    static func isAllowOnce(method: MobileMethod, params: JSONValue) -> Bool {
        guard method == .permissionAnswer, case .object(let members) = params,
            members["decision"] == .string(PermissionDecision.allowOnce.rawValue)
        else { return false }
        switch members["answers"] {
        case nil, .null?: return true
        case .object(let answers)?: return answers.isEmpty
        default: return false
        }
    }

    private func steppedUpProof(
        _ stepUp: StepUp, method: MobileMethod, clientId: String, params: JSONValue
    ) async throws -> String {
        let fresh: any DeviceSigningKey
        do {
            fresh = try await stepUp.authorize()
        } catch {
            throw Self.mapped(error)
        }
        // The check covers this one signature only.
        defer { fresh.invalidateAuthorization() }
        do {
            return try await CommandProofBuilder(key: fresh, deviceId: deviceId)
                .jws(method: method.wire, clientId: clientId, params: params)
        } catch PairingError.signingFailed where fresh.protection == .secureEnclave {
            throw TransportError.authenticationCancelled
        }
    }

    private func drop(_ failed: any DeviceSigningKey) {
        failed.invalidateAuthorization()
        key = nil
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
        let started = generation
        do {
            let loaded = try await task.value
            // Forgotten while the prompt was up (the app went to the background): use it for this
            // call, which was asked for before, but do not keep it.
            guard generation == started else { return loaded }
            key = loaded
            loading = nil
            return loaded
        } catch {
            if generation == started { loading = nil }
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
