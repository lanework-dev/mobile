import Foundation
import LaneworkFeatures
import LaneworkPairing
import LaneworkProtocol
import LaneworkStore
import LaneworkTransport
import LocalAuthentication
import UIKit

/// What the composition root holds: the app model, the app lock, and the hook that ends the
/// Face ID authorisation when the scene goes to the background.
@MainActor
struct AppServices {
    let model: AppModel
    let lock: AppLock
    /// Forgets the authorised device key on every client and invalidates its `LAContext`.
    let endAuthorization: @Sendable () async -> Void
}

/// Builds the real services: Keychain, the SwiftData store and the live client.
@MainActor
enum AppEnvironment {
    static func make() -> AppServices {
        #if DEBUG
            if UITestEnvironment.isRequested {
                return AppServices(
                    model: UITestEnvironment.makeModel(), lock: .disabled(), endAuthorization: {})
            }
        #endif
        let pinned = KeychainPinnedDesktopStore()
        let keys = KeychainDeviceKeyStore()
        // Before anything reads the Keychain or creates the store: a new install forgets the pairing
        // the Keychain kept from a deleted copy of the app. An upgrade never does.
        FirstLaunchReset(hasEarlierData: { FirstLaunchReset.sandboxHasEarlierData() }).run {
            try pinned.removeAll()
            try keys.removeAll()
        }
        let store = makeStore()
        // The device key signs without Face ID, so connecting never prompts. It is loaded once and
        // shared by every desktop's client.
        let launchKey = LaunchKey {
            guard let key = try await keys.existingKey() else { throw PairingError.keyUnavailable }
            return key
        }
        // Allow once lets a tool run on the Mac and Unpair removes this phone from it: the app asks
        // Face ID itself, every time, right before the command is signed.
        let stepUp = LaunchSigner.StepUp(
            willPrompt: { DeviceOwnerCheck.canPrompt() },
            confirm: { purpose in
                let reason =
                    purpose == .unpair
                    ? "Unpair this iPhone from your Mac" : "Allow this tool call on your Mac"
                guard await DeviceOwnerCheck.confirm(reason: reason) else {
                    throw LAError(.userCancel)
                }
            })
        let settings = AppLockSettings()
        let lock = AppLock(
            isRequired: { settings.requireFaceID },
            authenticate: { await DeviceOwnerCheck.unlock() })
        let pairing = PairingModel(
            keyStore: keys, pinned: pinned, deviceName: UIDevice.current.name,
            securityNotice: SecurityUpdateNotice())
        let model = AppModel(
            pairing: pairing, pinned: pinned, wiper: store, freshness: StoreFreshness(store: store),
            cache: store,
            selection: UserDefaultsDesktopSelection(),
            legacyKey: (keys, { keys.hasLegacyKey() }),
            makeConnection: { desktop in
                liveClient(
                    for: desktop, store: store,
                    signer: launchKey.signer(deviceId: desktop.deviceId ?? "", stepUp: stepUp))
            })
        return AppServices(
            model: model, lock: lock,
            endAuthorization: {
                await launchKey.forget()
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

    /// `keyProvider` hands over the device key (the UI test build: a software key, no prompt).
    nonisolated static func liveClient(
        for desktop: PinnedDesktop, store: LaneworkStore, keyProvider: @escaping LaunchSigner.Provider
    ) -> LaneworkClient {
        liveClient(
            for: desktop, store: store,
            signer: LaunchSigner(deviceId: desktop.deviceId ?? "", provider: keyProvider))
    }

    /// `signer` signs the tickets and command proofs; it asks Face ID as its provider decides.
    nonisolated static func liveClient(
        for desktop: PinnedDesktop, store: LaneworkStore, signer: LaunchSigner
    ) -> LaneworkClient {
        let deviceId = desktop.deviceId ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let configuration = TransportConfiguration(
            desktopId: desktop.desktopId, deviceId: deviceId, hosts: desktop.hosts, port: desktop.port,
            client: ClientInfo(app: "Lanework", build: build), capabilities: Capability.phone)
        return LaneworkClient.live(
            configuration: configuration, pin: desktop.spkiPin, launchSigner: signer,
            commandSigner: { method, clientId, params in
                try await signer.commandProof(method: method, clientId: clientId, params: params)
            }, store: store)
    }
}

/// The app's own Face ID (or passcode) checks: the app lock and the one before Allow once. The
/// device key itself asks for nothing.
enum DeviceOwnerCheck {
    /// Whether the phone can ask (it has a passcode). Without one there is nothing to ask with.
    static func canPrompt() -> Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// A new check every call: true when the person passed it.
    static func confirm(reason: String) async -> Bool {
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }

    static func unlock() async -> Bool {
        var error: NSError?
        guard LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode on this phone: there is nothing to unlock with.
            return (error as? LAError)?.code == .passcodeNotSet
        }
        return await confirm(reason: "Unlock Lanework")
    }
}
