import CryptoKit
import Foundation
import LaneworkPairing
import LaneworkProtocol
import LaneworkStore
import Testing

@testable import LaneworkTransport

@Test func moduleNameIsStable() {
    #expect(LaneworkTransport.name == "LaneworkTransport")
}

// MARK: - Approvals

@Suite("Approvals")
struct ApprovalTests {
    private let answer = PermissionAnswerRequest(
        project: "p", conversation: "c", requestId: "req-1", decision: .allowOnce)

    @Test func aPermissionAnswerIsNeverQueued() async {
        let harness = Harness()
        await #expect(throws: TransportError.notQueueable(method: "permission.answer")) {
            try await harness.client.enqueue(answer)
        }
        #expect(await harness.client.pendingOutbox.isEmpty)
    }

    @Test func aStopMayWaitInTheOutbox() async throws {
        let harness = Harness()
        let id = try await harness.client.enqueue(SessionsStopParams(project: "p", conversation: "c"))
        #expect(await harness.client.pendingOutbox.map(\.clientId) == [id])
    }

    @Test func aPermissionAnswerOfflineFailsAndIsNotSentLater() async {
        let harness = Harness()
        let socket = FakeSocket()
        await #expect(throws: TransportError.notConnected) {
            _ = try await harness.client.request(answer)
        }

        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(await socket.requests(method: "permission.answer").isEmpty)
        await harness.client.stop()
    }

    @Test func aPermissionAnswerOnALiveSocketCarriesAProof() async throws {
        let harness = Harness()
        let socket = FakeSocket()
        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }

        _ = try await harness.client.request(answer)
        let sent = await socket.requests(method: "permission.answer")
        #expect(sent.count == 1)
        #expect(sent.first?.proof == "proof-1")
        #expect(await harness.client.pendingOutbox.isEmpty)
        await harness.client.stop()
    }

    @Test func aDroppedSocketFailsTheWaitingAnswerInsteadOfRetryingIt() async {
        let harness = Harness()
        let socket = FakeSocket { $0.method == "permission.answer" ? .silent : .result(.object([:])) }
        harness.connector.script(.socket(socket), .socket(FakeSocket()))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }

        let task = Task { try await harness.client.request(answer) }
        await until("sent") { await socket.requests(method: "permission.answer").count == 1 }
        await socket.serverClose(code: 1001)
        let outcome = await task.result
        #expect(throws: TransportError.connectionLost) { try outcome.get() }
        await harness.client.stop()
    }
}

// MARK: - Epoch

@Suite("Epoch")
struct EpochTests {
    @Test func aNewEpochAsksForASnapshot() async {
        let harness = Harness()
        harness.epochs.script(.first, .changed(previous: "epoch-1"))
        let first = FakeSocket(epoch: "epoch-1")
        let second = FakeSocket(epoch: "epoch-2")
        harness.connector.script(.socket(first), .socket(second))
        let notices = await harness.client.notices()
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }

        await first.serverClose(code: 4401)
        var iterator = notices.makeAsyncIterator()
        #expect(await iterator.next() == .snapshotRequired)
        await harness.client.stop()
    }

    @Test func theRealStoreDropsCursorsOnAChangedEpoch() async throws {
        let container = try LaneworkStore.makeContainer(inMemory: true)
        let store = LaneworkStore(modelContainer: container)
        let harness = Harness(epochs: store)
        let first = FakeSocket(epoch: "epoch-1")
        let second = FakeSocket(epoch: "epoch-2")
        harness.connector.script(.socket(first), .socket(second))
        let notices = await harness.client.notices()
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        #expect(try await store.epoch(desktopId: "AAECAwQFBgcICQoLDA0ODw") == "epoch-1")

        await first.serverClose(code: 4401)
        var iterator = notices.makeAsyncIterator()
        #expect(await iterator.next() == .snapshotRequired)
        #expect(try await store.epoch(desktopId: "AAECAwQFBgcICQoLDA0ODw") == "epoch-2")
        await harness.client.stop()
    }
}

// MARK: - Pure pieces

@Suite("Pure pieces")
struct PureTests {
    @Test func backoffDoublesAndCaps() {
        let full = Backoff(jitter: { 1 })
        #expect(full.delay(attempt: 1) == .seconds(1))
        #expect(full.delay(attempt: 2) == .seconds(2))
        #expect(full.delay(attempt: 5) == .seconds(16))
        #expect(full.delay(attempt: 6) == .seconds(30))
        #expect(full.delay(attempt: 40) == .seconds(30))
    }

    @Test func backoffJitterNeverGoesToZero() {
        let none = Backoff(jitter: { 0 })
        #expect(none.delay(attempt: 3) > .zero)
        #expect(none.delay(attempt: 3) < Backoff(jitter: { 1 }).delay(attempt: 3))
    }

    @Test func spkiHashMatchesTheDerOfTheKey() throws {
        let key = P256.Signing.PrivateKey().publicKey
        let expected = Data(SHA256.hash(data: key.derRepresentation))
        #expect(SPKIHash.sha256(ofP256Point: key.x963Representation) == expected)

        let pin = try SPKIPin(bytes: expected)
        #expect(throws: Never.self) { try pin.verify(serverSPKIHash: expected) }
        let other = P256.Signing.PrivateKey().publicKey
        let otherHash = try #require(SPKIHash.sha256(ofP256Point: other.x963Representation))
        #expect(throws: PairingError.pinMismatch) { try pin.verify(serverSPKIHash: otherHash) }
    }

    @Test func spkiHashRefusesAnythingButAP256Point() {
        #expect(SPKIHash.sha256(ofP256Point: Data(repeating: 4, count: 64)) == nil)
        #expect(SPKIHash.sha256(ofP256Point: Data(repeating: 2, count: 65)) == nil)
    }

    @Test func subprotocolsOfferTheVersionAndTheTicket() {
        #expect(TransportSubprotocol.offered(ticket: "abc") == ["lw.v1", "ticket.abc"])
    }
}
