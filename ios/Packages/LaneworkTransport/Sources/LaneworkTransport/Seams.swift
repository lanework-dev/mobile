import Foundation
import LaneworkProtocol

/// Where to reach the desktop: one host and one port.
public struct Endpoint: Equatable, Hashable, Sendable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    /// `https://host:port/path`, with IPv6 literals bracketed.
    public func url(scheme: String = "https", path: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = Int(port)
        components.path = path
        return components.url
    }
}

/// The paths the desktop serves (contracts `ticket.ts`, `pairing.ts`).
public enum TransportPaths {
    public static let hello = "/v1/hello"
    public static let pair = "/v1/pair"
    public static let ticket = "/v1/ticket"
    public static let socket = "/v1/socket"
}

/// The WebSocket subprotocol and the ticket prefix (contracts `ticket.ts`).
public enum TransportSubprotocol {
    public static let version = "lw.v1"
    public static let ticketPrefix = "ticket."

    /// The offered list: `lw.v1, ticket.<ticket>`. Never put it in a URL or a log line.
    public static func offered(ticket: String) -> [String] {
        [version, ticketPrefix + ticket]
    }
}

/// The ways transport fails. None of them carries a secret.
public enum TransportError: Error, Equatable, Sendable {
    /// The server key does not match the pin: this is not your Mac. Never retried.
    case pinMismatch
    /// `POST /v1/ticket` answered with this HTTP status.
    case ticketRefused(status: Int)
    /// A ticket answer or a frame this build cannot read.
    case badResponse
    /// No live socket; the command was not sent.
    case notConnected
    /// No answer in time.
    case timeout
    /// The socket ended while the request waited.
    case connectionLost
    /// A permission answer (or any method but a send) cannot wait in the outbox.
    case notQueueable(method: String)
    /// The command's params carry no `clientId`.
    case missingClientId
    /// The device could not sign the command proof.
    case proofFailed
    /// A network failure, with no detail kept.
    case network
    /// The user cancelled Face ID, Touch ID or the passcode when the device key asked.
    case authenticationCancelled
}

/// A socket that ended, with the close code when the peer sent one.
public struct SocketClosure: Error, Equatable, Sendable {
    public let code: Int?

    public init(code: Int?) { self.code = code }
}

/// One open WebSocket carrying JSON text frames. Fake it in tests.
public protocol TransportSocket: Sendable {
    func send(_ text: String) async throws
    /// The next text frame. Throws ``SocketClosure`` once the socket is closed,
    /// and also after ``close(code:)``.
    func receive() async throws -> String
    func close(code: Int) async
}

/// Opens a WebSocket. The real one checks the SPKI pin and throws
/// ``TransportError/pinMismatch``; a fake just returns a socket.
public protocol SocketConnector: Sendable {
    func open(endpoint: Endpoint, subprotocols: [String]) async throws -> any TransportSocket
}

/// Mints the 60 second single-use socket ticket (`POST /v1/ticket`, empty body).
public protocol TicketService: Sendable {
    /// - Parameter authorization: the full `Authorization` header value (`Lanework-Proof <JWS>`).
    /// - Returns: the ticket, base64url. A secret: never log it.
    func mintTicket(endpoint: Endpoint, authorization: String) async throws -> String
}

/// Time, injectable.
public protocol TransportClock: Sendable {
    func now() -> Date
    /// Throws `CancellationError` when the task is cancelled.
    func sleep(for duration: Duration) async throws
}

public struct SystemTransportClock: TransportClock {
    public init() {}
    public func now() -> Date { Date() }
    public func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}

/// Reconnect delay: exponential with full jitter.
public struct Backoff: Sendable {
    public var base: Duration
    public var cap: Duration
    /// Returns a value in `0...1`. Injectable for tests.
    public var jitter: @Sendable () -> Double

    public init(
        base: Duration = .seconds(1), cap: Duration = .seconds(30),
        jitter: @escaping @Sendable () -> Double = { Double.random(in: 0...1) }
    ) {
        self.base = base
        self.cap = cap
        self.jitter = jitter
    }

    /// The delay before attempt `attempt` (1 for the first retry): a random
    /// share of `min(cap, base * 2^(attempt-1))`, never below 10% of it so a
    /// retry is never a hot loop.
    public func delay(attempt: Int) -> Duration {
        let exponent = max(0, min(attempt - 1, 20))
        let ceiling = min(cap.seconds, base.seconds * Double(1 << exponent))
        let share = 0.1 + 0.9 * min(1, max(0, jitter()))
        return .seconds(ceiling * share)
    }
}

extension Duration {
    fileprivate var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

/// What the supervisor needs to know about the desktop and this phone.
public struct TransportConfiguration: Sendable {
    public var desktopId: String
    public var deviceId: String
    /// Hosts to try in order: the MagicDNS name first, then the address.
    public var hosts: [String]
    /// The port from the pairing link (default 38842).
    public var port: UInt16
    public var client: ClientInfo
    public var capabilities: [String]
    /// The desktop closes a socket after 12 hours; the phone reconnects a minute earlier.
    public var socketLifetime: Duration
    public var probeTimeout: Duration
    public var requestTimeout: Duration
    public var backoff: Backoff

    /// The default port and the distance to the fallback port.
    public static let defaultPort: UInt16 = 38842
    public static let portFallbackOffset: UInt16 = 10

    public init(
        desktopId: String, deviceId: String, hosts: [String],
        port: UInt16 = TransportConfiguration.defaultPort,
        client: ClientInfo, capabilities: [String] = [],
        socketLifetime: Duration = .seconds(12 * 3600 - 60), probeTimeout: Duration = .seconds(5),
        requestTimeout: Duration = .seconds(15), backoff: Backoff = Backoff()
    ) {
        self.desktopId = desktopId
        self.deviceId = deviceId
        self.hosts = hosts
        self.port = port
        self.client = client
        self.capabilities = capabilities
        self.socketLifetime = socketLifetime
        self.probeTimeout = probeTimeout
        self.requestTimeout = requestTimeout
        self.backoff = backoff
    }
}
