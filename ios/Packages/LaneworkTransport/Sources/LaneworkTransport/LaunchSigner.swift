import Foundation
import LaneworkPairing
import LaneworkProtocol
import LocalAuthentication

/// What a step-up check is for, so the prompt can say so.
public enum StepUpReason: Sendable { case allowOnce, unpair }

/// Signs ticket proofs and command proofs with the device key, which needs no Face ID: connecting
/// never prompts.
///
/// `provider` returns the key (once; this actor keeps it so retries, backoff attempts and endpoint
/// fallbacks do not reload it). A failed load throws, and nothing is kept, so the next call tries
/// again. ``forget()`` drops the kept key; the app calls it when the scene goes to the background.
///
/// Two commands ask the person: `permission.answer` with `allow_once` and no answers (it lets a tool
/// run on the Mac) and `device.revoke` (Unpair). With a ``StepUp`` the app's own Face ID (or passcode)
/// check runs right before the proof is signed, every time, and a refused check signs and sends nothing.
public actor LaunchSigner {
    public typealias Provider = @Sendable () async throws -> any DeviceSigningKey

    /// The app's own check before a sensitive command is signed.
    public struct StepUp: Sendable {

        /// Whether ``confirm`` shows a prompt (false when the phone has nothing to ask with).
        public let willPrompt: @Sendable () -> Bool
        /// Asks the person (Face ID, Touch ID or the passcode) and returns when they passed. Throws
        /// when they did not (an `LAError` for a cancel). Never cached: it runs for each command.
        public let confirm: @Sendable (StepUpReason) async throws -> Void

        public init(
            willPrompt: @escaping @Sendable () -> Bool,
            confirm: @escaping @Sendable (StepUpReason) async throws -> Void
        ) {
            self.willPrompt = willPrompt
            self.confirm = confirm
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

    /// Whether Allow once and Unpair ask for Face ID (or the passcode) right before they are signed.
    public nonisolated var stepsUpAllowOnce: Bool { stepUp?.willPrompt() ?? false }

    /// The `Authorization` header value for `POST /v1/ticket`.
    public func ticketAuthorization() async throws -> String {
        let key = try await authorizedKey()
        do {
            return try await TicketProofBuilder(key: key, deviceId: deviceId).ticketAuthorization()
        } catch PairingError.signingFailed where key.protection == .secureEnclave {
            // An enclave key that cannot sign (the phone was locked): load it again next time.
            self.key = nil
            throw TransportError.authenticationCancelled
        }
    }

    /// The `proof` member of a mutating command's frame (contracts `CommandProof`). Signed at
    /// send time: no prompt, except for Allow once and Unpair with a ``StepUp`` (see the type's
    /// notes). A refused check or a signature that fails throws
    /// ``TransportError/authenticationCancelled``.
    public func commandProof(
        method: MobileMethod, clientId: String, params: JSONValue
    ) async throws -> String {
        if let stepUp, Self.requiresStepUp(method: method, params: params) {
            return try await steppedUpProof(stepUp, method: method, clientId: clientId, params: params)
        }
        let key = try await authorizedKey()
        do {
            return try await CommandProofBuilder(key: key, deviceId: deviceId)
                .jws(method: method.wire, clientId: clientId, params: params)
        } catch PairingError.signingFailed where key.protection == .secureEnclave {
            self.key = nil
            throw TransportError.authenticationCancelled
        }
    }

    /// Forgets the kept key, so the next call loads it again.
    public func forget() {
        key = nil
        loading = nil
        generation += 1
    }

    /// The commands that ask the person before they are signed: Allow once and `device.revoke`.
    static func requiresStepUp(method: MobileMethod, params: JSONValue) -> Bool {
        method == .deviceRevoke || isAllowOnce(method: method, params: params)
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
        do {
            try await stepUp.confirm(method == .deviceRevoke ? .unpair : .allowOnce)
        } catch {
            throw Self.mapped(error)
        }
        let key = try await authorizedKey()
        do {
            return try await CommandProofBuilder(key: key, deviceId: deviceId)
                .jws(method: method.wire, clientId: clientId, params: params)
        } catch PairingError.signingFailed where key.protection == .secureEnclave {
            self.key = nil
            throw TransportError.authenticationCancelled
        }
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
