import LaneworkDesign
import SwiftUI

/// One machine block as a small row: icon, headline, a line under it. Tap to open the body, which
/// stays closed until then. A body that is only part of the block has a second, "Original text".
struct LaneworkCardView: View {
    let card: LaneworkCard
    let alignment: HorizontalAlignment
    @State private var expanded: Bool
    @State private var showsRaw: Bool

    init(card: LaneworkCard, alignment: HorizontalAlignment, startsOpen: Bool = false) {
        self.card = card
        self.alignment = alignment
        _expanded = State(initialValue: startsOpen)
        _showsRaw = State(initialValue: startsOpen)
    }

    private var isExpandable: Bool { card.detail != nil }

    var body: some View {
        VStack(alignment: alignment, spacing: Space.xs) {
            if isExpandable {
                Button {
                    expanded.toggle()
                } label: {
                    header
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            } else {
                header
            }
            if expanded, let detail = card.detail {
                detailText(detail, monospaced: card.kind == .context)
                if let raw = card.raw { rawToggle(raw) }
            }
        }
        .padding(.horizontal, alignment == .trailing ? Space.xs : 0)
    }

    private var header: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: icon)
            VStack(alignment: .leading, spacing: 0) {
                Text(card.title).fontWeight(.medium)
                if let subtitle = card.subtitle {
                    Text(subtitle).lineLimit(expanded ? nil : 1).truncationMode(.tail)
                }
            }
            if isExpandable {
                Image(systemName: "chevron.right").rotationEffect(.degrees(expanded ? 90 : 0))
            }
        }
        .font(LaneworkFont.secondary)
        .foregroundStyle(Palette.secondaryText)
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.xs + 2)
        .background(QuietFill.inset, in: RoundedRectangle(cornerRadius: Radius.m))
        .accessibilityElement(children: .combine)
    }

    private func rawToggle(_ raw: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Button(showsRaw ? "Hide original text" : "Original text") { showsRaw.toggle() }
                .buttonStyle(.plain)
                .font(LaneworkFont.caption)
                .foregroundStyle(.tint)
            if showsRaw { detailText(raw, monospaced: true) }
        }
    }

    private func detailText(_ text: String, monospaced: Bool) -> some View {
        Text(text)
            .font(monospaced ? Font.footnote.monospaced() : Font.footnote)
            .foregroundStyle(Palette.secondaryText)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var icon: String {
        switch card.kind {
        case .handoff: "arrow.turn.down.right"
        case .session: "bubble.left.and.text.bubble.right"
        case .proposal: "list.bullet.clipboard"
        case .backgroundTask: "gearshape.2"
        case .context: "info.circle"
        }
    }
}

/// The blocks of one turn, in order. The human's text is a bubble; a card is a row.
struct EnvelopeBlocks: View {
    let envelope: LaneworkEnvelope
    let role: LaneworkEnvelope.Role
    var startsOpen = false
    /// The "Lanework context" card is hidden until the message's menu asks for it.
    var showsContext = true

    var body: some View {
        let alignment: HorizontalAlignment = role == .user ? .trailing : .leading
        ForEach(Array(envelope.blocks.enumerated()), id: \.offset) { _, block in
            switch block {
            case .text(let text):
                if role == .user { MyBubble(text: text) } else { AgentText(text: text) }
            case .card(let card):
                if card.kind != .context || showsContext {
                    LaneworkCardView(
                        card: card, alignment: alignment,
                        startsOpen: startsOpen || card.kind == .context)
                }
            }
        }
    }
}
