/// WebSocket and HTTP client for the Lanework desktop: pinned TLS, ticket
/// auth, one reconnect supervisor and the send outbox.
///
/// Entry point: ``LaneworkClient``. The seams (``TransportSocket``,
/// ``SocketConnector``, ``TicketService``, ``TransportClock``) let tests run
/// everything without a network.
///
/// Nothing in this module prints or logs a ticket, a code, a key, a proof or a pin.
///
/// Note for FE-02: the app target needs `NSLocalNetworkUsageDescription` in its
/// Info.plist for LAN access. It is not set here on purpose (App files are out of scope).
public enum LaneworkTransport {
    /// The module name, used by the placeholder test.
    public static let name = "LaneworkTransport"
}
