import Foundation
import LaneworkDesign
import LaneworkPairing
import LaneworkProtocol
import LaneworkStore
import LaneworkTransport

/// What the app needs from the live client of one desktop. `LaneworkClient` is the real one.
public protocol DesktopConnection: Sendable {
    func states() async -> AsyncStream<ConnectionState>
    func notices() async -> AsyncStream<TransportNotice>
    func start() async
    func stop() async
    func resume() async
    func appDidBecomeActive() async
    func clearOutbox() async
    /// Whether the Mac is connected and lists `device.revoke`. An older Mac does not.
    func supportsDeviceRevoke() async -> Bool
    /// Whether the revoke asks for Face ID before it is signed (the prompt has no time limit of ours).
    var revokeAsksFaceID: Bool { get }
    /// Asks the Mac to remove this phone's device row. The Mac then closes the socket. Throws
    /// `TransportError.authenticationCancelled` when the person turned Face ID down: nothing was sent.
    func revokeThisDevice() async throws
}

extension DesktopConnection {
    public var revokeAsksFaceID: Bool { false }
}

/// Everything the app uses of one desktop's live client. `makeConnection` returns it, so a client
/// that lacks a feature fails to compile instead of silently dropping the feature at run time.
public typealias DesktopClient = DesktopConnection & SessionsBackend & ApprovalsBackend & AssistantBackend

extension LaneworkClient: DesktopConnection {
    public nonisolated var revokeAsksFaceID: Bool { allowOnceAsksFaceID }

    public func supportsDeviceRevoke() async -> Bool {
        desktopSupports(Capability.deviceRevoke)
    }
}

/// Deletes what the Store holds for a desktop. `LaneworkStore` is the real one.
public protocol DesktopDataWiping: Sendable {
    func wipe(desktopId: String) async throws
}

extension LaneworkStore: DesktopDataWiping {}

/// The last time data of a desktop was confirmed live. `LaneworkStore` is the real one.
public protocol FreshnessReading: Sendable {
    func lastConfirmed(desktopId: String) async -> Date?
}

/// Reads the newest freshness stamp of the session list.
public struct StoreFreshness: FreshnessReading {
    private let store: LaneworkStore

    public init(store: LaneworkStore) { self.store = store }

    public func lastConfirmed(desktopId: String) async -> Date? {
        try? await store.lastConfirmed(desktopId: desktopId, scope: .list(.session, scope: "all"))
    }
}

extension ConnectionState {
    /// The transport half of the banner. Data freshness is separate.
    public var health: TransportHealth {
        switch self {
        case .idle, .connecting: .connecting
        case .waiting: .reconnecting
        case .connected: .connected
        case .stopped: .offline
        }
    }
}

extension StopReason {
    /// The desktop no longer accepts this phone, so only pairing again can help.
    public var isRemoval: Bool {
        switch self {
        case .revoked, .revokedOrDisabled: true
        case .pinMismatch, .disabled, .replaced, .authenticationCancelled: false
        }
    }

    /// The Settings heading for a removal. Not the transport's "Desktop unreachable".
    public static let removedTitle = "Removed by your Mac"

    /// A sentence for Settings. Never mentions a secret.
    public var message: String {
        switch self {
        case .pinMismatch: "This is not your Mac. The connection was stopped and nothing was sent."
        case .revoked, .revokedOrDisabled:
            "Your Mac removed this phone or turned mobile access off. Pair again to reconnect."
        case .disabled: "Mobile access is switched off on your Mac."
        case .replaced: "Another copy of this app connected to your Mac."
        case .authenticationCancelled: "Connecting needs Face ID or your passcode."
        }
    }

    /// Whether trying again can help without the user changing anything on the Mac.
    public var canRetry: Bool {
        switch self {
        case .authenticationCancelled, .replaced, .disabled: true
        case .pinMismatch, .revoked, .revokedOrDisabled: false
        }
    }
}
