import Foundation
import LaneworkPairing
import LaneworkProtocol
import LaneworkStore
import LocalAuthentication
import Testing

@testable import LaneworkTransport

// MARK: - Biometrics once per launch

@Suite("Biometrics once per launch")
struct LaunchSignerTests {
    @Test func theKeyIsAskedForOnceAndEveryProofReusesIt() async throws {
        let prompts = PromptCounter()
        let signer = LaunchSigner(deviceId: "dev") { try prompts.ask() }
        for _ in 0..<3 {
            let header = try await signer.ticketAuthorization()
            #expect(header.hasPrefix("Lanework-Proof "))
        }
        #expect(prompts.prompts == 1)
    }

    @Test func aCancelledPromptCachesNothingSoTheNextCallAsksAgain() async throws {
        let prompts = PromptCounter()
        prompts.refuseNext()
        let signer = LaunchSigner(deviceId: "dev") { try prompts.ask() }
        await #expect(throws: TransportError.authenticationCancelled) {
            _ = try await signer.ticketAuthorization()
        }
        _ = try await signer.ticketAuthorization()
        _ = try await signer.ticketAuthorization()
        #expect(prompts.prompts == 2)
    }

    @Test func aSystemCancelFromLocalAuthenticationCountsAsCancelled() async {
        let signer = LaunchSigner(deviceId: "dev") { throw LAError(.userCancel) }
        await #expect(throws: TransportError.authenticationCancelled) {
            _ = try await signer.ticketAuthorization()
        }
    }

    @Test func forgetMakesTheNextCallAskAgain() async throws {
        let prompts = PromptCounter()
        let signer = LaunchSigner(deviceId: "dev") { try prompts.ask() }
        _ = try await signer.ticketAuthorization()
        await signer.forget()
        _ = try await signer.ticketAuthorization()
        #expect(prompts.prompts == 2)
    }

    @Test func retriesBackoffAndFallbacksDoNotPromptAgain() async {
        let prompts = PromptCounter()
        let signer = LaunchSigner(deviceId: "dev") { try prompts.ask() }
        let harness = Harness(authorizer: { try await signer.ticketAuthorization() })
        // Four endpoints fail, then the retry connects on its first endpoint.
        for _ in 0..<4 { harness.connector.script(.fail(.network)) }
        harness.connector.script(.socket(FakeSocket()))
        await harness.client.start()
        await until("waiting") {
            if case .waiting = await harness.client.currentState { true } else { false }
        }
        await harness.advanceOnceSleeping(by: .seconds(1))
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        #expect(harness.connector.attempts.count == 5)
        #expect(prompts.prompts == 1)
        await harness.client.stop()
    }

    @Test func aCancelledPromptStopsTheConnectionUntilResume() async {
        let prompts = PromptCounter()
        prompts.refuseNext()
        let signer = LaunchSigner(deviceId: "dev") { try prompts.ask() }
        let harness = Harness(authorizer: { try await signer.ticketAuthorization() })
        harness.connector.script(.socket(FakeSocket()))
        await harness.client.start()
        await until("stopped") { await harness.client.currentState == .stopped(.authenticationCancelled) }

        // No retry storm: time passing and the app coming to the foreground ask for nothing.
        harness.clock.advance(by: .seconds(3600))
        await harness.client.appDidBecomeActive()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(prompts.prompts == 1)
        #expect(harness.connector.attempts.isEmpty)

        await harness.client.resume()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        #expect(prompts.prompts == 2)
        await harness.client.stop()
    }
}

// MARK: - Persisted outbox

@Suite("Persisted outbox")
struct PersistedOutboxTests {
    private func acknowledgingSocket() -> FakeSocket {
        FakeSocket { frame in
            frame.method == "sessions.send"
                ? .result(.object(["engine": .object([:]), "held": .bool(false)])) : .result(.object([:]))
        }
    }

    @Test func aQueuedPromptIsStoredBeforeAnythingElseAndRemovedWhenAnswered() async throws {
        let outbox = FakeOutbox()
        let harness = Harness(persistence: outbox)
        let id = try await harness.client.enqueue(send(text: "hello"))

        let stored = await outbox.entries
        #expect(stored.map(\.clientId) == [id])
        #expect(stored.first?.method == "sessions.send")
        #expect(stored.first.flatMap { String(bytes: $0.payload, encoding: .utf8) }?.contains(id) == true)

        harness.connector.script(.socket(acknowledgingSocket()))
        await harness.client.start()
        await until("answered") { await outbox.entries.isEmpty }
        await harness.client.stop()
    }

    @Test func whatWasQueuedBeforeAKillIsSentOnceAfterTheRelaunch() async throws {
        let outbox = FakeOutbox()
        let before = Harness(persistence: outbox)
        let first = try await before.client.enqueue(send(text: "one"))
        let second = try await before.client.enqueue(
            SessionsStopParams(project: "p", conversation: "c"))
        // The app is killed here: the first client is gone, the outbox remains.

        let after = Harness(persistence: outbox)
        let socket = acknowledgingSocket()
        after.connector.script(.socket(socket))
        await after.client.start()
        await until("outbox empty") { await outbox.entries.isEmpty }

        let sends = await socket.requests(method: "sessions.send").count
        let stops = await socket.requests(method: "sessions.stop").count
        #expect(sends == 1)
        #expect(stops == 1)
        #expect(await after.client.pendingOutbox.isEmpty)
        #expect([first, second].count == 2)
        await after.client.stop()
    }

    @Test func aRestoredCommandKeepsItsClientIdAndOrder() async throws {
        let outbox = FakeOutbox()
        let before = Harness(persistence: outbox)
        let firstId = try await before.client.enqueue(send(text: "a"))
        let secondId = try await before.client.enqueue(send(text: "b"))

        let after = Harness(persistence: outbox)
        await after.client.restoreOutbox()
        #expect(await after.client.pendingOutbox.map(\.clientId) == [firstId, secondId])
    }

    @Test func aRelaunchWhoseAnswerWasLostSendsTheSameClientIdAgain() async throws {
        let outbox = FakeOutbox()
        let before = Harness(persistence: outbox)
        let silent = FakeSocket { $0.method == "sessions.send" ? .silent : .result(.object([:])) }
        before.connector.script(.socket(silent))
        await before.client.start()
        let id = try await before.client.enqueue(send(text: "once"))
        await until("sent") { await silent.requests(method: "sessions.send").count == 1 }
        // Killed before the answer arrived: the entry is still stored.
        #expect(await outbox.entries.map(\.clientId) == [id])

        let after = Harness(persistence: outbox)
        let answering = acknowledgingSocket()
        after.connector.script(.socket(answering))
        await after.client.start()
        await until("outbox empty") { await outbox.entries.isEmpty }
        let replayed = await answering.requests(method: "sessions.send")
        #expect(replayed.count == 1)
        if case .object(let fields) = replayed.first?.params, case .string(let sent)? = fields["clientId"] {
            #expect(sent == id)
        } else {
            Issue.record("expected the replayed frame to carry the clientId")
        }
        await after.client.stop()
    }

    @Test func aPermissionAnswerIsNeverStored() async {
        let outbox = FakeOutbox()
        let harness = Harness(persistence: outbox)
        let answer = PermissionAnswerRequest(
            project: "p", conversation: "c", requestId: "r", decision: .deny)
        await #expect(throws: TransportError.notQueueable(method: "permission.answer")) {
            try await harness.client.enqueue(answer)
        }
        #expect(await outbox.entries.isEmpty)
    }

    @Test func ifStoringFailsTheCommandIsNotQueued() async {
        let outbox = FakeOutbox()
        await outbox.setFailAdd(true)
        let harness = Harness(persistence: outbox)
        await #expect(throws: TransportError.network) {
            try await harness.client.enqueue(send(text: "lost"))
        }
        #expect(await harness.client.pendingOutbox.isEmpty)
    }

    @Test func unpairingWipesMemoryAndDisk() async throws {
        let outbox = FakeOutbox()
        let harness = Harness(persistence: outbox)
        try await harness.client.enqueue(send(text: "x"))
        await harness.client.clearOutbox()
        #expect(await harness.client.pendingOutbox.isEmpty)
        #expect(await outbox.entries.isEmpty)
        #expect(await outbox.wipes == 1)
    }

    @Test func aDamagedOrForbiddenEntryIsDroppedOnRestore() async {
        let outbox = FakeOutbox()
        let now = Date(timeIntervalSince1970: 0)
        await outbox.seed(
            OutboxEntry(clientId: "bad", method: "sessions.send", payload: Data("{".utf8), createdAt: now))
        await outbox.seed(
            OutboxEntry(
                clientId: "answer", method: "permission.answer", payload: Data("{}".utf8), createdAt: now))
        let harness = Harness(persistence: outbox)
        await harness.client.restoreOutbox()
        #expect(await harness.client.pendingOutbox.isEmpty)
        #expect(await outbox.entries.isEmpty)
    }
}
