import LaneworkDesign
import LaneworkPairing
import LaneworkProtocol
import LaneworkTransport
import SwiftUI

/// The root shell once a desktop is paired: Assistant Home in a `NavigationStack` that pushes every
/// `ShellRoute`, and the single approval sheet.
public struct AppShell: View {
    private let desktop: PinnedDesktop
    private let model: AppModel
    @State private var shell = ShellModel()

    public init(desktop: PinnedDesktop, model: AppModel) {
        self.desktop = desktop
        self.model = model
    }

    public var body: some View {
        NavigationStack(path: $shell.path) {
            home
                .navigationDestination(for: ShellRoute.self) { destination in
                    destinationView(for: destination)
                }
        }
        .id(desktop.desktopId)
        .environment(shell)
        // Settings is a page sheet like Approvals. Its screens push inside the sheet; only the pairing
        // flow leaves it, pushed from `onDismiss` once the sheet is gone.
        .sheet(
            isPresented: $shell.isSettingsOpen, onDismiss: { shell.settingsDidDismiss() },
            content: {
                settings
                    .presentationDetents([.large])
                    .presentationBackground(Palette.page)
                    .environment(shell)
            }
        )
        // One approval sheet at a time: from the root, or from the Approvals sheet while it is open,
        // because a sheet is presented from the topmost sheet.
        .sheet(item: approvalSheet(whenListOpen: false)) { approvalSheetContent($0) }
        .sheet(isPresented: $shell.isApprovalsOpen) {
            if let approvals = model.approvals {
                ApprovalsSheet(model: approvals)
                    .presentationDetents([.large])
                    .presentationBackground(Palette.page)
                    .environment(shell)
                    .sheet(item: approvalSheet(whenListOpen: true)) { approvalSheetContent($0) }
            }
        }
        .sheet(isPresented: $shell.isProjectPickerOpen) {
            if let assistant = model.assistant {
                ProjectPickerSheet(
                    projects: assistant.projects, selectedId: assistant.selectedProjectId,
                    onSelect: { id in Task { await assistant.selectProject(id) } }
                )
                .presentationDetents([.large])
                .presentationBackground(Palette.page)
                .environment(shell)
            }
        }
        .onChange(of: model.approvals?.cards.map(\.id) ?? []) { old, ids in
            shell.reconcile(waiting: ids)
            announceNewApprovals(old: old, new: ids)
        }
        .onChange(of: shell.path) { _, path in
            // Back from the pairing screen cancels adding a desktop.
            if model.isAddingDesktop, !path.contains(.addDesktop) { model.cancelAddingDesktop() }
        }
        .onChange(of: model.isAddingDesktop) { wasAdding, isAdding in
            // A finished pairing selects the new desktop: pop the pairing screen.
            if wasAdding, !isAdding, case .paired = model.pairing.phase { shell.pop(through: .addDesktop) }
        }
        .onChange(of: model.banner.transport) { _, health in
            if health != .connecting { Announcements.post(Announcements.connection(health)) }
        }
    }

    private var settings: some View {
        ShellSettingsView(
            desktop: desktop, model: model)
    }

    private func approvalSheet(whenListOpen: Bool) -> Binding<PermissionCardView?> {
        Binding(
            get: { shell.isApprovalsOpen == whenListOpen ? shell.approvalSheet : nil },
            set: { shell.approvalSheet = $0 })
    }

    @ViewBuilder private func approvalSheetContent(_ card: PermissionCardView) -> some View {
        if let approvals = model.approvals {
            ApprovalSheetView(model: approvals, card: card)
        }
    }

    /// VoiceOver does not see a card appear, so say it. Cards that were already there stay quiet.
    private func announceNewApprovals(old: [String], new: [String]) {
        let fresh = Set(Announcements.newIds(old: old, new: new))
        guard !fresh.isEmpty, let cards = model.approvals?.cards else { return }
        let tools = cards.filter { fresh.contains($0.id) }.map { $0.isQuestion ? "Question" : $0.tool }
        if let text = Announcements.approval(tools: tools) { Announcements.post(text) }
    }

    @ViewBuilder private var home: some View {
        if let assistant = model.assistant {
            AssistantView(
                model: assistant,
                approvals: model.approvals,
                desktopName: desktop.name
            )
            // A replaced model (a re-pair or a retry of the same desktop) is a new screen, not an update.
            .id(ObjectIdentifier(assistant))
        } else {
            EmptyState(
                systemImage: "sparkles",
                title: "Open Assistant once on your Mac",
                message: "After that, the Assistant shows up here.")
        }
    }

    /// A conversation that is not the Assistant's open one: a route can outlive its chat.
    private var unavailable: some View {
        EmptyState(
            systemImage: "bubble.left.and.exclamationmark.bubble.right", title: "Conversation not found",
            message: "It may have been closed, or the Assistant has not loaded yet.")
    }

    @ViewBuilder private func destinationView(for destination: ShellRoute) -> some View {
        switch destination {
        case .addDesktop:
            PairingView(model: model.pairing, embedded: true)
        case .details(let conversation):
            if let transcript = model.transcript(conversation: conversation) {
                TranscriptDetails(model: transcript)
            } else {
                unavailable
            }
        }
    }
}
