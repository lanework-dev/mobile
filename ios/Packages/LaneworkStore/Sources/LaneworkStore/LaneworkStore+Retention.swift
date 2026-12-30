import Foundation
import SwiftData

/// How long the cache keeps a conversation nobody touched.
public enum StoreRetention {
    /// A conversation untouched for 30 days is dropped: its events, cursor, draft and freshness.
    public static let maxAge: TimeInterval = 30 * 24 * 60 * 60

    static func cutoff(now: Date) -> Date { now.addingTimeInterval(-maxAge) }
}

extension LaneworkStore {
    // MARK: Retention

    /// Drops every conversation last touched before `cutoff`. A conversation is touched when its
    /// cursor is confirmed (a snapshot or new events) or its draft is edited. Returns how many
    /// conversations were dropped. Runs at launch on its own; public for tests.
    @discardableResult
    public func prune(olderThan cutoff: Date) throws -> Int {
        let dropped = try Self.prune(modelContext, before: cutoff)
        try modelContext.save()
        return dropped
    }

    static func prune(_ context: ModelContext, before cutoff: Date) throws -> Int {
        // Conversation key (desktop, conversation) -> its parts.
        var stale: [String: (desktopId: String, conversationId: String)] = [:]
        let cursors = try context.fetch(
            FetchDescriptor<CachedCursor>(predicate: #Predicate { $0.confirmedAt < cutoff }))
        for cursor in cursors {
            stale[cursor.key] = (cursor.desktopId, cursor.conversationId)
        }
        // A draft with no cursor is a conversation of its own.
        let drafts = try context.fetch(
            FetchDescriptor<CachedDraft>(predicate: #Predicate { $0.updatedAt < cutoff }))
        for draft in drafts where stale[draft.key] == nil {
            let key = draft.key
            let cursors = FetchDescriptor<CachedCursor>(predicate: #Predicate { $0.key == key })
            if try context.fetchCount(cursors) == 0 {
                stale[key] = (draft.desktopId, draft.conversationId)
            }
        }
        var dropped = 0
        for (key, (desktopId, conversationId)) in stale {
            // A draft edited since keeps the conversation.
            let draftTouched = try context.fetchCount(
                FetchDescriptor<CachedDraft>(
                    predicate: #Predicate { $0.key == key && $0.updatedAt >= cutoff }))
            guard draftTouched == 0 else { continue }
            let stamp = [desktopId, FreshnessScope.transcript(conversationId: conversationId).rawValue]
                .joined(separator: "\u{1F}")
            try context.delete(
                model: CachedEvent.self,
                where: #Predicate { $0.desktopId == desktopId && $0.conversationId == conversationId })
            try context.delete(model: CachedCursor.self, where: #Predicate { $0.key == key })
            try context.delete(model: CachedDraft.self, where: #Predicate { $0.key == key })
            try context.delete(model: CachedFreshness.self, where: #Predicate { $0.key == stamp })
            dropped += 1
        }
        return dropped
    }
}
