import SwiftUI

/// A page-level empty state: icon, title and description, optional action. It paints no background of
/// its own: the screen that hosts it owns the page colour (a sheet's elevated `systemBackground` would
/// otherwise differ from the navigation bar's page colour).
public struct EmptyState<Action: View>: View {
    private let systemImage: String
    private let title: String
    private let message: String
    private let action: Action
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 36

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
                .font(.system(size: iconSize, weight: .light))
                .foregroundStyle(Palette.secondaryText)
                .accessibilityHidden(true)
            VStack(spacing: Space.xs) {
                Text(title).font(LaneworkFont.title).multilineTextAlignment(.center)
                Text(message)
                    .font(LaneworkFont.body)
                    .foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
            }
            action.controlSize(.large)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
