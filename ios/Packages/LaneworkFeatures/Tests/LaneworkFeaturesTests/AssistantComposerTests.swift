import CoreGraphics
import Testing

@testable import LaneworkFeatures

@Suite("Assistant input", .timeLimit(.minutes(3)))
struct AssistantComposerTests {
    @Test func theSendButtonWorksOnlyWhenThereIsSomethingToSend() {
        #expect(AssistantSendState(canSend: false, isSending: false) == .idle)
        #expect(!AssistantSendState(canSend: false, isSending: false).isEnabled)
        #expect(AssistantSendState(canSend: true, isSending: false) == .ready)
        #expect(AssistantSendState(canSend: true, isSending: false).isEnabled)
    }

    @Test func aMessageOnItsWayCannotBeSentTwice() {
        let state = AssistantSendState(canSend: true, isSending: true)
        #expect(state == .sending)
        #expect(!state.isEnabled)
    }

    @Test func theCapsuleIsRoundAtOneLineAndGrowsToFiveLines() {
        #expect(AssistantComposerMetrics.minHeight >= 64 && AssistantComposerMetrics.minHeight <= 72)
        #expect(AssistantComposerMetrics.cornerRadius == AssistantComposerMetrics.minHeight / 2)
        #expect(AssistantComposerMetrics.lineLimit == 1...5)
    }

    @Test func everyButtonIsAFullTouchTargetCentredOnTheFirstLine() {
        #expect(AssistantComposerMetrics.button >= 44)
        #expect(
            AssistantComposerMetrics.buttonInset * 2 + AssistantComposerMetrics.button
                == AssistantComposerMetrics.minHeight)
    }
}
