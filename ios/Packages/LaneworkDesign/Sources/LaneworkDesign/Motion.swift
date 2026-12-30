import SwiftUI

/// Animation tokens. Pass `reduceMotion` (from `@Environment(\.accessibilityReduceMotion)`) so
/// motion collapses to nothing, or a plain fade, when the user asks for less of it.
public enum Motion {
    /// Durations in seconds.
    public enum Duration {
        public static let quick: Double = 0.15
        public static let standard: Double = 0.25
        public static let slow: Double = 0.4
    }

    public static let spring = Animation.spring(response: 0.35, dampingFraction: 0.85)
    public static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.9)
    public static let fade = Animation.easeInOut(duration: Duration.quick)

    /// The animation to use, or `nil` (no animation) under Reduce Motion.
    public static func animation(_ animation: Animation = spring, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }

    /// Runs `body` with `animation`, or without any under Reduce Motion.
    @MainActor public static func perform<Result>(
        _ animation: Animation = spring, reduceMotion: Bool, _ body: () throws -> Result
    ) rethrows -> Result {
        try withAnimation(reduceMotion ? nil : animation, body)
    }

    /// Spatial moves become a fade under Reduce Motion; the fade itself stays.
    public static func transition(_ transition: AnyTransition, reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : transition
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value

    func body(content: Content) -> some View {
        content.animation(Motion.animation(animation, reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// Animates changes of `value` with a Lanework animation, off under Reduce Motion.
    public func motion<Value: Equatable>(
        _ animation: Animation = Motion.spring, value: Value
    ) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}
