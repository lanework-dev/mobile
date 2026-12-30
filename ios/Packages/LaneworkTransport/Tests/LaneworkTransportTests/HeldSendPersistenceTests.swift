import Foundation
import LaneworkProtocol
import Testing

@testable import LaneworkTransport

/// The held-send ledger across launches: "a launch" is a new client over the same stored bytes.
@Suite("Held sends: across a restart")
struct HeldSendPersistenceTests {
    private struct Launch {
        let harness: Harness
        let socket: FakeSocket
    }

    /// Starts a client over `store`, against a desktop run named `epoch`, and waits for its hello.
    private func launch(_ store: FakeHeldStore, epoch: String = "epoch-1") async -> Launch {
        let harness = Harness(heldPersistence: store)
        let socket = FakeSocket(epoch: epoch, capabilities: ["core", "sessions.send", "sessions.send_state"])
        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        return Launch(harness: harness, socket: socket)
    }

    private func hold(_ client: LaneworkClient, _ sendId: String = "s1") async {
        await client.recordHeld(
            sendId: sendId,
            params: SessionsSendParams(
                clientId: "k-\(sendId)", project: "p", conversation: "c", text: "Run it"))
    }

    private func ended(_ sendId: String, _ state: String) -> JSONValue {
        .object([
            "sendId": .string(sendId), "project": .string("p"), "conversation": .string("c"),
            "state": .string(state),
        ])
    }

    private func saved(_ store: FakeHeldStore, atLeast count: Int) async {
        await until("saved \(count)") { await store.saves >= count }
    }

    @Test func aRestartWhileOpenKeepsItOpen() async {
        let store = FakeHeldStore()
        let first = await launch(store)
        await hold(first.harness.client)
        await first.harness.client.stop()
        await saved(store, atLeast: 2)

        let second = await launch(store)
        let records = await second.harness.client.heldSends(conversation: "c")
        #expect(records.map(\.sendId) == ["s1"])
        #expect(records[0].end == nil && records[0].text == "Run it")
        await second.harness.client.stop()
    }

    @Test func aRestartThenAReplayedDeniedMeetsItsRecord() async {
        let store = FakeHeldStore()
        let first = await launch(store)
        await hold(first.harness.client)
        await first.harness.client.stop()
        await saved(store, atLeast: 2)

        let second = await launch(store)
        // The desktop replays right after the hello.
        await second.socket.serverEvent("send_state", data: ended("s1", "denied"))
        await until("ended") {
            await second.harness.client.heldSends(conversation: "c").first?.end == .denied
        }
        await second.harness.client.stop()
    }

    @Test func aRestartWithANewEpochTurnsOpenOnesToUnknown() async {
        let store = FakeHeldStore()
        let first = await launch(store, epoch: "epoch-1")
        await hold(first.harness.client)
        await first.harness.client.stop()
        await saved(store, atLeast: 2)

        let second = await launch(store, epoch: "epoch-2")
        #expect(await second.harness.client.heldSends(conversation: "c").first?.end == .unknown)
        await second.harness.client.stop()
    }

    @Test func anEndThatWasNotShownYetIsStillThereAfterARestart() async {
        let store = FakeHeldStore()
        let first = await launch(store)
        await hold(first.harness.client)
        await first.socket.serverEvent("send_state", data: ended("s1", "expired"))
        await until("ended") {
            await first.harness.client.heldSends(conversation: "c").first?.end == .expired
        }
        await first.harness.client.stop()
        await until("saved the end") { await store.saves >= 3 }

        let second = await launch(store)
        #expect(await second.harness.client.heldSends(conversation: "c").first?.end == .expired)
        await second.harness.client.stop()
    }

    @Test func forgettingRemovesItFromDisk() async {
        let store = FakeHeldStore()
        let first = await launch(store)
        await hold(first.harness.client)
        await first.harness.client.forgetHeld(clientId: "k-s1")
        await first.harness.client.stop()
        await until("saved") { await store.saves >= 3 }

        let second = await launch(store)
        #expect(await second.harness.client.heldSends(conversation: "c").isEmpty)
        await second.harness.client.stop()
    }

    @Test func unpairingClearsThisDesktopsRecordsAndNotAnotherOnes() async {
        let mine = FakeHeldStore()
        let other = FakeHeldStore()
        let first = await launch(mine)
        let neighbour = await launch(other)
        await hold(first.harness.client)
        await hold(neighbour.harness.client)
        await first.harness.client.clearOutbox()

        #expect(await first.harness.client.heldSends(conversation: "c").isEmpty)
        let mineData = await mine.data
        let mineWipes = await mine.wipes
        #expect(mineData == nil && mineWipes >= 1)
        #expect(await neighbour.harness.client.heldSends(conversation: "c").count == 1)
        #expect(await other.wipes == 0)
        await first.harness.client.stop()
        await neighbour.harness.client.stop()
    }

    @Test(arguments: [Data("not json".utf8), Data(), Data(#"{"records":"x"}"#.utf8)])
    func anUnreadableFileIsAnEmptyLedger(bytes: Data) async {
        let store = FakeHeldStore()
        await store.seed(bytes)
        let launched = await launch(store)
        #expect(await launched.harness.client.heldSends(conversation: "c").isEmpty)
        // And it works afterwards.
        await hold(launched.harness.client)
        #expect(await launched.harness.client.heldSends(conversation: "c").count == 1)
        await launched.harness.client.stop()
    }

    @Test func aMissingFileIsAnEmptyLedger() async {
        let launched = await launch(FakeHeldStore())
        #expect(await launched.harness.client.heldSends(conversation: "c").isEmpty)
        await launched.harness.client.stop()
    }

    @Test func aDayCountsFromSinceAcrossARestart() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var ledger = HeldSendLedger()
        _ = ledger.record(
            sendId: "s1",
            params: SessionsSendParams(clientId: "k", project: "p", conversation: "c", text: "x"), at: start)
        let data = try? JSONEncoder().encode(ledger.snapshot)
        var loaded = HeldSendLedger(saved: data)
        let early = loaded.expireOld(at: start.addingTimeInterval(24 * 3600 - 1))
        let late = loaded.expireOld(at: start.addingTimeInterval(24 * 3600))
        #expect(!early && late)
        #expect(loaded.records[0].end == .unknown)
    }

    @Test func theEpochIsSavedWithTheLedger() {
        var ledger = HeldSendLedger()
        _ = ledger.observe(epoch: "run-1")
        var loaded = HeldSendLedger(saved: try? JSONEncoder().encode(ledger.snapshot))
        #expect(loaded.epoch == "run-1")
        let changed = loaded.observe(epoch: "run-2")
        #expect(changed == false, "nothing was open")
    }
}
