import LaneworkProtocol
import Testing

@testable import LaneworkFeatures

@Suite("Waiting on you", .timeLimit(.minutes(3)))
struct WaitingOnYouTests {
    @Test func aSnapshotKeepsItsCards() {
        let json = """
            {"epoch":"e1","seq":1,"windowStart":0,"earlier":false,"cards":[\
            {"requestId":"r1","project":"p1","conversation":"c1","tool":"Bash","preview":"swift test",\
            "truncated":false,"askedAt":"2026-12-17T10:00:00.000Z","managed":false}],\
            "engine":{"state":"running","queued":0,"paused":false},"turns":[]}
            """
        var state = TranscriptState()
        state.apply(snapshot: decoded(WireSnapshot.self, json))
        #expect(state.isWaitingOnYou)
        #expect(state.isRunning)
        state.apply(snapshot: decoded(WireSnapshot.self, snapshotJSON(seq: 2, engine: "running")))
        #expect(!state.isWaitingOnYou)
    }

    @Test func theListStatusIsTheHintUntilSomethingIsKnown() {
        #expect(WaitingOnYou.isWaiting(hint: .waiting, snapshot: [], live: nil, conversation: "c1"))
        #expect(!WaitingOnYou.isWaiting(hint: .working, snapshot: [], live: nil, conversation: "c1"))
    }

    @Test func liveApprovalsDecideForThisConversationOnly() {
        let mine = card("r1")
        #expect(WaitingOnYou.isWaiting(hint: .working, snapshot: [], live: [mine], conversation: "c1"))
        #expect(!WaitingOnYou.isWaiting(hint: .waiting, snapshot: [mine], live: [], conversation: "c1"))
        #expect(!WaitingOnYou.isWaiting(hint: .waiting, snapshot: [], live: [mine], conversation: "c9"))
        #expect(WaitingOnYou.firstCard(in: [mine], conversation: "c1")?.id == "r1")
        #expect(WaitingOnYou.firstCard(in: [mine], conversation: "c9") == nil)
    }

    @Test func anyNonManagedPromptOfThisConversationBecomesACardAboveTheComposer() {
        let plain = card("r1")
        let managed = card("r2", managed: true)
        let question = card("r3", questions: true)
        #expect(WaitingOnYou.toastCard(in: [plain], conversation: "c1")?.id == "r1")
        #expect(WaitingOnYou.toastCard(in: [managed], conversation: "c1") == nil)
        #expect(WaitingOnYou.toastCard(in: [managed, question], conversation: "c1")?.id == "r3")
        #expect(WaitingOnYou.toastCard(in: [question, plain], conversation: "c1")?.id == "r3")
        #expect(WaitingOnYou.toastCard(in: [plain], conversation: "c9") == nil)
    }

    @Test func theToastShowsTheFirstLineOfWhatTheMacSent() {
        let sent = "\n  swift test --filter Sample  \nmore"
        #expect(ApprovalToast.summary(sent) == "swift test --filter Sample")
        #expect(ApprovalToast.summary("") == "")
    }
}
