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

    /// Liquid Glass for controls (iOS 26), one place for the `#available` check: the send and Stop
    /// buttons, the header's round buttons, the composer's capsule and the connection strip.
    ///
    /// - `tint`: a prominent control (a tinted glass, like the system's `.glassProminent`).
    /// - `interactive`: the glass reacts to touch. Only for something that can be pressed.
    /// - `fallback`: what the shape is filled with before iOS 26. With `decorated` it also gets the
    ///   thin border and the soft shadow of `laneworkGlass`, which is how this looked before.
    ///
    /// iOS 26 gets the system's glass alone: no hand-made border, shadow or background, so Reduce
    /// Transparency and Increase Contrast are the system's to handle. Put controls that sit close
    /// together in one `LaneGlassGroup` so their glass blends. Never put one glass inside another,
    /// and never a `LaneGlassGroup` around a field: the group draws its glass over content that is
    /// not a child of a glass view, which blurred the typed text. A capsule with a field in it is
    /// the glass itself (apply this to the row), and the buttons in it are solid.
    @ViewBuilder
    public func laneGlass<S: InsettableShape>(
        in shape: S, tint: Color? = nil, interactive: Bool = false,
        fallback: AnyShapeStyle = AnyShapeStyle(.regularMaterial), decorated: Bool = true
    ) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else if decorated {
            background(fallback, in: shape)
                .overlay { GlassBorder(shape: shape) }
                .floatingShadow()
        } else {
            background(fallback, in: shape)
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

/// A group of glass shapes that sit close together: on iOS 26 they are drawn as one (and blend as they
/// meet), before that it is only its content.
public struct LaneGlassGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    public init(spacing: CGFloat = Space.s, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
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

#if DEBUG
    private struct LaneGlassPreview: View {
        var body: some View {
            VStack(spacing: Space.m) {
                HStack(spacing: Space.m) {
                    Image(systemName: "line.3.horizontal")
                        .frame(width: Hit.minimum, height: Hit.minimum)
                        .laneGlass(in: Circle(), interactive: true)
                    Spacer()
                    Image(systemName: "checkmark.shield")
                        .frame(width: Hit.minimum, height: Hit.minimum)
                        .laneGlass(in: Circle(), interactive: true)
                }
                HStack {
                    Text("Riifxj, a longer line the field could wrap").foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "arrow.up")
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                        .frame(width: Hit.minimum, height: Hit.minimum)
                        .background(Color.accentColor, in: Circle())
                }
                .padding(.horizontal, Space.m)
                .frame(minHeight: 64)
                .laneGlass(in: Capsule(), fallback: AnyShapeStyle(.thinMaterial))
            }
            .padding(Space.m)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Palette.canvas)
        }
    }

    #Preview("Glass controls, light") { LaneGlassPreview().preferredColorScheme(.light) }
    #Preview("Glass controls, dark") { LaneGlassPreview().preferredColorScheme(.dark) }
#endif
