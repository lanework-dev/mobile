/// What the phone says about itself. Display and diagnostics only.
public struct ClientInfo: Codable, Hashable, Sendable {
    /// App name.
    public var app: String
    /// Build number.
    public var build: String
    /// `ios`, later `android`.
    public var platform: String

    /// Creates client info.
    public init(app: String, build: String, platform: String = "ios") {
        self.app = app
        self.build = build
        self.platform = platform
    }
}

/// `hello`'s params: the first message on a socket.
///
/// `protocol` is the highest version the phone speaks, a single integer in the
/// contracts (not a `{min,max}` range): the chosen version is the lower of the two.
public struct Hello: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.hello
    /// The desktop's answer.
    public typealias Result = HelloResult

    /// Idempotency key.
    public var clientId: String
    /// The phone.
    public var client: ClientInfo
    /// The highest protocol version the phone speaks.
    public var `protocol`: Int
    /// The capabilities the phone understands.
    public var capabilities: [String]

    /// Creates a hello.
    public init(
        clientId: String = MobileID.make(), client: ClientInfo,
        protocol: Int = LaneworkProtocol.version, capabilities: [String]
    ) {
        self.clientId = clientId
        self.client = client
        self.protocol = `protocol`
        self.capabilities = capabilities
    }
}

/// The caps in force on this desktop.
public struct HelloLimits: Codable, Hashable, Sendable {
    /// Largest request frame, in bytes.
    public var requestBytes: Int
    /// Largest desktop frame, in bytes.
    public var frameBytes: Int
    /// Subscriptions per socket.
    public var subscriptions: Int
    /// Turns in a snapshot.
    public var snapshotTurns: Int
    /// Characters per turn.
    public var turnTextChars: Int
    /// Cards per board page.
    public var boardCards: Int
}

/// The desktop app.
public struct DesktopInfo: Codable, Hashable, Sendable {
    /// A random 128-bit id, base64url.
    public var id: String
    /// Shown as untrusted text.
    public var name: String
    /// The desktop app version.
    public var version: String
}

/// One paired phone as it sees itself. `projects` are the ids it may see.
public struct DeviceView: Codable, Hashable, Sendable {
    /// The device id.
    public var id: String
    /// Shown as untrusted text, at most 60 characters.
    public var name: String
    /// What the device may do.
    public var scopes: [Scope]
    /// Project ids shared with the device.
    public var projects: [String]
    /// ISO-8601 instant of pairing.
    public var createdAt: String
    /// ISO-8601 instant, or nil.
    public var lastSeenAt: String?
}

/// `hello`'s result. A new `epoch` means drop every cursor and take snapshots.
public struct HelloResult: Codable, Hashable, Sendable {
    /// The version both speak.
    public var `protocol`: Int
    /// A random id per desktop app run.
    public var epoch: String
    /// The desktop's clock, ISO-8601.
    public var serverTime: String
    /// The desktop.
    public var desktop: DesktopInfo
    /// What the desktop supports; any string.
    public var capabilities: [String]
    /// This device's record.
    public var device: DeviceView
    /// The caps in force.
    public var limits: HelloLimits

    /// Whether the desktop named `capability`.
    public func supports(_ capability: String) -> Bool {
        Capability.hasCapability(capability, in: capabilities)
    }
}

/// `ping`'s result: the desktop's clock.
public struct PingResult: Codable, Hashable, Sendable {
    /// ISO-8601 instant.
    public var serverTime: String
}
