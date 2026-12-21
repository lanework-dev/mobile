import CommonCrypto
import CryptoKit
import Foundation

/// A PKCS#12 file (RFC 7292) holding one P-256 key and its certificate, built in memory so the
/// mock never touches the keychain. The bags are not encrypted; the file is only the container
/// `SecPKCS12Import` turns into an in-memory identity. The MAC is HMAC-SHA1 with the PKCS#12 key
/// derivation, as every importer expects.
enum PKCS12 {
    static func make(key: P256.Signing.PrivateKey, certificate: Data, password: String) -> Data {
        let localKeyID = DER.sequence(
            DER.object(localKeyIDOID), DER.set(DER.octetString(Data("lanework-mock".utf8))))
        let attributes = DER.set(localKeyID)
        let keyBag = DER.sequence(
            DER.object(shroudedKeyBagOID), DER.explicit(shroud(pkcs8(key), password: password)), attributes)
        let certificateBag = DER.sequence(
            DER.object(certBagOID),
            DER.explicit(
                DER.sequence(
                    DER.object(x509CertificateOID), DER.explicit(DER.octetString(certificate)))),
            attributes)
        let safeContents = DER.sequence(keyBag, certificateBag)
        let authenticatedSafe = DER.sequence(
            DER.sequence(DER.object(dataOID), DER.explicit(DER.octetString(safeContents))))

        let salt = Base64URL.random(bytes: 8)
        let iterations = 1000
        let macKey = derive(password: bmp(password), salt: salt, iterations: iterations)
        let mac = Data(
            HMAC<Insecure.SHA1>.authenticationCode(
                for: authenticatedSafe, using: SymmetricKey(data: macKey)))
        let digestInfo = DER.sequence(
            DER.sequence(DER.object(sha1OID), DER.tlv(0x05, Data())), DER.octetString(mac))
        let macData = DER.sequence(
            digestInfo, DER.octetString(salt),
            DER.tlv(0x02, Data([UInt8(iterations >> 8), UInt8(iterations & 0xFF)])))
        return DER.sequence(
            DER.integer(3),
            DER.sequence(DER.object(dataOID), DER.explicit(DER.octetString(authenticatedSafe))),
            macData)
    }

    /// PKCS#8 `PrivateKeyInfo` for a P-256 key (RFC 5915 `ECPrivateKey` inside).
    private static func pkcs8(_ key: P256.Signing.PrivateKey) -> Data {
        let ecPrivateKey = DER.sequence(
            DER.integer(1), DER.octetString(key.rawRepresentation),
            DER.tlv(0xA1, DER.tlv(0x03, Data([0]) + key.publicKey.x963Representation)))
        return DER.sequence(
            DER.integer(0),
            DER.sequence(DER.object(ecPublicKeyOID), DER.object(prime256v1OID)),
            DER.octetString(ecPrivateKey))
    }

    /// `EncryptedPrivateKeyInfo`: PBES2 with PBKDF2-HMAC-SHA256 and AES-256-CBC. Apple's importer
    /// ignores a plain key bag, so the key has to be shrouded.
    private static func shroud(_ pkcs8: Data, password: String) -> Data {
        let salt = Base64URL.random(bytes: 16)
        let initVector = Base64URL.random(bytes: 16)
        let iterations = 2048
        var key = [UInt8](repeating: 0, count: 32)
        _ = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, [UInt8](salt), salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &key, key.count)
        var encrypted = [UInt8](repeating: 0, count: pkcs8.count + kCCBlockSizeAES128)
        var written = 0
        _ = CCCrypt(
            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key,
            key.count, [UInt8](initVector), [UInt8](pkcs8), pkcs8.count, &encrypted, encrypted.count, &written
        )
        let derivation = DER.sequence(
            DER.object(pbkdf2OID),
            DER.sequence(
                DER.octetString(salt),
                DER.tlv(0x02, Data([UInt8(iterations >> 8), UInt8(iterations & 0xFF)])),
                DER.sequence(DER.object(hmacSHA256OID), DER.tlv(0x05, Data()))))
        let cipher = DER.sequence(DER.object(aes256CBCOID), DER.octetString(initVector))
        return DER.sequence(
            DER.sequence(DER.object(pbes2OID), DER.sequence(derivation, cipher)),
            DER.octetString(Data(encrypted.prefix(written))))
    }

    /// The password as the PKCS#12 key derivation wants it: UTF-16BE with a two byte terminator.
    private static func bmp(_ text: String) -> Data {
        Data(text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] } + [0, 0])
    }

    /// RFC 7292 appendix B.2 with SHA-1 (u = 20, v = 64), for the MAC key (id 3, 20 bytes).
    private static func derive(password: Data, salt: Data, iterations: Int) -> Data {
        let blockSize = 64
        func spread(_ input: Data) -> Data {
            let bytes = [UInt8](input)
            guard !bytes.isEmpty else { return Data() }
            let count = (bytes.count + blockSize - 1) / blockSize * blockSize
            return Data((0..<count).map { bytes[$0 % bytes.count] })
        }
        var block = Data(
            Insecure.SHA1.hash(
                data: Data(repeating: 3, count: blockSize) + spread(salt) + spread(password)))
        for _ in 1..<iterations { block = Data(Insecure.SHA1.hash(data: block)) }
        return block
    }

    private static let dataOID = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x01])
    private static let shroudedKeyBagOID = Data([
        0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x0A, 0x01, 0x02,
    ])
    private static let pbes2OID = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0D])
    private static let pbkdf2OID = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0C])
    private static let hmacSHA256OID = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x02, 0x09])
    private static let aes256CBCOID = Data([0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x01, 0x2A])
    private static let certBagOID = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x0A, 0x01, 0x03])
    private static let x509CertificateOID = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x16, 0x01])
    private static let localKeyIDOID = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x15])
    private static let ecPublicKeyOID = Data([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01])
    private static let prime256v1OID = Data([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07])
    private static let sha1OID = Data([0x2B, 0x0E, 0x03, 0x02, 0x1A])
}
