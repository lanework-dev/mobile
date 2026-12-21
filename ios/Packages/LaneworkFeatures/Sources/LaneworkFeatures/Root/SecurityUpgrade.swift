import Foundation
import LaneworkPairing

/// Replaces a device key made by an earlier build.
///
/// That key was created with `.userPresence`, so every signature, and so every connection, asked
/// Face ID. It cannot be made prompt-free, and the Mac only knows its public half, so the phone gets
/// a new key and must pair again. Runs at launch, before the desktops are read.
///
/// If a desktop record cannot be removed nothing else is touched: the old key still works (the
/// system asks Face ID when it signs) and the next launch tries again.
struct SecurityUpgrade: Sendable {
    let keys: any DeviceKeyStore
    let pinned: any PinnedDesktopStore
    let wiper: any DesktopDataWiping
    let hasLegacyKey: @Sendable () -> Bool

    /// True when the old key was found and the phone was reset to unpaired.
    func runIfNeeded() async -> Bool {
        guard hasLegacyKey() else { return false }
        guard let desktops = try? await pinned.all() else { return false }
        for desktop in desktops {
            // A cache that cannot be wiped is only stale data of the same Mac; it must not stop the reset.
            try? await wiper.wipe(desktopId: desktop.desktopId)
            do {
                try await pinned.remove(id: desktop.desktopId)
            } catch {
                return false
            }
        }
        // If this fails, pairing replaces the key anyway (`createKey` deletes the stored one first).
        try? await keys.deleteKey()
        return true
    }
}
