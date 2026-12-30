import Foundation
import SQLite3
import SwiftData

/// Where the cache lives on disk and how it is protected.
///
/// The cache holds raw transcripts (source, paths, anything an agent printed), so it sits in its
/// own directory with `FileProtectionType.complete` (unreadable while the phone is locked; the
/// app does no background work) and is excluded from iCloud and Finder backups. It is disposable:
/// a store that cannot be opened is deleted and built again.
struct StoreFiles: Sendable {
    /// The SQLite file. Its `-wal` and `-shm` sidecars sit next to it.
    let file: URL

    static let directoryName = "LaneworkCache"
    static let fileName = "cache.store"
    /// SwiftData's default store, used before the cache had its own directory.
    static let legacyFileName = "default.store"

    /// The store and its SQLite sidecars.
    var allFiles: [URL] { Self.withSidecars(file) }

    /// The app's cache: `Application Support/LaneworkCache/cache.store`. Removes the store an
    /// earlier build left at SwiftData's default location.
    static func standard(base: URL? = nil) throws -> StoreFiles {
        let base =
            try base
            ?? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        removeLegacy(in: base)
        let directory = base.appending(path: directoryName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        // Files created in the directory inherit its class; set it again for a directory made
        // by an earlier build. Excluding the directory excludes everything in it.
        try protect(directory)
        try excludeFromBackup(directory)
        return StoreFiles(file: directory.appending(path: fileName))
    }

    /// Opens the container, rebuilding the store once if it cannot be opened (a schema change or
    /// a damaged file: it is only a cache).
    func openContainer(schema: Schema) throws -> ModelContainer {
        let container: ModelContainer
        do {
            container = try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, url: file))
        } catch {
            removeAll()
            container = try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, url: file))
        }
        harden()
        return container
    }

    /// Protects and excludes the files that exist now. Best effort: the directory's own class and
    /// exclusion cover the sidecars SQLite creates later.
    func harden() {
        for url in allFiles where FileManager.default.fileExists(atPath: url.path) {
            try? Self.protect(url)
            try? Self.excludeFromBackup(url)
        }
    }

    func removeAll() {
        for url in allFiles {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Folds the write-ahead log into the store, empties it, then rewrites the store so freed pages
    /// (deleted rows) do not linger on disk. Best effort: a busy database is left as it is.
    static func compact(_ file: URL) {
        var database: OpaquePointer?
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 2_000)
        sqlite3_exec(database, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil)
        sqlite3_exec(database, "VACUUM;", nil, nil, nil)
        sqlite3_exec(database, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil)
    }

    private static func removeLegacy(in base: URL) {
        for url in withSidecars(base.appending(path: legacyFileName)) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func withSidecars(_ file: URL) -> [URL] {
        ["", "-wal", "-shm"].map { URL(fileURLWithPath: file.path + $0) }
    }

    private static func protect(_ url: URL) throws {
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }

    private static func excludeFromBackup(_ url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
