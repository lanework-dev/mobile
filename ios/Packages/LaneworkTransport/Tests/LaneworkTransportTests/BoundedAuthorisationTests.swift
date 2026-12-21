import Foundation
import LaneworkPairing
import LaneworkProtocol
import LocalAuthentication
import Synchronization
import Testing

@testable import LaneworkTransport

// Fake values only: software keys, no real prompt.

/// Counts how often a key was loaded (`ask`, the key provider) and how often the person was asked
/// (`confirm`, the app's own check). A key load never asks the person.
private final class Checks: Sendable {
    private struct State {
        var loads = 0
        var confirmations = 0
        var refuse = false
        var refuseLoad = false
    }

    private let state = Mutex(State())

    /// Key loads.
    var shown: Int { state.withLock { $0.loads } }
    /// Face ID checks.
    var confirmed: Int { state.withLock { $0.confirmations } }
    func refuseNext() { state.withLock { $0.refuse = true } }
    func failNextLoad() { state.withLock { $0.refuseLoad = true } }

    func ask() throws -> any DeviceSigningKey {
        try state.withLock { state in
            state.loads += 1
            if state.refuseLoad {
                state.refuseLoad = false
                throw LAError(.userCancel)
            }
        }
        return SoftwareDeviceKey()
    }

    func confirm() throws {
        try state.withLock { state in
            state.confirmations += 1
            if state.refuse {
                state.refuse = false
                throw LAError(.userCancel)
            }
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

    @Test func aFailedLoadCachesNothing() async throws {
        let checks = Checks()
        checks.failNextLoad()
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
            stepUp: LaunchSigner.StepUp(willPrompt: { willPrompt }, confirm: { _ in try stepUp.confirm() })
        ) { try launch.ask() }
    }

    @Test func connectingAndEveryCommandButAllowOnceNeverAskTheUser() async throws {
        let (launch, check) = (Checks(), Checks())
        let signer = signer(launch, check)
        _ = try await signer.ticketAuthorization()
        _ = try await signer.commandProof(
            method: .permissionAnswer, clientId: "cid", params: try answer(.deny))
        _ = try await signer.commandProof(
            method: .permissionAnswer, clientId: "cid", params: try answer(.allowOnce, answers: ["Q": "A"]))
        _ = try await signer.commandProof(method: .sessionsSend, clientId: "cid", params: .object([:]))
        _ = try await signer.commandProof(method: .sessionsStop, clientId: "cid", params: .object([:]))
        #expect(check.confirmed == 0)
        #expect(launch.shown == 1)
    }

    @Test func allowOnceAsksTheUserEveryTime() async throws {
        let (launch, check) = (Checks(), Checks())
        let signer = signer(launch, check)
        _ = try await signer.ticketAuthorization()
        let params = try answer(.allowOnce)
        for expected in 1...3 {
            _ = try await signer.commandProof(method: .permissionAnswer, clientId: "cid", params: params)
            #expect(check.confirmed == expected)
        }
        // The key is the one kept for connecting: it was loaded once.
        #expect(launch.shown == 1)
    }

    @Test func unpairAsksTheUserBeforeItIsSigned() async throws {
        let (launch, check) = (Checks(), Checks())
        let signer = signer(launch, check)
        for expected in 1...2 {
            _ = try await signer.commandProof(
                method: .deviceRevoke, clientId: "cid", params: .object([:]))
            #expect(check.confirmed == expected)
        }
    }

    @Test func aRefusedCheckOnUnpairSignsNothing() async throws {
        let (launch, check) = (Checks(), Checks())
        check.refuseNext()
        let signer = signer(launch, check)
        await #expect(throws: TransportError.authenticationCancelled) {
            _ = try await signer.commandProof(
                method: .deviceRevoke, clientId: "cid", params: .object([:]))
        }
        #expect(launch.shown == 0)
    }

    @Test func aRefusedCheckSignsAndSendsNothing() async throws {
        let (launch, check) = (Checks(), Checks())
        check.refuseNext()
        let signer = signer(launch, check)
        await #expect(throws: TransportError.authenticationCancelled) {
            _ = try await signer.commandProof(
                method: .permissionAnswer, clientId: "cid", params: try answer(.allowOnce))
        }
        // Nothing was signed: the key was not even loaded.
        #expect(launch.shown == 0)
        // The next Allow once asks again.
        _ = try await signer.commandProof(
            method: .permissionAnswer, clientId: "cid", params: try answer(.allowOnce))
        #expect(check.confirmed == 2)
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

    @Test func onlyAllowOnceAndUnpairStepUp() throws {
        #expect(LaunchSigner.requiresStepUp(method: .deviceRevoke, params: .object([:])))
        #expect(LaunchSigner.requiresStepUp(method: .permissionAnswer, params: try answer(.allowOnce)))
        #expect(!LaunchSigner.requiresStepUp(method: .permissionAnswer, params: try answer(.deny)))
        #expect(!LaunchSigner.requiresStepUp(method: .sessionsStop, params: .object([:])))
        #expect(!LaunchSigner.requiresStepUp(method: .assistantStart, params: .object([:])))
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
