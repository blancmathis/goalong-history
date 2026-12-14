#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-c1 M (contract Journal 2026-12-09 22:25Z): a list change asked from a linked phone, accepted on the Mac.
/// The path of `block-list put --ask`: hardening goes at once, weakening a « Mot de passe » list opens the Mac's
/// window, « Verrouillé » is never weakened, and the phone never sends a password.
/// Disposable controllers, an injected clock and a fake window: no test shows a window.
@MainActor final class PhoneLinkChangeTests: XCTestCase {
    /// A Wednesday, 10:00 UTC.
    private let now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")!
    private var t: TimeInterval = 1_000
    private var root: URL!
    private var presented: [BlockListAsk.Prompt] = []
    private var windows: [FakeWindow] = []
    private var accept: ((String) -> Void)?
    private var decline: (() -> Void)?

    final class FakeWindow: BlockListAskPresenting {
        var messages: [String] = []; var closed = false
        func show(message: String) { messages.append(message) }
        func close() { closed = true }
    }

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("phone-change-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let ask = BlockListAsk.shared
        ask.resetForTesting()
        ask.runsTimer = false
        ask.uptime = { [unowned self] in self.t }
        ask.present = { [unowned self] prompt, accept, decline in
            self.presented.append(prompt); self.accept = accept; self.decline = decline
            let window = FakeWindow(); self.windows.append(window); return window
        }
    }
    override func tearDown() async throws {
        BlockListAsk.shared.resetForTesting()
        BlockListAsk.shared.uptime = { ProcessInfo.processInfo.systemUptime }
        try? FileManager.default.removeItem(at: root)
        try await super.tearDown()
    }

    private var utc: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "UTC")!
        return value
    }
    private func controller(_ lists: [BlockList]) throws -> BlockingController {
        let instant = now
        let document = BlockingDocument(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("code", at: instant)))
        let value = BlockingController(document: document, clock: { instant }, store: nil, calendar: utc,
            continuous: { instant.timeIntervalSince1970 }, boot: { "phone-change-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func service(_ blocking: BlockingController?) -> PhoneLinkService {
        let instant = now, root = root!
        var environment = PhoneLinkService.Environment()
        environment.wallClock = { instant }
        environment.timeZone = { TimeZone(identifier: "UTC")! }
        environment.macName = { "Mac de test" }
        environment.blocking = { blocking }
        environment.usageRoot = root
        return PhoneLinkService(environment: environment, store: PhoneLinkStore(directory: root.appendingPathComponent("PhoneLink")))
    }
    private func request(_ method: String, _ path: String, token: String, json: Any? = nil) -> PhoneLinkRequest {
        var value = PhoneLinkRequest(method: method, path: path)
        value.headers["authorization"] = "Bearer \(token)"
        if let json { value.body = try! JSONSerialization.data(withJSONObject: json) }
        return value
    }
    private func object(_ response: PhoneLinkResponse) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
    }
    private func pair(_ service: PhoneLinkService, id: String = "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab", name: String = "Pixel 11") async throws -> String {
        let code = try XCTUnwrap(service.startPairing()).code
        let response = await service.handle(PhoneLinkRequest(method: "POST", path: "/v1/pair", body: try JSONSerialization.data(withJSONObject: [
            "code": code, "deviceId": id, "deviceName": name, "platform": "android", "appVersion": "0.1.0",
        ])))
        XCTAssertEqual(response.status, 200)
        return try XCTUnwrap(object(response)["deviceToken"] as? String)
    }
    private func change(_ service: PhoneLinkService, _ token: String, _ list: UUID, _ change: [String: Any]) async -> PhoneLinkResponse {
        await service.handle(request("POST", "/v1/requests", token: token, json: ["kind": "change", "listId": list.uuidString, "change": change]))
    }
    private func read(_ service: PhoneLinkService, _ token: String, _ id: String) async -> PhoneLinkResponse {
        await service.handle(request("GET", "/v1/requests/\(id)", token: token))
    }
    private func state(_ service: PhoneLinkService, _ token: String, _ id: String) async throws -> String? {
        try object(await read(service, token, id))["status"] as? String
    }
    /// The request id of a `202 pending` answer.
    private func pendingID(_ response: PhoneLinkResponse, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        XCTAssertEqual(response.status, 202, file: file, line: line)
        let value = try object(response)
        XCTAssertEqual(value["status"] as? String, "pending", file: file, line: line)
        return try XCTUnwrap(value["requestId"] as? String, file: file, line: line)
    }
    private func range(_ start: Int, _ end: Int, _ lock: BlockLock) -> BlockProgramRange {
        BlockProgramRange(weekdays: Set(1...7), startMinute: start * 60, endMinute: end * 60, lock: lock)
    }
    private func list(_ name: String, _ ranges: [BlockProgramRange], quota: Int? = nil) -> BlockList {
        BlockList(name: name, sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: ranges), quotaMinutesPerDay: quota)
    }

    // MARK: Shape

    func testBlockListsGiveEachRangeTheIdARemovalNames() async throws {
        let evening = list("Soir", [range(20, 22, .password)])
        let service = service(try controller([evening])), token = try await pair(service)
        let answer = try object(await service.handle(request("GET", "/v1/block-lists", token: token)))
        let ranges = try XCTUnwrap((answer["lists"] as? [[String: Any]])?.first?["ranges"] as? [[String: Any]])
        XCTAssertEqual(ranges.first?["id"] as? String, evening.program.ranges[0].id.uuidString)
        XCTAssertTrue(String(decoding: PhoneLinkResponse.json([:], status: 202).serialized(), as: UTF8.self).hasPrefix("HTTP/1.1 202 Accepted\r\n"))
    }

    func testChangesAreReadStrictly() {
        func parsed(_ value: Any?) -> PhoneLinkChangeRequests.Change? { try? PhoneLinkChangeRequests.parse(value).get() }
        XCTAssertEqual(parsed(["type": "addRange", "weekdays": [1, 7], "start": "22:30", "end": "24:00"]),
                       .addRange(weekdays: [1, 7], start: 1_350, end: 1_440, lock: .free))
        XCTAssertEqual(parsed(["type": "addRange", "weekdays": [3], "start": "23:00", "end": "06:00", "protection": "password"]),
                       .addRange(weekdays: [3], start: 1_380, end: 360, lock: .password))
        XCTAssertEqual(parsed(["type": "setQuota", "quotaSecondsPerDay": 1_800]), .setQuota(minutes: 30))
        XCTAssertEqual(parsed(["type": "setQuota", "quotaSecondsPerDay": NSNull()]), .setQuota(minutes: nil))
        let id = UUID()
        XCTAssertEqual(parsed(["type": "removeRange", "rangeId": id.uuidString.lowercased()]), .removeRange(id))
        let bad: [Any?] = [
            nil, "addRange", ["type": "rename"], ["type": "removeRange"], ["type": "removeRange", "rangeId": "x"],
            ["type": "addRange", "weekdays": [], "start": "08:00", "end": "09:00"],
            ["type": "addRange", "weekdays": [0], "start": "08:00", "end": "09:00"],
            ["type": "addRange", "weekdays": [1, 1], "start": "08:00", "end": "09:00"],
            ["type": "addRange", "weekdays": [1.5], "start": "08:00", "end": "09:00"],
            ["type": "addRange", "weekdays": [true], "start": "08:00", "end": "09:00"],
            ["type": "addRange", "weekdays": [1], "start": "24:00", "end": "09:00"],
            ["type": "addRange", "weekdays": [1], "start": "8:00", "end": "09:00"],
            ["type": "addRange", "weekdays": [1], "start": "08:00", "end": "24:01"],
            ["type": "addRange", "weekdays": [1], "start": "08:00", "end": "09:60"],
            ["type": "addRange", "weekdays": [1], "start": "08:00", "end": "09:00", "protection": "locked"],
            ["type": "addRange", "weekdays": [1], "start": "08:00", "end": "09:00", "protection": "typing"],
            ["type": "setQuota"], ["type": "setQuota", "quotaSecondsPerDay": 0], ["type": "setQuota", "quotaSecondsPerDay": 90],
            ["type": "setQuota", "quotaSecondsPerDay": 43_260], ["type": "setQuota", "quotaSecondsPerDay": "1800"],
            ["type": "setQuota", "quotaSecondsPerDay": true],
        ]
        for value in bad { XCTAssertNil(parsed(value), "\(String(describing: value))") }
        XCTAssertNil(PhoneLinkChangeRequests.route("/v1/requests"))
        XCTAssertNil(PhoneLinkChangeRequests.route("/v1/requests/abc"))
        XCTAssertNil(PhoneLinkChangeRequests.route("/v1/requests/\(id.uuidString)/accept"))
        XCTAssertEqual(PhoneLinkChangeRequests.route("/v1/requests/\(id.uuidString)")?.cancel, false)
        XCTAssertEqual(PhoneLinkChangeRequests.route("/v1/requests/\(id.uuidString.lowercased())/cancel")?.id, id)
    }

    func testBadRequestsAreRefusedBeforeAnything() async throws {
        let evening = list("Soir", [range(20, 22, .password)], quota: 30)
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service)
        let remove: [String: Any] = ["type": "removeRange", "rangeId": evening.program.ranges[0].id.uuidString]
        // A password in the body: refused, never tried, no window.
        let withPassword = await service.handle(request("POST", "/v1/requests", token: token,
            json: ["kind": "change", "listId": evening.id.uuidString, "change": remove, "password": "code"]))
        XCTAssertEqual(withPassword.status, 400)
        let noList = await service.handle(request("POST", "/v1/requests", token: token, json: ["kind": "change", "change": remove]))
        XCTAssertEqual(noList.status, 400)
        let badChange = await change(service, token, evening.id, ["type": "addRange", "weekdays": [1], "start": "08:00", "end": "09:00", "protection": "locked"])
        XCTAssertEqual(badChange.status, 400)
        XCTAssertEqual(try object(badChange)["message"] as? String, "Une plage « Verrouillé » se crée sur le Mac seulement.")
        let unknownList = await change(service, token, UUID(), remove)
        XCTAssertEqual(unknownList.status, 404)
        let unknownRange = await change(service, token, evening.id, ["type": "removeRange", "rangeId": UUID().uuidString])
        XCTAssertEqual(unknownRange.status, 404)
        XCTAssertTrue(presented.isEmpty, "no window for a refused request")
        XCTAssertEqual(blocking.list(evening.id), evening)
        // Blocages off on the Mac.
        let off = self.service(nil), offToken = try await pair(off)
        let disabled = await change(off, offToken, evening.id, remove)
        XCTAssertEqual(disabled.status, 503)
        XCTAssertEqual(try object(disabled)["error"] as? String, "disabled")
    }

    // MARK: Hardening goes at once

    func testAddingARangeIsAppliedAtOnceEvenWhileTheListBlocks() async throws {
        let morning = list("Matin", [range(9, 12, .password)])
        let blocking = try controller([morning])
        let service = service(blocking), token = try await pair(service)
        XCTAssertTrue(blocking.isStricterOnly(morning.id), "the list blocks now")
        let add: [String: Any] = ["type": "addRange", "weekdays": [6, 7], "start": "14:00", "end": "16:00", "protection": "password"]
        let first = await change(service, token, morning.id, add)
        XCTAssertEqual(first.status, 200)
        let answer = try object(first)
        XCTAssertEqual(answer["status"] as? String, "applied")
        XCTAssertTrue(presented.isEmpty, "hardening never opens a window")
        let ranges = try XCTUnwrap(blocking.list(morning.id)).program.ranges
        XCTAssertEqual(ranges.count, 2)
        XCTAssertEqual(ranges.last?.weekdays, [6, 7]); XCTAssertEqual(ranges.last?.startMinute, 840); XCTAssertEqual(ranges.last?.endMinute, 960)
        XCTAssertEqual(ranges.last?.effectiveLock, .password)
        // The answer was lost and the phone sends it again: no second range.
        let again = await change(service, token, morning.id, add)
        XCTAssertEqual(again.status, 200)
        XCTAssertEqual(blocking.list(morning.id)?.program.ranges.count, 2)
        // The request can be read afterwards.
        let read = try object(await read(service, token, try XCTUnwrap(answer["requestId"] as? String)))
        XCTAssertEqual(read["status"] as? String, "applied")
        XCTAssertEqual(read["kind"] as? String, "change")
        XCTAssertEqual(read["listId"] as? String, morning.id.uuidString)
        XCTAssertNil(read["secondsLeft"])
    }

    func testAFreeRangeOfAnUnprotectedListIsRemovedAtOnce() async throws {
        let free = list("Libre", [range(20, 22, .free), range(6, 7, .free)])
        let blocking = try controller([free])
        let service = service(blocking), token = try await pair(service)
        let response = await change(service, token, free.id, ["type": "removeRange", "rangeId": free.program.ranges[0].id.uuidString])
        XCTAssertEqual(response.status, 200, "nothing protects it: as `block-list put` without a password")
        XCTAssertEqual(blocking.list(free.id)?.program.ranges.map(\.id), [free.program.ranges[1].id])
        XCTAssertTrue(presented.isEmpty)
    }

    func testLoweringTheQuotaGoesAtOnceAndRaisingItAsksOnTheMac() async throws {
        let evening = list("Soir", [range(20, 22, .password)], quota: 30)
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service)
        let lower = await change(service, token, evening.id, ["type": "setQuota", "quotaSecondsPerDay": 900])
        XCTAssertEqual(lower.status, 200)
        XCTAssertEqual(blocking.list(evening.id)?.quotaMinutesPerDay, 15)
        let same = await change(service, token, evening.id, ["type": "setQuota", "quotaSecondsPerDay": 900])
        XCTAssertEqual(same.status, 200, "nothing to change is not an error")
        XCTAssertTrue(presented.isEmpty)

        let id = try pendingID(await change(service, token, evening.id, ["type": "setQuota", "quotaSecondsPerDay": 3_600]))
        XCTAssertEqual(blocking.list(evening.id)?.quotaMinutesPerDay, 15, "nothing changes before « Accepter »")
        let prompt = try XCTUnwrap(presented.last)
        XCTAssertTrue(prompt.text.hasPrefix("Le téléphone « Pixel 11 » demande de modifier la liste « Soir »."), prompt.text)
        XCTAssertTrue(prompt.lines.contains("Quota par jour : 15 min → 60 min"), "\(prompt.lines)")
        accept?("code")
        XCTAssertEqual(blocking.list(evening.id)?.quotaMinutesPerDay, 60)
        let afterAccept = try await state(service, token, id)
        XCTAssertEqual(afterAccept, "applied")

        // No allowance at all is the strictest: at once.
        let none = await change(service, token, evening.id, ["type": "setQuota", "quotaSecondsPerDay": NSNull()])
        XCTAssertEqual(none.status, 200)
        XCTAssertNil(blocking.list(evening.id)?.quotaMinutesPerDay)
    }

    // MARK: Weakening is accepted on the Mac

    func testRemovingAPasswordRangeWaitsForThePasswordTypedOnTheMac() async throws {
        let evening = list("Soir", [range(20, 22, .password), range(6, 7, .password)])
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service)
        var changed = 0
        service.onChange = { changed += 1 }
        let response = await change(service, token, evening.id, ["type": "removeRange", "rangeId": evening.program.ranges[0].id.uuidString])
        let id = try pendingID(response)
        XCTAssertEqual(try object(response)["secondsLeft"] as? Int, 300)
        XCTAssertEqual(blocking.list(evening.id), evening)
        XCTAssertEqual(presented.count, 1)
        XCTAssertTrue(try XCTUnwrap(presented.first).lines.contains { $0.hasSuffix(": supprimée") })

        t += 40
        let waiting = try object(await read(service, token, id))
        XCTAssertEqual(waiting["status"] as? String, "pending")
        XCTAssertEqual(waiting["secondsLeft"] as? Int, 260, "the phone holds no lease: 40 s without a read change nothing")
        // A wrong password on the Mac: a counted try, the window stays, the request stays pending.
        accept?("Code")
        XCTAssertEqual(windows.first?.messages.count, 1)
        let afterWrongPassword = try await state(service, token, id)
        XCTAssertEqual(afterWrongPassword, "pending")
        XCTAssertEqual(blocking.list(evening.id), evening)

        let before = changed
        accept?("code")
        XCTAssertEqual(windows.first?.closed, true)
        XCTAssertEqual(blocking.list(evening.id)?.program.ranges.map(\.id), [evening.program.ranges[1].id])
        XCTAssertGreaterThan(changed, before, "the Mac's page reads the lists again")
        let done = try object(await read(service, token, id))
        XCTAssertEqual(done["status"] as? String, "applied")
        XCTAssertNil(done["message"])
        // The agents' asks are free again at once.
        XCTAssertNil(BlockListAsk.shared.currentPrompt)
    }

    func testRefusedOnTheMacThenExpired() async throws {
        let evening = list("Soir", [range(20, 22, .password)])
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service)
        let remove: [String: Any] = ["type": "removeRange", "rangeId": evening.program.ranges[0].id.uuidString]
        let first = try pendingID(await change(service, token, evening.id, remove))
        // Another request while the window is open: wait.
        let busy = await change(service, token, evening.id, remove)
        XCTAssertEqual(busy.status, 429)
        XCTAssertEqual(busy.retryAfterSeconds, 300)
        decline?()
        let declined = try object(await read(service, token, first))
        XCTAssertEqual(declined["status"] as? String, "declined")
        XCTAssertEqual(declined["message"] as? String, "Refusé sur le Mac. Rien n’a changé.")
        // The pause after a refusal: no new window for 60 s.
        t += 10
        let paused = await change(service, token, evening.id, remove)
        XCTAssertEqual(paused.status, 429)
        XCTAssertEqual(try object(paused)["error"] as? String, "throttled")
        XCTAssertEqual(paused.retryAfterSeconds, 50)
        XCTAssertEqual(presented.count, 1)

        t += 51
        let second = try pendingID(await change(service, token, evening.id, remove))
        t += 301
        let expired = try object(await read(service, token, second))
        XCTAssertEqual(expired["status"] as? String, "expired")
        XCTAssertEqual(windows.last?.closed, true)
        XCTAssertEqual(blocking.list(evening.id), evening, "nothing changed")
        // An hour after its end the request is forgotten.
        t += 3_601
        let forgotten = await read(service, token, second)
        XCTAssertEqual(forgotten.status, 404)
    }

    func testAnAcceptedChangeThatNoLongerFitsFailsWithoutWriting() async throws {
        let evening = list("Soir", [range(20, 22, .password), range(6, 7, .password)])
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service)
        let id = try pendingID(await change(service, token, evening.id, ["type": "removeRange", "rangeId": evening.program.ranges[0].id.uuidString]))
        // The list changes on the Mac while the window is open.
        XCTAssertNil(blocking.rename(evening.id, to: "Soirée"))
        accept?("code")
        let failed = try object(await read(service, token, id))
        XCTAssertEqual(failed["status"] as? String, "failed")
        XCTAssertNotNil(failed["message"])
        XCTAssertEqual(blocking.list(evening.id)?.program.ranges.count, 2, "the stale change is not applied")
    }

    // MARK: Never

    func testALockedRangeIsNeverWeakenedFromThePhone() async throws {
        let night = list("Nuit", [range(20, 22, .locked), range(6, 7, .password)], quota: 30)
        let blocking = try controller([night])
        let service = service(blocking), token = try await pair(service)
        let removals = [night.program.ranges[0].id, night.program.ranges[1].id].map { ["type": "removeRange", "rangeId": $0.uuidString] as [String: Any] }
        for body in removals + [["type": "setQuota", "quotaSecondsPerDay": 3_600]] {
            let response = await change(service, token, night.id, body)
            XCTAssertEqual(response.status, 403, "\(body)")
            XCTAssertEqual(try object(response)["error"] as? String, "locked")
        }
        XCTAssertTrue(presented.isEmpty, "no window: a password would not help")
        XCTAssertEqual(blocking.list(night.id), night)
        // Hardening the same list stays possible.
        let lower = await change(service, token, night.id, ["type": "setQuota", "quotaSecondsPerDay": 600])
        XCTAssertEqual(lower.status, 200)
        XCTAssertEqual(blocking.list(night.id)?.program.ranges, night.program.ranges)
    }

    func testARunningBlockIsNeverWeakenedByAChange() async throws {
        let morning = list("Matin", [range(9, 12, .password), range(20, 22, .password)], quota: 30)
        let blocking = try controller([morning])
        let service = service(blocking), token = try await pair(service)
        for body in [["type": "removeRange", "rangeId": morning.program.ranges[0].id.uuidString],
                     ["type": "removeRange", "rangeId": morning.program.ranges[1].id.uuidString],
                     ["type": "setQuota", "quotaSecondsPerDay": 3_600]] as [[String: Any]] {
            let response = await change(service, token, morning.id, body)
            XCTAssertEqual(response.status, 403, "\(body)")
            XCTAssertTrue((try object(response)["message"] as? String ?? "").hasSuffix("Rien n’a changé."))
        }
        XCTAssertTrue(presented.isEmpty)
        XCTAssertEqual(blocking.list(morning.id), morning)
        XCTAssertNil(blocking.error, "the phone's refusal is not shown on the Mac's pages")
    }

    func testADifficileRangeIsNeverWeakenedFromThePhone() async throws {
        let night = list("Nuit", [range(20, 22, .typing), range(6, 7, .password)])
        let blocking = try controller([night])
        let service = service(blocking), token = try await pair(service)
        for id in night.program.ranges.map(\.id) {
            let response = await change(service, token, night.id, ["type": "removeRange", "rangeId": id.uuidString])
            XCTAssertEqual(response.status, 403, "\(id)")
        }
        XCTAssertTrue(presented.isEmpty)
        XCTAssertEqual(blocking.list(night.id), night)
    }

    func testAtMostSixWindowsAnHourThenTheWaitIsSaid() async throws {
        let evening = list("Soir", [range(20, 22, .password)])
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service)
        let remove: [String: Any] = ["type": "removeRange", "rangeId": evening.program.ranges[0].id.uuidString]
        for _ in 0..<BlockListAsk.perHour {
            let id = try pendingID(await change(service, token, evening.id, remove))
            let cancelled = await service.handle(request("POST", "/v1/requests/\(id)/cancel", token: token, json: [String: Any]()))
            XCTAssertEqual(cancelled.status, 200)
            t += 61
        }
        let seventh = await change(service, token, evening.id, remove)
        XCTAssertEqual(seventh.status, 429)
        XCTAssertEqual(try object(seventh)["error"] as? String, "throttled")
        XCTAssertEqual(seventh.retryAfterSeconds, 3_600 - 61 * BlockListAsk.perHour)
        XCTAssertEqual(presented.count, BlockListAsk.perHour)
        XCTAssertEqual(blocking.list(evening.id), evening)
        // Hardening needs no window: it is not counted.
        let add = await change(service, token, evening.id, ["type": "addRange", "weekdays": [1], "start": "08:00", "end": "09:00"])
        XCTAssertEqual(add.status, 200)
    }

    // MARK: Whose request

    func testOnlyTheAskingPhoneReadsOrCancelsItsRequest() async throws {
        let evening = list("Soir", [range(20, 22, .password)])
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service)
        let other = try await pair(service, id: "9a1b8c1e-5d4a-4b6e-9f00-1234567890ab", name: "Tablette")
        let id = try pendingID(await change(service, token, evening.id, ["type": "removeRange", "rangeId": evening.program.ranges[0].id.uuidString]))
        let foreignRead = await read(service, other, id)
        XCTAssertEqual(foreignRead.status, 404)
        let foreignCancel = await service.handle(request("POST", "/v1/requests/\(id)/cancel", token: other, json: [String: Any]()))
        XCTAssertEqual(foreignCancel.status, 404)
        XCTAssertEqual(windows.first?.closed, false)
        let unknown = await read(service, token, UUID().uuidString)
        XCTAssertEqual(unknown.status, 404)
        let noToken = await service.handle(PhoneLinkRequest(method: "GET", path: "/v1/requests/\(id)"))
        XCTAssertEqual(noToken.status, 401)

        let cancelled = await service.handle(request("POST", "/v1/requests/\(id)/cancel", token: token, json: [String: Any]()))
        XCTAssertEqual(cancelled.status, 200)
        XCTAssertEqual(try object(cancelled)["status"] as? String, "expired")
        XCTAssertEqual(windows.first?.closed, true)
        XCTAssertEqual(blocking.list(evening.id), evening)
        // Cancelling again, or after the end, changes nothing.
        let again = await service.handle(request("POST", "/v1/requests/\(id)/cancel", token: token, json: [String: Any]()))
        XCTAssertEqual(try object(again)["status"] as? String, "expired")
    }

    func testRemovingThePhoneClosesItsOpenRequest() async throws {
        let evening = list("Soir", [range(20, 22, .password)])
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service)
        _ = try pendingID(await change(service, token, evening.id, ["type": "removeRange", "rangeId": evening.program.ranges[0].id.uuidString]))
        XCTAssertNotNil(BlockListAsk.shared.currentPrompt)
        XCTAssertEqual(service.removeDevice("3f2b8c1e-5d4a-4b6e-9f00-1234567890ab"), .removed)
        XCTAssertEqual(windows.first?.closed, true)
        XCTAssertNil(BlockListAsk.shared.currentPrompt)
        accept?("code")
        XCTAssertEqual(blocking.list(evening.id), evening, "a late « Accepter » does nothing")
    }

    func testUnpairingFromThePhoneClosesItsOpenRequest() async throws {
        let evening = list("Soir", [range(20, 22, .password)])
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service)
        let id = try pendingID(await change(service, token, evening.id, ["type": "removeRange", "rangeId": evening.program.ranges[0].id.uuidString]))
        let unpaired = await service.handle(request("POST", "/v1/unpair", token: token, json: [String: Any]()))
        XCTAssertEqual(unpaired.status, 200)
        XCTAssertEqual(windows.first?.closed, true)
        XCTAssertNil(BlockListAsk.shared.currentPrompt)
        let after = await read(service, token, id)
        XCTAssertEqual(after.status, 401, "the token is gone with the device")
        XCTAssertEqual(blocking.list(evening.id), evening)
    }
}
#endif
