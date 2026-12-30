import Foundation
import LaneworkStore

/// Where the outbox lives between launches. The real one is ``StoreOutbox``; tests use a fake.
/// Only prompts and stops are ever added: the client refuses anything else before it gets here.
public protocol OutboxPersisting: Sendable {
    func add(_ entry: OutboxEntry) async throws
    func remove(clientId: String) async throws
    /// Oldest first.
    func list() async throws -> [OutboxEntry]
    /// Drops the whole queue (unpair).
    func wipe() async throws
}

/// Where the held-send ledger of one desktop is kept between launches (the store that keeps the outbox).
public protocol HeldSendPersisting: Sendable {
    func load() async throws -> Data?
    func save(_ payload: Data) async throws
    func wipe() async throws
}

/// The held-send ledger of one desktop in `LaneworkStore`.
public struct StoreHeldSends: HeldSendPersisting {
    private let store: LaneworkStore
    private let desktopId: String

    public init(store: LaneworkStore, desktopId: String) {
        self.store = store
        self.desktopId = desktopId
    }

    public func load() async throws -> Data? { try await store.heldLedger(desktopId: desktopId) }

    public func save(_ payload: Data) async throws {
        try await store.saveHeldLedger(desktopId: desktopId, payload: payload, at: Date())
    }

    public func wipe() async throws { try await store.wipeHeldLedger(desktopId: desktopId) }
}

/// The outbox of one desktop in `LaneworkStore`.
public struct StoreOutbox: OutboxPersisting {
    private let store: LaneworkStore
    private let desktopId: String

    public init(store: LaneworkStore, desktopId: String) {
        self.store = store
        self.desktopId = desktopId
    }

    public func add(_ entry: OutboxEntry) async throws {
        try await store.addOutbox(desktopId: desktopId, entry: entry)
    }

    public func remove(clientId: String) async throws {
        try await store.removeOutbox(desktopId: desktopId, clientId: clientId)
    }

    public func list() async throws -> [OutboxEntry] {
        try await store.outbox(desktopId: desktopId)
    }

    public func wipe() async throws {
        try await store.wipeOutbox(desktopId: desktopId)
    }
}
