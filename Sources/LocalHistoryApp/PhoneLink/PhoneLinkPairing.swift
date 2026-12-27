#if os(macOS)
import CryptoKit
import Darwin
import Foundation
import Security

/// T-c1: codes, tokens and linked devices of the phone link. The Mac keeps only SHA-256(token), never the token.
enum PhoneLinkSecrets {
    /// Base32 without 0, O, 1 and I: 32 symbols, so one random byte masked to 5 bits draws evenly.
    static let codeAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    static let codeLength = 8

    static func randomBytes(_ count: Int) -> Data? {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        return status == errSecSuccess ? data : nil
    }

    /// A fresh single-use code, `ABCDEFGH` (8 symbols, 40 bits).
    static func newCode() -> String? {
        guard let bytes = randomBytes(codeLength) else { return nil }
        return String(bytes.map { codeAlphabet[Int($0 & 31)] })
    }

    /// `abcd-efgh`, `ABCD EFGH` → `ABCDEFGH`; nil when it is not a code.
    static func normalizedCode(_ typed: String) -> String? {
        let value = typed.uppercased().filter { $0 != "-" && $0 != " " }
        guard value.count == codeLength, value.allSatisfy({ codeAlphabet.contains($0) }) else { return nil }
        return value
    }

    /// `ABCDEFGH` → `ABCD-EFGH`.
    static func displayCode(_ code: String) -> String {
        guard code.count == codeLength else { return code }
        return String(code.prefix(4)) + "-" + String(code.suffix(4))
    }

    /// 32 random bytes in base64url without padding (43 characters).
    static func newToken() -> String? {
        randomBytes(32).map { base64url($0) }
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Lower-case hex SHA-256 of the token's UTF-8 bytes.
    static func tokenHash(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Compares every byte, including after a mismatch.
    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// The code shown on the Mac while « Relier un téléphone » is open.
struct PhoneLinkPairingCode: Equatable {
    static let lifetime: TimeInterval = 600
    static let maximumFailures = 5
    var code: String
    var expires: Date
    var failures = 0
    /// What the member allowed on the screen that shows the code (v2); nil = nothing yet.
    var sharing: PhoneLinkSharing?
    var display: String { PhoneLinkSecrets.displayCode(code) }
}

/// One linked phone (or web page). `id` is the uuid the phone created, in lower case.
struct PhoneLinkDevice: Codable, Equatable, Identifiable {
    static let platforms: Set<String> = ["android", "ios", "web"]
    var id: String
    var name: String
    var platform: String
    var appVersion: String?
    /// Hex SHA-256 of the device token.
    var tokenHash: String
    var pairedAt: Date
    var lastSeen: Date?
    /// v2: absent = nothing beyond the v1 leaves for this device.
    var sharing: PhoneLinkSharing?
}

struct PhoneLinkState: Codable, Equatable {
    static let maximumDevices = 8
    var schema = 1
    /// Random, created once: lets a phone tell two Macs apart.
    var macId: String
    var devices: [PhoneLinkDevice] = []

    static func fresh() -> PhoneLinkState { PhoneLinkState(macId: UUID().uuidString.lowercased()) }
}

enum PhoneLinkStoreError: Error, Equatable { case unavailable(String) }

/// `<data>/PhoneLink/devices.json`: folder 0700, file 0600, written to a temporary file then renamed.
/// An unreadable file is set aside (`devices.damaged-<seconds>.json`), never erased: the phones relink.
struct PhoneLinkStore {
    let directory: URL
    var file: URL { directory.appendingPathComponent("devices.json") }

    static var standard: PhoneLinkStore {
        PhoneLinkStore(directory: AppPaths.applicationSupportDirectory.appendingPathComponent("PhoneLink", isDirectory: true))
    }

    func load(now: Date) -> PhoneLinkState {
        var info = stat()
        guard lstat(file.path, &info) == 0 else { return .fresh() }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size <= 1_048_576,
              let data = FileManager.default.contents(atPath: file.path),
              let value = try? Self.decoder.decode(PhoneLinkState.self, from: data), value.schema == 1 else {
            let aside = directory.appendingPathComponent("devices.damaged-\(Int(now.timeIntervalSince1970)).json")
            _ = rename(file.path, aside.path)
            return .fresh()
        }
        return value
    }

    func save(_ state: PhoneLinkState) throws { try Self.write(Self.encoder.encode(state), to: file) }

    /// Folder 0700, file 0600, temporary file then rename. Also for `actions.json` (v2).
    static func write(_ data: Data, to file: URL) throws {
        let directory = file.deletingLastPathComponent()
        var info = stat()
        if lstat(directory.path, &info) != 0 {
            guard mkdir(directory.path, 0o700) == 0 || errno == EEXIST, lstat(directory.path, &info) == 0 else {
                throw PhoneLinkStoreError.unavailable("Dossier de la liaison indisponible.")
            }
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else {
            throw PhoneLinkStoreError.unavailable("Le dossier de la liaison n’est pas un dossier à vous.")
        }
        let temporary = directory.appendingPathComponent(".\(file.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).tmp")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw PhoneLinkStoreError.unavailable("Écriture impossible.") }
        var written = false
        defer { close(fd); if !written { unlink(temporary.path) } }
        let ok = data.withUnsafeBytes { bytes -> Bool in
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return false }
                offset += n
            }
            return true
        }
        guard ok, fsync(fd) == 0, rename(temporary.path, file.path) == 0 else {
            throw PhoneLinkStoreError.unavailable("Écriture impossible (disque plein ?).")
        }
        written = true
    }

    static let encoder: JSONEncoder = {
        let value = JSONEncoder(); value.outputFormatting = [.sortedKeys, .prettyPrinted]; value.dateEncodingStrategy = .iso8601
        return value
    }()
    static let decoder: JSONDecoder = {
        let value = JSONDecoder(); value.dateDecodingStrategy = .iso8601
        return value
    }()
}

/// The Mac's addresses the link may listen on: Tailscale (100.64.0.0/10 on a `utun` interface) and loopback.
/// Never 0.0.0.0. T-c1 P: the local Wi-Fi's private address too, with TLS only (`wifiIPv4`).
enum PhoneLinkAddress {
    struct Interface: Equatable { var name: String; var ipv4: String }

    static func isTailscale(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        return parts[0] == 100 && (64...127).contains(parts[1])
    }

    static func isLoopback(_ ip: String) -> Bool { ip == "127.0.0.1" }

    /// T-c1 P: a private address of RFC 1918 (10/8, 172.16/12, 192.168/16), the local Wi-Fi's.
    static func isPrivateLAN(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 4, let a = parts[0], let b = parts[1], parts.allSatisfy({ $0.map { (0...255).contains($0) } ?? false }) else { return false }
        return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
    }

    /// T-c1 P: the RFC 1918 IPv4 of the first `en` interface (Wi-Fi or Ethernet; never `utun` nor `bridge`), or nil.
    static func wifiIPv4(_ interfaces: [Interface]) -> String? {
        func number(_ name: String) -> Int { Int(name.dropFirst(2)) ?? Int.max }
        return interfaces.filter { $0.name.hasPrefix("en") && isPrivateLAN($0.ipv4) }
            .min { (number($0.name), $0.ipv4) < (number($1.name), $1.ipv4) }?.ipv4
    }

    /// The first Tailscale IPv4 on a `utun` interface, or nil (Tailscale off or absent).
    static func tailscaleIPv4(_ interfaces: [Interface]) -> String? {
        interfaces.first { $0.name.hasPrefix("utun") && isTailscale($0.ipv4) }?.ipv4
    }

    /// The up IPv4 interfaces of this Mac.
    static func interfaces() -> [Interface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var result: [Interface] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            result.append(Interface(name: String(cString: entry.ifa_name), ipv4: String(cString: host)))
        }
        return result
    }
}
#endif
