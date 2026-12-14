#if os(macOS)
import CryptoKit
import Foundation
import Network
import Security
import XCTest
@testable import LocalHistoryApp

/// T-c1 P: the link by the local Wi-Fi, for a phone without Tailscale. TLS with Goalong's own certificate (made in a
/// keychain of the test's own, never the member's), the phone pinning its SHA-256. Only a private address of
/// RFC 1918, only the app (no web page there). Real TLS exchanges on 127.0.0.1 only: a test never listens on the
/// Wi-Fi.
@MainActor final class PhoneLinkWifiTests: XCTestCase {
    private var keychain: SecKeychain?
    private var directory: URL?

    override func tearDown() {
        if let keychain { SecKeychainDelete(keychain) }
        keychain = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
        super.tearDown()
    }

    private func testKeychain() throws -> SecKeychain {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("phone-link-tls-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        let password = UUID().uuidString
        var keychain: SecKeychain?
        let status = SecKeychainCreate(directory.appendingPathComponent("test.keychain").path, UInt32(password.utf8.count), password,
                                       false, nil, &keychain)
        XCTAssertEqual(status, errSecSuccess)
        self.keychain = keychain
        return try XCTUnwrap(keychain)
    }

    private func isolatedService() throws -> PhoneLinkService {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("phone-link-wifi-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var environment = PhoneLinkService.Environment()
        environment.macName = { "Mac de test" }
        environment.blocking = { nil }
        environment.usageRoot = root
        return PhoneLinkService(environment: environment, store: PhoneLinkStore(directory: root.appendingPathComponent("PhoneLink")))
    }

    // MARK: Addresses

    func testOnlyPrivateAddressesOfAnEnInterface() {
        let A = PhoneLinkAddress.self
        for ip in ["10.0.0.1", "10.255.255.254", "172.16.0.1", "172.31.255.1", "192.168.1.20"] { XCTAssertTrue(A.isPrivateLAN(ip), ip) }
        for ip in ["172.15.0.1", "172.32.0.1", "192.169.1.1", "100.64.0.1", "127.0.0.1", "8.8.8.8", "0.0.0.0",
                   "192.168.1", "192.168.1.256", "10..0.1", "192.168.+1.2", "192.168.01.1", "10.0.0.1\0", ""] {
            XCTAssertFalse(A.isPrivateLAN(ip), ip)
        }
        typealias I = PhoneLinkAddress.Interface
        XCTAssertEqual(A.wifiIPv4([I(name: "utun4", ipv4: "100.101.2.3"), I(name: "bridge100", ipv4: "192.168.64.1"),
                                   I(name: "en10", ipv4: "10.0.0.9"), I(name: "en1", ipv4: "192.168.1.30"), I(name: "lo0", ipv4: "127.0.0.1")]),
                       "192.168.1.30", "the lowest en, never utun nor bridge")
        XCTAssertNil(A.wifiIPv4([I(name: "en0", ipv4: "82.64.1.2"), I(name: "utun3", ipv4: "10.8.0.2")]), "a public address, a VPN")
        XCTAssertNil(A.tailscaleIPv4([I(name: "en0", ipv4: "192.168.1.30")]))
    }

    func testTheWifiListenerServesPrivatePeersAndTheAppOnly() {
        let host = "192.168.1.20"
        XCTAssertTrue(PhoneLinkServer.serves(peer: "192.168.1.31", host: host))
        XCTAssertTrue(PhoneLinkServer.serves(peer: "10.0.0.4", host: host))
        for peer in ["100.101.2.3", "127.0.0.1", "8.8.8.8", "82.64.1.2"] { XCTAssertFalse(PhoneLinkServer.serves(peer: peer, host: host), peer) }
        XCTAssertFalse(PhoneLinkServer.serves(peer: "192.168.1.31", host: "100.101.2.3"), "the Tailscale listener stays Tailscale only")

        func refusal(_ headers: [String: String], method: String = "GET", path: String = "/v1/status") -> PhoneLinkResponse? {
            PhoneLinkServer.refusal(PhoneLinkRequest(method: method, path: path, headers: headers), host: host, port: 47735)
        }
        let app = ["host": "192.168.1.20:47735"]
        XCTAssertNil(refusal(app))
        XCTAssertNil(refusal(app.merging(["content-type": "application/json"]) { $1 }, method: "POST", path: "/v1/pair"))
        XCTAssertEqual(refusal(app.merging(["origin": "https://192.168.1.20:47735"]) { $1 })?.status, 400, "even its own origin: no page on Wi-Fi")
        XCTAssertEqual(refusal(app.merging(["origin": "null"]) { $1 }, method: "POST", path: "/v1/pair")?.status, 400)
        for path in ["/", "/manifest.webmanifest", "/icon.svg", "/apple-touch-icon.png"] {
            XCTAssertEqual(refusal(app, path: path)?.status, 404, path)
        }
        XCTAssertEqual(refusal(["host": "192.168.1.20"])?.status, 400, "Host without the port")
        XCTAssertEqual(refusal(["host": "mac.local:47735"])?.status, 400)
        XCTAssertEqual(refusal(app, method: "POST", path: "/v1/pair")?.status, 400, "POST without JSON")
        // The Tailscale listener keeps its page.
        XCTAssertNil(PhoneLinkServer.refusal(PhoneLinkRequest(method: "GET", path: "/", headers: ["host": "100.101.2.3:47731"]),
                                             host: "100.101.2.3", port: 47731))
    }

    // MARK: Certificate

    func testDEREncodings() {
        XCTAssertEqual(DER.oid("1.2.840.10045.2.1"), [0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01])
        XCTAssertEqual(DER.oid("2.5.29.19"), [0x06, 0x03, 0x55, 0x1D, 0x13])
        XCTAssertEqual(DER.integer([0x00, 0x00, 0x05]), [0x02, 0x01, 0x05])
        XCTAssertEqual(DER.integer([0x80]), [0x02, 0x02, 0x00, 0x80])
        XCTAssertEqual(DER.length(0x7F), [0x7F])
        XCTAssertEqual(DER.length(0x80), [0x81, 0x80])
        XCTAssertEqual(DER.length(0x1234), [0x82, 0x12, 0x34])
        XCTAssertEqual(DER.time(Date(timeIntervalSince1970: 1_796_947_200)), [0x17, 0x0D] + Array("261211000000Z".utf8))
        XCTAssertEqual(DER.time(Date(timeIntervalSince1970: 2_556_143_999)), [0x18, 0x0F] + Array("20501231235959Z".utf8))
    }

    func testTheCertificateIsMadeOnceWithAKeyThatNeverLeaves() throws {
        let keychain = try testKeychain()
        let store = PhoneLinkTLSIdentityStore(label: "Goalong test \(UUID().uuidString)", keychain: keychain, commonName: { "Goalong Mac de test" })
        let first = try store.identity()
        XCTAssertEqual(first.fingerprint.count, 64)
        XCTAssertTrue(first.fingerprint.allSatisfy { "0123456789abcdef".contains($0) })

        var certificate: SecCertificate?
        XCTAssertEqual(SecIdentityCopyCertificate(first.identity, &certificate), errSecSuccess)
        let der = try XCTUnwrap(certificate.map { SecCertificateCopyData($0) as Data })
        XCTAssertEqual(first.fingerprint, SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(certificate.flatMap { SecCertificateCopySubjectSummary($0) as String? }, "Goalong Mac de test")
        // The certificate's own signature checks with its key (self-signed, ecdsa-with-SHA256).
        var trust: SecTrust?
        XCTAssertEqual(SecTrustCreateWithCertificates(certificate!, SecPolicyCreateBasicX509(), &trust), errSecSuccess)
        XCTAssertEqual(SecTrustSetAnchorCertificates(trust!, [certificate!] as CFArray), errSecSuccess)
        XCTAssertTrue(SecTrustEvaluateWithError(trust!, nil), "a valid self-signed certificate")

        var key: SecKey?
        XCTAssertEqual(SecIdentityCopyPrivateKey(first.identity, &key), errSecSuccess)
        // Do not let XCTest print even a test key on failure.
        let privateKey = try XCTUnwrap(key)
        let attributes = try XCTUnwrap(SecKeyCopyAttributes(privateKey) as? [String: Any])
        if #unavailable(macOS 26) {
            XCTAssertEqual(attributes[kSecAttrIsSensitive as String] as? Bool, true)
        }
        XCTAssertEqual(attributes[kSecAttrIsExtractable as String] as? Bool, false)
        XCTAssertTrue(SecKeyCopyExternalRepresentation(privateKey, nil) == nil, "the private key cannot be exported")

        // Another launch: the same certificate, so the phones already linked keep their pin.
        let again = PhoneLinkTLSIdentityStore(label: store.label, keychain: keychain, commonName: { "Autre nom" })
        let reloaded = try again.identity()
        XCTAssertEqual(reloaded.fingerprint, first.fingerprint)
        var storedKey: SecKey?
        XCTAssertEqual(SecIdentityCopyPrivateKey(reloaded.identity, &storedKey), errSecSuccess)
        XCTAssertTrue(SecKeyCopyExternalRepresentation(try XCTUnwrap(storedKey), nil) == nil,
                      "the stored key must remain protected after reopening the identity")
    }

    func testTheMembersKeychainIsNeverUsedByTests() {
        XCTAssertThrowsError(try PhoneLinkTLSIdentityStore(label: "Goalong test never").identity())
    }

    // MARK: TLS exchange

    /// Pins the certificate like the Android app: SHA-256 of the leaf, nothing else.
    private final class Pin: NSObject, URLSessionDelegate, @unchecked Sendable {
        let fingerprint: String
        init(_ fingerprint: String) { self.fingerprint = fingerprint }
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  let trust = challenge.protectionSpace.serverTrust,
                  let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
                  PhoneLinkTLSIdentityStore.fingerprint(leaf) == fingerprint else {
                completionHandler(.cancelAuthenticationChallenge, nil); return
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        }
    }

    func testARealTLSExchangeWithThePinnedCertificateOnly() async throws {
        let keychain = try testKeychain()
        let identity = try PhoneLinkTLSIdentityStore(label: "Goalong test \(UUID().uuidString)", keychain: keychain,
                                                     commonName: { "Goalong test" }).identity()
        let server = PhoneLinkServer(host: "127.0.0.1", port: 0, tls: identity.identity) { request, _ in
            .json(["path": request.path])
        }
        let ready = expectation(description: "listening")
        final class Box: @unchecked Sendable { var port: UInt16 = 0 }
        let box = Box()
        server.onState = { state in if case .ready(let port) = state, box.port == 0 { box.port = port; ready.fulfill() } }
        try server.start()
        defer { server.stop() }
        await fulfillment(of: [ready], timeout: 5)

        let pinned = URLSession(configuration: .ephemeral, delegate: Pin(identity.fingerprint), delegateQueue: nil)
        defer { pinned.invalidateAndCancel() }
        let (data, response) = try await pinned.data(from: URL(string: "https://127.0.0.1:\(box.port)/v1/status")!)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["path"] as? String, "/v1/status")

        let other = URLSession(configuration: .ephemeral, delegate: Pin(String(repeating: "0", count: 64)), delegateQueue: nil)
        defer { other.invalidateAndCancel() }
        do {
            _ = try await other.data(from: URL(string: "https://127.0.0.1:\(box.port)/v1/status")!)
            XCTFail("another fingerprint must be refused")
        } catch {}

        let plain = URLSession(configuration: .ephemeral)
        defer { plain.invalidateAndCancel() }
        do {
            _ = try await plain.data(from: URL(string: "http://127.0.0.1:\(box.port)/v1/status")!)
            XCTFail("plain HTTP gets nothing")
        } catch {}
    }

    // MARK: Runtime

    func testTheWifiSwitchIsOffByDefaultAndApart() throws {
        let suite = "phone-link-wifi-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        final class Calls: @unchecked Sendable { var count = 0 }
        let calls = Calls()
        let service = try isolatedService()
        let runtime = PhoneLinkRuntime(defaults: defaults, port: 0, loopback: true,
                                       interfaces: { [.init(name: "en0", ipv4: "192.168.77.77")] }, makeService: { service },
                                       wifiPort: 0, tlsIdentity: { calls.count += 1; throw PhoneLinkTLSError.keychain("test") })
        runtime.start()
        runtime.setEnabled(true)
        XCTAssertFalse(runtime.isWifiEnabled)
        XCTAssertEqual(runtime.wifiStatus, .off)
        XCTAssertEqual(calls.count, 0, "no certificate while the Wi-Fi is off")
        XCTAssertEqual(runtime.listenerHosts, ["127.0.0.1"])

        runtime.setWifiEnabled(true)
        XCTAssertTrue(defaults.bool(forKey: PhoneLinkRuntime.wifiEnabledKey))
        XCTAssertEqual(runtime.wifiStatus, .failed(PhoneLinkTLSError.keychain("test").message), "no certificate, nothing listens")
        XCTAssertEqual(runtime.listenerHosts, ["127.0.0.1"])
        XCTAssertNil(runtime.wifiPairingURL)

        runtime.setEnabled(false)
        XCTAssertEqual(runtime.wifiStatus, .off, "the link's switch stops the Wi-Fi too")
        XCTAssertTrue(runtime.isWifiEnabled, "but keeps the member's choice")
        runtime.shutdown()

        let R = PhoneLinkRuntime.self
        XCTAssertEqual(R.wifiStatus(enabled: false, address: "192.168.1.2", state: .ready(port: 1)), .off)
        XCTAssertEqual(R.wifiStatus(enabled: true, address: nil, state: nil), .noNetwork)
        XCTAssertEqual(R.wifiStatus(enabled: true, address: "192.168.1.2", state: .starting), .starting)
        XCTAssertEqual(R.wifiStatus(enabled: true, address: "192.168.1.2", state: .ready(port: 1)), .listening(address: "192.168.1.2"))
        XCTAssertEqual(R.wifiStatus(enabled: true, address: "192.168.1.2", state: .waiting("x")), .failed("x"))
    }

    func testTheWifiQRCodeCarriesTheFingerprint() throws {
        let service = try isolatedService()
        _ = service.startPairing()
        defer { service.cancelPairing() }
        let fingerprint = String(repeating: "ab", count: 32)
        let link = try XCTUnwrap(service.pairingURL(host: "192.168.1.20", port: 47735, fingerprint: fingerprint))
        let items = URLComponents(string: link)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "tls" }?.value, fingerprint)
        XCTAssertEqual(items.first { $0.name == "host" }?.value, "192.168.1.20")
        XCTAssertEqual(items.first { $0.name == "v" }?.value, "1")
        XCTAssertNil(URLComponents(string: try XCTUnwrap(service.pairingURL(host: "100.101.2.3", port: 47731)))?
            .queryItems?.first { $0.name == "tls" }, "Tailscale: as before")
    }
}
#endif
