import Foundation
import Testing

@testable import LaneworkStore

@Suite struct HeldLedgerStoreTests {
    private let now = Date(timeIntervalSince1970: 1_000)

    @Test func theLedgerSurvivesANewStoreOnTheSameFile() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "held-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = LaneworkStore(modelContainer: try LaneworkStore.makeContainer(url: url))
        try await first.saveHeldLedger(desktopId: "d1", payload: Data("one".utf8), at: now)
        try await first.saveHeldLedger(desktopId: "d1", payload: Data("two".utf8), at: now)

        let second = LaneworkStore(modelContainer: try LaneworkStore.makeContainer(url: url))
        #expect(try await second.heldLedger(desktopId: "d1") == Data("two".utf8))
        #expect(try await second.heldLedger(desktopId: "d2") == nil)
    }

    @Test func wipingADesktopClearsItsLedgerAndLeavesTheOthers() async throws {
        let store = LaneworkStore(modelContainer: try LaneworkStore.makeContainer(inMemory: true))
        try await store.saveHeldLedger(desktopId: "d1", payload: Data("a".utf8), at: now)
        try await store.saveHeldLedger(desktopId: "d2", payload: Data("b".utf8), at: now)
        try await store.wipe(desktopId: "d1")
        #expect(try await store.heldLedger(desktopId: "d1") == nil)
        #expect(try await store.heldLedger(desktopId: "d2") == Data("b".utf8))
    }

    @Test func wipeHeldLedgerAloneDropsOnlyThatDesktop() async throws {
        let store = LaneworkStore(modelContainer: try LaneworkStore.makeContainer(inMemory: true))
        try await store.saveHeldLedger(desktopId: "d1", payload: Data("a".utf8), at: now)
        try await store.saveHeldLedger(desktopId: "d2", payload: Data("b".utf8), at: now)
        try await store.wipeHeldLedger(desktopId: "d1")
        #expect(try await store.heldLedger(desktopId: "d1") == nil)
        #expect(try await store.heldLedger(desktopId: "d2") != nil)
    }
}
