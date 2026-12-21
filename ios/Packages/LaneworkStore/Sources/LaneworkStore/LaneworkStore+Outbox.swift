import Foundation
import SwiftData

extension LaneworkStore {
    // MARK: Outbox

    /// Stores a command for sending later. The same `clientId` is kept once. Throws
    /// ``OutboxError/notQueueable(method:)`` for anything but a prompt or a stop.
    public func addOutbox(desktopId: String, entry: OutboxEntry) throws {
        guard OutboxPolicy.queueableMethods.contains(entry.method) else {
            throw OutboxError.notQueueable(method: entry.method)
        }
        let key = Self.cursorKey(desktopId, entry.clientId)
        if try fetchOne(CachedOutbox.self, #Predicate { $0.key == key }) != nil { return }
        let top = try modelContext.fetch(
            FetchDescriptor<CachedOutbox>(
                predicate: #Predicate { $0.desktopId == desktopId },
                sortBy: [SortDescriptor(\.order, order: .reverse)])
        ).first?.order
        modelContext.insert(
            CachedOutbox(
                key: key, desktopId: desktopId, clientId: entry.clientId, method: entry.method,
                payload: entry.payload, order: (top ?? 0) + 1, createdAt: entry.createdAt))
        try modelContext.save()
    }

    /// Removes a command once the desktop answered it.
    public func removeOutbox(desktopId: String, clientId: String) throws {
        let key = Self.cursorKey(desktopId, clientId)
        if let row = try fetchOne(CachedOutbox.self, #Predicate { $0.key == key }) {
            modelContext.delete(row)
            try modelContext.save()
        }
    }

    /// The queue, oldest first.
    public func outbox(desktopId: String) throws -> [OutboxEntry] {
        try modelContext.fetch(
            FetchDescriptor<CachedOutbox>(
                predicate: #Predicate { $0.desktopId == desktopId }, sortBy: [SortDescriptor(\.order)])
        ).map {
            OutboxEntry(
                clientId: $0.clientId, method: $0.method, payload: $0.payload, createdAt: $0.createdAt)
        }
    }

    /// Drops the queue of one desktop (also part of ``wipe(desktopId:)``).
    public func wipeOutbox(desktopId: String) throws {
        try modelContext.delete(model: CachedOutbox.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.save()
    }
}
