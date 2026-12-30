import Foundation

/// A desktop this phone paired with. The pin is the trust anchor: a TLS server
/// whose key does not match it is not this Mac.
public struct PinnedDesktop: Codable, Equatable, Sendable {
    public let desktopId: String
    public let name: String
    public let spkiPin: SPKIPin
    public let host: String
    public let port: UInt16
    /// The id the desktop gave this phone at pairing (`kid` of the ticket proof).
    /// Nil only for a record saved before the id was kept.
    public let deviceId: String?
    /// The MagicDNS name from the link. The phone tries it before `host`.
    public let dnsName: String?

    public init(
        desktopId: String, name: String, spkiPin: SPKIPin, host: String, port: UInt16,
        deviceId: String? = nil, dnsName: String? = nil
    ) {
        self.desktopId = desktopId
        self.name = name
        self.spkiPin = spkiPin
        self.host = host
        self.port = port
        self.deviceId = deviceId
        self.dnsName = dnsName
    }

    /// The record a successful pairing saves. The name falls back to the host.
    public init(link: PairingLink, name: String? = nil, deviceId: String? = nil) {
        self.init(
            desktopId: link.desktopId, name: name ?? link.name ?? link.host,
            spkiPin: link.pin, host: link.host, port: link.port, deviceId: deviceId, dnsName: link.name)
    }

    /// The same desktop on another port (the desktop sent `endpoint_changed`).
    public func moved(toPort port: UInt16) -> PinnedDesktop {
        PinnedDesktop(
            desktopId: desktopId, name: name, spkiPin: spkiPin, host: host, port: port,
            deviceId: deviceId, dnsName: dnsName)
    }

    /// The same desktop under a name the person chose. Kept on this phone only.
    public func renamed(to name: String) -> PinnedDesktop {
        PinnedDesktop(
            desktopId: desktopId, name: name, spkiPin: spkiPin, host: host, port: port,
            deviceId: deviceId, dnsName: dnsName)
    }

    /// Hosts to try in order: the MagicDNS name first, then the address.
    public var hosts: [String] {
        [dnsName, host].compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// Persists pinned desktops.
public protocol PinnedDesktopStore: Sendable {
    /// Saves or replaces the record with the same `desktopId`. Replacing a pin
    /// is a deliberate act (a reset desktop identity), so the caller must ask the user.
    func save(_ desktop: PinnedDesktop) async throws
    func desktop(id: String) async throws -> PinnedDesktop?
    func all() async throws -> [PinnedDesktop]
    func remove(id: String) async throws
}

/// Keychain-backed store, one item per desktop id.
public struct KeychainPinnedDesktopStore: PinnedDesktopStore {
    private let items: KeychainItems

    public init(service: String = "dev.lanework.mobile.desktops") {
        items = KeychainItems(service: service)
    }

    public func save(_ desktop: PinnedDesktop) async throws {
        try items.set(try JSONEncoder().encode(desktop), account: desktop.desktopId)
    }

    public func desktop(id: String) async throws -> PinnedDesktop? {
        try items.get(account: id).map(Self.decode)
    }

    public func all() async throws -> [PinnedDesktop] {
        try items.getAll().map(Self.decode).sorted { $0.name < $1.name }
    }

    public func remove(id: String) async throws {
        try items.remove(account: id)
    }

    /// Deletes every pinned desktop (the first launch after an install).
    public func removeAll() throws {
        try items.removeAll()
    }

    private static func decode(_ data: Data) throws -> PinnedDesktop {
        do {
            return try JSONDecoder().decode(PinnedDesktop.self, from: data)
        } catch {
            throw PairingError.corruptRecord
        }
    }
}

/// An in-memory fake for tests and previews.
public actor InMemoryPinnedDesktopStore: PinnedDesktopStore {
    private var records: [String: PinnedDesktop]

    public init(_ desktops: [PinnedDesktop] = []) {
        records = Dictionary(uniqueKeysWithValues: desktops.map { ($0.desktopId, $0) })
    }

    public func save(_ desktop: PinnedDesktop) { records[desktop.desktopId] = desktop }
    public func desktop(id: String) -> PinnedDesktop? { records[id] }
    public func all() -> [PinnedDesktop] { records.values.sorted { $0.name < $1.name } }
    public func remove(id: String) { records[id] = nil }
}
