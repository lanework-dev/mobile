import Foundation
import Testing

@testable import LaneworkProtocol
@testable import LaneworkTransport

@Suite("Held sends: the ledger")
struct HeldSendLedgerTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ state: SendState, id sendId: String = "s1") -> SendStateEvent {
        SendStateEvent(sendId: sendId, project: "p1", conversation: "c1", state: state)
    }

    private func make(
        _ ledger: inout HeldSendLedger, _ sendId: String = "s1", clientId: String? = nil
    ) -> Bool {
        ledger.record(
            sendId: sendId,
            params: SessionsSendParams(
                clientId: clientId ?? "k-\(sendId)", project: "p1", conversation: "c1", text: "Run it"),
            at: start)
    }

    private func holding(_ sendId: String = "s1") -> HeldSendLedger {
        var ledger = HeldSendLedger()
        _ = make(&ledger, sendId)
        return ledger
    }

    @Test func theFirstEndWinsAndRepeatsChangeNothing() {
        var ledger = holding()
        let first = ledger.apply(event(.denied), at: start)
        let repeated = ledger.apply(event(.denied), at: start)
        let later = ledger.apply(event(.sent), at: start)
        #expect(first && !repeated && !later)
        #expect(ledger.records[0].end == .denied)
    }

    @Test(arguments: [SendState.sent, .denied, .expired, .failed])
    func everyStateIsKept(state: SendState) {
        var ledger = holding()
        let changed = ledger.apply(event(state), at: start)
        #expect(changed)
        #expect(ledger.records[0].end == HeldSendRecord.End(state))
    }

    @Test func aStateThisBuildDoesNotKnowIsNotAnEnd() {
        var ledger = holding()
        let changed = ledger.apply(event(.unknown("later")), at: start)
        #expect(!changed)
        #expect(ledger.records[0].end == nil)
    }

    @Test func anEventForAnUnknownSendIdWaitsForTheRetryThatNamesIt() {
        var ledger = HeldSendLedger()
        let changed = ledger.apply(event(.expired, id: "lost"), at: start)
        #expect(!changed)
        #expect(ledger.records.isEmpty)
        // The retry (same clientId) answers with that sendId: the end is applied at once.
        let made = make(&ledger, "lost", clientId: "k")
        #expect(made)
        #expect(ledger.records[0].end == .expired)
    }

    @Test func aRecordIsMadeOnce() {
        var ledger = holding()
        let again = make(&ledger, "s1", clientId: "other")
        #expect(!again)
        #expect(ledger.records.count == 1)
    }

    @Test func aNewEpochLeavesOpenOnesUnknownAndEndedOnesAlone() {
        var ledger = holding()
        _ = make(&ledger, "s2")
        _ = ledger.apply(event(.sent, id: "s2"), at: start)
        let first = ledger.observe(epoch: "run-1")
        let same = ledger.observe(epoch: "run-1")
        let changed = ledger.observe(epoch: "run-2")
        #expect(!first && !same, "the first epoch is not a change")
        #expect(changed)
        #expect(ledger.records.map(\.end) == [.unknown, .sent])
    }

    @Test func aDayLaterAnOpenOneIsUnknownNeverSent() {
        var ledger = holding()
        let early = ledger.expireOld(at: start.addingTimeInterval(24 * 3600 - 1))
        let late = ledger.expireOld(at: start.addingTimeInterval(24 * 3600))
        #expect(!early && late)
        #expect(ledger.records[0].end == .unknown)
    }

    @Test func aWaitingEndIsForgottenWithTheNewEpoch() {
        var ledger = HeldSendLedger()
        _ = ledger.observe(epoch: "run-1")
        _ = ledger.apply(event(.denied, id: "lost"), at: start)
        _ = ledger.observe(epoch: "run-2")
        _ = make(&ledger, "lost")
        #expect(ledger.records[0].end == nil)
    }

    @Test func forgettingDropsTheRecord() {
        var ledger = holding()
        ledger.forget(clientId: "k-s1")
        #expect(ledger.records.isEmpty)
    }
}
