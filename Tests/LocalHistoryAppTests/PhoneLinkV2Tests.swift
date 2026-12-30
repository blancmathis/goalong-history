#if os(macOS)
import Darwin
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore
@testable import LocalHistoryQueryCLI

/// A phone linked to a Mac in throwaway folders, with an injected clock: no window, no network, no real data.
@MainActor final class PhoneLinkV2World {
    final class Clock: @unchecked Sendable { var now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")! }
    let clock = Clock()
    let root: URL
    let blocking: BlockingController
    let goals: GoalsCenter
    var concentration: ConcentrationController?
    let otto = OttoQuestions()
    let notes: QuickNotes
    let checkin: CheckinCenter
    /// Replaced by a test that needs measures or a damaged file.
    var habits: HabitsCenter
    let routines: RoutinesCenter
    let rounds: RoundsCenter
    /// The runs received. Replaced by a test that opens the file again.
    var runs: PhoneRuns
    /// What the measured pages read (D3).
    let agenda = GoalongFakeCalendarBackend()
    var readsAgenda = false
    var verdicts = GoalongWorkVerdicts()
    /// Where « Compte pour » is written. `usesWork`: the pages read their verdicts there, as in Goalong.
    let work: GoalongWorkStore
    var usesWork = false
    /// The one reader of the app: the Mac's pages and the phone's share it.
    private(set) var reader: GoalongAnalyticsReader!
    var paused = false
    var facts = SourceFacts(), leaves: [SettingsRow] = [], composer = FocusComposerDraft()
    /// How many times the folder of Apple Santé was listed.
    let healthReads = Reads()
    final class Reads: @unchecked Sendable { private let lock = NSLock(); private var value = 0; func add() { lock.withLock { value += 1 } }; var count: Int { lock.withLock { value } } }
    private(set) var service: PhoneLinkService!
    private(set) var token = ""
    /// « Demain d’abord » given to the plan of a day.
    let planned = Planned()
    @MainActor final class Planned { nonisolated init() {}; var lines: [String] = [] }
    static let phone = "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab"

    init(lists: [BlockList] = [], waiting: [BlockUntilRule] = [], goalsAreUnreadable: Bool = false, pages: (@MainActor (PhoneLinkService.Environment) -> [any PhoneLinkV2Page])? = nil) throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("phone-link-v2-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The goals' store follows no symbolic link: `/var` is one.
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real))
        let clock = clock, root = root
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        var document = BlockingDocument(lists: lists, passwordLock: BlockPasswordLock.make("code", at: clock.now))
        if !waiting.isEmpty { document.untilRules = waiting.map(BlockUntilEntry.rule) }
        blocking = BlockingController(document: document,
            clock: { clock.now }, store: nil, calendar: utc, continuous: { clock.now.timeIntervalSince1970 }, boot: { "phone-link-v2-test" },
            runsTimers: false, runningApps: { [] })
        let folder = root.appendingPathComponent("Goals")
        if goalsAreUnreadable {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(#"{"version":99}"#.utf8).write(to: folder.appendingPathComponent("goals.json"))
        }
        goals = GoalsCenter(store: .init(directory: folder, name: "goals"), clock: { clock.now })
        notes = QuickNotes(folder: root.appendingPathComponent("Notes"), clock: { clock.now })
        checkin = CheckinCenter(store: .init(directory: root.appendingPathComponent("Checkin"), name: "checkin"), clock: { clock.now }, plan: { [planned] in planned.lines.append("\($1.key) \($0)") })
        habits = HabitsCenter(store: .init(directory: root.appendingPathComponent("Habits"), name: "habits"), reader: { _, _ in .init(work: .init(value: 90)) }, clock: { clock.now })
        routines = RoutinesCenter(store: .init(directory: root.appendingPathComponent("Habits"), name: "routines"), clock: { clock.now })
        work = GoalongWorkStore(fileURL: root.appendingPathComponent("work.json"), definition: { GoalongWorkDefinition(goals: "Goalong") }, committedTasks: { [] }, renamedTask: { _, _ in [] })
        rounds = RoundsCenter(store: .init(directory: root.appendingPathComponent("Habits"), name: "rounds"), clock: { clock.now })
        runs = PhoneRuns(store: .init(directory: root.appendingPathComponent("Runs"), name: "runs"))
        service = makeService(pages: pages)
    }
    var history: URL { root.appendingPathComponent("History", isDirectory: true) }
    func end() { blocking.shutdown(); try? FileManager.default.removeItem(at: root) }

    /// A second one reads the same folder: Goalong was opened again.
    func makeService(pages: (@MainActor (PhoneLinkService.Environment) -> [any PhoneLinkV2Page])? = nil) -> PhoneLinkService {
        var environment = PhoneLinkService.Environment()
        let clock = clock, blocking = blocking, goals = goals, otto = otto, notes = notes, checkin = checkin
        environment.wallClock = { clock.now }
        environment.timeZone = { TimeZone(identifier: "UTC")! }
        environment.macName = { "Mac de test" }
        environment.goalongVersion = "0.6.999"
        environment.blocking = { blocking }
        environment.usageRoot = root
        environment.goals = { goals }
        let routines = routines, habits = habits, root = root, healthReads = healthReads
        environment.now = PhoneLinkNowSources(concentration: { [weak self] in self?.concentration }, otto: { otto }, notes: { notes }, checkin: { checkin },
                                              routines: { routines }, paused: { [weak self] in self?.paused })
        environment.habits = { [weak self] in self?.habits ?? habits }
        environment.rounds = { [rounds] in rounds }
        let runs = runs
        environment.runs = { [weak self] in self?.runs ?? runs }
        environment.rules = { blocking, now in BlockRules.current(blocking: blocking, braise: nil, now: now) }
        environment.settings = PhoneLinkSettingsSources(sources: { [weak self] in self?.facts ?? SourceFacts() }, lastHealthDay: { healthReads.add(); return "2026-11-20" },
            leaves: { [weak self] in self?.leaves ?? [] }, composer: { [weak self] in self?.composer ?? FocusComposerDraft() }, newInterface: { true })
        let days = GoalongAnalyticsReader(root: history, now: { clock.now })
        let training = TrainingStore(folder: { root.appendingPathComponent("Training", isDirectory: true) })
        reader = days
        environment.measures = PhoneLinkMeasureSources(days: days, trends: GoalongTrendsReader(analytics: days), verdicts: { [weak self] in self.map { $0.usesWork ? $0.work.verdicts : $0.verdicts } ?? .init() },
            work: { [work] in work }, history: { [history] in history },
            training: { training }, plans: { root.appendingPathComponent("Focus") },
            agenda: GoalongCalendarSource(backend: agenda), readsAgenda: { [weak self] in self?.readsAgenda ?? false })
        if let pages { environment.pages = pages }
        return PhoneLinkService(environment: environment, store: PhoneLinkStore(directory: root.appendingPathComponent("PhoneLink")))
    }
    func restart() { service = makeService() }

    typealias Visit = (app: String, host: String?, title: String, minutes: Int)
    /// One heartbeat every thirty seconds from `start`, like the recorder, in the file of the day `key`.
    func record(_ visits: [Visit], from start: Date, key: String) throws {
        try FileManager.default.createDirectory(at: history.appendingPathComponent("events"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var clock = start, lines = Data()
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        var count = 0
        for visit in visits {
            for step in 0...(visit.minutes * 2) {
                lines += try encoder.encode(HistoryEvent(id: "phone-\(key)-\(count)", sessionID: "phone", timestamp: clock, kind: step == 0 ? .applicationActivated : .heartbeat,
                    app: AppSnapshot(name: visit.app, bundleIdentifier: "fixture." + visit.app, processIdentifier: 7),
                    window: WindowSnapshot(title: visit.title, role: "AXWindow", subrole: "AXStandardWindow"),
                    url: visit.host.map { URLSnapshot(value: "https://\($0)/adresse-secrete", host: $0, redactionApplied: false) },
                    metadata: ForegroundUsageObservation(observedAt: clock, idleSeconds: 2, isForegroundVisible: true).metadata(at: clock)))
                lines += Data("\n".utf8); count += 1
                if step < visit.minutes * 2 { clock += 30 }
            }
        }
        try lines.write(to: history.appendingPathComponent("events/\(key).jsonl"))
    }
    /// The minute of the day where the test runs: the plan counts in the Mac's calendar.
    var minute: Int { CalendarNow(clock.now, calendar: .current).minute }
    var today: String { FocusCalendar.dayKey(clock.now, calendar: .current) }

    /// Concentration, in the same folder.
    func concentrate() throws -> ConcentrationController {
        let clock = clock, blocking = blocking
        let controller = try ConcentrationController(store: FocusStore(directory: root.appendingPathComponent("Focus")), clock: { clock.now }, blocking: { blocking }, runsTimers: false)
        concentration = controller
        return controller
    }
    /// The line of a page that has this value, as the phone reads it.
    func row(_ page: String, _ list: String, _ key: String = "id", _ value: String) async throws -> [String: Any] {
        let answer = await settled("/v2/" + page), data = try XCTUnwrap(Self.object(answer)["data"] as? [String: Any], page)
        return try XCTUnwrap((data[list] as? [[String: Any]])?.first { $0[key] as? String == value }, "\(page).\(list) \(value)")
    }
    /// The lines of a measured page, once the Mac has read.
    func measured(_ path: String, _ list: String) async throws -> [[String: Any]] {
        let answer = await settled("/v2/" + path), data = try XCTUnwrap(Self.object(answer)["data"] as? [String: Any], path)
        return try XCTUnwrap(data[list] as? [[String: Any]], path)
    }
    func print(_ page: String, _ list: String, _ key: String = "id", _ value: String) async throws -> String {
        let row = try await row(page, list, key, value)
        return try XCTUnwrap(row["rev"] as? String)
    }
    /// The running session of `/v2/focus`.
    func session() async throws -> [String: Any] {
        let data = try await data("/v2/focus")
        return try XCTUnwrap(data["session"] as? [String: Any])
    }

    var journal: URL { root.appendingPathComponent("PhoneLink/actions.json") }
    var now: String { PhoneLinkJSON.iso(clock.now, TimeZone(identifier: "UTC")!) }

    @discardableResult
    func pair(platform: String = "android", sharing: PhoneLinkSharing? = nil) async throws -> PhoneLinkResponse {
        let code = try XCTUnwrap(service.startPairing(sharing: sharing)).code
        let response = await send("POST", "/v1/pair", json: ["code": code, "deviceId": Self.phone, "deviceName": "Pixel 11", "platform": platform, "appVersion": "0.1.0"])
        token = try XCTUnwrap(Self.object(response)["deviceToken"] as? String)
        return response
    }
    func send(_ method: String, _ path: String, json: Any? = nil, headers: [String: String] = [:], query: [String: String] = [:]) async -> PhoneLinkResponse {
        let url = URLComponents(string: path)
        var value = PhoneLinkRequest(method: method, path: url?.path ?? path, query: query, headers: headers)
        for item in url?.queryItems ?? [] { value.query[item.name] = item.value ?? "" }
        if !token.isEmpty { value.headers["authorization"] = "Bearer \(token)" }
        if let json { value.body = try! JSONSerialization.data(withJSONObject: json) }
        return await service.handle(value)
    }
    func act(_ type: String, _ args: [String: Any], base: Any? = nil, id: String = UUID().uuidString, at: String? = nil) async -> PhoneLinkResponse {
        var json: [String: Any] = ["id": id, "type": type, "at": at ?? now, "args": args]
        if let base { json["base"] = base }
        return await send("POST", "/v2/actions", json: json)
    }
    /// Asks again until the read is over, as a phone does.
    func settled(_ path: String) async -> PhoneLinkResponse {
        var response = await send("GET", path)
        for _ in 0..<400 where (try? Self.object(response)["state"] as? String) == "reading" {
            try? await Task.sleep(nanoseconds: 25_000_000)
            response = await send("GET", path)
        }
        return response
    }
    static func object(_ response: PhoneLinkResponse) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any], String(decoding: response.body, as: UTF8.self))
    }
    func data(_ path: String, query: [String: String] = [:]) async throws -> [String: Any] {
        let response = await send("GET", path, query: query)
        return try XCTUnwrap(Self.object(response)["data"] as? [String: Any])
    }
    func goal(_ id: UUID) async throws -> [String: Any] {
        let rows = try await data("/v2/goals")["goals"] as? [[String: Any]]
        return try XCTUnwrap(rows?.first { $0["id"] as? String == id.uuidString })
    }
    func rev(_ id: UUID) async throws -> String {
        let row = try await goal(id)
        return try XCTUnwrap(row["rev"] as? String)
    }
    static func tag(_ response: PhoneLinkResponse) -> String? {
        response.headers.first { $0.hasPrefix("ETag: ") }.map { String($0.dropFirst(6)) }
    }
}

/// T-mobile D1 (contract `.orchestrateur/T-mobile/contrat-v2.md`): envelope, rights, versions, journal of the actions,
/// `/v2/now` and `/v2/goals`.
@MainActor final class PhoneLinkV2Tests: XCTestCase {
    private var worlds: [PhoneLinkV2World] = []
    override func tearDown() async throws { worlds.forEach { $0.end() }; worlds = [] }

    private func world(_ lists: [BlockList] = [], unreadable: Bool = false, linked: Bool = true) async throws -> PhoneLinkV2World {
        let value = try PhoneLinkV2World(lists: lists, goalsAreUnreadable: unreadable)
        worlds.append(value)
        if linked { try await value.pair(sharing: PhoneLinkSharing(allowedAt: value.clock.now)) }
        return value
    }
    private func add(_ world: PhoneLinkV2World, _ text: String, under parent: UUID? = nil) throws -> UUID {
        try XCTUnwrap(world.goals.add(text, GoalPhrase.read(text, today: world.goals.today), under: parent))
    }
    private func error(_ response: PhoneLinkResponse) throws -> String? { try PhoneLinkV2World.object(response)["error"] as? String }
    private func status(_ response: PhoneLinkResponse) throws -> String? { try PhoneLinkV2World.object(response)["status"] as? String }

    // MARK: The v1 stays as it was

    func testTheV1AnswersGainTheTwoFieldsAndNothingElse() async throws {
        let world = try await world(linked: false)
        let paired = try PhoneLinkV2World.object(try await world.pair())
        XCTAssertEqual(Set(paired.keys), ["deviceToken", "macId", "macName", "goalongVersion", "linkVersion", "apiVersions", "capabilities"])
        let answer = await world.send("GET", "/v1/status")
        let fields = #""apiVersions":[1,2],"capabilities":["home","calendar","goals","habits","journal","trends","blocking","focus","checkins","settings","runs","actions","action.undo","block.start","checkin.save","focus.extend","focus.outcome","focus.pause","focus.resume","focus.start","focus.stop","goal.action","goal.add","goal.status","goal.update","goal.value","habit.delete","habit.save","habit.set","note.add","note.put","otto.answer","pause.end","plan.add","plan.finish","plan.place","plan.remove","plan.update","run.add","run.remove","work.correct","checkin.late","goal.past","habit.created"],"#
        let text = String(decoding: answer.body, as: UTF8.self)
        XCTAssertTrue(text.contains(fields), text)
        XCTAssertEqual(text.replacingOccurrences(of: fields, with: ""),
            #"{"device":{"id":"3f2b8c1e-5d4a-4b6e-9f00-1234567890ab","lastSeen":"2026-11-25T10:00:00Z","name":"Pixel 11"},"goalongVersion":"0.6.999","linkVersion":1,"macName":"Mac de test","now":"2026-11-25T10:00:00Z","timeZone":"\#(TimeZone(identifier: "UTC")!.identifier)"}"#)
        XCTAssertEqual(answer.headers, [])
        // On the wire too.
        XCTAssertTrue(String(decoding: answer.serialized(), as: UTF8.self).hasPrefix("HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(answer.body.count)\r\nCache-Control: no-store\r\n"))
    }

    func testABrowserStaysOnTheV1() async throws {
        let world = try await world(linked: false)
        let paired = try PhoneLinkV2World.object(try await world.pair(platform: "web", sharing: PhoneLinkSharing(allowedAt: world.clock.now)))
        XCTAssertEqual(paired["apiVersions"] as? [Int], [1]); XCTAssertEqual(paired["capabilities"] as? [String], [])
        XCTAssertNil(world.service.devices.first?.sharing)
        XCTAssertFalse(world.service.setSharing(PhoneLinkSharing(allowedAt: world.clock.now), for: PhoneLinkV2World.phone))
        for path in ["/v2/now", "/v2/goals", "/v2/other"] {
            let refused = await world.send("GET", path)
            XCTAssertEqual(refused.status, 403); XCTAssertEqual(try error(refused), "locked")
        }
        let act = await world.act("goal.action", [:]); XCTAssertEqual(act.status, 403)
    }

    // MARK: Rights

    func testAPhoneLinkedBeforeGetsNothingUntilTheClickOnTheMac() async throws {
        let world = try await world(linked: false)
        try await world.pair()
        let id = try add(world, "Lire 12 livres d’ici décembre")
        // The file of a Mac from before this lot has no `sharing` at all.
        XCTAssertFalse(String(decoding: try Data(contentsOf: world.root.appendingPathComponent("PhoneLink/devices.json")), as: UTF8.self).contains("sharing"))
        for path in ["/v2/now", "/v2/goals"] {
            let value = try PhoneLinkV2World.object(await world.send("GET", path))
            XCTAssertEqual(value["state"] as? String, "denied"); XCTAssertTrue(value["data"] is NSNull)
        }
        let refused = await world.act("goal.action", ["goalId": id.uuidString, "title": "Choisir"])
        XCTAssertEqual(refused.status, 403); XCTAssertEqual(try error(refused), "needsMac"); XCTAssertTrue(world.goals.book.actions.isEmpty)

        XCTAssertTrue(world.service.setSharing(PhoneLinkSharing(allowedAt: world.clock.now), for: PhoneLinkV2World.phone))
        world.restart()
        let open = try PhoneLinkV2World.object(await world.send("GET", "/v2/goals"))
        XCTAssertEqual(open["state"] as? String, "ready", "the click outlives Goalong")
        XCTAssertTrue(world.service.setSharing(nil, for: PhoneLinkV2World.phone))
        let closed = try PhoneLinkV2World.object(await world.send("GET", "/v2/goals")); XCTAssertEqual(closed["state"] as? String, "denied")
    }

    func testTheSwitchesAreByDevice() {
        var sharing = PhoneLinkSharing(allowedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(sharing.allows(.app)); XCTAssertTrue(sharing.allows(.journal)); XCTAssertTrue(sharing.allows(.checkins))
        XCTAssertFalse(sharing.allows(.health), "health is off at first")
        sharing.journal = false; XCTAssertFalse(sharing.allows(.journal)); XCTAssertTrue(sharing.allows(.app))
    }

    func testFewerRightsHoldEvenWhenTheDiskRefuses() async throws {
        let world = try await world()
        let folder = world.root.appendingPathComponent("PhoneLink").path
        XCTAssertEqual(chmod(folder, 0o500), 0); defer { chmod(folder, 0o700) }
        var mixed = PhoneLinkSharing(allowedAt: world.clock.now); mixed.journal = false; mixed.health = true
        XCTAssertFalse(world.service.setSharing(mixed, for: PhoneLinkV2World.phone))
        XCTAssertEqual(world.service.devices.first?.shares(.journal), false); XCTAssertEqual(world.service.devices.first?.shares(.health), false)
        XCTAssertFalse(world.service.setSharing(nil, for: PhoneLinkV2World.phone))
        XCTAssertNil(world.service.devices.first?.sharing); XCTAssertTrue(world.service.unsavedRemoval)
        XCTAssertFalse(world.service.setSharing(PhoneLinkSharing(allowedAt: world.clock.now), for: PhoneLinkV2World.phone))
        XCTAssertNil(world.service.devices.first?.sharing, "more rights are never given without being written")
        XCTAssertEqual(chmod(folder, 0o700), 0); XCTAssertTrue(world.service.retrySave()); XCTAssertFalse(world.service.unsavedRemoval)
    }

    /// Switched off, or removed, while the page was being computed.
    func testRightsAreReadAgainAfterTheComputation() async throws {
        @MainActor final class Slow: PhoneLinkV2Page {
            let name = "goals", right = PhoneLinkRight.app
            var during: () -> Void = {}
            func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
                await Task.yield(); during()
                return PhoneLinkPhoto(.ready, day: "2026-11-25", asOf: Date(timeIntervalSince1970: 0), data: Data("{}".utf8))
            }
        }
        let slow = Slow(), world = try PhoneLinkV2World(pages: { _ in [slow] })
        worlds.append(world)
        try await world.pair(sharing: PhoneLinkSharing(allowedAt: world.clock.now))
        slow.during = { world.service.setSharing(nil, for: PhoneLinkV2World.phone) }
        let cut = try PhoneLinkV2World.object(await world.send("GET", "/v2/goals")); XCTAssertEqual(cut["state"] as? String, "denied")
        world.service.setSharing(PhoneLinkSharing(allowedAt: world.clock.now), for: PhoneLinkV2World.phone)
        // Another switch: the page is made again with the new rights, never sent with the old ones.
        var made = 0
        slow.during = { made += 1; world.service.setSharing(PhoneLinkSharing(allowedAt: Date(timeIntervalSince1970: 0), journal: false), for: PhoneLinkV2World.phone) }
        let again = try PhoneLinkV2World.object(await world.send("GET", "/v2/goals")); XCTAssertEqual(again["state"] as? String, "ready"); XCTAssertEqual(made, 2)
        slow.during = { world.service.removeDevice(PhoneLinkV2World.phone) }
        let removed = await world.send("GET", "/v2/goals"); XCTAssertEqual(removed.status, 401)
    }

    // MARK: Envelope and cache

    func testTheEnvelopeAndTheTag() async throws {
        let world = try await world()
        _ = try add(world, "Lire 12 livres d’ici décembre")
        let first = await world.send("GET", "/v2/goals"), value = try PhoneLinkV2World.object(first), tag = try XCTUnwrap(PhoneLinkV2World.tag(first))
        XCTAssertEqual(value["v"] as? Int, 2); XCTAssertEqual(value["asOf"] as? String, "2026-11-25T10:00:00Z"); XCTAssertEqual(value["day"] as? String, "2026-11-25")
        XCTAssertEqual(value["timeZone"] as? String, TimeZone(identifier: "UTC")!.identifier); XCTAssertEqual(Set(value.keys), ["v", "asOf", "day", "timeZone", "state", "data"])
        // SHA-256 of {day,state,data} in sorted keys, 16 digits.
        let printed: [String: Any] = ["day": "2026-11-25", "state": "ready", "data": try XCTUnwrap(value["data"])]
        XCTAssertEqual(tag, "\"\(PhoneLinkJSON.print(printed))\""); XCTAssertEqual(tag.count, 18)

        world.clock.now += 40
        let same = await world.send("GET", "/v2/goals", headers: ["if-none-match": "\"0\", W/" + tag])
        XCTAssertEqual(same.status, 304); XCTAssertTrue(same.body.isEmpty); XCTAssertTrue(same.headers.contains("X-Goalong-As-Of: 2026-11-25T10:00:40Z"))
        let wire = String(decoding: same.serialized(), as: UTF8.self)
        XCTAssertTrue(wire.hasPrefix("HTTP/1.1 304 Not Modified\r\nCache-Control: no-store\r\n")); XCTAssertFalse(wire.contains("Content-Length")); XCTAssertTrue(wire.hasSuffix("\r\n\r\n"))

        _ = try add(world, "Courir")
        let other = await world.send("GET", "/v2/goals", headers: ["if-none-match": tag]); XCTAssertEqual(other.status, 200); XCTAssertNotEqual(PhoneLinkV2World.tag(other), tag)
        let unknown = await world.send("GET", "/v2/unknown"); XCTAssertEqual(unknown.status, 404)
        let wrong = await world.send("POST", "/v2/goals", json: [:]); XCTAssertEqual(wrong.status, 404)
    }

    func testAListTooLongIsCutAndSaysIt() throws {
        let rows = (0..<100).map { ["n": $0, "text": String(repeating: "é", count: 40)] as [String: Any] }
        let data = PhoneLinkPhoto.fit(["rows": rows, "other": 1], list: "rows", maximum: 2_000)
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]), kept = try XCTUnwrap(value["rows"] as? [[String: Any]])
        XCTAssertLessThanOrEqual(data.count, 2_000); XCTAssertEqual(value["truncated"] as? Bool, true); XCTAssertEqual(value["other"] as? Int, 1)
        XCTAssertGreaterThan(kept.count, 10); XCTAssertEqual(kept.first?["n"] as? Int, 0)
        XCTAssertFalse(String(decoding: PhoneLinkPhoto.fit(["rows": rows], list: "rows", maximum: 1_000_000), as: UTF8.self).contains("truncated"))
        XCTAssertEqual(String(decoding: PhoneLinkJSON.data([PhoneLinkJSON.number(0.4), PhoneLinkJSON.number(2), PhoneLinkJSON.number(1e12)]), as: UTF8.self), "[0.4,2,1000000000000]")
    }

    func testTheWifiListenerServesTheV2AndNoOtherPage() {
        func refusal(_ path: String, _ headers: [String: String] = [:], host: String = "192.168.1.20", port: UInt16 = 47735) -> Int? {
            PhoneLinkServer.refusal(PhoneLinkRequest(method: "GET", path: path, headers: headers.merging(["host": "\(host):\(port)"]) { $1 }), host: host, port: port)?.status
        }
        XCTAssertNil(refusal("/v2/now")); XCTAssertEqual(refusal("/v3/now"), 404); XCTAssertEqual(refusal("/"), 404)
        XCTAssertEqual(refusal("/v2/now", ["origin": "https://192.168.1.20:47735"]), 400)
        XCTAssertEqual(refusal("/v2/now", ["sec-fetch-site": "cross-site"], host: "100.101.102.103", port: 47731), 400)
    }

    // MARK: GET /v2/goals

    func testGoalsGiveTheNumbersOfTheMacsPage() async throws {
        let tube = BlockList(name: "Vidéos", sites: [.init(pattern: "tube.example")], quotaMinutesPerDay: 30)
        let world = try await world([tube])
        let book = try add(world, "Lire 12 livres d’ici décembre"), child = try add(world, "Finir les articles", under: book), closed = try add(world, "Ancien")
        world.goals.set(book, value: 2); world.clock.now += 86_400; world.goals.refresh(); world.goals.set(book, value: 3)
        world.goals.addAction("Choisir le prochain", to: book); world.goals.finish(closed)
        let data = try await world.data("/v2/goals"), rules = world.goals.rules
        let goals = try XCTUnwrap(data["goals"] as? [[String: Any]]), goal = try XCTUnwrap(rules.book.goal(book)), way = try XCTUnwrap(rules.way(goal))
        XCTAssertEqual(goals.count, 3); XCTAssertEqual(goals.last?["id"] as? String, closed.uuidString); XCTAssertEqual(goals.last?["status"] as? String, "finished")
        let row = try await world.goal(book)
        XCTAssertEqual(row["title"] as? String, goal.title); XCTAssertEqual(row["due"] as? String, "2026-12-31"); XCTAssertEqual(row["kind"] as? String, "finish"); XCTAssertEqual(row["side"] as? String, "time")
        XCTAssertEqual(row["value"] as? Double, 3); XCTAssertEqual(row["percent"] as? Int, way.percent); XCTAssertTrue(row["parentId"] is NSNull)
        XCTAssertEqual(try XCTUnwrap(row["planned"] as? Double), try XCTUnwrap(way.plan), accuracy: 0.01)
        XCTAssertEqual((row["measure"] as? [String: Any])?["target"] as? Double, 12)
        XCTAssertEqual((row["points"] as? [[String: Any]])?.map { $0["day"] as? String }, ["2026-11-25", "2026-11-26"])
        XCTAssertEqual((row["actions"] as? [[String: Any]])?.first?["title"] as? String, "Choisir le prochain")
        XCTAssertEqual((row["state"] as? [String: Any])?["code"] as? String, PhoneLinkGoalsPage.state(rules.state(goal))["code"] as? String)
        XCTAssertEqual((row["trend"] as? [String: Any])?["change"] as? Double, 1)
        let under = try await world.goal(child)
        XCTAssertEqual(under["parentId"] as? String, book.uuidString); XCTAssertTrue(under["value"] is NSNull, "not measured is null, never 0"); XCTAssertTrue(under["measure"] is NSNull)
        XCTAssertEqual((data["limits"] as? [[String: Any]])?.first?["limit"] as? Int, 1_800)
        XCTAssertEqual(data["firstId"] as? String, rules.first?.id.uuidString)
    }

    func testAnUnreadableFileIsAnErrorNotAnEmptyPage() async throws {
        let world = try await world(unreadable: true)
        XCTAssertTrue(world.goals.isReadOnly)
        let value = try PhoneLinkV2World.object(await world.send("GET", "/v2/goals"))
        XCTAssertEqual(value["state"] as? String, "error"); XCTAssertTrue(value["data"] is NSNull)
        let refused = await world.act("goal.action", ["goalId": UUID().uuidString, "title": "A"])
        XCTAssertEqual(refused.status, 503); XCTAssertEqual(try error(refused), "off")
    }

    // MARK: Actions

    func testAValueIsWrittenOnceAndItsConflictsAreSaid() async throws {
        let world = try await world(), id = try add(world, "Lire 12 livres d’ici décembre")
        let base = try await world.rev(id), gesture = UUID().uuidString
        let args: [String: Any] = ["goalId": id.uuidString, "day": "2026-11-25", "value": 4]
        let first = await world.act("goal.value", args, base: base, id: gesture), value = try PhoneLinkV2World.object(first)
        XCTAssertEqual(first.status, 200); XCTAssertEqual(value["status"] as? String, "applied"); XCTAssertEqual(value["id"] as? String, gesture)
        let rev = try await world.rev(id), page = await world.send("GET", "/v2/goals")
        XCTAssertEqual(value["rev"] as? String, rev); XCTAssertNotEqual(rev, base)
        XCTAssertEqual((value["tags"] as? [String: String])?["goals"].map { "\"\($0)\"" }, PhoneLinkV2World.tag(page))

        // The Mac changes it; the same gesture again gives the same answer and writes nothing, also after a restart.
        world.goals.set(id, value: 7)
        let again = await world.act("goal.value", args, base: base, id: gesture); XCTAssertEqual(again, first)
        let other = await world.act("goal.value", args.merging(["value": 5]) { $1 }, base: base, id: gesture); XCTAssertEqual(other.status, 400)
        world.restart()
        let after = await world.act("goal.value", args, base: base, id: gesture); XCTAssertEqual(after, first)
        XCTAssertEqual(world.goals.book.values(id).map(\.value), [7])

        // An old print: the Mac's version comes with the refusal.
        let stale = await world.act("goal.value", args, base: base), current = try PhoneLinkV2World.object(stale)["current"] as? [String: Any]
        XCTAssertEqual(stale.status, 409); XCTAssertEqual(try error(stale), "conflict"); XCTAssertEqual(current?["value"] as? Double, 7)
        // An old print, but the value is already the one asked.
        let there = await world.act("goal.value", args.merging(["value": 7]) { $1 }, base: base); XCTAssertEqual(try status(there), "already")
        // Two values typed far from the Mac: the second names the value it saw on its own day.
        let yesterday = await world.act("goal.value", args.merging(["day": "2026-11-24", "value": 1, "was": NSNull()]) { $1 }, base: base)
        XCTAssertEqual(try status(yesterday), "applied"); XCTAssertEqual(world.goals.book.values(id).map(\.value), [1, 7])
        let blind = await world.act("goal.value", args.merging(["value": 9, "was": 4]) { $1 }, base: base); XCTAssertEqual(blind.status, 409)
    }

    func testAnActionIsAddedThenTicked() async throws {
        let world = try await world(), id = try add(world, "Courir"), gesture = UUID()
        let added = await world.act("goal.action", ["goalId": id.uuidString, "title": "  Acheter des chaussures "], id: gesture.uuidString)
        XCTAssertEqual(try status(added), "applied"); XCTAssertEqual(world.goals.book.actions, [GoalAction(id: gesture, goalID: id, title: "Acheter des chaussures")])
        // The Mac stopped between the write and the note.
        try FileManager.default.removeItem(at: world.journal); world.restart()
        let twice = await world.act("goal.action", ["goalId": id.uuidString, "title": "  Acheter des chaussures "], id: gesture.uuidString)
        XCTAssertEqual(try status(twice), "already"); XCTAssertEqual(world.goals.book.actions.count, 1)

        let tick: [String: Any] = ["goalId": id.uuidString, "actionId": gesture.uuidString, "done": true]
        let bare = await world.act("goal.action", tick); XCTAssertEqual(bare.status, 400, "a tick names what it saw")
        // Ticked two days ago, without the Mac.
        let late = await world.act("goal.action", tick, base: "0000000000000000", at: "2026-11-23T10:00:00Z")
        XCTAssertEqual(try status(late), "applied"); XCTAssertEqual(world.goals.book.actions.first?.done?.key, "2026-11-23")
        let same = await world.act("goal.action", tick, base: "0000000000000000"); XCTAssertEqual(try status(same), "already"); XCTAssertEqual(world.goals.book.actions.first?.done?.key, "2026-11-23")
        let off = await world.act("goal.action", tick.merging(["done": false]) { $1 }, base: try await world.rev(id)); XCTAssertEqual(try status(off), "applied"); XCTAssertNil(world.goals.book.actions.first?.done)
        // Done long before the link: its own day.
        for (day, done) in [("2026-11-26", true), ("2025-11-23", true), ("hier", true), ("2026-10-02", false)] as [(String, Bool)] {
            let refused = await world.act("goal.action", tick.merging(["done": done, "day": day]) { $1 }, base: "0000000000000000"); XCTAssertEqual(refused.status, 400, day)
        }
        let dated = await world.act("goal.action", ["goalId": id.uuidString, "title": "Courir", "day": "2026-10-02"]); XCTAssertEqual(dated.status, 400, "an action is added, then ticked")
        XCTAssertNil(world.goals.book.actions.first?.done)
        let old = await world.act("goal.action", tick.merging(["day": "2026-10-02"]) { $1 }, base: "0000000000000000"); XCTAssertEqual(try status(old), "applied"); XCTAssertEqual(world.goals.book.actions.first?.done?.key, "2026-10-02")
        let kept = await world.act("goal.action", tick.merging(["day": "2026-10-05"]) { $1 }, base: "0000000000000000"); XCTAssertEqual(try status(kept), "already"); XCTAssertEqual(world.goals.book.actions.first?.done?.key, "2026-10-02")
        world.goals.deleteAction(gesture)
        let gone = await world.act("goal.action", tick, base: "0000000000000000"); XCTAssertEqual(gone.status, 404)
    }

    func testARequestThatIsWrongChangesNothing() async throws {
        let world = try await world(), id = try add(world, "Lire 12 livres d’ici décembre"), base = try await world.rev(id), before = world.goals.book
        let args: [String: Any] = ["goalId": id.uuidString, "day": "2026-11-25", "value": 4]
        func code(_ type: String = "goal.value", with change: [String: Any] = [:], without: String? = nil, base: Any? = nil, id: String = UUID().uuidString, at: String? = nil) async -> Int {
            var args = args.merging(change) { $1 }
            if let without { args[without] = nil }
            return await world.act(type, args, base: base, id: id, at: at).status
        }
        let checks: [(String, Int, Int)] = [
            ("no base", await code(), 400), ("a base out of range", await code(base: 1e300), 400), ("true is not a number", await code(with: ["value": true] as [String: Any], base: base), 400),
            ("no value", await code(without: "value", base: base), 400), ("too large", await code(with: ["value": 1e13], base: base), 400),
            ("tomorrow", await code(with: ["day": "2026-11-26"], base: base), 400), ("not a day", await code(with: ["day": "2026-13-01"], base: base), 400),
            ("not a uuid", await code(base: base, id: "42"), 400), ("unknown goal", await code(with: ["goalId": UUID().uuidString], base: base), 404),
            ("unknown type", await code("goal.fly", base: base), 404), ("not a date", await code(base: base, at: "hier"), 400),
            ("the phone is ahead", await code(base: base, at: "2026-11-25T10:06:00Z"), 400), ("8 days old", await code(base: base, at: "2026-11-17T09:59:00Z"), 410),
            ("a password", await code(with: ["password": "code"], base: base), 400), ("a password further in", await code(with: ["x": [["PassWord": "code"]]], base: base), 400),
            ("add and tick", await code("goal.action", with: ["title": "A", "done": true], base: base), 400), ("an empty title", await code("goal.action", with: ["title": "  "]), 400),
            ("a long title", await code("goal.action", with: ["title": String(repeating: "a", count: 91)]), 400),
        ]
        for (what, got, expected) in checks { XCTAssertEqual(got, expected, what) }
        XCTAssertEqual(world.goals.book, before)
        let list = await world.send("POST", "/v2/actions", json: [1]); XCTAssertEqual(list.status, 400)
    }

    /// The phone gave up and sent the gesture again while the first was still being done.
    func testTheSameGestureTwiceAtOnceIsDoneOnce() async throws {
        @MainActor final class Counting: PhoneLinkV2Page {
            let name = "goals", right = PhoneLinkRight.app
            var count = 0
            func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto { PhoneLinkPhoto(.ready, day: "2026-11-25", asOf: Date(timeIntervalSince1970: 0)) }
            var actions: [PhoneLinkActionType] {
                [PhoneLinkActionType(name: "test.count", right: .app, keeps: nil) { [unowned self] _ in
                    count += 1
                    let mine = count
                    for _ in 0..<20 { await Task.yield() }
                    return PhoneLinkActionResult(result: ["count": mine])
                }]
            }
        }
        let page = Counting(), world = try PhoneLinkV2World(pages: { _ in [page] })
        worlds.append(world)
        try await world.pair(sharing: PhoneLinkSharing(allowedAt: world.clock.now))
        let id = UUID().uuidString
        async let a = world.act("test.count", [:], id: id)
        async let b = world.act("test.count", [:], id: id)
        let (first, second) = await (a, b)
        XCTAssertEqual(first, second); XCTAssertEqual(first.status, 200); XCTAssertEqual(page.count, 1)
        // Not one of those a phone keeps: a minute at most.
        let late = await world.act("test.count", [:], at: "2026-11-25T09:58:50Z"); XCTAssertEqual(late.status, 410); XCTAssertEqual(page.count, 1)
    }

    func testTheJournalIsPrivateShortAndGoesWithTheDevice() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        func entry(_ device: String, _ n: Int, _ age: TimeInterval) -> PhoneLinkActions.Entry { .init(device: device, id: "\(n)", body: "", at: now.addingTimeInterval(-age), status: 200, response: Data()) }
        let old = entry("a", 0, 9 * 86_400), many = (1...510).map { entry("a", $0, 60) }, other = entry("b", 1, 7 * 86_400)
        let kept = PhoneLinkActions.pruned([old, other] + many, now: now)
        XCTAssertEqual(kept.count, 501); XCTAssertEqual(kept.first, other); XCTAssertEqual(kept[1].id, "11"); XCTAssertEqual(kept.last?.id, "510")

        let world = try await world(), id = try add(world, "Courir")
        _ = await world.act("goal.action", ["goalId": id.uuidString, "title": "Un"])
        let mode = try FileManager.default.attributesOfItem(atPath: world.journal.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600); XCTAssertEqual(world.service.v2.actions.book.entries.count, 1)
        world.service.removeDevice(PhoneLinkV2World.phone)
        for _ in 0..<200 where !world.service.v2.actions.book.entries.isEmpty { await Task.yield() }
        XCTAssertTrue(world.service.v2.actions.book.entries.isEmpty)
        func written() -> Int { (try? PhoneLinkStore.decoder.decode(PhoneLinkActions.Book.self, from: Data(contentsOf: world.journal)))?.entries.count ?? -1 }
        for _ in 0..<300 where written() != 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(written(), 0)

        try Data("not json".utf8).write(to: world.journal); world.restart()
        XCTAssertTrue(world.service.v2.actions.book.entries.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: world.journal.deletingLastPathComponent().path)
        XCTAssertTrue(names.contains { $0.hasPrefix("actions.damaged-") }, "set aside, never erased")
    }

    // MARK: GET /v2/now

    func testNowGivesTheTagsAndWhatRuns() async throws {
        let social = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")], program: BlockProgram(ranges: [
            BlockProgramRange(weekdays: Set(1...7), startMinute: 9 * 60, endMinute: 12 * 60, lock: .locked)]))
        let world = try await world([social])
        _ = try add(world, "Courir")
        let focus = FocusStore(directory: world.root.appendingPathComponent("Focus"))
        let clock = world.clock, blocking = world.blocking
        let controller = try ConcentrationController(store: focus, clock: { clock.now }, blocking: { blocking }, runsTimers: false)
        world.concentration = controller
        var tags: [String: String] = [:]
        // The measured pages are read once: their tags are then those of the answers.
        for name in world.service.v2.pages.map(\.name) {
            let page = await world.settled("/v2/" + name)
            tags[name] = PhoneLinkV2World.tag(page)
        }
        let first = await world.send("GET", "/v2/now")
        let value = try PhoneLinkV2World.object(first), data = try XCTUnwrap(value["data"] as? [String: Any])
        XCTAssertEqual((data["tags"] as? [String: String])?.mapValues { "\"\($0)\"" }, tags)
        XCTAssertEqual(Set(data.keys), ["tags", "session", "blocks", "otto", "ottoReply", "checkin", "paused"])
        XCTAssertTrue(data["session"] is NSNull); XCTAssertEqual(data["paused"] as? Bool, false)
        XCTAssertEqual(data["checkin"] as? String, world.checkin.asked(dayIsOver: false)?.rawValue)
        let block = try XCTUnwrap((data["blocks"] as? [[String: Any]])?.first)
        XCTAssertEqual(block["names"] as? [String], ["Réseaux"]); XCTAssertEqual(block["lock"] as? String, "locked")
        XCTAssertEqual(block["until"] as? String, "2026-11-25T12:00:00Z"); XCTAssertTrue(block["pausedUntil"] is NSNull)

        // Nothing moved: 15 s later the tag is the same.
        clock.now += 15
        let same = await world.send("GET", "/v2/now", headers: ["if-none-match": PhoneLinkV2World.tag(first) ?? ""]); XCTAssertEqual(same.status, 304)

        try controller.startSession(intent: "Finir la RFC", mode: FocusMode(kind: .free, minutes: 45))
        let live = try await world.data("/v2/now"), session = try XCTUnwrap(live["session"] as? [String: Any])
        XCTAssertEqual(session["intent"] as? String, "Finir la RFC"); XCTAssertEqual(session["phase"] as? String, "work")
        XCTAssertEqual(session["endsAt"] as? String, "2026-11-25T10:45:15Z")
        let running = await world.send("GET", "/v2/now"); clock.now += 15
        let still = await world.send("GET", "/v2/now", headers: ["if-none-match": PhoneLinkV2World.tag(running) ?? ""]); XCTAssertEqual(still.status, 304, "the time left is not sent")
        try controller.stopSession()

        var sharing = PhoneLinkSharing(allowedAt: clock.now); sharing.checkins = false
        world.service.setSharing(sharing, for: PhoneLinkV2World.phone)
        let without = try await world.data("/v2/now"); XCTAssertTrue(without["checkin"] is NSNull)
    }

    func testOttoIsSentAsACode() throws {
        let slot = UUID(), item = UUID()
        var plan = FocusPlan(day: "2026-11-25")
        plan.items = [FocusPlanItem(id: item, title: "Écrire")]
        XCTAssertEqual(PhoneLinkNow.question("notes", plan: plan, notes: 3)?["kind"] as? String, "notes")
        XCTAssertEqual((PhoneLinkNow.question("task-\(item.uuidString)", plan: plan, notes: 0)?["params"] as? [String: String])?["title"], "Écrire")
        XCTAssertNil(PhoneLinkNow.question("slot-\(slot.uuidString)", plan: plan, notes: 0), "a slot that is gone asks nothing")
        XCTAssertNil(PhoneLinkNow.question("other", plan: plan, notes: 0))
    }
}
#endif
