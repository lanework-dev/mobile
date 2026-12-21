import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
struct ScreenStateTests {
    @Test func contentWinsOverEverything() {
        #expect(ScreenPhase.resolve(hasContent: true, isLoading: true, failure: "x") == .content)
        #expect(ScreenPhase.resolve(hasContent: true, isLoading: false, failure: nil) == .content)
    }

    @Test func emptyScreenFollowsLoadingThenFailureThenEmpty() {
        #expect(ScreenPhase.resolve(hasContent: false, isLoading: true, failure: nil) == .loading)
        #expect(ScreenPhase.resolve(hasContent: false, isLoading: false, failure: "x") == .failed("x"))
        #expect(ScreenPhase.resolve(hasContent: false, isLoading: false, failure: nil) == .empty)
    }

    @Test func stripStaysOutOfLoadingAndErrors() {
        #expect(!ScreenPhase.loading.allowsStrip)
        #expect(!ScreenPhase.failed("x").allowsStrip)
        #expect(ScreenPhase.empty.allowsStrip)
        #expect(ScreenPhase.content.allowsStrip)
    }

    @Test func liveLinkHidesTheStrip() {
        #expect(!ConnectionBannerState(isLive: true, asOf: nil).isVisible)
    }

    @Test func offlineWithCacheShowsSavedData() {
        let date = Date(timeIntervalSince1970: 1_000)
        let state = ConnectionBannerState(isLive: false, asOf: date)
        #expect(state.isVisible)
        #expect(state.transport == .offline)
        #expect(state.freshness == .cached(asOf: date))
        #expect(ConnectionBannerState(isLive: false, asOf: nil).freshness == .unavailable)
    }

    @Test func announcesOnlyNewApprovals() {
        #expect(Announcements.newIds(old: ["a"], new: ["a", "b"]) == ["b"])
        #expect(Announcements.approval(tools: []) == nil)
        #expect(Announcements.approval(tools: ["Bash"]) == "Needs you: Bash")
        #expect(Announcements.approval(tools: ["Bash", "Edit"]) == "2 approvals need you")
    }

    @Test func oneTableSpeaksForSessionsAndPrompts() {
        let error = TransportError.authenticationCancelled
        #expect(SessionsMessage.text(for: error) == ApprovalsMessage.text(for: error))
        #expect(SessionsMessage.text(for: TransportError.proofFailed) == UserMessage.proofFailed)
        #expect(ApprovalsMessage.text(for: TransportError.proofFailed) == UserMessage.proofFailed)
        #expect(SessionsMessage.text(for: TransportError.notConnected) == UserMessage.unreachable)
        #expect(ApprovalsMessage.text(for: TransportError.notConnected) == UserMessage.unreachableNotSent)
    }
}
