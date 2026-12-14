#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp

/// T-c1 MP (contract Journal 2026-12-11 11:25Z): the phone asks the same password as the Mac. Each « Mot de passe »
/// range names its password, `GET /v1/passwords` gives the Mac's verifiers to the app (never to a browser), and a pause
/// asked from the phone is checked with the block's own password. Injected clock, no window, no real data.
@MainActor final class PhoneLinkPasswordsTests: XCTestCase {
    private final class Clock { var now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")! }
    private let clock = Clock()
    private var root: URL!
    private let phoneID = "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("phone-link-mp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private var utc: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "UTC")!
        return value
    }

    /// The general password is « code »; each profile's password is its name in lower case.
    private func controller(_ lists: [BlockList], profiles: [BlockPasswordProfile]) throws -> BlockingController {
        let clock = clock
        var document = BlockingDocument(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("code", at: clock.now)))
        document.passwordProfiles = profiles
        let value = BlockingController(document: document, clock: { clock.now }, store: nil, calendar: utc,
            continuous: { clock.now.timeIntervalSince1970 }, boot: { "phone-link-mp-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }

    private func profile(_ name: String, readable: Bool = true) throws -> BlockPasswordProfile {
        BlockPasswordProfile(name: name, lock: readable ? try XCTUnwrap(BlockPasswordLock.make(name.lowercased(), at: clock.now)) : nil)
    }

    private func range(_ start: Int, _ end: Int, _ lock: BlockLock = .password, profile: UUID? = nil) -> BlockProgramRange {
        var value = BlockProgramRange(weekdays: Set(1...7), startMinute: start * 60, endMinute: end * 60, lock: lock)
        value.passwordProfileID = profile
        return value
    }

    private func list(_ name: String, _ ranges: [BlockProgramRange]) -> BlockList {
        BlockList(name: name, sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: ranges))
    }

    private func service(_ blocking: BlockingController?) -> PhoneLinkService {
        let clock = clock, root = root!
        var environment = PhoneLinkService.Environment()
        environment.wallClock = { clock.now }
        environment.timeZone = { TimeZone(identifier: "UTC")! }
        environment.macName = { "Mac de test" }
        environment.blocking = { blocking }
        environment.usageRoot = root
        return PhoneLinkService(environment: environment, store: PhoneLinkStore(directory: root.appendingPathComponent("PhoneLink")))
    }

    private func request(_ method: String, _ path: String, token: String? = nil, json: Any? = nil) -> PhoneLinkRequest {
        var value = PhoneLinkRequest(method: method, path: path, query: [:])
        if let token { value.headers["authorization"] = "Bearer \(token)" }
        if let json { value.body = try! JSONSerialization.data(withJSONObject: json) }
        return value
    }

    private func object(_ response: PhoneLinkResponse) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
    }

    private func pair(_ service: PhoneLinkService, platform: String = "android") async throws -> String {
        let code = try XCTUnwrap(service.startPairing()).code
        let response = await service.handle(request("POST", "/v1/pair", json: [
            "code": code, "deviceId": phoneID, "deviceName": "Pixel 11", "platform": platform, "appVersion": "0.1.0"]))
        XCTAssertEqual(response.status, 200)
        return try XCTUnwrap(object(response)["deviceToken"] as? String)
    }

    private func rows(_ path: String, _ service: PhoneLinkService, token: String) async throws -> [[String: Any]] {
        let response = await service.handle(request("GET", path, token: token))
        return try XCTUnwrap(object(response)["lists"] as? [[String: Any]])
    }

    func testEachPasswordRangeNamesItsPassword() async throws {
        let evening = try profile("Soirée")
        let mixed = list("Mélange", [range(9, 12), range(13, 14, profile: evening.id), range(15, 16, .free), range(17, 18, profile: evening.id)])
        let free = list("Libre", [range(9, 12, .free)])
        let service = service(try controller([mixed, free], profiles: [evening]))
        let token = try await pair(service)
        let lists = try await rows("/v1/block-lists", service, token: token)
        let ranges = try XCTUnwrap(lists[0]["ranges"] as? [[String: Any]])
        XCTAssertEqual(ranges[0]["passwordId"] as? String, "general")
        XCTAssertNil(ranges[0]["passwordName"])
        XCTAssertEqual(ranges[1]["passwordId"] as? String, evening.id.uuidString)
        XCTAssertEqual(ranges[1]["passwordName"] as? String, "Soirée")
        XCTAssertNil(ranges[2]["passwordId"], "a « Libre » range names no password")
        XCTAssertEqual(lists[0]["passwordIds"] as? [String], ["general", evening.id.uuidString])
        XCTAssertEqual(lists[1]["passwordIds"] as? [String], [])
        // `today`: the running block's password, and the list's passwords.
        let today = try await rows("/v1/today", service, token: token)
        XCTAssertEqual(today[0]["passwordId"] as? String, "general")
        XCTAssertEqual(today[0]["passwordIds"] as? [String], ["general", evening.id.uuidString])
        XCTAssertNil(today[1]["passwordId"])
    }

    func testTodayNamesTheRunningBlocksOwnPassword() async throws {
        let evening = try profile("Soirée")
        let night = list("Nuit", [range(9, 12, profile: evening.id)])
        let later = list("Plus tard", [range(13, 14, profile: evening.id)])
        let service = service(try controller([night, later], profiles: [evening]))
        let token = try await pair(service)
        let today = try await rows("/v1/today", service, token: token)
        XCTAssertEqual(today[0]["passwordId"] as? String, evening.id.uuidString)
        XCTAssertEqual(today[0]["passwordName"] as? String, "Soirée")
        // Not running: the next range's password.
        XCTAssertEqual(today[1]["passwordName"] as? String, "Soirée")
    }

    func testPasswordsGivesTheMacVerifiersToTheAppOnly() async throws {
        let evening = try profile("Soirée"), broken = try profile("Abîmé", readable: false)
        let blocking = try controller([list("Nuit", [range(9, 12)])], profiles: [evening, broken])
        let service = service(blocking)
        let token = try await pair(service)
        let response = await service.handle(request("GET", "/v1/passwords", token: token))
        XCTAssertEqual(response.status, 200)
        let value = try object(response)
        let verifiers = blocking.passwordVerifiers()
        let general = try XCTUnwrap(value["general"] as? [String: Any])
        let lock = try XCTUnwrap(verifiers.general)
        XCTAssertEqual(general["alg"] as? String, "pbkdf2-sha256")
        XCTAssertEqual(general["iterations"] as? Int, lock.iterations)
        XCTAssertEqual(general["salt"] as? String, lock.salt.base64EncodedString())
        XCTAssertEqual(general["hash"] as? String, lock.hash.base64EncodedString())
        XCTAssertEqual(general["changedAt"] as? String, "2026-11-25T10:00:00Z")
        XCTAssertEqual(Set(general.keys), ["alg", "iterations", "salt", "hash", "changedAt"], "never the attempts or the waits")
        let profiles = try XCTUnwrap(value["profiles"] as? [[String: Any]])
        XCTAssertEqual(profiles.map { $0["name"] as? String }, ["Soirée", "Abîmé"])
        XCTAssertEqual(profiles[0]["id"] as? String, evening.id.uuidString)
        XCTAssertEqual(profiles[0]["hash"] as? String, evening.lock?.hash.base64EncodedString())
        XCTAssertNil(profiles[1]["hash"], "an unreadable password gives no verifier")
        XCTAssertNil(profiles[1]["alg"])
        XCTAssertFalse(String(decoding: response.body, as: UTF8.self).contains("soirée"), "never the password")
        // No token: 401. A browser: never a verifier.
        let anonymous = await service.handle(request("GET", "/v1/passwords"))
        XCTAssertEqual(anonymous.status, 401)
        let web = service
        let webToken = try await pair(web, platform: "web")
        let refused = await web.handle(request("GET", "/v1/passwords", token: webToken))
        XCTAssertEqual(refused.status, 403)
        XCTAssertEqual(try object(refused)["error"] as? String, "locked")
    }

    func testNoGeneralPasswordGivesNull() async throws {
        let clock = clock
        let blocking = BlockingController(document: BlockingDocument(lists: []), clock: { clock.now }, store: nil, calendar: utc,
            continuous: { clock.now.timeIntervalSince1970 }, boot: { "phone-link-mp-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in blocking.shutdown() }
        let service = service(blocking)
        let token = try await pair(service)
        let value = try object(await service.handle(request("GET", "/v1/passwords", token: token)))
        XCTAssertTrue(value["general"] is NSNull)
        XCTAssertEqual((value["profiles"] as? [Any])?.count, 0)
        let off = self.service(nil)
        let offToken = try await pair(off)
        let disabled = await off.handle(request("GET", "/v1/passwords", token: offToken))
        XCTAssertEqual(disabled.status, 503)
    }

    func testAPauseOnANamedRangeTakesItsOwnPassword() async throws {
        let evening = try profile("Soirée")
        let night = list("Nuit", [range(9, 12, profile: evening.id)])
        let blocking = try controller([night], profiles: [evening])
        let service = service(blocking)
        let token = try await pair(service)
        let body: [String: Any] = ["kind": "pause", "listId": night.id.uuidString, "minutes": 5, "password": "code"]
        let general = await service.handle(request("POST", "/v1/requests", token: token, json: body))
        XCTAssertEqual(general.status, 403)
        let wrong = try object(general)
        XCTAssertEqual(wrong["error"] as? String, "wrongPassword")
        XCTAssertTrue((wrong["message"] as? String)?.hasPrefix("Mot de passe « Soirée » faux.") == true, "\(wrong)")
        XCTAssertEqual(wrong["remainingAttempts"] as? Int, 4)
        let right = await service.handle(request("POST", "/v1/requests", token: token, json: body.merging(["password": "soirée"]) { $1 }))
        XCTAssertEqual(right.status, 200)
        XCTAssertNotNil(blocking.pauseEnd(of: night.id, at: clock.now))
    }

    func testTwoPasswordsRunningTogetherAreLiftedOnTheMacOnly() async throws {
        let evening = try profile("Soirée"), work = try profile("Travail")
        let night = list("Nuit", [range(9, 12, profile: evening.id), range(9, 11, profile: work.id)])
        let blocking = try controller([night], profiles: [evening, work])
        let service = service(blocking)
        let token = try await pair(service)
        for password in ["soirée", "travail", "code"] {
            let response = await service.handle(request("POST", "/v1/requests", token: token,
                json: ["kind": "stopOnce", "listId": night.id.uuidString, "password": password]))
            XCTAssertEqual(response.status, 403)
            let value = try object(response)
            XCTAssertEqual(value["error"] as? String, "locked")
            XCTAssertTrue((value["message"] as? String)?.contains("deux mots de passe") == true)
        }
        blocking.refresh()
        XCTAssertTrue(blocking.activeBlocks.contains { $0.listIDs.contains(night.id) })
        let lists = try await rows("/v1/today", service, token: token)
        XCTAssertNil(lists[0]["passwordId"], "no single password lifts it")
        XCTAssertEqual(lists[0]["passwordIds"] as? [String], [evening.id.uuidString, work.id.uuidString])
    }
}
#endif
