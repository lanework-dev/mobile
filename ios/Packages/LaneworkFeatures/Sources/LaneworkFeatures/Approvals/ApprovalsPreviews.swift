#if DEBUG
    // swiftlint:disable opening_brace
    // swift-format wraps long signatures with the brace on its own line.
    import Foundation
    import LaneworkProtocol
    import LaneworkTransport
    import SwiftUI

    /// A backend that answers nothing and sends nothing. Made-up cards only.
    private struct PreviewBackend: ApprovalsBackend {
        let cards: [PermissionCardView]

        func states() async -> AsyncStream<ConnectionState> { AsyncStream { _ in } }
        func approvalEvents() async -> AsyncStream<ApprovalEvent> { AsyncStream { _ in } }
        func pendingApprovals() async throws -> [PermissionCardView] { cards }
        func answer(_ params: PermissionAnswerRequest) async throws {}
    }

    private enum PreviewCards {
        static func card(_ id: String, _ tool: String, _ preview: String, managed: Bool = false)
            -> PermissionCardView
        {
            let data = try? JSONSerialization.data(withJSONObject: [
                "requestId": id, "project": "p1", "conversation": "c1", "tool": tool,
                "preview": preview, "truncated": false, "askedAt": "2026-12-17T10:00:00.000Z",
                "managed": managed,
            ])
            // swiftlint:disable:next force_try
            return try! JSONDecoder().decode(PermissionCardView.self, from: data ?? Data())
        }

        static let all = [
            card("r1", "Bash", "swift test --filter PairingLinkTests\nin /Users/me/lanework"),
            card("r2", "Edit", "Edit PairingLink.swift\nReplace 1 occurrence"),
            card("r3", "Bash", "rm -rf build", managed: true),
        ]
    }

    @MainActor
    private func previewModel(connected: Bool, cards: [PermissionCardView] = PreviewCards.all)
        -> ApprovalsModel
    {
        let model = ApprovalsModel(backend: PreviewBackend(cards: cards))
        if connected { model.connectionChanged(.connected(Endpoint(host: "mac.test", port: 38842))) }
        for card in cards { model.apply(.asked(card)) }
        return model
    }

    #Preview("Approvals, light") {
        NavigationStack { ApprovalsView(model: previewModel(connected: true)) }.preferredColorScheme(.light)
    }

    #Preview("Approvals, dark") {
        NavigationStack { ApprovalsView(model: previewModel(connected: true)) }.preferredColorScheme(.dark)
    }

    #Preview("Approvals empty, light") {
        NavigationStack { ApprovalsView(model: previewModel(connected: true, cards: [])) }
            .preferredColorScheme(.light)
    }

    #Preview("Approval detail, light") {
        NavigationStack {
            ApprovalDetailView(model: previewModel(connected: true), requestId: "r1")
        }
        .preferredColorScheme(.light)
    }

    #Preview("Approval detail, dark") {
        NavigationStack {
            ApprovalDetailView(model: previewModel(connected: true), requestId: "r1")
        }
        .preferredColorScheme(.dark)
    }

    #Preview("Approval offline, dark") {
        NavigationStack {
            ApprovalDetailView(model: previewModel(connected: false), requestId: "r1")
        }
        .preferredColorScheme(.dark)
    }

    #Preview("Approval read only, light") {
        NavigationStack {
            ApprovalDetailView(model: previewModel(connected: true), requestId: "r3")
        }
        .preferredColorScheme(.light)
    }
// swiftlint:enable opening_brace
#endif
