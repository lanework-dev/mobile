import SwiftUI

/// A page-level empty state: icon, title and description, optional action.
public struct EmptyState<Action: View>: View {
    private let systemImage: String
    private let title: String
    private let message: String
    private let action: Action

    public init(
        systemImage: String,
        title: String,
        message: String,
        @ViewBuilder action: () -> Action
    ) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.action = action()
    }

    public var body: some View {
        VStack(spacing: Space.m) {
            Image(systemName: systemImage)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Palette.secondaryText)
                .accessibilityHidden(true)
            VStack(spacing: Space.xs) {
                Text(title).font(LaneworkFont.title)
                Text(message)
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
            }
            action
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background)
        .accessibilityElement(children: .contain)
    }
}

extension EmptyState where Action == EmptyView {
    public init(systemImage: String, title: String, message: String) {
        self.init(systemImage: systemImage, title: title, message: message) { EmptyView() }
    }
}

#Preview("Empty state, light") {
    EmptyState(
        systemImage: "tray",
        title: "No sessions yet",
        message: "Sessions from your desktop show up here once you pair this phone."
    ) {
        Button("Pair with desktop") {}.buttonStyle(.bordered)
    }
    .preferredColorScheme(.light)
}

#Preview("Empty state, dark") {
    EmptyState(
        systemImage: "tray",
        title: "No sessions yet",
        message: "Sessions from your desktop show up here once you pair this phone."
    )
    .preferredColorScheme(.dark)
}
