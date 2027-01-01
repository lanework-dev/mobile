import LaneworkProtocol
import Testing

@testable import LaneworkFeatures

@Suite("Conversation layout", .timeLimit(.minutes(3)))
struct ChatLayoutTests {
    private func turn(_ id: String, _ role: String, tools: Bool = false) -> TurnView {
        decoded(
            TurnView.self,
            turnJSON(id, role, "text", tools: tools ? [("Read", "a.swift")] : []))
    }

    @Test func sameSenderRunsGroupAndASenderChangeDoesNot() {
        let rows = ChatLayout.rows(
            turns: [turn("1", "user"), turn("2", "user"), turn("3", "assistant"), turn("4", "assistant")],
            outgoing: [])
        #expect(rows.map(\.grouped) == [false, true, false, true])
    }

    @Test func aToolRowEndsTheGroup() {
        let rows = ChatLayout.rows(
            turns: [turn("1", "assistant", tools: true), turn("2", "assistant")], outgoing: [])
        // The bubble, its "Tasks" row close under it, then the next bubble after a normal gap.
        #expect(rows.map(\.grouped) == [false, true, false])
    }

    private func toolCount(_ row: ChatRow) -> Int? {
        if case .tasks(let tools) = row.kind { tools.count } else { nil }
    }

    @Test func aTurnsToolCallsAreOneTasksRow() {
        let json = turnJSON("1", "assistant", "done", tools: [("Read", "a"), ("Edit", "b"), ("Bash", "c")])
        let rows = ChatLayout.rows(turns: [decoded(TurnView.self, json)], outgoing: [])
        #expect(rows.count == 2)
        #expect(rows.compactMap(toolCount) == [3])
    }

    @Test func turnsThatOnlyRanToolsJoinTheTasksRowAbove() {
        func quiet(_ id: String) -> TurnView {
            decoded(TurnView.self, turnJSON(id, "assistant", "", tools: [("Read", id), ("Bash", id)]))
        }
        let rows = ChatLayout.rows(
            turns: [turn("1", "assistant", tools: true), quiet("2"), quiet("3")], outgoing: [])
        #expect(rows.compactMap(toolCount) == [5])
        #expect(rows.count == 2)
    }

    @Test func aBubbleBetweenToolTurnsKeepsTwoTasksRows() {
        func quiet(_ id: String) -> TurnView {
            decoded(TurnView.self, turnJSON(id, "assistant", "", tools: [("Read", id)]))
        }
        let rows = ChatLayout.rows(turns: [quiet("1"), turn("2", "assistant"), quiet("3")], outgoing: [])
        #expect(rows.compactMap(toolCount) == [1, 1])
    }

    @Test func aTurnWithoutToolsHasNoTasksRow() {
        let rows = ChatLayout.rows(turns: [turn("1", "user")], outgoing: [])
        #expect(rows.compactMap(toolCount).isEmpty)
    }

    @Test func pendingMessagesGroupWithTheUsersLastTurnAndOnlyTheLastShowsStatus() {
        let first = OutgoingMessage(clientId: "a", text: "one", phase: .queued, knownTurns: [])
        let second = OutgoingMessage(clientId: "b", text: "two", phase: .queued, knownTurns: [])
        let rows = ChatLayout.rows(turns: [turn("1", "user")], outgoing: [first, second])
        #expect(rows.map(\.grouped) == [false, true, true])
        let shown = rows.compactMap { row -> Bool? in
            if case .outgoing(_, let showStatus) = row.kind { showStatus } else { nil }
        }
        #expect(shown == [false, true])
    }

    @Test func aFailedMessageAlwaysShowsItsStatus() {
        let failed = OutgoingMessage(clientId: "a", text: "one", phase: .failed("x"), knownTurns: [])
        let last = OutgoingMessage(clientId: "b", text: "two", phase: .sending, knownTurns: [])
        let rows = ChatLayout.rows(turns: [], outgoing: [failed, last])
        let shown = rows.compactMap { row -> Bool? in
            if case .outgoing(_, let showStatus) = row.kind { showStatus } else { nil }
        }
        #expect(shown == [true, true])
    }
}
