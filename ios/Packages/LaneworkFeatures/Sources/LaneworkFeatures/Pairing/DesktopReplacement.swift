import LaneworkPairing

/// What differs when a link names a desktop this phone has already paired with.
public enum DesktopReplacement: Equatable, Sendable {
    /// The link pins another server key. Either the Mac reset its identity or something is posing
    /// as it (the desktop id is public). Never replaced without an explicit tap.
    case securityKey
    /// Same key, another address. Still asked, since the saved record changes.
    case address

    /// What a link would change about a saved desktop, or nil for a plain re-pair.
    public static func between(_ saved: PinnedDesktop, and link: PairingLink) -> DesktopReplacement? {
        if saved.spkiPin != link.pin { return .securityKey }
        if saved.hosts != PinnedDesktop(link: link).hosts { return .address }
        return nil
    }
}
