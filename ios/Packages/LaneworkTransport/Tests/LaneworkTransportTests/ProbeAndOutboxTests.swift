import CryptoKit
import Foundation
import LaneworkPairing
import LaneworkProtocol
import LaneworkStore
import Testing

@testable import LaneworkTransport

// MARK: - Foreground probe

@Suite("Foreground probe")
struct ProbeTests {
    private func connected() async -> (Harness, FakeSocket) {
        let harness = Harness()
        let socket = FakeSocket()
        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        return (harness, socket)
    }

    @Test func aLiveSocketAnswersThePingAndStaysOpen() async {
        let (harness, socket) = await connected()
        await harness.client.appDidBecomeActive()
        #expect(await socket.requests(method: "ping").count == 1)
        #expect(await socket.closed == false)
        #expect(harness.connector.attempts.count == 1)
        await harness.client.stop()
    }

    @Test func aSilentSocketIsReplacedAtOnce() async {
        let (harness, socket) = await connected()
        await socket.setBehavior { $0.method == "ping" ? .silent : .result(.object([:])) }
        let second = FakeSocket()
        harness.connector.script(.socket(second))

        let probe = Task { await harness.client.appDidBecomeActive() }
        // Two sleepers: the 12 hour cap and the probe's timer.
        await until("probe timer") { harness.clock.sleeperCount >= 2 }
        harness.clock.advance(by: .seconds(5))
        await probe.value

        await until("reconnected") { harness.connector.attempts.count == 2 }
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        #expect(await socket.closed)
        await harness.client.stop()
    }

    @Test func foregroundWakesABackoffInstead() async {
        let (harness, socket) = await connected()
        harness.connector.script(.socket(FakeSocket()))
        await socket.serverClose(code: 1001)
        await until("waiting") {
            if case .waiting = await harness.client.currentState { true } else { false }
        }

        await harness.client.appDidBecomeActive()
        await until("connected again") { harness.connector.attempts.count == 2 }
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        await harness.client.stop()
    }
}

// MARK: - Outbox

@Suite("Outbox")
struct OutboxTests {
    private func acknowledgingSocket() -> FakeSocket {
        FakeSocket { frame in
            frame.method == "sessions.send"
                ? .result(.object(["engine": .object([:]), "held": .bool(false)])) : .result(.object([:]))
        }
    }

    private func clientIds(_ socket: FakeSocket) async -> [String] {
        await socket.requests(method: "sessions.send").compactMap {
            if case .object(let fields) = $0.params, case .string(let id)? = fields["clientId"] {
                id
            } else {
                nil
            }
        }
    }

    @Test func replaysAfterReconnectWithTheSameClientIdAndNoDuplicates() async {
        let harness = Harness()
        // The first socket takes the sends and never answers them.
        let first = FakeSocket { $0.method == "sessions.send" ? .silent : .result(.object([:])) }
        let second = acknowledgingSocket()
        harness.connector.script(.socket(first), .socket(second))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }

        let idA = try? await harness.client.enqueue(send(text: "one"))
        let idB = try? await harness.client.enqueue(send(text: "two"))
        await until("first sent") { await first.requests(method: "sessions.send").count == 1 }
        #expect(await harness.client.pendingOutbox.count == 2)

        await first.serverClose(code: 1001)
        await until("waiting") {
            if case .waiting = await harness.client.currentState { true } else { false }
        }
        await harness.advanceOnceSleeping(by: .seconds(1))
        await until("outbox empty") { await harness.client.pendingOutbox.isEmpty }

        let firstIds = await clientIds(first)
        let secondIds = await clientIds(second)
        #expect(firstIds == [idA].compactMap { $0 })
        #expect(secondIds == [idA, idB].compactMap { $0 })
        #expect(Set(secondIds).count == secondIds.count)

        // Answered commands are not sent again after another reconnect.
        let third = acknowledgingSocket()
        harness.connector.script(.socket(third))
        await second.serverClose(code: 4401)
        await until("third connection") { harness.connector.attempts.count == 3 }
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        #expect(await third.requests(method: "sessions.send").isEmpty)
        await harness.client.stop()
    }

    @Test func sendsWhatWasQueuedBeforeTheSocketWasUp() async throws {
        let harness = Harness()
        let socket = acknowledgingSocket()
        harness.connector.script(.socket(socket))
        let id = try await harness.client.enqueue(send(text: "offline"))
        #expect(await harness.client.pendingOutbox.map(\.clientId) == [id])

        await harness.client.start()
        await until("outbox empty") { await harness.client.pendingOutbox.isEmpty }
        #expect(await clientIds(socket) == [id])
        await harness.client.stop()
    }

    @Test func aDeliveredCommandCarriesWhetherTheMacHeldIt() async throws {
        let cases: [(JSONValue, Bool)] = [
            (.object(["engine": .object([:]), "held": .bool(true)]), true),
            (.object(["engine": .object([:]), "held": .bool(false)]), false),
            // An answer without the flag counts as not held.
            (.object(["engine": .object([:])]), false),
            (.object([:]), false),
        ]
        for (result, expected) in cases {
            let harness = Harness()
            harness.connector.script(.socket(FakeSocket { _ in .result(result) }))
            let notices = await harness.client.notices()
            let id = try await harness.client.enqueue(send(text: "later"))
            await harness.client.start()
            var iterator = notices.makeAsyncIterator()
            #expect(await iterator.next() == .outboxDelivered(clientId: id, held: expected))
            await harness.client.stop()
        }
    }

    @Test func aHeldOrRefusedCommandIsRememberedUntilForgotten() async throws {
        let harness = Harness()
        let held = JSONValue.object(["engine": .object([:]), "held": .bool(true)])
        let socket = FakeSocket { frame in
            frame.method == "sessions.send" ? .result(held) : .result(.object([:]))
        }
        harness.connector.script(.socket(socket))
        let id = try await harness.client.enqueue(send(text: "wait for the mac"))
        await harness.client.start()
        await until("settled") { await !harness.client.settledOutbox.isEmpty }
        let items = await harness.client.settledOutbox
        #expect(items.map(\.clientId) == [id])
        #expect(items.first?.outcome == .held)
        await harness.client.forgetSettled(clientId: id)
        #expect(await harness.client.settledOutbox.isEmpty)
        await harness.client.stop()

        let refused = Harness()
        let refusing = FakeSocket { _ in
            .failure(ErrorBody(code: .terminal, message: "No.", retryable: false))
        }
        refused.connector.script(.socket(refusing))
        let other = try await refused.client.enqueue(send(text: "no"))
        await refused.client.start()
        await until("settled") { await !refused.client.settledOutbox.isEmpty }
        #expect(await refused.client.settledOutbox.first?.outcome == .rejected(code: "terminal"))
        #expect(await refused.client.settledOutbox.first?.clientId == other)
        await refused.client.stop()
    }

    @Test func aPlainlyAcceptedCommandLeavesNoRecord() async throws {
        let harness = Harness()
        harness.connector.script(.socket(acknowledgingSocket()))
        try await harness.client.enqueue(send(text: "fine"))
        await harness.client.start()
        await until("empty") { await harness.client.pendingOutbox.isEmpty }
        #expect(await harness.client.settledOutbox.isEmpty)
        await harness.client.stop()
    }

    @Test func aNoticeBuiltWithoutTheFlagIsNotHeld() {
        let plain = TransportNotice.outboxDelivered(clientId: "a", held: false)
        #expect(TransportNotice.outboxDelivered(clientId: "a") == plain)
        let held = TransportNotice.outboxDelivered(clientId: "a", held: true)
        #expect(TransportNotice.outboxDelivered(clientId: "a") != held)
    }

    @Test func queuingTheSameClientIdTwiceKeepsOneEntry() async throws {
        let harness = Harness()
        let command = send(text: "once")
        try await harness.client.enqueue(command)
        try await harness.client.enqueue(command)
        #expect(await harness.client.pendingOutbox.count == 1)
    }

    @Test func aFinalRefusalLeavesTheQueueAndATemporaryOneStays() async throws {
        let harness = Harness()
        let refusing = FakeSocket { frame in
            frame.method == "sessions.send"
                ? .failure(ErrorBody(code: .terminal, message: "No.", retryable: false))
                : .result(.object([:]))
        }
        harness.connector.script(.socket(refusing))
        let notices = await harness.client.notices()
        await harness.client.start()
        let id = try await harness.client.enqueue(send(text: "x"))
        var iterator = notices.makeAsyncIterator()
        #expect(await iterator.next() == .outboxRejected(clientId: id, code: "terminal"))
        #expect(await harness.client.pendingOutbox.isEmpty)
        await harness.client.stop()

        let limited = Harness()
        let busy = FakeSocket { frame in
            frame.method == "sessions.send"
                ? .failure(ErrorBody(code: .rateLimited, message: "Slow down.", retryable: true))
                : .result(.object([:]))
        }
        limited.connector.script(.socket(busy))
        await limited.client.start()
        try await limited.client.enqueue(send(text: "y"))
        await until("sent") { await busy.requests(method: "sessions.send").count == 1 }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(await limited.client.pendingOutbox.count == 1)
        await limited.client.stop()
    }

    @Test func eachSendGetsAFreshCommandProof() async throws {
        let harness = Harness()
        let socket = acknowledgingSocket()
        harness.connector.script(.socket(socket))
        await harness.client.start()
        try await harness.client.enqueue(send(text: "a"))
        try await harness.client.enqueue(send(text: "b"))
        await until("outbox empty") { await harness.client.pendingOutbox.isEmpty }
        let proofs = await socket.requests(method: "sessions.send").compactMap(\.proof)
        #expect(proofs == ["proof-1", "proof-2"])
        await harness.client.stop()
    }
}
