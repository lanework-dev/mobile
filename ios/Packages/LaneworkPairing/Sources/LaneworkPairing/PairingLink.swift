import Foundation

/// A parsed `lanework://pair` link:
/// `lanework://pair?v=1&id=<codeId>&h=<host>&p=<port>&n=<name>#c=<secret>&k=<spki-pin>&d=<desktopId>`.
///
/// Field names and rules follow `PairingLink` in contracts `src/mobile/pairing.ts`.
/// The secret, the pin and the desktop id sit in the fragment so they never
/// reach a request line or a log. Unknown fields are ignored, so a newer
/// desktop can add some.
public struct PairingLink: Equatable, Sendable {
    public static let supportedVersion = 1

    public enum Field: String, Equatable, Sendable {
        case version = "v"
        case codeId = "id"
        case host = "h"
        case port = "p"
        case name = "n"
        case code = "c"
        case pin = "k"
        case desktopId = "d"
    }

    /// The code's public id: 22 base64url characters. Names the open code.
    public let codeId: String
    public let host: String
    public let port: UInt16
    /// The MagicDNS name. Optional: the contracts link leaves `n` out when there is none.
    public let name: String?
    public let code: PairingCode
    public let pin: SPKIPin
    /// The desktop's id: 22 base64url characters (A-Z, a-z, 0-9, `-`, `_`).
    public let desktopId: String

    /// Parses text from a QR scan or a pasted link. Surrounding whitespace is ignored.
    public init(parsing text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
            components.scheme?.lowercased() == "lanework",
            components.host?.lowercased() == "pair",
            components.path.isEmpty || components.path == "/"
        else { throw PairingError.notAPairingLink }

        let query = try Self.fields(from: components.queryItems ?? [])
        let fragment = try Self.fields(from: Self.fragmentItems(components.percentEncodedFragment))

        try Self.checkVersion(query[.version])
        codeId = try Self.parseRandomId(query[.codeId], .codeId)
        host = try Self.parseHost(query[.host])
        port = try Self.parsePort(query[.port])
        name = try Self.parseName(query[.name])
        code = try PairingCode(Self.required(fragment[.code], .code))
        pin = try SPKIPin(encoded: Self.required(fragment[.pin], .pin))
        desktopId = try Self.parseRandomId(fragment[.desktopId], .desktopId)
    }

    public init(parsing url: URL) throws {
        try self.init(parsing: url.absoluteString)
    }
}

// MARK: - Field parsing

extension PairingLink {
    private static func fragmentItems(_ fragment: String?) -> [URLQueryItem] {
        guard let fragment, !fragment.isEmpty else { return [] }
        var holder = URLComponents()
        holder.percentEncodedQuery = fragment
        return holder.queryItems ?? []
    }

    private static func fields(from items: [URLQueryItem]) throws -> [Field: String] {
        var result: [Field: String] = [:]
        for item in items {
            guard let field = Field(rawValue: item.name) else { continue }
            guard result[field] == nil else { throw PairingError.duplicateField(field) }
            result[field] = item.value ?? ""
        }
        return result
    }

    private static func required(_ value: String?, _ field: Field) throws -> String {
        guard let value else { throw PairingError.missingField(field) }
        guard !value.isEmpty else { throw PairingError.invalidField(field) }
        return value
    }

    private static func checkVersion(_ value: String?) throws {
        let text = try required(value, .version)
        guard let version = Int(text), version > 0 else { throw PairingError.invalidField(.version) }
        guard version == supportedVersion else { throw PairingError.unsupportedVersion(version) }
    }

    private static func parseHost(_ value: String?) throws -> String {
        let host = try required(value, .host)
        let forbidden = CharacterSet.whitespacesAndNewlines
            .union(.controlCharacters)
            .union(CharacterSet(charactersIn: "/?#@\\"))
        guard host.count <= 253, host.rangeOfCharacter(from: forbidden) == nil else {
            throw PairingError.invalidField(.host)
        }
        return host
    }

    private static func parsePort(_ value: String?) throws -> UInt16 {
        let text = try required(value, .port)
        guard let port = UInt16(text), port > 0 else { throw PairingError.invalidField(.port) }
        return port
    }

    private static func parseName(_ value: String?) throws -> String? {
        guard let value, !value.isEmpty else { return nil }
        guard value.count <= 253, value.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw PairingError.invalidField(.name)
        }
        return value
    }

    /// A random 128-bit id as base64url without padding: exactly 22 characters.
    private static func parseRandomId(_ value: String?, _ field: Field) throws -> String {
        let identifier = try required(value, field)
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard identifier.count == 22, identifier.allSatisfy({ allowed.contains($0) }) else {
            throw PairingError.invalidField(field)
        }
        return identifier
    }
}

extension PairingLink: CustomStringConvertible, CustomDebugStringConvertible {
    /// Redacted: a link holds the code and the pin.
    public var description: String { "PairingLink(redacted)" }
    public var debugDescription: String { description }
}
