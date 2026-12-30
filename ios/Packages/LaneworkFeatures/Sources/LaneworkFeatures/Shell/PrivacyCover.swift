import LaneworkDesign
import SwiftUI

/// Covers the app's content. Shown whenever the scene is not active, so the app switcher's
/// snapshot shows no sessions or transcripts whatever the app lock setting, and while the app is
/// locked, with an Unlock button.
public struct PrivacyCover: View {
    private let isLocked: Bool
    private let isAuthenticating: Bool
    private let unlockFailed: Bool
    private let onUnlock: () -> Void

    /// - Parameters:
    ///   - isLocked: shows the Unlock button and its text; false is the plain cover.
    ///   - onUnlock: the Unlock button's action.
    public init(
        isLocked: Bool, isAuthenticating: Bool = false, unlockFailed: Bool = false,
        onUnlock: @escaping () -> Void = {}
    ) {
        self.isLocked = isLocked
        self.isAuthenticating = isAuthenticating
        self.unlockFailed = unlockFailed
        self.onUnlock = onUnlock
    }

    public var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            VStack(spacing: Space.m) {
                Image(systemName: isLocked ? "lock.fill" : "eye.slash")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                if isLocked {
                    Text("Lanework is locked")
                        .font(LaneworkFont.title)
                    Text(
                        unlockFailed
                            ? "Face ID did not unlock Lanework. Try again."
                            : "Use Face ID to see your sessions."
                    )
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
                    Button(action: onUnlock) {
                        Label("Unlock", systemImage: "faceid")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isAuthenticating)
                }
            }
            .padding(Space.l)
        }
    }
}

#Preview("Locked") {
    PrivacyCover(isLocked: true)
}

#Preview("Cover") {
    PrivacyCover(isLocked: false)
}
