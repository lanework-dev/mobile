import Foundation
import Testing

@testable import LaneworkProtocol

/// Reads the contracts' golden fixtures (`fixtures/mobile/`), copied into the test bundle.
enum Fixture {
    static func data(_ name: String, folder: String = "Fixtures") throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: folder))
        return try Data(contentsOf: url)
    }

    static func decode<T: Decodable>(_ name: String) throws -> T {
        try JSONDecoder().decode(T.self, from: data(name))
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(type, from: data(name))
    }

    /// Decodes inline JSON, for the unknown-value cases.
    static func decode<T: Decodable>(json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static func decode<T: Decodable>(_ type: T.Type, json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }
}
