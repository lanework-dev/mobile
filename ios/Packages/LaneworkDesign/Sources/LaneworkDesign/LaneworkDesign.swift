import SwiftUI

/// Design tokens and small shared views: spacing, colour roles and the empty
/// state. Quiet by default: system colours, sentence case, no ornament.
public enum LaneworkDesign {
    /// The module name, used by the placeholder test.
    public static let name = "LaneworkDesign"
}

/// Spacing scale in points. Use these instead of literals in views.
public enum Space {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 16
    public static let l: CGFloat = 24
}

/// Colour roles. Resolve to system colours so light, dark and contrast
/// settings keep working without extra code.
public enum Palette {
    public static let secondaryText = Color.secondary
    public static let background = Color(uiColor: .systemBackground)
}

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
                Text(title).font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
            }
            action
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background)
    }
}

extension EmptyState where Action == EmptyView {
    public init(systemImage: String, title: String, message: String) {
        self.init(systemImage: systemImage, title: title, message: message) { EmptyView() }
    }
}
