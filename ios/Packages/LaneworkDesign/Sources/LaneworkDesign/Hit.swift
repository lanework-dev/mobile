import SwiftUI

/// Touch target sizes.
public enum Hit {
    /// The minimum touch target in points (Apple's Human Interface Guidelines).
    public static let minimum: CGFloat = 44
}

extension View {
    /// Makes the view at least `Hit.minimum` points square to touch, without changing how it looks.
    public func minimumHitTarget() -> some View {
        frame(minWidth: Hit.minimum, minHeight: Hit.minimum).contentShape(Rectangle())
    }
}
