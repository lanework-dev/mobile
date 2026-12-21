import SwiftUI

/// A page-level error state: a critical icon, a short title and message. Reloading is the top bar's
/// job, not a button in the middle of the page.
public struct ErrorState: View {
    private let systemImage: String
    private let title: String
    private let message: String

    public init(
        systemImage: String = "exclamationmark.triangle",
        title: String = "Something went wrong",
        message: String
    ) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
    }

    public var body: some View {
        EmptyState(systemImage: systemImage, title: title, message: message)
    }
}

#Preview("Error state, light") {
    ErrorState(message: "Could not reach your desktop.")
        .preferredColorScheme(.light)
}

#Preview("Error state, dark") {
    ErrorState(message: "Could not reach your desktop.")
        .preferredColorScheme(.dark)
}
