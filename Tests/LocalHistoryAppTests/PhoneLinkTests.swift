#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-c1 « Liaison téléphone » (contract `.orchestrateur/T-c1-liaison-contrat.md`): parser, secrets, pairing, routes,
/// and one real exchange on 127.0.0.1. Disposable folders and controllers, an injected clock: no window, no real data.
@MainActor final class PhoneLinkTests: XCTestCase {
    private final class Clock { var now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")! }
    private let clock = Clock()
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("phone-link-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private var utc: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "UTC")!
        return value
    }

    private func controller(_ lists: [BlockList]) throws -> BlockingController {
        let clock = clock
        let document = BlockingDocument(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("code", at: clock.now)))
        let value = BlockingController(document: document, clock: { clock.now }, store: nil, calendar: utc,
            continuous: { clock.now.timeIntervalSince1970 }, boot: { "phone-link-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }

    private func service(_ blocking: BlockingController? = nil) -> PhoneLinkService {
        let clock = clock, root = root!
        var environment = PhoneLinkService.Environment()
        environment.wallClock = { clock.now }
        environment.timeZone = { TimeZone(identifier: "UTC")! }
        environment.macName = { "Mac de test" }
        environment.goalongVersion = "0.6.999"
        environment.blocking = { blocking }
        environment.usageRoot = root
        return PhoneLinkService(environment: environment, store: PhoneLinkStore(directory: root.appendingPathComponent("PhoneLink")))
    }

    private func request(_ method: String, _ path: String, token: String? = nil, json: Any? = nil,
                         query: [String: String] = [:]) -> PhoneLinkRequest {
        var value = PhoneLinkRequest(method: method, path: path, query: query)
        if let token { value.headers["authorization"] = "Bearer \(token)" }
        if let json { value.body = try! JSONSerialization.data(withJSONObject: json) }
        return value
    }

    private func object(_ response: PhoneLinkResponse) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
    }

    private let phoneID = "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab"

    /// Pairs one phone and returns its token.
    private func pair(_ service: PhoneLinkService, id: String? = nil) async throws -> String {
        let code = try XCTUnwrap(service.startPairing()).code
        let response = await service.handle(request("POST", "/v1/pair", json: [
            "code": PhoneLinkSecrets.displayCode(code).lowercased(), "deviceId": id ?? phoneID, "deviceName": "Pixel 11",
            "platform": "android", "appVersion": "0.1.0",
        ]))
        XCTAssertEqual(response.status, 200)
        return try XCTUnwrap(object(response)["deviceToken"] as? String)
    }

    // MARK: HTTP

    func testParserReadsARequestOnlyOnceItsBodyIsComplete() throws {
        let body = #"{"a":1}"#
        let raw = "POST /v1/device-usage?day=2026-11-25&x=%C3%A9 HTTP/1.1\r\nHost: mac\r\nAuthorization: Bearer abc\r\nContent-Length: \(body.utf8.count)\r\n\r\n" + body
        let data = Data(raw.utf8)
        XCTAssertEqual(PhoneLinkHTTPParser.parse(data.dropLast(2)), .incomplete)
        guard case .request(let value) = PhoneLinkHTTPParser.parse(data) else { return XCTFail("complete request expected") }
        XCTAssertEqual(value.method, "POST")
        XCTAssertEqual(value.path, "/v1/device-usage")
        XCTAssertEqual(value.query, ["day": "2026-11-25", "x": "é"])
        XCTAssertEqual(value.bearerToken, "abc")
        XCTAssertEqual(String(data: value.body, encoding: .utf8), body)
    }

    func testParserRefusesAmbiguousOrOversizedRequests() {
        func status(_ raw: String) -> Int? {
            if case .invalid(let response) = PhoneLinkHTTPParser.parse(Data(raw.utf8)) { return response.status }
            return nil
        }
        XCTAssertEqual(status("POST /v1/pair HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"), 400)
        XCTAssertEqual(status("POST /v1/pair HTTP/1.1\r\nContent-Length: 2\r\nContent-Length: 3\r\n\r\nab"), 400)
        XCTAssertEqual(status("POST /v1/pair HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n"), 413)
        XCTAssertEqual(status("GET v1/status HTTP/1.1\r\n\r\n"), 400)
        XCTAssertEqual(status("GET /v1/status SPDY/3\r\n\r\n"), 400)
        XCTAssertEqual(PhoneLinkHTTPParser.parse(Data(repeating: 65, count: 17 * 1024)), .invalid(.error(.tooLarge, "En-têtes trop longs.")))
    }

    func testErrorBodyFollowsTheContract() throws {
        let response = PhoneLinkResponse.error(.throttled, "Trop de requêtes.", retryAfter: 30)
        XCTAssertEqual(response.status, 429)
        let value = try object(response)
        XCTAssertEqual(value["error"] as? String, "throttled")
        XCTAssertEqual(value["message"] as? String, "Trop de requêtes.")
        XCTAssertEqual(value["retryAfterSeconds"] as? Int, 30)
        let wire = String(decoding: response.serialized(), as: UTF8.self)
        XCTAssertTrue(wire.hasPrefix("HTTP/1.1 429 Too Many Requests\r\n"))
        XCTAssertTrue(wire.contains("Retry-After: 30\r\n"))
        XCTAssertTrue(wire.contains("Connection: close\r\n"))
    }

    // MARK: Secrets and addresses

    func testCodesAndTokensHaveTheContractShape() throws {
        for _ in 0..<50 {
            let code = try XCTUnwrap(PhoneLinkSecrets.newCode())
            XCTAssertEqual(code.count, 8)
            XCTAssertFalse(code.contains { "0O1I".contains($0) })
            XCTAssertEqual(PhoneLinkSecrets.normalizedCode(PhoneLinkSecrets.displayCode(code).lowercased()), code)
        }
        XCTAssertNil(PhoneLinkSecrets.normalizedCode("ABCD-EFG0"))
        XCTAssertNil(PhoneLinkSecrets.normalizedCode("ABCDEFG"))
        let token = try XCTUnwrap(PhoneLinkSecrets.newToken())
        XCTAssertEqual(token.count, 43)
        XCTAssertNil(token.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
        XCTAssertEqual(PhoneLinkSecrets.tokenHash("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testOnlyATailscaleAddressOnUtunIsUsed() {
        XCTAssertTrue(PhoneLinkAddress.isTailscale("100.111.37.125"))
        XCTAssertTrue(PhoneLinkAddress.isTailscale("100.64.0.1"))
        XCTAssertFalse(PhoneLinkAddress.isTailscale("100.128.0.1"))
        XCTAssertFalse(PhoneLinkAddress.isTailscale("100.63.255.255"))
        XCTAssertFalse(PhoneLinkAddress.isTailscale("192.168.1.20"))
        for ip in ["100..64.1.1", "100.64.1.a.1", "100.64.1.1.", "100.64.+1.1", "100.64.01.1", "100.64.1.256"] {
            XCTAssertFalse(PhoneLinkAddress.isTailscale(ip), ip)
        }
        XCTAssertNil(PhoneLinkAddress.tailscaleIPv4([.init(name: "en0", ipv4: "100.100.1.1"), .init(name: "en0", ipv4: "192.168.1.2")]))
        XCTAssertEqual(PhoneLinkAddress.tailscaleIPv4([.init(name: "lo0", ipv4: "127.0.0.1"), .init(name: "utun4", ipv4: "100.111.37.125")]), "100.111.37.125")
    }

    // MARK: Pairing

    func testPairingGivesATokenTheMacKeepsOnlyAsAHash() async throws {
        let service = service()
        let token = try await pair(service)
        XCTAssertEqual(service.devices.count, 1)
        XCTAssertEqual(service.devices[0].id, phoneID)
        XCTAssertEqual(service.devices[0].name, "Pixel 11")
        XCTAssertEqual(service.devices[0].tokenHash, PhoneLinkSecrets.tokenHash(token))
        let saved = try String(contentsOf: root.appendingPathComponent("PhoneLink/devices.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains(token), "the token itself is never written")
        let mode = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("PhoneLink/devices.json").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertNil(service.currentPairing, "single use")
        let again = await service.handle(request("POST", "/v1/pair", json: ["code": "ABCDEFGH", "deviceId": phoneID, "platform": "android"]))
        XCTAssertEqual(again.status, 401)
        XCTAssertEqual(try object(again)["error"] as? String, "notPaired")
        // A new Mac process reads the same device back.
        let reloaded = PhoneLinkStore(directory: root.appendingPathComponent("PhoneLink")).load(now: clock.now)
        XCTAssertEqual(reloaded.devices, service.devices)
    }

    func testFiveWrongCodesCancelTheCode() async throws {
        let service = service()
        let code = try XCTUnwrap(service.startPairing()).code
        let wrong = code == "ABCDEFGH" ? "HGFEDCBA" : "ABCDEFGH"
        for attempt in 1...5 {
            let response = await service.handle(request("POST", "/v1/pair", json: ["code": wrong, "deviceId": phoneID, "platform": "android"]))
            XCTAssertEqual(response.status, 401)
            if attempt < 5 { XCTAssertEqual(try object(response)["remainingAttempts"] as? Int, 5 - attempt) }
        }
        XCTAssertNil(service.currentPairing)
        let late = await service.handle(request("POST", "/v1/pair", json: ["code": code, "deviceId": phoneID, "platform": "android"]))
        XCTAssertEqual(late.status, 401, "the right code no longer works once cancelled")
        XCTAssertTrue(service.devices.isEmpty)
    }

    func testACodeExpiresAfterTenMinutes() async throws {
        let service = service()
        let code = try XCTUnwrap(service.startPairing()).code
        clock.now = clock.now.addingTimeInterval(601)
        let response = await service.handle(request("POST", "/v1/pair", json: ["code": code, "deviceId": phoneID, "platform": "android"]))
        XCTAssertEqual(response.status, 401)
        XCTAssertTrue(service.devices.isEmpty)
    }

    func testRemovedOrRelinkedPhoneLosesItsOldToken() async throws {
        let service = service()
        let first = try await pair(service)
        let second = try await pair(service)
        XCTAssertEqual(service.devices.count, 1, "the same phone linked again replaces itself")
        let old = await service.handle(request("GET", "/v1/status", token: first))
        XCTAssertEqual(old.status, 401)
        let current = await service.handle(request("GET", "/v1/status", token: second))
        XCTAssertEqual(current.status, 200)
        XCTAssertEqual(service.removeDevice(phoneID), .removed)
        XCTAssertEqual(service.removeDevice(phoneID), .notFound)
        let removed = await service.handle(request("GET", "/v1/status", token: second))
        XCTAssertEqual(removed.status, 401)
        XCTAssertEqual(try object(removed)["error"] as? String, "unauthorized")
        let anonymous = await service.handle(request("GET", "/v1/status"))
        XCTAssertEqual(anonymous.status, 401)
    }

    /// Review T-c1 D, 2: a « Retirer » the disk refuses is said, the token is refused at once, and the write is retried.
    func testARemovalTheDiskRefusesIsSaidAndTriedAgain() async throws {
        let service = service()
        let token = try await pair(service)
        let folder = root.appendingPathComponent("PhoneLink")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        var changes = 0
        service.onChange = { changes += 1 }
        XCTAssertEqual(service.removeDevice(phoneID), .notSaved)
        XCTAssertTrue(service.unsavedRemoval)
        XCTAssertEqual(changes, 1, "the page redraws: the device left the list")
        let refused = await service.handle(request("GET", "/v1/status", token: token))
        XCTAssertEqual(refused.status, 401, "refused at once, even though the file still names it")
        XCTAssertEqual(PhoneLinkStore(directory: folder).load(now: clock.now).devices.count, 1)
        XCTAssertFalse(service.retrySave(), "still not writable")
        XCTAssertTrue(service.unsavedRemoval)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        XCTAssertTrue(service.retrySave())
        XCTAssertFalse(service.unsavedRemoval)
        XCTAssertTrue(PhoneLinkStore(directory: folder).load(now: clock.now).devices.isEmpty)
        XCTAssertTrue(PhoneLinkPage.removalNotSavedText.contains("pas encore enregistré"))
    }

    func testPairingRefusesABadDeviceOrPlatform() async throws {
        let service = service()
        let code = try XCTUnwrap(service.startPairing()).code
        let badID = await service.handle(request("POST", "/v1/pair", json: ["code": code, "deviceId": "pixel", "platform": "android"]))
        XCTAssertEqual(badID.status, 400)
        let badPlatform = await service.handle(request("POST", "/v1/pair", json: ["code": code, "deviceId": phoneID, "platform": "symbian"]))
        XCTAssertEqual(badPlatform.status, 400)
    }

    func testQRLinkCarriesHostPortCodeAndMac() throws {
        let service = service()
        let code = try XCTUnwrap(service.startPairing()).code
        let link = try XCTUnwrap(service.pairingURL(host: "100.111.37.125", port: 47731))
        XCTAssertEqual(link, "goalong-link://pair?v=1&host=100.111.37.125&port=47731&code=\(code)&mac=Mac%20de%20test")
    }

    // MARK: Routes

    func testStatusNamesTheMacAndThePhone() async throws {
        let service = service()
        let token = try await pair(service)
        let value = try object(await service.handle(request("GET", "/v1/status", token: token)))
        XCTAssertEqual(value["macName"] as? String, "Mac de test")
        XCTAssertEqual(value["goalongVersion"] as? String, "0.6.999")
        XCTAssertEqual(value["linkVersion"] as? Int, 1)
        XCTAssertEqual(value["now"] as? String, "2026-11-25T10:00:00Z")
        XCTAssertEqual(value["timeZone"] as? String, TimeZone(identifier: "UTC")!.identifier)
        let device = try XCTUnwrap(value["device"] as? [String: Any])
        XCTAssertEqual(device["id"] as? String, phoneID)
        XCTAssertEqual(device["lastSeen"] as? String, "2026-11-25T10:00:00Z")
    }

    func testTodayShowsRunningBlocksQuotasAndNextRanges() async throws {
        let night = BlockList(name: "Nuit", sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: [
            BlockProgramRange(weekdays: Set(1...7), startMinute: 9 * 60, endMinute: 12 * 60, lock: .password)]))
        let videos = BlockList(name: "Vidéos", sites: [.init(pattern: "tube.example")], quotaMinutesPerDay: 30)
        let evening = BlockList(name: "Soir", apps: [.init(bundleIdentifier: "com.example.game", name: "Jeu")], program: BlockProgram(ranges: [
            BlockProgramRange(weekdays: Set(1...7), startMinute: 20 * 60, endMinute: 22 * 60, lock: .locked)]))
        let blocking = try controller([night, videos, evening])
        let service = service(blocking)
        let token = try await pair(service)
        let value = try object(await service.handle(request("GET", "/v1/today", token: token)))
        XCTAssertEqual(value["day"] as? String, "2026-11-25")
        let lists = try XCTUnwrap(value["lists"] as? [[String: Any]])
        let first = try XCTUnwrap(lists.first { $0["name"] as? String == "Nuit" })
        XCTAssertEqual(first["activeNow"] as? Bool, true)
        XCTAssertEqual(first["protection"] as? String, "password")
        XCTAssertEqual(first["activeUntil"] as? String, "2026-11-25T12:00:00Z")
        XCTAssertEqual(first["mode"] as? String, "block")
        let quota = try XCTUnwrap(lists.first { $0["name"] as? String == "Vidéos" }?["quota"] as? [String: Any])
        XCTAssertEqual(quota["limitSeconds"] as? Int, 1800)
        XCTAssertEqual(quota["usedSecondsTotal"] as? Int, 0)
        XCTAssertEqual(quota["remainingSeconds"] as? Int, 1800)
        let later = try XCTUnwrap(lists.first { $0["name"] as? String == "Soir" })
        XCTAssertEqual(later["activeNow"] as? Bool, false)
        XCTAssertEqual(later["protection"] as? String, "locked")
        XCTAssertEqual(later["nextRange"] as? [String: String], ["start": "2026-11-25T20:00:00Z", "end": "2026-11-25T22:00:00Z"])
        // Another day: devices only, the lists describe now.
        let past = try object(await service.handle(request("GET", "/v1/today", token: token, query: ["day": "2026-11-20"])))
        XCTAssertEqual(past["day"] as? String, "2026-11-20")
        XCTAssertEqual((past["lists"] as? [Any])?.count, 0)
        let bad = await service.handle(request("GET", "/v1/today", token: token, query: ["day": "hier"]))
        XCTAssertEqual(bad.status, 400)
    }

    func testBlockListsAreReadOnlyAndComplete() async throws {
        let night = BlockList(name: "Nuit", sites: [.init(pattern: "video.example")],
                              apps: [.init(bundleIdentifier: "com.example.game", name: "Jeu")],
                              program: BlockProgram(ranges: [BlockProgramRange(weekdays: [1, 2, 3], startMinute: 22 * 60, endMinute: 7 * 60, lock: .password)]),
                              quotaMinutesPerDay: 20)
        let blocking = try controller([night])
        let service = service(blocking)
        let token = try await pair(service)
        let value = try object(await service.handle(request("GET", "/v1/block-lists", token: token)))
        let row = try XCTUnwrap((value["lists"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["id"] as? String, night.id.uuidString)
        XCTAssertEqual(row["protection"] as? String, "password")
        XCTAssertEqual(row["apps"] as? [String], ["com.example.game"])
        XCTAssertEqual(row["sites"] as? [String], ["video.example"])
        XCTAssertEqual(row["androidPackages"] as? [String], [], "nothing of this list exists on Android")
        XCTAssertEqual(row["quotaSecondsPerDay"] as? Int, 1200)
        let range = try XCTUnwrap((row["ranges"] as? [[String: Any]])?.first)
        XCTAssertEqual(range["weekdays"] as? [Int], [1, 2, 3])
        XCTAssertEqual(range["start"] as? String, "22:00")
        XCTAssertEqual(range["end"] as? String, "07:00")
        let post = await service.handle(request("POST", "/v1/block-lists", token: token, json: ["lists": []]))
        XCTAssertEqual(post.status, 404, "no write route in v1")
    }

    /// Lot G: each list names the Android packages that stand for its Mac apps and sites (table of goalong-phone-sync).
    func testBlockListsNameTheAndroidPackagesOfEachList() async throws {
        let videos = BlockList(name: "Vidéos", sites: ["www.YouTube.com", "youtube.com/shorts", "x.com/home", "linkedin.com/feed", "instagram.com/"].map { .init(pattern: $0) },
                               apps: [.init(bundleIdentifier: "com.apple.Music", name: "Musique"), .init(bundleIdentifier: "com.example.game", name: "Jeu")],
                               quotaMinutesPerDay: 30)
        let shorts = BlockList(name: "Shorts", sites: [.init(pattern: "youtube.com/shorts")])
        let work = BlockList(name: "Travail", mode: .allowOnly, sites: [.init(pattern: "youtube.com")],
                             apps: [.init(bundleIdentifier: "com.openai.codex", name: "ChatGPT")])
        let service = service(try controller([videos, shorts, work]))
        let token = try await pair(service)
        let value = try object(await service.handle(request("GET", "/v1/block-lists", token: token)))
        let rows = try XCTUnwrap(value["lists"] as? [[String: Any]])
        func packages(_ list: BlockList) -> [String]? { rows.first { $0["id"] as? String == list.id.uuidString }?["androidPackages"] as? [String] }
        XCTAssertEqual(packages(videos), ["com.apple.android.music", "com.google.android.youtube", "com.instagram.android", "com.twitter.android"],
                       "a blocked site stands for its app; linkedin.com/feed and the unknown Mac app have none")
        XCTAssertEqual(packages(shorts), [], "one tab of an app: Android's usage data cannot tell it from the app")
        XCTAssertEqual(packages(work), ["com.openai.chatgpt"], "« autoriser seulement »: an allowed site allows the site only")
        XCTAssertEqual(PhoneLinkAndroidPackages.siteApps("m.youtube.com"), ["com.google.android.youtube"])
        XCTAssertEqual(PhoneLinkAndroidPackages.siteApps("notyoutube.com"), [])
        XCTAssertEqual(PhoneLinkAndroidPackages.siteApps("x.com"), [], "x.com alone is not in the table: only its feeds are")
    }

    // MARK: Lot R — what the Mac knows of a list beside the three levels

    /// The `lists` of `GET /v1/block-lists` or `GET /v1/today`.
    private func listRows(_ path: String, _ service: PhoneLinkService, token: String) async throws -> [[String: Any]] {
        let value = try object(await service.handle(request("GET", path, token: token)))
        return try XCTUnwrap(value["lists"] as? [[String: Any]])
    }

    /// « Difficile » is no longer read as « Libre »; the older key keeps its three values for an older phone.
    func testListsGiveTheExactLockBesideTheOlderProtection() async throws {
        func range(_ start: Int, _ lock: BlockLock?) -> BlockProgramRange {
            BlockProgramRange(weekdays: Set(1...7), startMinute: start * 60, endMinute: (start + 1) * 60, lock: lock)
        }
        let hard = BlockList(name: "Difficile", sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: [range(9, .typing), range(20, nil)]))
        let mixed = BlockList(name: "Mêlée", sites: [.init(pattern: "tube.example")],
                              program: BlockProgram(ranges: [range(13, .typing), range(15, .password), range(17, .locked), range(19, .free)]))
        let empty = BlockList(name: "Sans plage", sites: [.init(pattern: "jeu.example")])
        let service = service(try controller([hard, mixed, empty]))
        let token = try await pair(service)
        let rows = try await listRows("/v1/block-lists", service, token: token)
        func row(_ list: BlockList, in rows: [[String: Any]]) throws -> [String: Any] { try XCTUnwrap(rows.first { $0["id"] as? String == list.id.uuidString }) }
        func ranges(_ row: [String: Any], _ key: String) -> [String] { (row["ranges"] as? [[String: Any]] ?? []).compactMap { $0[key] as? String } }
        XCTAssertEqual(try row(hard, in: rows)["lock"] as? String, "typing")
        XCTAssertEqual(try row(hard, in: rows)["protection"] as? String, "none", "the older key keeps its three values")
        XCTAssertEqual(ranges(try row(hard, in: rows), "lock"), ["typing", "free"])
        XCTAssertEqual(ranges(try row(hard, in: rows), "protection"), ["none", "none"])
        XCTAssertEqual(try row(mixed, in: rows)["lock"] as? String, "locked")
        XCTAssertEqual(ranges(try row(mixed, in: rows), "lock"), ["typing", "password", "locked", "free"])
        XCTAssertEqual(ranges(try row(mixed, in: rows), "protection"), ["none", "password", "locked", "none"])
        XCTAssertEqual(try row(empty, in: rows)["lock"] as? String, "free")
        // Today (10:00): the lock of the next range, as `protection` does; of the running block at 13:30.
        var today = try await listRows("/v1/today", service, token: token)
        XCTAssertEqual(try row(mixed, in: today)["lock"] as? String, "typing")
        XCTAssertEqual(try row(mixed, in: today)["protection"] as? String, "none")
        XCTAssertEqual(try row(hard, in: today)["lock"] as? String, "free", "its next range, at 20:00, is « Libre »")
        XCTAssertEqual(try row(empty, in: today)["lock"] as? String, "free")
        clock.now = ISO8601DateFormatter().date(from: "2026-11-25T15:30:00Z")!
        today = try await listRows("/v1/today", service, token: token)
        XCTAssertEqual(try row(mixed, in: today)["activeNow"] as? Bool, true)
        XCTAssertEqual(try row(mixed, in: today)["lock"] as? String, "password")
        XCTAssertEqual(try row(mixed, in: today)["protection"] as? String, "password")
    }

    func testListsGiveCoverExceptionsSoftLimitAndShortsAlone() async throws {
        var videos = BlockList(name: "Vidéos", sites: ["youtube.com/shorts", "instagram.com"].map { .init(pattern: $0) },
                               quotaMinutesPerDay: 30, action: .cover, exceptions: [.init(pattern: "instagram.com/direct")],
                               softLimit: BlockSoftLimit(warnMinutes: 5, graceMinutes: 2, graceSites: [.init(pattern: "instagram.com/direct")]))
        videos.program = BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 9 * 60, endMinute: 12 * 60, lock: .free)])
        // The whole app is blocked too: the tab is not named a second time.
        let all = BlockList(name: "Tout YouTube", sites: ["youtube.com", "youtube.com/shorts"].map { .init(pattern: $0) })
        // Allowed sites are not exceptions, an allowed tab blocks nothing, and a soft limit without quota does nothing.
        let work = BlockList(name: "Travail", mode: .allowOnly, sites: [.init(pattern: "youtube.com/shorts")],
                             exceptions: [.init(pattern: "docs.example")], softLimit: BlockSoftLimit(warnMinutes: 5))
        // The day's quota of « Vidéos » is already used on the Mac.
        let clock = clock
        var document = BlockingDocument(lists: [videos, all, work], passwordLock: try XCTUnwrap(BlockPasswordLock.make("code", at: clock.now)))
        document.usage = BlockDayUsage(day: "2026-11-25", quotaSecondsUsed: [videos.id: 1800])
        let blocking = BlockingController(document: document, clock: { clock.now }, store: nil, calendar: utc,
            continuous: { clock.now.timeIntervalSince1970 }, boot: { "phone-link-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in blocking.shutdown() }
        let service = service(blocking)
        let token = try await pair(service)
        let rows = try await listRows("/v1/block-lists", service, token: token)
        func row(_ list: BlockList, in rows: [[String: Any]]) throws -> [String: Any] { try XCTUnwrap(rows.first { $0["id"] as? String == list.id.uuidString }) }
        let first = try row(videos, in: rows)
        XCTAssertEqual(first["cover"] as? Bool, true)
        XCTAssertEqual(first["exceptions"] as? [String], ["instagram.com/direct"])
        XCTAssertEqual(first["androidPackages"] as? [String], ["com.instagram.android"], "unchanged: never a part in the older key")
        XCTAssertEqual(first["androidParts"] as? [[String: String]], [["package": "com.google.android.youtube", "part": "shorts"]])
        let soft = try XCTUnwrap(first["softLimit"] as? [String: Any])
        XCTAssertEqual(soft["warnSeconds"] as? Int, 300)
        XCTAssertEqual(soft["graceSeconds"] as? Int, 120)
        XCTAssertEqual(soft["graceSites"] as? [String], ["instagram.com/direct"])
        let second = try row(all, in: rows)
        XCTAssertEqual(second["cover"] as? Bool, false)
        XCTAssertEqual(second["exceptions"] as? [String], [])
        XCTAssertEqual(second["androidPackages"] as? [String], ["com.google.android.youtube"])
        XCTAssertEqual((second["androidParts"] as? [Any])?.count, 0)
        XCTAssertNil(second["softLimit"])
        let third = try row(work, in: rows)
        XCTAssertEqual(third["exceptions"] as? [String], [])
        XCTAssertEqual((third["androidParts"] as? [Any])?.count, 0)
        XCTAssertNil(third["softLimit"], "a soft limit belongs to a quota")
        // Today: the same times, and the day's state on the Mac.
        var today = try row(videos, in: try await listRows("/v1/today", service, token: token))
        XCTAssertEqual(today["cover"] as? Bool, true)
        var state = try XCTUnwrap(today["softLimit"] as? [String: Any])
        XCTAssertEqual(state["warnSeconds"] as? Int, 300)
        XCTAssertEqual(state["graceSeconds"] as? Int, 120)
        XCTAssertEqual(state["warnedToday"] as? Bool, false)
        XCTAssertEqual(state["graceUsedToday"] as? Bool, false)
        XCTAssertNil(state["graceUntil"])
        XCTAssertNil(state["graceSites"], "the sites are a setting: read in block-lists")
        XCTAssertNil(today["stoppedUntil"])
        // The member takes « Finir en cours » on the Mac.
        XCTAssertTrue(blocking.startGrace(listID: videos.id))
        today = try row(videos, in: try await listRows("/v1/today", service, token: token))
        state = try XCTUnwrap(today["softLimit"] as? [String: Any])
        XCTAssertEqual(state["graceUsedToday"] as? Bool, true)
        XCTAssertEqual(state["graceUntil"] as? String, "2026-11-25T10:02:00Z")
        clock.now = ISO8601DateFormatter().date(from: "2026-11-25T10:03:00Z")!
        today = try row(videos, in: try await listRows("/v1/today", service, token: token))
        state = try XCTUnwrap(today["softLimit"] as? [String: Any])
        XCTAssertEqual(state["graceUsedToday"] as? Bool, true)
        XCTAssertNil(state["graceUntil"], "only while the extra time runs")
    }

    /// « Arrêter cette fois »: the range does not block until its end of this time, and the phone can read it.
    func testAStopForThisTimeIsReadOnBothRoutesUntilTheRangeEnds() async throws {
        var night = nightList()
        night.program.ranges.append(BlockProgramRange(weekdays: Set(1...7), startMinute: 20 * 60, endMinute: 22 * 60, lock: .password))
        let blocking = try controller([night])
        let service = service(blocking)
        let token = try await pair(service)
        func ranges() async throws -> [[String: Any]] {
            let rows = try await listRows("/v1/block-lists", service, token: token)
            return try XCTUnwrap(rows.first?["ranges"] as? [[String: Any]])
        }
        func today() async throws -> [String: Any] {
            let rows = try await listRows("/v1/today", service, token: token)
            return try XCTUnwrap(rows.first)
        }
        var before = try await ranges()
        XCTAssertNil(before[0]["stoppedUntil"]); XCTAssertNil(before[1]["stoppedUntil"])
        let running = try await today()
        XCTAssertNil(running["stoppedUntil"])
        let stop = await service.handle(request("POST", "/v1/requests", token: token,
            json: ["kind": "stopOnce", "listId": night.id.uuidString, "password": "code"]))
        XCTAssertEqual(stop.status, 200)
        before = try await ranges()
        XCTAssertEqual(before[0]["stoppedUntil"] as? String, "2026-11-25T12:00:00Z")
        XCTAssertNil(before[1]["stoppedUntil"], "the evening range was not stopped")
        var row = try await today()
        XCTAssertEqual(row["activeNow"] as? Bool, false)
        XCTAssertEqual(row["stoppedUntil"] as? String, "2026-11-25T12:00:00Z")
        XCTAssertEqual(row["nextRange"] as? [String: String], ["start": "2026-11-25T20:00:00Z", "end": "2026-11-25T22:00:00Z"])
        // After its end, nothing is left of the stop: the next occurrence blocks again.
        clock.now = ISO8601DateFormatter().date(from: "2026-11-25T12:00:01Z")!
        before = try await ranges()
        XCTAssertNil(before[0]["stoppedUntil"])
        row = try await today()
        XCTAssertNil(row["stoppedUntil"])
        clock.now = ISO8601DateFormatter().date(from: "2026-11-26T09:30:00Z")!
        row = try await today()
        XCTAssertEqual(row["activeNow"] as? Bool, true)
        XCTAssertNil(row["stoppedUntil"])
    }

    private func usageBody(device: String, name: String = "Pixel 11", seconds: Double, listID: UUID) -> [String: Any] {
        ["schema": 1, "device": ["id": device, "name": name, "platform": "android"],
         "generatedAt": "2026-11-25T09:59:00Z", "timeZone": "UTC",
         "days": [["day": "2026-11-25", "screenOnSeconds": 3600, "pickups": 12,
                   "listUsage": [["listId": listID.uuidString, "seconds": seconds]]]]]
    }

    func testDeviceUsageIsStoredAndAnswersTheOtherDevicesShare() async throws {
        let videos = BlockList(name: "Vidéos", sites: [.init(pattern: "tube.example")], quotaMinutesPerDay: 30)
        let blocking = try controller([videos])
        blocking.deviceUsageReader = { [root] in GoalongDeviceUsageStore.days(on: $0, root: root!) }
        // Another device already counted 5 min today.
        let other = try GoalongDeviceUsageFile.parse(JSONSerialization.data(withJSONObject: usageBody(device: "tab-1", name: "Tablette", seconds: 300, listID: videos.id)))
        try GoalongDeviceUsageStore.save(other, root: root)
        let service = service(blocking)
        let token = try await pair(service)
        let response = await service.handle(request("POST", "/v1/device-usage", token: token, json: usageBody(device: phoneID, seconds: 600, listID: videos.id)))
        XCTAssertEqual(response.status, 200)
        let value = try object(response)
        XCTAssertEqual(value["accepted"] as? Bool, true)
        let quota = try XCTUnwrap((value["quotas"] as? [[String: Any]])?.first)
        XCTAssertEqual(quota["listId"] as? String, videos.id.uuidString)
        XCTAssertEqual(quota["otherDevicesUsedSeconds"] as? Int, 300, "total 900 minus this phone's 600")
        XCTAssertEqual(quota["asOf"] as? String, "2026-11-25T10:00:00Z")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("device-usage/\(phoneID)/2026-11-25.json").path))
        let today = try object(await service.handle(request("GET", "/v1/today", token: token)))
        XCTAssertEqual(today["totalActiveSeconds"] as? Int, 7200)
        XCTAssertEqual((today["devices"] as? [[String: Any]])?.count, 2)
    }

    /// Lot G: the Pixel is read over adb (Folio, id « pixel-11 ») and by its own app (a uuid). One phone: each list
    /// counts once, at the highest of the two; the count only goes up, so a double count would last until midnight.
    func testTheSamePhoneUnderTwoIdsCountsOnce() async throws {
        let videos = BlockList(name: "Vidéos", sites: [.init(pattern: "tube.example")], quotaMinutesPerDay: 30)
        let blocking = try controller([videos])
        blocking.deviceUsageReader = { [root] in GoalongDeviceUsageStore.days(on: $0, root: root!) }
        func importByAdb(_ seconds: Double) throws {
            try GoalongDeviceUsageStore.save(GoalongDeviceUsageFile.parse(JSONSerialization.data(
                withJSONObject: usageBody(device: "pixel-11", name: "Pixel 11", seconds: seconds, listID: videos.id)), importedAt: clock.now), root: root)
        }
        try importByAdb(300)
        blocking.refreshOtherDevices()
        XCTAssertEqual(BlockingRules.quotaSecondsUsedTotal(videos.id, usage: blocking.todayUsage()), 300)
        let service = service(blocking)
        let token = try await pair(service)
        func send(_ seconds: Double) async throws -> Int? {
            clock.now += 60
            let response = await service.handle(request("POST", "/v1/device-usage", token: token,
                                                        json: usageBody(device: phoneID, name: "pixel 11", seconds: seconds, listID: videos.id)))
            XCTAssertEqual(response.status, 200)
            return (try object(response)["quotas"] as? [[String: Any]])?.first?["otherDevicesUsedSeconds"] as? Int
        }
        let others = try await send(600)
        XCTAssertEqual(BlockingRules.quotaSecondsUsedTotal(videos.id, usage: blocking.todayUsage()), 600, "600, not 300 + 600")
        XCTAssertEqual(others, 0, "the adb import is this same phone, not another device")
        XCTAssertEqual(blocking.otherDeviceShares[videos.id]?.map(\.seconds), [600], "one row for the phone")
        // The same upload again, then a smaller one: nothing is added, nothing is handed back.
        _ = try await send(600)
        _ = try await send(540)
        XCTAssertEqual(BlockingRules.quotaSecondsUsedTotal(videos.id, usage: blocking.todayUsage()), 600)
        // The adb import knows more (time on the site in the browser): the higher value counts, once.
        try importByAdb(700)
        let afterAdb = try await send(650)
        XCTAssertEqual(BlockingRules.quotaSecondsUsedTotal(videos.id, usage: blocking.todayUsage()), 700)
        XCTAssertEqual(afterAdb, 50, "700 counted minus this app's 650")
        let today = try object(await service.handle(request("GET", "/v1/today", token: token)))
        XCTAssertEqual((today["devices"] as? [[String: Any]])?.count, 1, "one phone, one row")
        XCTAssertEqual(today["totalActiveSeconds"] as? Int, 3600, "its screen time once")
        let screen = GoalongPhoneUsageSnapshot(day: "2026-11-25", root: root)
        XCTAssertEqual(screen.entries.map(\.value?.screenOnSeconds), [3600])
        let previous = GoalongPhoneUsageSnapshot(day: "2026-11-24", root: root)
        XCTAssertEqual(previous.entries.map(\.id), screen.entries.map(\.id))
        XCTAssertNil(previous.entries.first?.value, "a missing upload is not a measured zero")
        // Another name is another device: it adds.
        try GoalongDeviceUsageStore.save(GoalongDeviceUsageFile.parse(JSONSerialization.data(
            withJSONObject: usageBody(device: "tab-1", name: "Tablette", seconds: 120, listID: videos.id)), importedAt: clock.now), root: root)
        blocking.refreshOtherDevices()
        XCTAssertEqual(BlockingRules.quotaSecondsUsedTotal(videos.id, usage: blocking.todayUsage()), 820)
        XCTAssertEqual(GoalongPhoneUsageSnapshot(day: "2026-11-25", root: root).entries.count, 2)
        let command = try GoalongFocusCLI.parse(command: "blocking", arguments: ["quota-usage", "--json"])
        let quota = try XCTUnwrap(JSONSerialization.jsonObject(with: GoalongBlockingEvaluation.handle(command, controller: blocking)) as? [String: Any])
        let row = try XCTUnwrap((quota["lists"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["usedSecondsTotal"] as? Int, 820, "0 on the Mac + 700 for the phone + 120")
        XCTAssertEqual((row["usedSecondsByDevice"] as? [String: Int])?["pixel-11"], 700, "each import still shown as it came")
    }

    func testAPhoneCannotWriteAnotherDevicesUsage() async throws {
        let service = service(try controller([]))
        let token = try await pair(service)
        let response = await service.handle(request("POST", "/v1/device-usage", token: token, json: usageBody(device: "pixel-11", seconds: 1, listID: UUID())))
        XCTAssertEqual(response.status, 400)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("device-usage/pixel-11").path))
        let invalid = await service.handle(request("POST", "/v1/device-usage", token: token, json: ["schema": 2]))
        XCTAssertEqual(invalid.status, 400)
    }

    func testTodayReadsOffMainAndDoesNotAnswerAPhoneRemovedDuringTheRead() async throws {
        let service = service()
        let token = try await pair(service)
        let began = expectation(description: "lecture du téléphone")
        let resume = DispatchSemaphore(value: 0)
        service.environment.readUsage = { _, _ in
            XCTAssertFalse(Thread.isMainThread)
            began.fulfill()
            XCTAssertEqual(resume.wait(timeout: .now() + 5), .success)
            return []
        }
        let query = request("GET", "/v1/today", token: token)
        let pending = Task { await service.handle(query) }
        await fulfillment(of: [began], timeout: 5)
        XCTAssertEqual(service.removeDevice(phoneID), .removed)
        resume.signal()
        let reply = await pending.value
        XCTAssertEqual(reply.status, 401)
        XCTAssertNil(try object(reply)["devices"])
    }

    /// Review T-c1 D, 3 and 7: the days are written off the main thread; a storage failure never names a Mac path.
    func testDeviceUsageIsWrittenOffTheMainThreadAndHidesPaths() async throws {
        final class Seen: @unchecked Sendable { var mainThread: Bool?; var fail = false }
        let seen = Seen()
        let service = service(try controller([]))
        service.environment.storeUsage = { value, root in
            seen.mainThread = Thread.isMainThread
            if seen.fail { throw GoalongDeviceUsageError.storage("Écriture impossible dans /Users/quelquun/Library/Application Support/LocalHistory.") }
            try GoalongDeviceUsageStore.save(value, root: root)
        }
        let token = try await pair(service)
        let stored = await service.handle(request("POST", "/v1/device-usage", token: token, json: usageBody(device: phoneID, seconds: 60, listID: UUID())))
        XCTAssertEqual(stored.status, 200)
        XCTAssertEqual(seen.mainThread, false)
        seen.fail = true
        let failed = await service.handle(request("POST", "/v1/device-usage", token: token, json: usageBody(device: phoneID, seconds: 60, listID: UUID())))
        XCTAssertEqual(failed.status, 503)
        let message = try XCTUnwrap(object(failed)["message"] as? String)
        XCTAssertFalse(message.contains("/"), "no path of this Mac: \(message)")
    }

    /// Review T-c1 D, 3: only a device-usage upload may be large; `/v1/pair` is read without a token.
    func testSmallRoutesRefuseALargeBodyFromItsLengthAlone() {
        func outcome(_ path: String, length: Int) -> PhoneLinkHTTPParser.Outcome {
            PhoneLinkHTTPParser.parse(Data("POST \(path) HTTP/1.1\r\nContent-Length: \(length)\r\n\r\n".utf8))
        }
        for path in ["/v1/pair", "/v1/requests", "/v1/unknown", "/v1/pair?x=1"] {
            guard case .invalid(let response) = outcome(path, length: 8 * 1024 + 1) else { return XCTFail("\(path): refused before the body") }
            XCTAssertEqual(response.status, 413)
            XCTAssertEqual(outcome(path, length: 8 * 1024), .incomplete)
        }
        XCTAssertEqual(outcome("/v1/device-usage", length: 2 * 1024 * 1024), .incomplete)
        guard case .invalid(let large) = outcome("/v1/device-usage", length: 2 * 1024 * 1024 + 1) else { return XCTFail("2 Mo at most") }
        XCTAssertEqual(large.status, 413)
    }

    func testADamagedDeviceFileIsSetAsideNotErased() throws {
        let folder = root.appendingPathComponent("PhoneLink")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{oops".utf8).write(to: folder.appendingPathComponent("devices.json"))
        let state = PhoneLinkStore(directory: folder).load(now: clock.now)
        XCTAssertTrue(state.devices.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("devices.damaged-") })
    }

    // MARK: Requests (A2)

    private func nightList(_ lock: BlockLock = .password) -> BlockList {
        BlockList(name: "Nuit", sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: [
            BlockProgramRange(weekdays: Set(1...7), startMinute: 9 * 60, endMinute: 12 * 60, lock: lock)]))
    }

    func testAPauseWithThePasswordOpensAShortPause() async throws {
        let night = nightList()
        let blocking = try controller([night])
        let service = service(blocking)
        let token = try await pair(service)
        let response = await service.handle(request("POST", "/v1/requests", token: token,
            json: ["kind": "pause", "listId": night.id.uuidString, "minutes": 5, "password": "code"]))
        XCTAssertEqual(response.status, 200)
        let value = try object(response)
        XCTAssertEqual(value["status"] as? String, "applied")
        XCTAssertEqual(value["pausedUntil"] as? String, "2026-11-25T10:05:00Z")
        XCTAssertNotNil(blocking.pauseEnd(of: night.id, at: clock.now))
        let today = try object(await service.handle(request("GET", "/v1/today", token: token)))
        let row = try XCTUnwrap((today["lists"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["pausedUntil"] as? String, "2026-11-25T10:05:00Z")
    }

    func testStopOnceEndsThePasswordBlock() async throws {
        let night = nightList()
        let blocking = try controller([night])
        let service = service(blocking)
        let token = try await pair(service)
        let response = await service.handle(request("POST", "/v1/requests", token: token,
            json: ["kind": "stopOnce", "listId": night.id.uuidString, "password": "code"]))
        XCTAssertEqual(response.status, 200)
        XCTAssertNil(try object(response)["pausedUntil"])
        blocking.refresh()
        XCTAssertFalse(blocking.activeBlocks.contains { $0.listIDs.contains(night.id) })
    }

    func testWrongPasswordsCountLikeTheBlockScreenThenWait() async throws {
        let night = nightList()
        let blocking = try controller([night])
        let service = service(blocking)
        let token = try await pair(service)
        let body: [String: Any] = ["kind": "pause", "listId": night.id.uuidString, "minutes": 15, "password": "Code"]
        let first = await service.handle(request("POST", "/v1/requests", token: token, json: body))
        XCTAssertEqual(first.status, 403)
        let value = try object(first)
        XCTAssertEqual(value["error"] as? String, "wrongPassword")
        XCTAssertEqual(value["remainingAttempts"] as? Int, 4)
        XCTAssertTrue((value["message"] as? String)?.contains("majuscules") == true)
        var throttled: PhoneLinkResponse?
        for _ in 0..<6 {
            let next = await service.handle(request("POST", "/v1/requests", token: token, json: body))
            if next.status == 429 { throttled = next; break }
        }
        let wait = try XCTUnwrap(throttled, "the block screen's waits apply")
        XCTAssertEqual(try object(wait)["error"] as? String, "throttled")
        XCTAssertGreaterThan(wait.retryAfterSeconds ?? 0, 0)
        // Even the right password waits now: no way around the delay.
        let right = await service.handle(request("POST", "/v1/requests", token: token, json: body.merging(["password": "code"]) { $1 }))
        XCTAssertEqual(right.status, 429)
        XCTAssertNil(blocking.pauseEnd(of: night.id, at: clock.now))
    }

    func testALockedRangeIsNeverLiftedFromThePhone() async throws {
        let night = nightList(.locked)
        let blocking = try controller([night])
        let service = service(blocking)
        let token = try await pair(service)
        for kind in ["pause", "stopOnce"] {
            let response = await service.handle(request("POST", "/v1/requests", token: token,
                json: ["kind": kind, "listId": night.id.uuidString, "minutes": 5, "password": "code"]))
            XCTAssertEqual(response.status, 403)
            XCTAssertEqual(try object(response)["error"] as? String, "locked")
        }
        blocking.refresh()
        XCTAssertTrue(blocking.activeBlocks.contains { $0.listIDs.contains(night.id) })
        XCTAssertNil(blocking.pauseEnd(of: night.id, at: clock.now))
    }

    func testRequestsAreValidatedBeforeAnyPasswordTry() async throws {
        let night = nightList()
        let idle = BlockList(name: "Soir", sites: [.init(pattern: "game.example")], program: BlockProgram(ranges: [
            BlockProgramRange(weekdays: Set(1...7), startMinute: 20 * 60, endMinute: 22 * 60, lock: .password)]))
        let blocking = try controller([night, idle])
        let service = service(blocking)
        let token = try await pair(service)
        func status(_ json: [String: Any]) async -> Int {
            await service.handle(request("POST", "/v1/requests", token: token, json: json)).status
        }
        let id = night.id.uuidString
        let tenMinutes = await status(["kind": "pause", "listId": id, "minutes": 10, "password": "code"])
        XCTAssertEqual(tenMinutes, 400)
        let unknownKind = await status(["kind": "unlock", "listId": id, "password": "code"])
        XCTAssertEqual(unknownKind, 400)
        let noPassword = await status(["kind": "stopOnce", "listId": id])
        XCTAssertEqual(noPassword, 400)
        let unknownList = await status(["kind": "stopOnce", "listId": UUID().uuidString, "password": "code"])
        XCTAssertEqual(unknownList, 404)
        let notRunning = await status(["kind": "stopOnce", "listId": idle.id.uuidString, "password": "Code"])
        XCTAssertEqual(notRunning, 400)
        // None of these spent a try: the right password still works at once.
        let right = await status(["kind": "pause", "listId": id, "minutes": 5, "password": "code"])
        XCTAssertEqual(right, 200)
    }

    // MARK: Plan (A2)

    func testPlanGivesItemsAgendaAndProcessesWithoutLinks() async throws {
        var item = FocusPlanItem(title: "Écrire le rapport")
        item.estimateMinutes = 45; item.project = "Goalong"; item.contextURL = "https://example.com/doc"
        var plan = FocusPlan(day: "2026-11-25")
        plan.items = [item]
        plan.agenda = FocusAgenda(timeZoneID: "UTC")
        plan.agenda?.slots = [FocusAgendaSlot(itemID: item.id, title: "Écrire le rapport", startMinute: 14 * 60, endMinute: 15 * 60,
                                              instructions: "Ne pas ouvrir les mails"),
                              FocusAgendaSlot(title: "Marche", startMinute: 9 * 60, endMinute: 9 * 60 + 30, fixed: true)]
        let service = service()
        service.environment.plan = { day in day == "2026-11-25" ? plan : FocusPlan(day: day) }
        let token = try await pair(service)
        let response = await service.handle(request("GET", "/v1/plan", token: token))
        XCTAssertEqual(response.status, 200)
        let value = try object(response)
        XCTAssertEqual(value["day"] as? String, "2026-11-25")
        let items = try XCTUnwrap(value["items"] as? [[String: Any]])
        XCTAssertEqual(items.first?["title"] as? String, "Écrire le rapport")
        XCTAssertEqual(items.first?["status"] as? String, "open")
        XCTAssertEqual(items.first?["estimateMinutes"] as? Int, 45)
        let agenda = try XCTUnwrap(value["agenda"] as? [[String: Any]])
        XCTAssertEqual(agenda.map { $0["start"] as? String }, ["09:00", "14:00"], "in time order")
        XCTAssertEqual(agenda.last?["itemId"] as? String, item.id.uuidString)
        let text = String(decoding: response.body, as: UTF8.self)
        XCTAssertFalse(text.contains("example.com"), "no context link")
        XCTAssertFalse(text.contains("mails"), "no instructions")
        let empty = await service.handle(request("GET", "/v1/plan", token: token, query: ["day": "2026-11-26"]))
        XCTAssertEqual(empty.status, 404)
        XCTAssertEqual(try object(empty)["error"] as? String, "notFound")
        service.environment.plan = { _ in nil }
        let off = await service.handle(request("GET", "/v1/plan", token: token))
        XCTAssertEqual(off.status, 404)
        service.environment.plan = { _ in throw FocusFailure.storageFailed }
        let failed = await service.handle(request("GET", "/v1/plan", token: token))
        XCTAssertEqual(failed.status, 503)
        XCTAssertEqual(try object(failed)["error"] as? String, "planUnavailable")
        XCTAssertTrue((try object(failed)["message"] as? String)?.contains("Réessayez") == true)
    }

    // MARK: Page (A2)

    func testPageWordsFollowTheState() {
        XCTAssertEqual(PhoneLinkPage.statusText(.listening(address: "100.111.37.125"), port: 47731), "Prête sur 100.111.37.125, port 47731 (Tailscale).")
        XCTAssertTrue(PhoneLinkPage.isWarning(.noTailscale))
        XCTAssertFalse(PhoneLinkPage.isWarning(.off))
        let device = PhoneLinkDevice(id: phoneID, name: "Pixel 11", platform: "android", appVersion: nil, tokenHash: "x",
                                     pairedAt: clock.now, lastSeen: nil)
        XCTAssertEqual(PhoneLinkPage.deviceDetail(device, screenSeconds: 7_800, now: clock.now), "Android · écran aujourd’hui : " + DashboardFormatters.duration(minutes: 130))
        for seconds in [0, 5, 4050] {
            XCTAssertEqual(PhoneLinkPage.deviceDetail(device, screenSeconds: seconds, now: clock.now),
                           "Android · écran aujourd’hui : " + DashboardFormatters.duration(seconds: Double(seconds)))
        }
        XCTAssertEqual(PhoneLinkPage.deviceDetail(device, screenSeconds: nil, now: clock.now), "Android")
        XCTAssertEqual(GoalongPhoneUsageSection.hourSummary([22: 120, 0: 0, 7: 60]),
                       "7 h, \(DashboardFormatters.duration(minutes: 1)) · 22 h, \(DashboardFormatters.duration(minutes: 2))")
        XCTAssertNotNil(PhoneLinkQRCode.image("goalong-link://pair?v=1&host=100.111.37.125&port=47731&code=ABCDEFGH&mac=Mac"))
    }

    func testStatusPrefersTailscaleAndReportsAFailedListener() {
        typealias R = PhoneLinkRuntime
        XCTAssertEqual(R.status(enabled: false, address: "100.64.0.1", tailscale: .ready(port: 1), loopback: .ready(port: 1)), .off)
        XCTAssertEqual(R.status(enabled: true, address: "100.64.0.1", tailscale: .ready(port: 1), loopback: .failed("pris")), .listening(address: "100.64.0.1"))
        XCTAssertEqual(R.status(enabled: true, address: "100.64.0.1", tailscale: .failed("Adresse indisponible."), loopback: .ready(port: 1)), .failed("Adresse indisponible."))
        XCTAssertEqual(R.status(enabled: true, address: "100.64.0.1", tailscale: .starting, loopback: nil), .starting)
        XCTAssertEqual(R.status(enabled: true, address: nil, tailscale: nil, loopback: .ready(port: 1)), .noTailscale)
        XCTAssertEqual(R.status(enabled: true, address: nil, tailscale: nil, loopback: .failed("Port déjà utilisé.")), .failed("Port déjà utilisé."))
    }

    // MARK: Network

    func testOneRealExchangeOnLoopback() async throws {
        let service = service()
        let token = try await pair(service)
        let server = PhoneLinkServer(host: "127.0.0.1", port: 0) { request, _ in await service.handle(request) }
        let ready = expectation(description: "listening")
        final class Box: @unchecked Sendable { var port: UInt16 = 0 }
        let box = Box()
        server.onState = { state in if case .ready(let port) = state, box.port == 0 { box.port = port; ready.fulfill() } }
        try server.start()
        defer { server.stop() }
        await fulfillment(of: [ready], timeout: 5)
        XCTAssertNotEqual(box.port, 0)
        var urlRequest = URLRequest(url: URL(string: "http://127.0.0.1:\(box.port)/v1/status")!)
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: urlRequest)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(value["macName"] as? String, "Mac de test")
        var unknown = URLRequest(url: URL(string: "http://127.0.0.1:\(box.port)/v1/status")!)
        unknown.setValue("Bearer nope", forHTTPHeaderField: "Authorization")
        let (_, refused) = try await session.data(for: unknown)
        XCTAssertEqual((refused as? HTTPURLResponse)?.statusCode, 401)
    }

    func testRuntimeIsOffByDefaultAndListensOnlyWhenSwitchedOn() throws {
        let suite = "phone-link-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let runtime = PhoneLinkRuntime(defaults: defaults, port: 0, loopback: true, interfaces: { [] }, makeService: { self.service() })
        runtime.start()
        XCTAssertFalse(runtime.isEnabled)
        XCTAssertEqual(runtime.status, .off)
        XCTAssertEqual(runtime.listenerHosts, [])
        runtime.setEnabled(true)
        XCTAssertTrue(runtime.isEnabled)
        XCTAssertEqual(runtime.listenerHosts, ["127.0.0.1"], "Goalong Dev and tests: loopback too")
        XCTAssertNil(runtime.pairingURL, "no QR without a Tailscale address")
        runtime.setEnabled(false)
        XCTAssertEqual(runtime.status, .off)
        XCTAssertEqual(runtime.listenerHosts, [])
        runtime.shutdown()
    }

    /// Review T-c1 D, 13 (decided): a release listens on the Tailscale address only, never on 127.0.0.1.
    func testAReleaseNeverListensOnLoopback() throws {
        let suite = "phone-link-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // The test process is not Goalong Dev: the default is the release's.
        let release = PhoneLinkRuntime(defaults: defaults, port: 0, interfaces: { [] }, makeService: { self.service() })
        XCTAssertFalse(release.listensOnLoopback)
        release.start()
        release.setEnabled(true)
        XCTAssertEqual(release.listenerHosts, [], "no Tailscale: nothing listens")
        XCTAssertEqual(release.status, .noTailscale)
        release.shutdown()
        // A loopback peer is served by the loopback listener only; a LAN or public peer never.
        XCTAssertTrue(PhoneLinkServer.serves(peer: "100.111.37.125", host: "100.64.0.1"))
        XCTAssertFalse(PhoneLinkServer.serves(peer: "127.0.0.1", host: "100.64.0.1"))
        XCTAssertTrue(PhoneLinkServer.serves(peer: "127.0.0.1", host: "127.0.0.1"))
        XCTAssertFalse(PhoneLinkServer.serves(peer: "192.168.1.20", host: "127.0.0.1"))
        XCTAssertFalse(PhoneLinkServer.serves(peer: "8.8.8.8", host: "100.64.0.1"))
    }
    // MARK: Review T-c1 D, details 4 to 12

    private struct SocketError: Error {}

    /// A TCP connection to 127.0.0.1 (reads give up after 5 s; a closed peer never raises SIGPIPE).
    nonisolated private static func connect(_ port: UInt16) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError() }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian; address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard result == 0 else { close(fd); throw SocketError() }
        return fd
    }

    /// Sends `text`, then reads until the server closes.
    nonisolated private static func exchange(_ fd: Int32, _ text: String) -> String {
        _ = text.withCString { Darwin.send(fd, $0, strlen($0), 0) }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = Darwin.recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { break }
            data.append(contentsOf: buffer[0..<count])
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// A listener on 127.0.0.1 (system-picked port) in front of `service`.
    private func loopbackServer(_ service: PhoneLinkService) async throws -> (PhoneLinkServer, UInt16) {
        let server = PhoneLinkServer(host: "127.0.0.1", port: 0) { request, _ in await service.handle(request) }
        let ready = expectation(description: "listening")
        final class Box: @unchecked Sendable { var port: UInt16 = 0 }
        let box = Box()
        server.onState = { state in if case .ready(let port) = state, box.port == 0 { box.port = port; ready.fulfill() } }
        try server.start()
        await fulfillment(of: [ready], timeout: 5)
        return (server, box.port)
    }

    func testAWebPageNeverReachesTheLink() async throws {
        func refusal(_ headers: [String: String], method: String = "POST") -> Int? {
            var value = PhoneLinkRequest(method: method, path: "/v1/pair"); value.headers = headers
            return PhoneLinkServer.refusal(value, host: "100.64.0.1", port: 47731)?.status
        }
        let app = ["host": "100.64.0.1:47731", "content-type": "application/json; charset=utf-8"]
        XCTAssertNil(refusal(app))
        XCTAssertNil(refusal(["host": "100.64.0.1:47731"], method: "GET"))
        XCTAssertEqual(refusal(app.merging(["origin": "https://page.example"]) { $1 }), 400)
        XCTAssertEqual(refusal(app.merging(["origin": "null"]) { $1 }), 400)
        XCTAssertEqual(refusal(app.merging(["host": "page.example:47731"]) { $1 }), 400, "DNS rebinding")
        XCTAssertEqual(refusal(app.merging(["host": "100.64.0.1"]) { $1 }), 400)
        XCTAssertEqual(refusal(["content-type": "application/json"]), 400, "no Host")
        XCTAssertEqual(refusal(app.merging(["content-type": "text/plain"]) { $1 }), 400, "a page's simple POST")
        XCTAssertEqual(refusal(["host": "100.64.0.1:47731"]), 400, "POST without a type")
        // On the wire: a page's fake codes are refused before the pairing code counts them.
        let service = service()
        let code = try XCTUnwrap(service.startPairing())
        let (server, port) = try await loopbackServer(service)
        defer { server.stop() }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        for _ in 0..<6 {
            var page = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/pair")!)
            page.httpMethod = "POST"
            page.setValue("text/plain", forHTTPHeaderField: "Content-Type")
            page.setValue("https://page.example", forHTTPHeaderField: "Origin")
            page.httpBody = try JSONSerialization.data(withJSONObject: ["code": "AAAAAAAA", "deviceId": phoneID, "platform": "web"])
            let (_, response) = try await session.data(for: page)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 400)
        }
        XCTAssertEqual(service.currentPairing, code, "still valid, no failure counted")
        // The phone's app (JSON, the listener's own host) still pairs.
        var phone = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/pair")!)
        phone.httpMethod = "POST"
        phone.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        phone.httpBody = try JSONSerialization.data(withJSONObject: ["code": code.code, "deviceId": phoneID, "platform": "android"])
        let (_, paired) = try await session.data(for: phone)
        XCTAssertEqual((paired as? HTTPURLResponse)?.statusCode, 200)
    }

    func testOneAddressHoldsAtMostFourConnections() async throws {
        XCTAssertTrue(PhoneLinkServer.mayAccept(peer: "100.64.0.2", open: Array(repeating: "100.64.0.2", count: 3)))
        XCTAssertFalse(PhoneLinkServer.mayAccept(peer: "100.64.0.2", open: Array(repeating: "100.64.0.2", count: 4)))
        XCTAssertTrue(PhoneLinkServer.mayAccept(peer: "100.64.0.3", open: Array(repeating: "100.64.0.2", count: 4)), "another address still gets in")
        XCTAssertFalse(PhoneLinkServer.mayAccept(peer: "100.64.0.3", open: (0..<16).map { "100.64.1.\($0)" }), "16 in all")
        let service = service()
        let token = try await pair(service)
        let (server, port) = try await loopbackServer(service)
        defer { server.stop() }
        let status = "GET /v1/status HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nAuthorization: Bearer \(token)\r\n\r\n"
        // Four silent connections from one address…
        var held = try (0..<4).map { _ in try Self.connect(port) }
        defer { held.forEach { close($0) } }
        try await Task.sleep(nanoseconds: 300_000_000)
        // …the fifth is closed without a word.
        let fifth = try Self.connect(port)
        let refused = await Task.detached { Self.exchange(fifth, status) }.value
        close(fifth)
        XCTAssertEqual(refused, "", "closed without an answer")
        // One leaves: the next one is served.
        close(held.removeFirst())
        try await Task.sleep(nanoseconds: 300_000_000)
        let sixth = try Self.connect(port)
        let served = await Task.detached { Self.exchange(sixth, status) }.value
        close(sixth)
        XCTAssertTrue(served.hasPrefix("HTTP/1.1 200 OK\r\n"), served)
    }

    func testAnAddressGets120RequestsAMinute() {
        var admission = PhoneLinkAdmission()
        let start = clock.now
        for index in 0..<120 { XCTAssertTrue(admission.admit("100.64.0.2", now: start.addingTimeInterval(Double(index) * 0.1))) }
        XCTAssertFalse(admission.admit("100.64.0.2", now: start.addingTimeInterval(13)))
        XCTAssertTrue(admission.admit("100.64.0.3", now: start.addingTimeInterval(13)), "counted per address")
        XCTAssertTrue(admission.admit("100.64.0.2", now: start.addingTimeInterval(61)), "the window slides")
    }

    func testLongHeadersAnswer413EvenWithTheirEndInTheSamePacket() {
        let raw = "GET /v1/status HTTP/1.1\r\nX-Fill: " + String(repeating: "a", count: 17 * 1024) + "\r\n\r\n"
        guard case .invalid(let response) = PhoneLinkHTTPParser.parse(Data(raw.utf8)) else { return XCTFail("refused") }
        XCTAssertEqual(response.status, 413)
    }

    func testARequestThatWaitedPastItsDeadlineDoesNothing() async throws {
        let night = nightList()
        let blocking = try controller([night])
        let service = service(blocking)
        let token = try await pair(service)
        var late = request("POST", "/v1/requests", token: token,
                           json: ["kind": "pause", "listId": night.id.uuidString, "minutes": 5, "password": "code"])
        late.deadline = ContinuousClock.now - .seconds(1)
        let response = await service.handle(late)
        XCTAssertEqual(response.status, 503)
        XCTAssertEqual(try object(response)["error"] as? String, "timedOut", "its own code, not the switched-off link's")
        XCTAssertNil(blocking.pauseEnd(of: night.id, at: clock.now), "no pause behind the phone's back")
        // The server said « timedOut » first: the handler, late by a hair, does nothing either.
        late.deadline = ContinuousClock.now + .seconds(10)
        let expired = PhoneLinkRequestFate()
        XCTAssertTrue(expired.expire())
        late.fate = expired
        let afterTheAnswer = await service.handle(late)
        XCTAssertEqual(try object(afterTheAnswer)["error"] as? String, "timedOut")
        XCTAssertNil(blocking.pauseEnd(of: night.id, at: clock.now))
        late.fate = PhoneLinkRequestFate()
        let inTime = await service.handle(late)
        XCTAssertEqual(inTime.status, 200)
        XCTAssertFalse(try XCTUnwrap(late.fate).expire(), "begun: the deadline can no longer say « nothing applied »")
    }

    /// Lot G: at 10 s the phone reads `timedOut` (not a cut connection) when the handler has not begun, and the real
    /// answer when it has.
    func testTheServerAnswersTimedOutOnlyForARequestNotBegun() async throws {
        func serve(begins: Bool) async throws -> String {
            let server = PhoneLinkServer(host: "127.0.0.1", port: 0) { request, _ in
                if begins { XCTAssertEqual(request.fate?.begin(), true) }
                try? await Task.sleep(nanoseconds: 750_000_000)
                return request.fate?.begin() == true ? .json(["status": "applied"]) : .timedOut
            }
            server.readTimeout = 0.5
            let ready = expectation(description: "listening")
            final class Box: @unchecked Sendable { var port: UInt16 = 0 }
            let box = Box()
            server.onState = { state in if case .ready(let port) = state, box.port == 0 { box.port = port; ready.fulfill() } }
            try server.start()
            defer { server.stop() }
            await fulfillment(of: [ready], timeout: 5)
            let port = box.port
            let socket = try Self.connect(port)
            defer { close(socket) }
            return await Task.detached { Self.exchange(socket, "GET /v1/status HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n") }.value
        }
        let waiting = try await serve(begins: false)
        XCTAssertTrue(waiting.hasPrefix("HTTP/1.1 503 "), waiting)
        XCTAssertTrue(waiting.contains(#""error":"timedOut""#), waiting)
        let begun = try await serve(begins: true)
        XCTAssertTrue(begun.hasPrefix("HTTP/1.1 200 OK\r\n"), begun)
        XCTAssertTrue(begun.contains(#""status":"applied""#), begun)
    }

    func testUsageDaysFarFromTodayAreRefused() async throws {
        XCTAssertEqual(PhoneLinkService.dayDistance("2026-11-26", from: "2026-11-25"), 1)
        XCTAssertEqual(PhoneLinkService.dayDistance("2026-09-24", from: "2026-11-25"), -62)
        XCTAssertNil(PhoneLinkService.dayDistance("2026-13-01", from: "2026-11-25"))
        let service = service(try controller([]))
        let token = try await pair(service)
        func send(_ day: String) async -> Int {
            var body = usageBody(device: phoneID, seconds: 60, listID: UUID())
            body["days"] = [["day": day, "screenOnSeconds": 60]]
            return await service.handle(request("POST", "/v1/device-usage", token: token, json: body)).status
        }
        for day in ["2026-11-26", "2026-11-25", "2026-09-24"] {
            let status = await send(day)
            XCTAssertEqual(status, 200, day)
        }
        for day in ["2026-11-27", "2026-09-23", "0001-01-01", "9999-12-31"] {
            let status = await send(day)
            XCTAssertEqual(status, 400, day)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("device-usage/\(phoneID)/\(day).json").path))
        }
    }

    func testALateStateOfAnOldListenerIsIgnored() throws {
        let suite = "phone-link-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let runtime = PhoneLinkRuntime(defaults: defaults, port: 0, loopback: true, interfaces: { [] }, makeService: { self.service() })
        runtime.start()
        runtime.setEnabled(true)
        defer { runtime.shutdown() }
        // Switched off then on: the first listener's late failure arrives now.
        let stale = PhoneLinkServer(host: "127.0.0.1", port: 0) { _, _ in .error(.disabled, "") }
        runtime.serverState(.failed("Port déjà utilisé."), from: stale)
        XCTAssertEqual(runtime.listenerHosts, ["127.0.0.1"], "the listener in place stays")
        XCTAssertNotEqual(runtime.status, .failed("Port déjà utilisé."))
    }

    func testAPhoneHasItsOwnBudgetOfWrongPasswords() async throws {
        let night = nightList()
        let blocking = try controller([night])
        let service = service(blocking)
        let token = try await pair(service)
        blocking.error = "Message du Mac"
        let wrong: [String: Any] = ["kind": "pause", "listId": night.id.uuidString, "minutes": 5, "password": "Code"]
        for _ in 0..<5 { _ = await service.handle(request("POST", "/v1/requests", token: token, json: wrong)) }
        XCTAssertEqual(blocking.error, "Message du Mac", "a phone's refusal is not shown on the Mac's pages")
        // An hour later the password's own wait (60 s) is over; this phone's budget of the day is not.
        clock.now = clock.now.addingTimeInterval(3_600)
        let right = wrong.merging(["password": "code"]) { $1 }
        let refused = await service.handle(request("POST", "/v1/requests", token: token, json: right))
        XCTAssertEqual(refused.status, 429)
        XCTAssertEqual(refused.retryAfterSeconds, 23 * 3_600)
        XCTAssertNil(blocking.pauseEnd(of: night.id, at: clock.now))
        // Linked again on the Mac: a new budget.
        let again = try await pair(service)
        let served = await service.handle(request("POST", "/v1/requests", token: again, json: right))
        XCTAssertEqual(served.status, 200)
    }

    func testTwoPasswordTriesAtOnceCountTwice() async throws {
        let night = nightList()
        let blocking = try controller([night])
        let service = service(blocking)
        let token = try await pair(service)
        let wrong = request("POST", "/v1/requests", token: token,
                            json: ["kind": "pause", "listId": night.id.uuidString, "minutes": 5, "password": "Code"])
        async let first = service.handle(wrong)
        async let second = service.handle(wrong)
        let answers = [await first, await second]
        let remaining = try answers.map { try XCTUnwrap(object($0)["remainingAttempts"] as? Int) }.sorted()
        XCTAssertEqual(remaining, [3, 4], "each try is counted, none is free")
        XCTAssertNil(blocking.pauseEnd(of: night.id, at: clock.now))
    }
}
#endif
