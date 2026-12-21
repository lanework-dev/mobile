/// Pairing with a desktop: pairing link parsing, the device key, the pair and
/// ticket proofs, and the pinned desktop records.
///
/// No UI and no networking live here. Callers do the TLS and HTTP and feed the
/// results in. Nothing in this module prints or logs a code, a key or a proof.
public enum LaneworkPairing {
    /// The module name, used by the placeholder test.
    public static let name = "LaneworkPairing"
}
