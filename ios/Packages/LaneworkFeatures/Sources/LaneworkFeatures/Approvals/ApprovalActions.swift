import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// The lines above an approval's buttons: why it cannot be answered now, and why the last answer
/// failed. Shared by the sheet and the chat toast. The toast has little room, so it keeps only the
/// offline reason (`offlineOnly`).
struct ApprovalStatusLines: View {
    let model: ApprovalsModel
    let card: PermissionCardView
    let offlineOnly: Bool

    var body: some View {
        if let block = model.block(for: card), !offlineOnly || block == .offline {
            Label(block.message, systemImage: block == .offline ? "wifi.slash" : "lock")
                .font(LaneworkFont.footnote)
                .foregroundStyle(Palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let failure = model.failures[card.id] {
            Label(failure, systemImage: "exclamationmark.circle")
                .font(LaneworkFont.footnote)
                .foregroundStyle(.primary)
                .labelStyle(WarningLabelStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
                .task(id: failure) { Announcements.post(failure) }
        }
    }
}

/// A button label that turns into a spinner while the answer is being sent.
struct AnswerLabel<Idle: View>: View {
    let answering: Bool
    @ViewBuilder let idle: () -> Idle

    var body: some View {
        Group {
            if answering {
                ProgressView()
            } else {
                idle()
            }
        }
        .frame(maxWidth: .infinity)
    }
}
