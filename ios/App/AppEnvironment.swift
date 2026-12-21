import Foundation
import LaneworkFeatures
import LaneworkPairing
import LaneworkProtocol
import LaneworkStore
import LaneworkTransport
import UIKit

/// Builds the real services: Keychain, the SwiftData store and the live client.
@MainActor
enum AppEnvironment {
    static func makeModel() -> AppModel {
        #if DEBUG
            if UITestEnvironment.isRequested { return UITestEnvironment.makeModel() }
        #endif
        let pinned = KeychainPinnedDesktopStore()
        let keys = KeychainDeviceKeyStore()
        let store = makeStore()
        // One Face ID check per launch, shared by every desktop's client, so switching asks nothing.
        let launchKey = LaunchKey {
            guard let key = try await keys.authorizedKey(reason: "Connect to your Mac") else {
                throw PairingError.keyUnavailable
            }
            return key
        }
        let pairing = PairingModel(
            keyStore: keys, pinned: pinned, deviceName: UIDevice.current.name)
        return AppModel(
            pairing: pairing, pinned: pinned, wiper: store, freshness: StoreFreshness(store: store),
            cache: store,
            selection: UserDefaultsDesktopSelection(),
            makeConnection: { desktop in
                let client = UUID()
                return liveClient(
                    for: desktop, store: store,
                    keyProvider: { try await launchKey.key(for: client) })
            })
    }

    private static func makeStore() -> LaneworkStore {
        do {
            return LaneworkStore(modelContainer: try LaneworkStore.makeContainer())
        } catch {
            // The cache is disposable: fall back to memory so the app still opens.
            // swiftlint:disable:next force_try
            return LaneworkStore(modelContainer: try! LaneworkStore.makeContainer(inMemory: true))
        }
    }

    /// `keyProvider` hands over the device key once per launch (the real one asks Face ID).
    nonisolated static func liveClient(
        for desktop: PinnedDesktop, store: LaneworkStore, keyProvider: @escaping LaunchSigner.Provider
    ) -> LaneworkClient {
        let deviceId = desktop.deviceId ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let configuration = TransportConfiguration(
            desktopId: desktop.desktopId, deviceId: deviceId, hosts: desktop.hosts, port: desktop.port,
            client: ClientInfo(app: "Lanework", build: build), capabilities: Capability.phone)
        // One Face ID check per launch: every ticket and command proof reuses this authorised key.
        let signer = LaunchSigner(deviceId: deviceId, provider: keyProvider)
        return LaneworkClient.live(
            configuration: configuration, pin: desktop.spkiPin, launchSigner: signer,
            commandSigner: { method, clientId, params in
                try await signer.commandProof(method: method, clientId: clientId, params: params)
            }, store: store)
    }
}

/// The device key after the launch's one Face ID check, shared by every desktop's client. A client
/// asks again only when it already got the key once (its signature failed, so the authorisation
/// ran out): then the key is loaded anew, which prompts again. A cancelled check caches nothing.
actor LaunchKey {
    private let load: @Sendable () async throws -> any DeviceSigningKey
    private var cached: (any DeviceSigningKey)?
    private var served: Set<UUID> = []

    init(load: @escaping @Sendable () async throws -> any DeviceSigningKey) { self.load = load }

    func key(for client: UUID) async throws -> any DeviceSigningKey {
        if let cached, served.insert(client).inserted { return cached }
        let key = try await load()
        cached = key
        served.removeAll()
        served.insert(client)
        return key
    }
}
