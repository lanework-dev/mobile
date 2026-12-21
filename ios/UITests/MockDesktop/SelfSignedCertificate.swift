import CryptoKit
import Foundation

/// Just enough DER to write a self-signed P-256 certificate (ecdsa-with-SHA256, X.509 v3),
/// so the mock can serve real TLS with a key the phone pins by SPKI hash.
enum SelfSignedCertificate {
    static func make(key: P256.Signing.PrivateKey, commonName: String, now: Date = Date()) throws -> Data {
        let signatureAlgorithm = DER.sequence(DER.object(ecdsaWithSHA256))
        let name = DER.sequence(
            DER.set(DER.sequence(DER.object(commonNameOID), DER.tlv(0x0C, Data(commonName.utf8)))))
        let validity = DER.sequence(
            DER.utcTime(now.addingTimeInterval(-3600)), DER.utcTime(now.addingTimeInterval(86400)))
        var serial = Base64URL.random(bytes: 16)
        serial[0] = (serial[0] & 0x7F) | 0x01  // positive, and no redundant leading zero
        let alternativeNames = DER.sequence(
            DER.tlv(0x82, Data("localhost".utf8)), DER.tlv(0x87, Data([127, 0, 0, 1])))
        let extensions = DER.tlv(
            0xA3,
            DER.sequence(
                DER.sequence(DER.object(subjectAltNameOID), DER.tlv(0x04, alternativeNames)),
                DER.sequence(
                    DER.object(extendedKeyUsageOID),
                    DER.tlv(0x04, DER.sequence(DER.object(serverAuthOID))))))
        let toBeSigned = DER.sequence(
            DER.tlv(0xA0, DER.tlv(0x02, Data([2]))),  // version v3
            DER.tlv(0x02, serial),
            signatureAlgorithm, name, validity, name,
            key.publicKey.derRepresentation,  // SubjectPublicKeyInfo
            extensions)
        let signature = try key.signature(for: toBeSigned).derRepresentation
        return DER.sequence(toBeSigned, signatureAlgorithm, DER.tlv(0x03, Data([0]) + signature))
    }

    private static let ecdsaWithSHA256 = Data([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02])
    private static let commonNameOID = Data([0x55, 0x04, 0x03])
    private static let subjectAltNameOID = Data([0x55, 0x1D, 0x11])
    private static let extendedKeyUsageOID = Data([0x55, 0x1D, 0x25])
    private static let serverAuthOID = Data([0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01])
}
