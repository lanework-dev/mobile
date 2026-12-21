import Foundation
import LaneworkPairing

/// The second line of a desktop's row in the switcher: where it is, and for a desktop that is not
/// selected, when it was last seen. No separator characters; a comma joins the two.
enum DesktopRowText {
    static func subtitle(
        for desktop: PinnedDesktop, lastSeen: Date?, isSelected: Bool, now: Date = .now
    ) -> String {
        let address = desktop.hosts.first ?? desktop.host
        guard !isSelected, let lastSeen else { return address }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = Locale(identifier: "en_US")
        return "\(address), seen \(formatter.localizedString(for: lastSeen, relativeTo: now))"
    }
}
