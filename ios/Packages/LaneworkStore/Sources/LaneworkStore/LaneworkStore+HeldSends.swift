import Foundation
import SwiftData

extension LaneworkStore {
    // MARK: Held sends

    /// Saves the held-send ledger of a desktop, replacing the last one. The store keeps the bytes and
    /// does not read them: the transport owns their shape.
    public func saveHeldLedger(desktopId: String, payload: Data, at now: Date) throws {
        if let row = try fetchOne(CachedHeldLedger.self, #Predicate { $0.desktopId == desktopId }) {
            row.payload = payload
            row.updatedAt = now
        } else {
            modelContext.insert(CachedHeldLedger(desktopId: desktopId, payload: payload, updatedAt: now))
        }
        try modelContext.save()
    }

    /// The saved ledger, or nil when there is none.
    public func heldLedger(desktopId: String) throws -> Data? {
        try fetchOne(CachedHeldLedger.self, #Predicate { $0.desktopId == desktopId })?.payload
    }

    /// Drops the ledger of one desktop (also part of ``wipe(desktopId:)``).
    public func wipeHeldLedger(desktopId: String) throws {
        try modelContext.delete(model: CachedHeldLedger.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.save()
    }
}
