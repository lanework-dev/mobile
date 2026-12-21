import Foundation
import LaneworkPairing
import Synchronization

/// The device key after one authorisation, shared by every desktop's client, so switching desktops
/// asks nothing. A client asks again only when it already got the key once (its signature failed,
/// so the authorisation ran out): then the key is loaded anew, which prompts again. A cancelled
/// check caches nothing.
///
/// ``forget()`` ends the authorisation: it invalidates the shared key and makes every
/// ``LaunchSigner`` made by ``signer(deviceId:stepUp:)`` forget its own copy. The app calls it when
/// the scene goes to the background, so the next connect or command asks again.
public actor LaunchKey {
    private let load: @Sendable () async throws -> any DeviceSigningKey
    private var cached: (any DeviceSigningKey)?
    private var served: Set<UUID> = []
    private nonisolated let signers = Mutex<[WeakSigner]>([])
    /// Bumped by ``forget()``, so a load that was in flight then is not kept.
    private var generation = 0

    public init(load: @escaping @Sendable () async throws -> any DeviceSigningKey) { self.load = load }

    /// The authorised key for `client`, loading (and so prompting) when none is kept.
    public func key(for client: UUID) async throws -> any DeviceSigningKey {
        if let cached, served.insert(client).inserted { return cached }
        let started = generation
        let key = try await load()
        guard generation == started else { return key }
        cached = key
        served.removeAll()
        served.insert(client)
        return key
    }

    /// Whether a key is kept now (tests and diagnostics).
    public var isAuthorized: Bool { cached != nil }

    /// A signer for one desktop's client whose provider is this shared key. It is forgotten with
    /// the shared key.
    public nonisolated func signer(deviceId: String, stepUp: LaunchSigner.StepUp? = nil) -> LaunchSigner {
        let client = UUID()
        let signer = LaunchSigner(deviceId: deviceId, stepUp: stepUp) { [weak self] in
            guard let self else { throw TransportError.authenticationCancelled }
            return try await self.key(for: client)
        }
        register(signer)
        return signer
    }

    /// Lets ``forget()`` reach a signer built elsewhere.
    public nonisolated func register(_ signer: LaunchSigner) {
        signers.withLock { list in
            list.removeAll { $0.signer == nil }
            list.append(WeakSigner(signer: signer))
        }
    }

    /// Invalidates the shared authorisation and makes every registered signer forget its key.
    public func forget() async {
        generation += 1
        cached?.invalidateAuthorization()
        cached = nil
        served.removeAll()
        let live = signers.withLock { list in
            list.removeAll { $0.signer == nil }
            return list.compactMap(\.signer)
        }
        for signer in live {
            await signer.forget()
        }
    }

    private struct WeakSigner: Sendable {
        weak var signer: LaunchSigner?
    }
}
