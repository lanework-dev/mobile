import Foundation
import LaneworkPairing
import LaneworkTransport
import Observation

/// Forgetting one desktop: asks the Mac to remove this phone, stops the connection, then deletes the
/// desktop's saved data, queued sends and pin. The device key stays, so pairing again makes no new key.
///
/// Unpairing asks Face ID (or the passcode) right before the revoke is signed, like Allow once. If the
/// person turns it down, nothing is sent and nothing is removed.
///
/// It does not choose what the app shows next; ``AppModel`` does.
@MainActor
@Observable
final class DesktopRemoval {
    /// The last removal could not delete the data and left the desktop paired.
    private(set) var failed = false

    private let pinned: any PinnedDesktopStore
    private let wiper: any DesktopDataWiping
    private let revokeTimeout: Duration
    private let connectWait: Duration
    /// How long a Face ID prompt may stay up before the removal stops waiting for it.
    private static let promptWait = Duration.seconds(60)

    init(
        pinned: any PinnedDesktopStore, wiper: any DesktopDataWiping, revokeTimeout: Duration,
        connectWait: Duration
    ) {
        self.pinned = pinned
        self.wiper = wiper
        self.revokeTimeout = revokeTimeout
        self.connectWait = connectWait
    }

    func clearFailure() {
        failed = false
    }

    /// Revokes on the Mac (best effort), stops `session`, and wipes the data and the pin of `desktop`.
    /// Returns false when the wipe fails (``failed`` is set) or when the person turned Face ID down
    /// (nothing changed): the caller reconnects.
    func removeData(of desktop: PinnedDesktop, session: DesktopSession) async -> Bool {
        failed = false
        guard await revokeOnTheMac(session) else { return false }
        await session.invalidate()
        await session.client?.clearOutbox()
        do {
            try await wiper.wipe(desktopId: desktop.desktopId)
            try await pinned.remove(id: desktop.desktopId)
            return true
        } catch {
            failed = true
            return false
        }
    }

    /// Best effort: an older Mac, no connection, a refusal or a slow answer all just return true.
    /// Returns false only when Face ID was turned down, so the whole removal stops there.
    private func revokeOnTheMac(_ session: DesktopSession) async -> Bool {
        guard let client = session.client else { return true }
        await session.waitUntilConnected(for: connectWait)
        guard await client.supportsDeviceRevoke() else { return true }
        // Not a task group: a call that ignores cancellation must not hold the removal back.
        let (outcomes, finish) = AsyncStream.makeStream(of: Bool.self)
        let call = Task {
            do {
                try await client.revokeThisDevice()
                finish.yield(true)
            } catch TransportError.authenticationCancelled {
                finish.yield(false)
            } catch {
                finish.yield(true)
            }
        }
        // The Face ID prompt is inside the call, so the timer is longer when there is one.
        let wait = client.revokeAsksFaceID ? revokeTimeout + Self.promptWait : revokeTimeout
        let timer = Task {
            try? await Task.sleep(for: wait)
            finish.yield(true)
        }
        var proceed = true
        for await outcome in outcomes {
            proceed = outcome
            break
        }
        call.cancel()
        timer.cancel()
        return proceed
    }
}
