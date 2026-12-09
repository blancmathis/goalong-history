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
        XCTAssertEqual(row["quotaSecondsPerDay"] as? Int, 1200)
        let range = try XCTUnwrap((row["ranges"] as? [[String: Any]])?.first)
        XCTAssertEqual(range["weekdays"] as? [Int], [1, 2, 3])
        XCTAssertEqual(range["start"] as? String, "22:00")
        XCTAssertEqual(range["end"] as? String, "07:00")
        let post = await service.handle(request("POST", "/v1/block-lists", token: token, json: ["lists": []]))
        XCTAssertEqual(post.status, 404, "no write route in v1")
    }

    private func usageBody(device: String, seconds: Double, listID: UUID) -> [String: Any] {
        ["schema": 1, "device": ["id": device, "name": "Pixel 11", "platform": "android"],
         "generatedAt": "2026-11-25T09:59:00Z", "timeZone": "UTC",
         "days": [["day": "2026-11-25", "screenOnSeconds": 3600, "pickups": 12,
                   "listUsage": [["listId": listID.uuidString, "seconds": seconds]]]]]
    }

    func testDeviceUsageIsStoredAndAnswersTheOtherDevicesShare() async throws {
        let videos = BlockList(name: "Vidéos", sites: [.init(pattern: "tube.example")], quotaMinutesPerDay: 30)
        let blocking = try controller([videos])
        blocking.deviceUsageReader = { [root] in GoalongDeviceUsageStore.days(on: $0, root: root!) }
        // Another device already counted 5 min today.
        let other = try GoalongDeviceUsageFile.parse(JSONSerialization.data(withJSONObject: usageBody(device: "pixel-11", seconds: 300, listID: videos.id)))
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

    func testAPhoneCannotWriteAnotherDevicesUsage() async throws {
        let service = service(try controller([]))
        let token = try await pair(service)
        let response = await service.handle(request("POST", "/v1/device-usage", token: token, json: usageBody(device: "pixel-11", seconds: 1, listID: UUID())))
        XCTAssertEqual(response.status, 400)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("device-usage/pixel-11").path))
        let invalid = await service.handle(request("POST", "/v1/device-usage", token: token, json: ["schema": 2]))
        XCTAssertEqual(invalid.status, 400)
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
    }

    // MARK: Page (A2)

    func testPageWordsFollowTheState() {
        XCTAssertEqual(PhoneLinkPage.statusText(.listening(address: "100.111.37.125"), port: 47731), "Prête sur 100.111.37.125, port 47731 (Tailscale).")
        XCTAssertTrue(PhoneLinkPage.isWarning(.noTailscale))
        XCTAssertFalse(PhoneLinkPage.isWarning(.off))
        let device = PhoneLinkDevice(id: phoneID, name: "Pixel 11", platform: "android", appVersion: nil, tokenHash: "x",
                                     pairedAt: clock.now, lastSeen: nil)
        XCTAssertEqual(PhoneLinkPage.deviceDetail(device, screenSeconds: 7_800, now: clock.now), "Android · écran aujourd’hui : " + DashboardFormatters.duration(minutes: 130))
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
}
#endif
