import SwiftUI

/// Values for floating controls (the chat's back button, composer and go-to-bottom button).
public enum GlassTokens {
    /// The hairline around a frosted control.
    public static let border = Color.white.opacity(0.35)
    /// The hairline in dark, where white at that strength is too loud.
    public static let borderDark = Color.white.opacity(0.14)
    public static let shadowColor = Color.black.opacity(0.10)
    public static let shadowRadius: CGFloat = 14
    public static let shadowOffset: CGFloat = 4
    /// The composer's corner radius: a tall capsule.
    public static let composerRadius: CGFloat = 28
    public static let composerMinHeight: CGFloat = 54
    /// The round buttons beside and inside it.
    public static let circle: CGFloat = 38
}

extension View {
    /// A frosted shape that floats: real glass on iOS 26, a blurred material before that, both with a
    /// thin light border and a soft shadow. `heavy` is the composer: more blur, very translucent.
    @ViewBuilder
    public func laneworkGlass<S: InsettableShape>(in shape: S, heavy: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: shape)
                .overlay { GlassBorder(shape: shape) }
                .floatingShadow()
        } else {
            background(heavy ? AnyShapeStyle(.thinMaterial) : AnyShapeStyle(.regularMaterial), in: shape)
                .overlay { GlassBorder(shape: shape) }
                .floatingShadow()
        }
    }

    func floatingShadow() -> some View {
        shadow(color: GlassTokens.shadowColor, radius: GlassTokens.shadowRadius, y: GlassTokens.shadowOffset)
    }

    /// Lets the content scroll under the system bars, which then float over it (iOS 26). Earlier
    /// systems keep their standard bar so text never collides with the title.
    @ViewBuilder
    public func laneworkFloatingBars() -> some View {
        if #available(iOS 26, *) {
            toolbarBackgroundVisibility(.hidden, for: .navigationBar)
                .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}

private struct GlassBorder<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        shape.strokeBorder(scheme == .dark ? GlassTokens.borderDark : GlassTokens.border, lineWidth: 0.75)
    }
}
