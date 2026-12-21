import Foundation
import LaneworkPairing
import LaneworkProtocol
import LocalAuthentication
import Synchronization
import Testing

@testable import LaneworkTransport

// Fake values only: software keys, no real prompt.

/// A software key that counts how often its authorisation was invalidated.
private final class TrackedKey: DeviceSigningKey, Sendable {
    private let key = SoftwareDeviceKey()
    private let invalidations = Mutex(0)

    var invalidated: Int { invalidations.withLock { $0 } }
    var protection: DeviceKeyProtection { .keychain }
    var publicKey: DevicePublicKey { key.publicKey }
    func sign(_ message: Data) async throws -> Data { try await key.sign(message) }
    func invalidateAuthorization() { invalidations.withLock { $0 += 1 } }
}

/// Counts the checks a provider shows and hands out tracked keys.
private final class Checks: Sendable {
    private struct State {
        var shown = 0
        var keys: [TrackedKey] = []
        var refuse = false
    }

    private let state = Mutex(State())

    var shown: Int { state.withLock { $0.shown } }
    var keys: [TrackedKey] { state.withLock { $0.keys } }
    func refuseNext() { state.withLock { $0.refuse = true } }

    func ask() throws -> any DeviceSigningKey {
        try state.withLock { state in
            state.shown += 1
            if state.refuse {
                state.refuse = false
                throw LAError(.userCancel)
            }
            let key = TrackedKey()
            state.keys.append(key)
            return key
        }
    }
}

private func answer(_ decision: PermissionDecision, answers: [String: String]? = nil) throws -> JSONValue {
    let request = PermissionAnswerRequest(
        clientId: "cid", project: "p", conversation: "c", requestId: "r", decision: decision,
        answers: answers)
    return try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(request))
}

@Suite("Bounded authorisation: forget")
struct LaunchSignerForgetTests {
    @Test func forgetInvalidatesTheKeyAndTheNextCallAsksAgain() async throws {
        let checks = Checks()
        let signer = LaunchSigner(deviceId: "dev") { try checks.ask() }
        _ = try await signer.ticketAuthorization()
        _ = try await signer.commandProof(method: .sessionsStop, clientId: "c", params: .object([:]))
        #expect(checks.shown == 1)
        await signer.forget()
        #expect(checks.keys.first?.invalidated == 1)
        _ = try await signer.ticketAuthorization()
        #expect(checks.shown == 2)
    }

    @Test func forgetBeforeAnyKeyIsHarmless() async throws {
        let checks = Checks()
        let signer = LaunchSigner(deviceId: "dev") { try checks.ask() }
        await signer.forget()
        _ = try await signer.ticketAuthorization()
        #expect(checks.shown == 1)
    }

    @Test func aKeyLoadedWhileForgettingIsNotKept() async throws {
        let checks = Checks()
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let (started, didStart) = AsyncStream.makeStream(of: Void.self)
        let signer = LaunchSigner(deviceId: "dev") {
            didStart.yield()
            for await _ in gate { break }
            return try checks.ask()
        }
        let first = Task { try await signer.ticketAuthorization() }
        // The load started; forget while it waits (the app went to the background).
        for await _ in started { break }
        await signer.forget()
        open.yield()
        _ = try await first.value
        open.finish()
        _ = try await signer.ticketAuthorization()
        #expect(checks.shown == 2)
    }
}

@Suite("Bounded authorisation: LaunchKey")
struct LaunchKeyTests {
    @Test func signersShareOneCheckUntilForget() async throws {
        let checks = Checks()
        let launchKey = LaunchKey { try checks.ask() }
        let first = launchKey.signer(deviceId: "a")
        let second = launchKey.signer(deviceId: "b")
        _ = try await first.ticketAuthorization()
        _ = try await second.ticketAuthorization()
        #expect(checks.shown == 1)
        #expect(await launchKey.isAuthorized)

        await launchKey.forget()
        #expect(await !launchKey.isAuthorized)
        #expect(checks.keys.first?.invalidated ?? 0 >= 1)
        // Both signers forgot their copy: the next proof of either asks once more.
        _ = try await first.commandProof(method: .sessionsStop, clientId: "c", params: .object([:]))
        _ = try await second.commandProof(method: .sessionsStop, clientId: "c", params: .object([:]))
        #expect(checks.shown == 2)
    }

    @Test func aRegisteredSignerIsForgottenToo() async throws {
        let checks = Checks()
        let launchKey = LaunchKey { try checks.ask() }
        let own = Checks()
        let signer = LaunchSigner(deviceId: "x") { try own.ask() }
        launchKey.register(signer)
        _ = try await signer.ticketAuthorization()
        await launchKey.forget()
        _ = try await signer.ticketAuthorization()
        #expect(own.shown == 2)
    }

    @Test func aCancelledCheckCachesNothing() async throws {
        let checks = Checks()
        checks.refuseNext()
        let launchKey = LaunchKey { try checks.ask() }
        let signer = launchKey.signer(deviceId: "a")
        await #expect(throws: TransportError.authenticationCancelled) {
            _ = try await signer.ticketAuthorization()
        }
        #expect(await !launchKey.isAuthorized)
        _ = try await signer.ticketAuthorization()
        #expect(checks.shown == 2)
    }
}

@Suite("Bounded authorisation: Allow once steps up")
struct AllowOnceStepUpTests {
    private func signer(_ launch: Checks, _ stepUp: Checks, willPrompt: Bool = true) -> LaunchSigner {
        LaunchSigner(
            deviceId: "dev",
            stepUp: LaunchSigner.StepUp(willPrompt: { willPrompt }, authorize: { try stepUp.ask() })
        ) { try launch.ask() }
    }

    @Test func allowOnceAsksAFreshCheckEveryTimeAndEndsIt() async throws {
        let (launch, fresh) = (Checks(), Checks())
        let signer = signer(launch, fresh)
        _ = try await signer.ticketAuthorization()
        let params = try answer(.allowOnce)
        _ = try await signer.commandProof(method: .permissionAnswer, clientId: "cid", params: params)
        _ = try await signer.commandProof(method: .permissionAnswer, clientId: "cid", params: params)
        #expect(fresh.shown == 2)
        #expect(fresh.keys.allSatisfy { $0.invalidated == 1 })
        // The launch authorisation is untouched.
        #expect(launch.shown == 1)
        #expect(launch.keys.first?.invalidated == 0)
    }

    @Test func denyAndQuestionAnswersStayOneTap() async throws {
        let (launch, fresh) = (Checks(), Checks())
        let signer = signer(launch, fresh)
        _ = try await signer.commandProof(
            method: .permissionAnswer, clientId: "cid", params: try answer(.deny))
        _ = try await signer.commandProof(
            method: .permissionAnswer, clientId: "cid", params: try answer(.allowOnce, answers: ["Q": "A"]))
        _ = try await signer.commandProof(method: .sessionsSend, clientId: "cid", params: .object([:]))
        #expect(fresh.shown == 0)
        #expect(launch.shown == 1)
    }

    @Test func aCancelledStepUpSendsNothing() async throws {
        let (launch, fresh) = (Checks(), Checks())
        fresh.refuseNext()
        let signer = signer(launch, fresh)
        await #expect(throws: TransportError.authenticationCancelled) {
            _ = try await signer.commandProof(
                method: .permissionAnswer, clientId: "cid", params: try answer(.allowOnce))
        }
    }

    @Test func withoutAStepUpAllowOnceUsesTheKeptKey() async throws {
        let launch = Checks()
        let signer = LaunchSigner(deviceId: "dev") { try launch.ask() }
        _ = try await signer.commandProof(
            method: .permissionAnswer, clientId: "cid", params: try answer(.allowOnce))
        _ = try await signer.commandProof(
            method: .permissionAnswer, clientId: "cid", params: try answer(.allowOnce))
        #expect(launch.shown == 1)
        #expect(!signer.stepsUpAllowOnce)
    }

    @Test func stepsUpReportsWhetherTheCheckPrompts() {
        #expect(signer(Checks(), Checks(), willPrompt: true).stepsUpAllowOnce)
        #expect(!signer(Checks(), Checks(), willPrompt: false).stepsUpAllowOnce)
    }

    @Test func onlyAToolAllowOnceIsAnAllowOnce() throws {
        #expect(LaunchSigner.isAllowOnce(method: .permissionAnswer, params: try answer(.allowOnce)))
        #expect(!LaunchSigner.isAllowOnce(method: .permissionAnswer, params: try answer(.deny)))
        #expect(
            !LaunchSigner.isAllowOnce(
                method: .permissionAnswer, params: try answer(.allowOnce, answers: ["Q": "A"])))
        #expect(!LaunchSigner.isAllowOnce(method: .sessionsSend, params: try answer(.allowOnce)))
    }
}
