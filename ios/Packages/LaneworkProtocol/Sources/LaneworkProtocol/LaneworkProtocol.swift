/// Codable models that mirror the mobile protocol types in
/// github.com/lanework-dev/contracts (`src/mobile/`, branch
/// `feat/mobile-protocol-v1`). No UI and no networking.
///
/// The contracts are the source of truth: these models follow them, never the
/// other way round. Pairing and ticket types are owned by `LaneworkPairing`.
public enum LaneworkProtocol {
    /// The module name, used by the placeholder test.
    public static let name = "LaneworkProtocol"

    /// The protocol version this package describes (`PROTOCOL_VERSION`).
    public static let version = 1
}
