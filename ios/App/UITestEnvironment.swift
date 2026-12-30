#if DEBUG
    import Foundation
    import LaneworkFeatures
    import LaneworkPairing
    import LaneworkStore

    /// The one hook for the XCUITest smoke tests (`ios/UITests`). It exists only in builds that
    /// define `DEBUG` (the Dev variant), so Preview and Release do not contain it.
    ///
    /// The launch argument `-lanework-ui-test` swaps the Keychain stores and the on-disk cache for
    /// in-memory ones, so every launch starts unpaired and leaves nothing behind. Nothing else
    /// changes: the app still pairs and connects over real TLS with the SPKI pin, to whatever
    /// address the pasted pairing link names (the mock desktop on the simulator's loopback).
    @MainActor
    enum UITestEnvironment {
        static var isRequested: Bool {
            ProcessInfo.processInfo.arguments.contains("-lanework-ui-test")
        }

        static func makeModel() -> AppModel {
            let pinned = InMemoryPinnedDesktopStore()
            let keys = InMemoryDeviceKeyStore()
            // swiftlint:disable:next force_try
            let store = LaneworkStore(modelContainer: try! LaneworkStore.makeContainer(inMemory: true))
            let pairing = PairingModel(keyStore: keys, pinned: pinned, deviceName: "UI test iPhone")
            return AppModel(
                pairing: pairing, pinned: pinned, wiper: store, freshness: StoreFreshness(store: store),
                cache: store,
                makeConnection: { desktop in
                    AppEnvironment.liveClient(
                        for: desktop, store: store, keyProvider: { try await keys.loadOrCreateKey() })
                })
        }
    }
#endif
