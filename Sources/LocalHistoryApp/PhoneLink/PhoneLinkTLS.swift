#if os(macOS)
import CryptoKit
import Foundation
import GoalongPhoneKey
import Security

/// T-c1 P: the identity of the Wi-Fi listener (TLS). A self-signed ECDSA P-256 certificate, made once by Goalong.
/// The phone trusts it by its SHA-256 fingerprint only (given by the QR code), never by a name or an authority.
/// The private key lives in the member's keychain, not extractable; it is never written elsewhere nor sent.
struct PhoneLinkTLSIdentity {
    let identity: SecIdentity
    /// SHA-256 of the certificate (DER), 64 lowercase hex digits.
    let fingerprint: String
}

enum PhoneLinkTLSError: Error, Equatable {
    case keychain(String)

    var message: String {
        switch self { case .keychain(let step): return "Certificat du Mac indisponible (trousseau : \(step))." }
    }
}

/// Finds Goalong's identity in the keychain, or makes it (key, then certificate). `keychain` nil = the member's
/// default keychain (Goalong); tests give a keychain of their own and never touch the member's.
final class PhoneLinkTLSIdentityStore: @unchecked Sendable {
    static let validityYears = 10
    let label: String
    private let keychain: SecKeychain?
    private let commonName: () -> String
    private let lock = NSLock()
    private var cached: PhoneLinkTLSIdentity?

    /// One label per build channel: Goalong and Goalong Dev never share (nor ask for) each other's key.
    static func defaultLabel(bundleID: String = Bundle.main.bundleIdentifier ?? "ai.goalong.localhistory") -> String {
        "Goalong phone link TLS (\(bundleID))"
    }

    init(label: String = PhoneLinkTLSIdentityStore.defaultLabel(), keychain: SecKeychain? = nil,
         commonName: @escaping () -> String = { "Goalong " + (Host.current().localizedName ?? "Mac") }) {
        self.label = label; self.keychain = keychain; self.commonName = commonName
    }

    func identity() throws -> PhoneLinkTLSIdentity {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        // Tests never reach the member's keychain: they give one of their own.
        if keychain == nil, NSClassFromString("XCTestCase") != nil { throw PhoneLinkTLSError.keychain("tests") }
        let value = try load() ?? create()
        // Check the private key resolved by the identity, including on later launches.
        // Never rotate an existing phone pairing silently or read private key material.
        var key: SecKey?
        guard SecIdentityCopyPrivateKey(value.identity, &key) == errSecSuccess, let key,
              let attributes = SecKeyCopyAttributes(key) as? [String: Any],
              attributes[kSecAttrIsExtractable as String] as? Bool == false else {
            throw PhoneLinkTLSError.keychain("protection de la clé privée non confirmée")
        }
        // Earlier file keychains need both flags. Keep the existing identity
        // intact if it cannot be used safely, including after an OS downgrade.
        if #unavailable(macOS 26) {
            guard attributes[kSecAttrIsSensitive as String] as? Bool == true else {
                throw PhoneLinkTLSError.keychain("cette clé Wi-Fi nécessite une version plus récente de macOS")
            }
        }
        cached = value
        return value
    }

    static func fingerprint(_ certificate: SecCertificate) -> String {
        PhoneLinkCertificate.fingerprint(SecCertificateCopyData(certificate) as Data)
    }

    // MARK: Keychain

    private var tag: Data { Data(label.utf8) }

    private func search(_ query: inout [String: Any]) {
        if let keychain { query[kSecMatchSearchList as String] = [keychain] }
    }

    private func store(_ query: inout [String: Any]) {
        if let keychain { query[kSecUseKeychain as String] = keychain }
    }

    /// SHA-1 of the public key, which the keychain stores on the key (`kSecAttrApplicationLabel`) and on its certificate
    /// (`kSecAttrPublicKeyHash`). The file keychain ignores a certificate's label (it takes the common name): the key's tag
    /// and this hash are the link.
    private func keyHash() throws -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag, kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        search(&query)
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let hash = (result as? [String: Any])?[kSecAttrApplicationLabel as String] as? Data else {
            throw PhoneLinkTLSError.keychain("lecture \(status)")
        }
        return hash
    }

    private func load() throws -> PhoneLinkTLSIdentity? {
        guard let hash = try keyHash() else { return nil }
        var query: [String: Any] = [
            kSecClass as String: kSecClassCertificate, kSecAttrPublicKeyHash as String: hash,
            kSecReturnRef as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        search(&query)
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw PhoneLinkTLSError.keychain("lecture \(status)") }
        guard let result, CFGetTypeID(result) == SecCertificateGetTypeID() else {
            // A key without its certificate (half made): it goes, a new pair is made.
            removeAll()
            return nil
        }
        let certificate = result as! SecCertificate // swiftlint:disable:this force_cast
        var identity: SecIdentity?
        if SecIdentityCreateWithCertificate(keychain, certificate, &identity) == errSecSuccess, let identity {
            return PhoneLinkTLSIdentity(identity: identity, fingerprint: Self.fingerprint(certificate))
        }
        removeAll()
        return nil
    }

    private func removeAll() {
        if let hash = try? keyHash() {
            var certificate: [String: Any] = [kSecClass as String: kSecClassCertificate, kSecAttrPublicKeyHash as String: hash]
            search(&certificate)
            SecItemDelete(certificate as CFDictionary)
        }
        var key: [String: Any] = [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag]
        search(&key)
        SecItemDelete(key as CFDictionary)
    }

    private func signingKeys() throws -> (privateKey: SecKey, publicKey: SecKey) {
        if #available(macOS 26, *) {
            // The file keychain uses the top-level application tag and extraction policy.
            var attributes: [String: Any] = [
                kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                kSecAttrKeySizeInBits as String: 256,
                kSecAttrLabel as String: label,
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag,
                kSecAttrIsExtractable as String: false,
                kSecPrivateKeyAttrs as String: [
                    kSecAttrIsExtractable as String: false,
                    kSecAttrIsSensitive as String: true,
                ],
            ]
            store(&attributes)
            var error: Unmanaged<CFError>?
            guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
                throw PhoneLinkTLSError.keychain("clé \(error.map { CFErrorGetCode($0.takeRetainedValue()) } ?? 0)")
            }
            guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
                removeAll(); throw PhoneLinkTLSError.keychain("clé publique")
            }
            return (privateKey, publicKey)
        }
        var pub: SecKey?, priv: SecKey?
        let status = GoalongCreatePhoneKeyPair(keychain, tag as CFData, &pub, &priv)
        guard status == errSecSuccess, let privateKey = priv, let publicKey = pub else {
            throw PhoneLinkTLSError.keychain("clé \(status)")
        }
        return (privateKey, publicKey)
    }

    private func create() throws -> PhoneLinkTLSIdentity {
        removeAll()
        let (privateKey, publicKey) = try signingKeys()
        guard let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
            removeAll(); throw PhoneLinkTLSError.keychain("clé publique")
        }
        var error: Unmanaged<CFError>?
        let now = Date() // wall: certificate validity, never shown
        let tbs = PhoneLinkCertificate.tbs(publicKey: point, commonName: commonName(), serial: PhoneLinkCertificate.randomSerial(),
                                           notBefore: now.addingTimeInterval(-86_400),
                                           notAfter: now.addingTimeInterval(Double(Self.validityYears) * 365.25 * 86_400))
        guard let signature = SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, Data(tbs) as CFData, &error) as Data?,
              let certificate = SecCertificateCreateWithData(nil, Data(PhoneLinkCertificate.certificate(tbs: tbs, signature: signature)) as CFData) else {
            removeAll(); throw PhoneLinkTLSError.keychain("signature")
        }
        var add: [String: Any] = [kSecClass as String: kSecClassCertificate, kSecValueRef as String: certificate]
        store(&add)
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { removeAll(); throw PhoneLinkTLSError.keychain("certificat \(added)") }
        var identity: SecIdentity?
        guard SecIdentityCreateWithCertificate(keychain, certificate, &identity) == errSecSuccess, let identity else {
            removeAll(); throw PhoneLinkTLSError.keychain("identité")
        }
        return PhoneLinkTLSIdentity(identity: identity, fingerprint: Self.fingerprint(certificate))
    }
}

/// The X.509 v3 certificate, written in DER by hand (no OpenSSL in the app). Pure: tested on its own.
enum PhoneLinkCertificate {
    static func fingerprint(_ der: Data) -> String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    static func randomSerial() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        bytes[0] &= 0x7F
        if bytes[0] == 0 { bytes[0] = 1 }
        return bytes
    }

    static let ecdsaWithSHA256 = "1.2.840.10045.4.3.2"

    /// TBSCertificate: v3, serial, ecdsa-with-SHA256, issuer = subject = CN, validity, P-256 key, extensions
    /// (not a CA, digital signature, server authentication).
    static func tbs(publicKey: Data, commonName: String, serial: [UInt8], notBefore: Date, notAfter: Date) -> [UInt8] {
        let name = DER.sequence(DER.set(DER.sequence(DER.oid("2.5.4.3"), DER.utf8(String(commonName.prefix(64))))))
        let algorithm = DER.sequence(DER.oid(ecdsaWithSHA256))
        let key = DER.sequence(DER.sequence(DER.oid("1.2.840.10045.2.1"), DER.oid("1.2.840.10045.3.1.7")), DER.bitString([UInt8](publicKey)))
        let extensions = DER.sequence(
            DER.sequence(DER.oid("2.5.29.19"), DER.boolean(true), DER.octetString(DER.sequence())),
            DER.sequence(DER.oid("2.5.29.15"), DER.boolean(true), DER.octetString([0x03, 0x02, 0x07, 0x80])),
            DER.sequence(DER.oid("2.5.29.37"), DER.octetString(DER.sequence(DER.oid("1.3.6.1.5.5.7.3.1")))))
        return DER.sequence(
            DER.explicit(0, DER.integer([2])), DER.integer(serial), algorithm, name,
            DER.sequence(DER.time(notBefore), DER.time(notAfter)), name, key, DER.explicit(3, extensions))
    }

    static func certificate(tbs: [UInt8], signature: Data) -> [UInt8] {
        DER.sequence(tbs, DER.sequence(DER.oid(ecdsaWithSHA256)), DER.bitString([UInt8](signature)))
    }
}

/// The few DER encodings a certificate needs.
enum DER {
    static func length(_ count: Int) -> [UInt8] {
        guard count >= 0x80 else { return [UInt8(count)] }
        var bytes: [UInt8] = []
        var value = count
        while value > 0 { bytes.insert(UInt8(value & 0xFF), at: 0); value >>= 8 }
        return [0x80 | UInt8(bytes.count)] + bytes
    }
    static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag] + length(content.count) + content }
    static func sequence(_ items: [UInt8]...) -> [UInt8] { tlv(0x30, items.flatMap { $0 }) }
    static func set(_ items: [UInt8]...) -> [UInt8] { tlv(0x31, items.flatMap { $0 }) }
    static func explicit(_ number: UInt8, _ content: [UInt8]) -> [UInt8] { tlv(0xA0 | number, content) }
    static func boolean(_ value: Bool) -> [UInt8] { [0x01, 0x01, value ? 0xFF : 0x00] }
    static func octetString(_ bytes: [UInt8]) -> [UInt8] { tlv(0x04, bytes) }
    static func bitString(_ bytes: [UInt8]) -> [UInt8] { tlv(0x03, [0x00] + bytes) }
    static func utf8(_ text: String) -> [UInt8] { tlv(0x0C, Array(text.utf8)) }
    /// A positive INTEGER from big-endian bytes.
    static func integer(_ bytes: [UInt8]) -> [UInt8] {
        var value = Array(bytes.drop { $0 == 0 })
        if value.isEmpty { value = [0] }
        if value[0] & 0x80 != 0 { value.insert(0, at: 0) }
        return tlv(0x02, value)
    }
    static func oid(_ dotted: String) -> [UInt8] {
        let arcs = dotted.split(separator: ".").compactMap { UInt64($0) }
        guard arcs.count >= 2 else { return tlv(0x06, []) }
        var bytes: [UInt8] = []
        for arc in [arcs[0] * 40 + arcs[1]] + arcs.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(arc & 0x7F)]
            var rest = arc >> 7
            while rest > 0 { chunk.insert(UInt8(rest & 0x7F) | 0x80, at: 0); rest >>= 7 }
            bytes += chunk
        }
        return tlv(0x06, bytes)
    }
    /// UTCTime before 2050, GeneralizedTime from 2050 (RFC 5280).
    static func time(_ date: Date) -> [UInt8] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = c.year ?? 1970
        func two(_ value: Int?) -> String { let v = value ?? 0; return v < 10 ? "0\(v)" : "\(v)" }
        let rest = two(c.month) + two(c.day) + two(c.hour) + two(c.minute) + two(c.second) + "Z"
        if year < 2050 { return tlv(0x17, Array((two(year % 100) + rest).utf8)) }
        return tlv(0x18, Array(("\(year)" + rest).utf8))
    }
}
#endif
