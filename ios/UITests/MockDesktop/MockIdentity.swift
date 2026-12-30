import CryptoKit
import Foundation
import Network
import Security

enum MockError: Error {
    case identity(String)
    case fixture(String)
    case listener(String)
}

/// The mock's TLS identity: a throwaway P-256 key and self-signed certificate. `pin` is the SPKI
/// pin the pairing link carries: base64url of the SHA-256 of the certificate's
/// SubjectPublicKeyInfo.
///
/// Nothing touches the keychain: an unsigned Simulator runner has no keychain entitlement
/// (error -34018) and a UI test runner cannot be given one. The key and certificate are packed
/// into a PKCS#12 file in memory (`PKCS12`) and imported with `kSecImportToMemoryOnly`.
final class MockIdentity: @unchecked Sendable {
    let identity: sec_identity_t
    let pin: String

    init() throws {
        let key = P256.Signing.PrivateKey()
        let der = try SelfSignedCertificate.make(key: key, commonName: "Lanework mock desktop")
        pin = Base64URL.encode(Data(SHA256.hash(data: key.publicKey.derRepresentation)))

        let password = Base64URL.encode(Base64URL.random(bytes: 12))
        let file = PKCS12.make(key: key, certificate: der, password: password)
        let options: [CFString: Any] = [kSecImportExportPassphrase: password, kSecImportToMemoryOnly: true]
        var items: CFArray?
        let status = SecPKCS12Import(file as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
            let first = (items as? [[String: Any]])?.first,
            let imported = first[kSecImportItemIdentity as String],
            let wrapped = sec_identity_create(imported as! SecIdentity)  // swiftlint:disable:this force_cast
        else { throw MockError.identity("PKCS#12 import failed (status \(status))") }
        identity = wrapped
    }
}
