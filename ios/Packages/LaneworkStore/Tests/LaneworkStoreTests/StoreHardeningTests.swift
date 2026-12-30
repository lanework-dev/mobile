import Foundation
import Testing

@testable import LaneworkStore

private let desk = "desk-1"
private let day: TimeInterval = 24 * 60 * 60
private let now = Date(timeIntervalSince1970: 100 * 24 * 60 * 60)

private func entry(_ seq: Int, _ text: String = "turn") -> EventEntry {
    EventEntry(seq: seq, kind: "turn", payload: Data(text.utf8))
}

/// A fresh Application Support stand-in, removed after the test.
private func temporaryBase() throws -> URL {
    let base = FileManager.default.temporaryDirectory.appending(
        path: "store-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base
}

@Suite("Cache retention")
struct RetentionTests {
    private func store() throws -> LaneworkStore {
        LaneworkStore(modelContainer: try LaneworkStore.makeContainer(inMemory: true))
    }

    @Test func aConversationUntouchedForThirtyDaysIsDropped() async throws {
        let store = try store()
        let old = now.addingTimeInterval(-31 * day)
        try await store.appendEvents(
            desktopId: desk, conversationId: "old", epoch: "e1", events: [entry(1), entry(2)],
            observedAt: old)
        try await store.saveDraft(desktopId: desk, conversationId: "old", text: "half", updatedAt: old)
        try await store.appendEvents(
            desktopId: desk, conversationId: "recent", epoch: "e1", events: [entry(1)],
            observedAt: now.addingTimeInterval(-2 * day))

        let dropped = try await store.prune(olderThan: StoreRetention.cutoff(now: now))
        #expect(dropped == 1)
        #expect(try await store.events(desktopId: desk, conversationId: "old").isEmpty)
        #expect(try await store.cursor(desktopId: desk, conversationId: "old") == nil)
        #expect(try await store.draft(desktopId: desk, conversationId: "old") == nil)
        #expect(
            try await store.lastConfirmed(desktopId: desk, scope: .transcript(conversationId: "old")) == nil)
        #expect(try await store.events(desktopId: desk, conversationId: "recent").count == 1)
    }

    @Test func aRecentDraftKeepsAnOldConversation() async throws {
        let store = try store()
        try await store.appendEvents(
            desktopId: desk, conversationId: "c", epoch: "e1", events: [entry(1)],
            observedAt: now.addingTimeInterval(-40 * day))
        try await store.saveDraft(
            desktopId: desk, conversationId: "c", text: "still typing",
            updatedAt: now.addingTimeInterval(-day))
        #expect(try await store.prune(olderThan: StoreRetention.cutoff(now: now)) == 0)
        #expect(try await store.events(desktopId: desk, conversationId: "c").count == 1)
    }

    @Test func anOldDraftAloneIsDropped() async throws {
        let store = try store()
        try await store.saveDraft(
            desktopId: desk, conversationId: "c", text: "forgotten",
            updatedAt: now.addingTimeInterval(-60 * day))
        #expect(try await store.prune(olderThan: StoreRetention.cutoff(now: now)) == 1)
        #expect(try await store.draft(desktopId: desk, conversationId: "c") == nil)
    }

    @Test func openingTheStoreOnDiskPrunesOldConversations() async throws {
        let base = try temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let files = try StoreFiles.standard(base: base)
        let first = LaneworkStore(
            modelContainer: try LaneworkStore.makeContainer(inMemory: false, files: files, now: now))
        try await first.appendEvents(
            desktopId: desk, conversationId: "old", epoch: "e1", events: [entry(1)],
            observedAt: now.addingTimeInterval(-31 * day))
        try await first.appendEvents(
            desktopId: desk, conversationId: "new", epoch: "e1", events: [entry(1)], observedAt: now)

        let next = LaneworkStore(
            modelContainer: try LaneworkStore.makeContainer(inMemory: false, files: files, now: now))
        #expect(try await next.events(desktopId: desk, conversationId: "old").isEmpty)
        #expect(try await next.events(desktopId: desk, conversationId: "new").count == 1)
    }
}

@Suite("Cache on disk")
struct StoreFilesTests {
    @Test func theCacheHasItsOwnDirectoryLeftOutOfBackups() async throws {
        let base = try temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let files = try StoreFiles.standard(base: base)
        #expect(files.file.deletingLastPathComponent().lastPathComponent == StoreFiles.directoryName)
        let store = LaneworkStore(
            modelContainer: try LaneworkStore.makeContainer(inMemory: false, files: files, now: now))
        try await store.appendEvents(
            desktopId: desk, conversationId: "c", epoch: "e1", events: [entry(1)], observedAt: now)

        let directory = files.file.deletingLastPathComponent()
        for url in [directory, files.file] {
            let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
            #expect(values.isExcludedFromBackup == true, "\(url.lastPathComponent) is backed up")
        }
    }

    @Test func theCacheIsProtectedWhileLocked() throws {
        let base = try temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let files = try StoreFiles.standard(base: base)
        _ = try LaneworkStore.makeContainer(inMemory: false, files: files, now: now)
        for url in [files.file.deletingLastPathComponent(), files.file] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            // The simulator keeps no protection class; a device must report `.complete`.
            if let protection = attributes[.protectionKey] as? FileProtectionType {
                #expect(protection == .complete, "\(url.lastPathComponent) is \(protection.rawValue)")
            }
        }
    }

    @Test func theOldDefaultStoreIsRemoved() throws {
        let base = try temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        for suffix in ["", "-wal", "-shm"] {
            FileManager.default.createFile(
                atPath: base.appending(path: StoreFiles.legacyFileName + suffix).path,
                contents: Data("x".utf8))
        }
        _ = try StoreFiles.standard(base: base)
        for suffix in ["", "-wal", "-shm"] {
            let path = base.appending(path: "default.store" + suffix).path
            #expect(!FileManager.default.fileExists(atPath: path))
        }
    }

    @Test func aDamagedStoreIsRebuiltEmpty() async throws {
        let base = try temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let files = try StoreFiles.standard(base: base)
        try Data(repeating: 0x5A, count: 4096).write(to: files.file)
        let store = LaneworkStore(
            modelContainer: try LaneworkStore.makeContainer(inMemory: false, files: files, now: now))
        #expect(try await store.events(desktopId: desk, conversationId: "c").isEmpty)
        try await store.appendEvents(
            desktopId: desk, conversationId: "c", epoch: "e1", events: [entry(1)], observedAt: now)
        #expect(try await store.events(desktopId: desk, conversationId: "c").count == 1)
    }

    @Test func aWipeLeavesNoTraceOfTheTextOnDisk() async throws {
        let base = try temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let files = try StoreFiles.standard(base: base)
        let store = LaneworkStore(
            modelContainer: try LaneworkStore.makeContainer(inMemory: false, files: files, now: now))
        let marker = "wipe-marker-7f3a9c"
        let events = (1...50).map { entry($0, "\(marker) \(String(repeating: "x", count: 200))") }
        try await store.appendEvents(
            desktopId: desk, conversationId: "c", epoch: "e1", events: events, observedAt: now)
        #expect(Self.onDisk(files, contains: marker))

        try await store.wipe(desktopId: desk)
        #expect(try await store.events(desktopId: desk, conversationId: "c").isEmpty)
        #expect(!Self.onDisk(files, contains: marker))
        let wal = files.allFiles[1]
        if let size = try? FileManager.default.attributesOfItem(atPath: wal.path)[.size] as? Int {
            #expect(size == 0)
        }
        // The store still works after the compaction.
        try await store.appendEvents(
            desktopId: desk, conversationId: "d", epoch: "e1", events: [entry(1)], observedAt: now)
        #expect(try await store.events(desktopId: desk, conversationId: "d").count == 1)
    }

    private static func onDisk(_ files: StoreFiles, contains text: String) -> Bool {
        files.allFiles.contains { url in
            guard let data = try? Data(contentsOf: url) else { return false }
            return data.range(of: Data(text.utf8)) != nil
        }
    }
}
