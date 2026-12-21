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
        let handoff = AuthorizationHandoff()
        // One Face ID check, shared by every desktop's client, so switching asks nothing. It lasts
        // until the app goes to the background. A check the app lock just passed is reused.
        let launchKey = LaunchKey {
            guard
                let key = try await keys.authorizedKey(
                    reason: "Connect to your Mac", context: handoff.take()?.context)
            else { throw PairingError.keyUnavailable }
            return key
        }
        // Allow once lets a tool run on the Mac: it asks again right before it is signed.
        let stepUp = LaunchSigner.StepUp(
            willPrompt: { keys.storedProtection() == .secureEnclave },
            authorize: {
                guard let key = try await keys.authorizedKey(reason: "Allow this tool call on your Mac")
                else { throw PairingError.keyUnavailable }
                return key
            })
        let settings = AppLockSettings()
        let lock = AppLock(
            isRequired: { settings.requireFaceID },
            authenticate: { await DeviceOwnerCheck.unlock(handoff: handoff) })
        let pairing = PairingModel(
            keyStore: keys, pinned: pinned, deviceName: UIDevice.current.name)
        let model = AppModel(
            pairing: pairing, pinned: pinned, wiper: store, freshness: StoreFreshness(store: store),
            cache: store,
            selection: UserDefaultsDesktopSelection(),
            makeConnection: { desktop in
                liveClient(
                    for: desktop, store: store,
                    signer: launchKey.signer(deviceId: desktop.deviceId ?? "", stepUp: stepUp))
            })
        return AppServices(
            model: model, lock: lock,
            endAuthorization: {
                handoff.clear()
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

/// The check the app lock shows. A passed check is handed to the next key load, so connecting
/// right after unlocking does not ask again.
enum DeviceOwnerCheck {
    static func unlock(handoff: AuthorizationHandoff) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode on this phone: there is nothing to unlock with (and no enclave key either).
            return (error as? LAError)?.code == .passcodeNotSet
        }
        do {
            _ = try await context.evaluatePolicy(
                .deviceOwnerAuthentication, localizedReason: "Unlock Lanework")
            handoff.put(AuthorizationContext(context))
            return true
        } catch {
            return false
        }
    }
}
