import Foundation
import LaneworkProtocol

/// Why the supervisor stopped on its own. Each needs the user, so none retries.
public enum StopReason: Equatable, Sendable {
    /// The server key is not the pinned one: "this is not your Mac".
    case pinMismatch
    /// The Mac revoked this device (close 4403 `revoked`, or a refused ticket): forget the pairing.
    case revoked
    /// The Mac's kill switch is on (close 4403 `kill_switch`): the pairing stays.
    case disabled
    /// Close 4403 and the `closing` event was lost, so revoked and kill switch are not told apart.
    case revokedOrDisabled
    /// A newer socket of this device took over (4409). The phone does not fight for it.
    case replaced
    /// The user cancelled the biometric prompt. Nothing retries until ``LaneworkClient/resume()``.
    case authenticationCancelled
}

/// Transport health only. Data freshness is a separate state (LaneworkStore stamps).
public enum ConnectionState: Equatable, Sendable {
    /// ``LaneworkClient/start()`` was not called, or ``LaneworkClient/stop()`` was.
    case idle
    /// The first attempt, or an immediate one after a reauth, the 12 hour cap or a failed probe.
    case connecting
    /// Waiting before the next attempt.
    case waiting(attempt: Int, delay: Duration)
    /// Hello answered; commands flow.
    case connected(Endpoint)
    case stopped(StopReason)
}

/// Things Features may need to act on that are not frames.
public enum TransportNotice: Equatable, Sendable {
    /// The desktop restarted (new epoch). Cursors are dropped in the Store:
    /// subscribe again without `after` to take a snapshot.
    case snapshotRequired
    /// The desktop moved to another port (`endpoint_changed`). Save it with the pairing.
    case endpointChanged(port: UInt16)
    /// The desktop answered an outbox command. `held` is true when a `sessions.send` is held for
    /// approval on the Mac: it is not sent yet. A result without the flag counts as not held.
    case outboxDelivered(clientId: String, held: Bool = false)
    /// A held prompt was recorded, ended or lost to a new desktop run: read
    /// ``LaneworkClient/heldSends(conversation:)``.
    case sendEnded
    /// The desktop refused an outbox command for good; it left the queue.
    case outboxRejected(clientId: String, code: String)
}

/// An outbox command the desktop answered in a way the person still has to hear about: a prompt it
/// holds for approval, or one it refused. Kept in memory since launch, so a screen opened after the
/// answer came (for example after a relaunch, when the queue drained before any screen listened)
/// can still show it. A prompt that was simply accepted needs no record: it is a turn.
public struct SettledOutboxItem: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case held
        case rejected(code: String)
    }

    public let clientId: String
    public let method: MobileMethod
    public let params: JSONValue
    public let outcome: Outcome
}

/// A command waiting for a socket. Only `sessions.send` and `sessions.stop` may wait here.
public struct OutboxItem: Equatable, Sendable {
    public let clientId: String
    public let method: MobileMethod
    public let params: JSONValue
}
