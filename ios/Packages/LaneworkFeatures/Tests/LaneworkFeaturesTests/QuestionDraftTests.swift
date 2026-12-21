import LaneworkProtocol
import SwiftUI
import Testing
import UIKit

@testable import LaneworkFeatures

@Suite("Question draft")
struct QuestionDraftTests {
    private func question(
        _ text: String, options: [String] = ["bun", "npm"], multiSelect: Bool = false
    ) -> QuestionView {
        let encodedOptions = options.map { #"{"label":"\#($0)","description":"Desc \#($0)"}"# }
            .joined(separator: ",")
        return decoded(
            QuestionView.self,
            """
            {"question":"\(text)","header":"Pick","options":[\(encodedOptions)],"multiSelect":\(multiSelect)}
            """)
    }

    @Test func singleSelectPicksOneOptionOrCustomText() {
        let item = question("Which package manager?")
        var draft = QuestionDraft()
        #expect(!draft.canContinue(for: [item]))

        draft.toggleOption("bun", at: 0, multiSelect: false)
        #expect(draft.answers(for: [item]) == ["Which package manager?": "bun"])

        draft.toggleOption("npm", at: 0, multiSelect: false)
        #expect(draft.answers(for: [item]) == ["Which package manager?": "npm"])

        draft.selectCustom(at: 0, multiSelect: false)
        #expect(draft.answers(for: [item]) == nil)

        draft.setCustomText("  pnpm  ", at: 0, multiSelect: false)
        #expect(draft.answers(for: [item]) == ["Which package manager?": "pnpm"])

        draft.toggleOption("bun", at: 0, multiSelect: false)
        #expect(!draft.entry(at: 0).usesCustomText)
        #expect(draft.entry(at: 0).customText.isEmpty)
        #expect(draft.answers(for: [item]) == ["Which package manager?": "bun"])
    }

    @Test func multiSelectJoinsSelectedOptionsAndCustomTextInOrder() {
        let item = question("Which targets?", options: ["iOS", "macOS", "visionOS"], multiSelect: true)
        var draft = QuestionDraft()
        #expect(!draft.canContinue(for: [item]))

        draft.toggleOption("visionOS", at: 0, multiSelect: true)
        draft.toggleOption("iOS", at: 0, multiSelect: true)
        #expect(draft.answers(for: [item]) == ["Which targets?": "iOS, visionOS"])

        draft.setCustomText("watchOS", at: 0, multiSelect: true)
        #expect(draft.answers(for: [item]) == ["Which targets?": "iOS, visionOS, watchOS"])

        draft.toggleOption("iOS", at: 0, multiSelect: true)
        draft.toggleOption("visionOS", at: 0, multiSelect: true)
        #expect(draft.answers(for: [item]) == ["Which targets?": "watchOS"])
    }

    @Test func whitespaceCustomTextDoesNotEnableContinue() {
        let item = question("Which one?")
        var draft = QuestionDraft()
        draft.selectCustom(at: 0, multiSelect: false)
        draft.setCustomText("   \n  ", at: 0, multiSelect: false)
        #expect(!draft.entry(at: 0).usesCustomText)
        #expect(!draft.canContinue(for: [item]))
        #expect(draft.answers(for: [item]) == nil)
    }

    @Test func multipleQuestionsRequireAllAnswered() {
        let first = question("First?", options: ["A", "B"])
        let second = question("Second?", options: ["X", "Y"])
        var draft = QuestionDraft()
        draft.toggleOption("A", at: 0, multiSelect: false)
        #expect(!draft.canContinue(for: [first, second]))

        draft.toggleOption("Y", at: 1, multiSelect: false)
        #expect(draft.canContinue(for: [first, second]))
        #expect(draft.answers(for: [first, second]) == ["First?": "A", "Second?": "Y"])
    }

    @MainActor
    @Test func questionDetailViewAndApprovalsViewLayoutWithoutHanging() async {
        let backend = FakeApprovalsBackend()
        let questionCard = decoded(
            PermissionCardView.self,
            """
            {"requestId":"q1","project":"p1","conversation":"c1","tool":"AskUserQuestion",\
            "preview":"Which package manager?","truncated":false,\
            "questions":[{"question":"Which package manager?","header":"Package manager",\
            "options":[{"label":"bun","description":"Fast"},{"label":"npm","description":"Default"}],\
            "multiSelect":false}],\
            "askedAt":"2026-12-17T10:00:00.000Z","managed":false}
            """)
        backend.setPending([questionCard])
        let model = ApprovalsModel(backend: backend)
        await model.refresh()

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(
            rootView: ApprovalSheetView(model: model, card: questionCard)
        )
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))

        window.rootViewController = UIHostingController(
            rootView: NavigationStack { ApprovalDetailView(model: model, requestId: "q1") }
        )
        window.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))

        window.rootViewController = UIHostingController(
            rootView: NavigationStack { ApprovalsView(model: model) }
        )
        window.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))
        window.isHidden = true
    }
}
