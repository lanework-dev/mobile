import SwiftUI

/// A page-level loading state: a spinner and a short label. Sits where the content will be, so
/// the screen does not jump when it arrives.
public struct LoadingState: View {
    private let title: LocalizedStringKey

    public init(_ title: LocalizedStringKey = "Loading") {
        self.title = title
    }

    public var body: some View {
        ProgressView {
            Text(title).font(LaneworkFont.secondary).foregroundStyle(Palette.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Loading state") {
    LoadingState()
}
