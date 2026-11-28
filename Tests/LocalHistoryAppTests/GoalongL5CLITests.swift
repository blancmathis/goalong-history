#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-060 L5: `blocking evaluate`, `block-list delete` and the Braise range options, through disposable native
/// controllers. Never the installed app, never a window.
@MainActor final class GoalongL5CLITests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")!
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "UTC")!
        return value
    }
    private func controller(_ document: BlockingDocument = BlockingDocument()) -> BlockingController {
        let instant = now
        let value = BlockingController(document: document, clock: { instant }, store: nil, calendar: calendar,
            continuous: { instant.timeIntervalSince1970 }, boot: { "l5-cli-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func decoded(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    private func evaluate(_ arguments: [String], _ c: BlockingController) throws -> (json: [String: Any], text: String) {
        let data = try GoalongBlockingEvaluation.handle(GoalongFocusCLI.parse(command: "blocking", arguments: ["evaluate"] + arguments),
                                                        controller: c, frontmost: { nil })
        return (try decoded(data), String(decoding: data, as: UTF8.self))
    }
    private func code(_ json: [String: Any]) -> String? { (json["reason"] as? [String: Any])?["code"] as? String }
    private func assertError(_ expected: GoalongFocusError, file: StaticString = #filePath, line: UInt = #line, _ action: () throws -> Void) {
        XCTAssertThrowsError(try action(), file: file, line: line) { XCTAssertEqual($0 as? GoalongFocusError, expected, file: file, line: line) }
    }

    // MARK: Command line

    func testBlockingAndDeleteParseRoundTripAndRefuseMalformedInput() throws {
        let id = UUID().uuidString, hash = String(repeating: "a", count: 64)
        for args in [["evaluate", "--bundle", "com.example.editor"], ["evaluate", "--now"], ["evaluate", "--now", "--at", "21:30"],
                     ["evaluate", "--at", "2026-12-01T09:05", "--bundle", "editor", "--url", "https://example.org/a", "--title", "Notes"]] {
            let request = try GoalongFocusCLI.parse(command: "blocking", arguments: args)
            XCTAssertEqual(request.command, "blocking evaluate")
            XCTAssertEqual(try request.validated(), request, "\(args)")
        }
        let delete = try GoalongFocusCLI.parse(command: "block-list", arguments: ["delete", id, "--if-match", hash])
        XCTAssertEqual(delete.command, "block-list delete"); XCTAssertEqual(try delete.validated(), delete)
        for args in [["evaluate"], ["evaluate", "--now", "--bundle", "editor"], ["evaluate", "--bundle", "bad bundle"],
                     ["evaluate", "--bundle", "editor", "--at", "25:00"], ["evaluate", "--bundle", "editor", "--at", "2026-02-30T10:00"],
                     ["evaluate", "--bundle", "editor", "--title", String(repeating: "t", count: 1025)], ["check", "--now"],
                     ["evaluate", "--bundle", "editor", "--bundle", "other"]] {
            XCTAssertThrowsError(try GoalongFocusCLI.parse(command: "blocking", arguments: args), "\(args)")
        }
        for args in [["delete", id], ["delete", "bad", "--if-match", hash], ["delete", id, "--if-match", "new"],
                     ["delete", id, "--if-match", String(repeating: "g", count: 64)]] {
            XCTAssertThrowsError(try GoalongFocusCLI.parse(command: "block-list", arguments: args), "\(args)")
        }
        XCTAssertNotNil(GoalongCLIContract.definition(named: "blocking"))
        XCTAssertEqual(GoalongCLIContract.definition(named: "blocking")?.effect, GoalongCLIEffect.none)
        XCTAssertTrue(GoalongCLIContract.definition(named: "block-list")?.syntax.contains("delete ID --if-match SHA256") == true)
        XCTAssertTrue(GoalongCLIContract.definition(named: "braise")?.syntax.contains("evaluate [--at HH:mm]") == true)
    }

    // MARK: blocking evaluate

    func testEvaluateReportsBlockCoverAndWindowTitleWithoutEverEchoingTheTitle() throws {
        let filter = BlockWindowTitleFilter(match: .contains, pattern: "Projet")
        let titled = BlockList(name: "Titres", apps: [BlockAppRule(bundleIdentifier: "com.example.editor", name: "Editor", windowTitle: filter)])
        let cover = BlockList(name: "Couvrir", sites: [.init(pattern: "example.org")], action: .cover)
        let c = controller(.init(lists: [titled, cover]))
        _ = c.start(listIDs: [titled.id, cover.id], until: now.addingTimeInterval(3600), lock: .free)

        let secret = "Projet confidentiel 42"
        let hit = try evaluate(["--bundle", "com.example.editor", "--title", secret], c)
        XCTAssertEqual(hit.json["verdict"] as? String, "block")
        XCTAssertEqual(code(hit.json), "windowTitle")
        XCTAssertEqual((hit.json["list"] as? [String: Any])?["id"] as? String, titled.id.uuidString)
        XCTAssertEqual((hit.json["block"] as? [String: Any])?["origin"] as? String, "manual")
        XCTAssertFalse(hit.text.contains("confidentiel"), "the title given is never echoed")
        let entry = try XCTUnwrap((hit.json["lists"] as? [[String: Any]])?.first { $0["id"] as? String == titled.id.uuidString })
        XCTAssertEqual(entry["matches"] as? Bool, true)
        XCTAssertEqual((entry["windowTitleFilters"] as? [[String: Any]])?.first?["match"] as? String, "contains")

        let miss = try evaluate(["--bundle", "com.example.editor", "--title", "Autre fenêtre"], c)
        XCTAssertEqual(miss.json["verdict"] as? String, "allow")
        XCTAssertFalse(miss.text.contains("Autre fenêtre"))

        let page = try evaluate(["--bundle", "com.apple.Safari", "--url", "https://example.org/a"], c)
        XCTAssertEqual(page.json["verdict"] as? String, "cover")
        XCTAssertEqual((page.json["list"] as? [String: Any])?["action"] as? String, "cover")
        XCTAssertEqual(code(page.json), "siteRule")
        XCTAssertEqual(try evaluate(["--bundle", "com.apple.Safari", "--url", "https://other.example/a"], c).json["verdict"] as? String, "allow")
    }

    /// T-060 revue F2: `--url` takes the form the browser reader gives `enforce`.
    func testEvaluateURLUsesTheAddressFormEnforceSees() throws {
        let c = controller(.init(lists: [BlockList(name: "Sites", sites: [.init(pattern: "example.org/a")])]))
        for raw in ["HTTPS://Example.org/A?q=1#x", "https://www.example.org/b", "About:Blank?x=1#y", "notaurl", "chrome://settings/x"] {
            let target = try XCTUnwrap(try evaluate(["--bundle", "com.apple.Safari", "--url", raw], c).json["target"] as? [String: Any])
            XCTAssertEqual(target["url"] as? String, BlockingRules.observedAddress(raw).url, raw)
        }
        XCTAssertEqual(BlockingRules.observedAddress("About:Blank?x=1#y").url, "about:blank")
        XCTAssertTrue(BlockingRules.observedAddress("about:blank").isInternalPage)
        XCTAssertEqual(BlockingRules.observedAddress("https://example.org/a").url, BlockingRules.blockingAddress("https://example.org/a"))
    }

    func testEvaluateAtAnotherTimeUsesTheProgramAndAgreesWithTheEnforcedDecision() throws {
        let range = BlockProgramRange(weekdays: Set(1...7), startMinute: 21 * 60, endMinute: 23 * 60, lock: .typing)
        let list = BlockList(name: "Soir", apps: [.init(bundleIdentifier: "com.example.chat", name: "Chat")], program: BlockProgram(ranges: [range]))
        let c = controller(.init(lists: [list]))
        XCTAssertEqual(try evaluate(["--bundle", "com.example.chat"], c).json["verdict"] as? String, "allow")
        let evening = try evaluate(["--bundle", "com.example.chat", "--at", "22:00"], c).json
        XCTAssertEqual(evening["verdict"] as? String, "block")
        XCTAssertEqual(evening["at"] as? String, "2026-11-25T22:00:00Z")
        let block = try XCTUnwrap(evening["block"] as? [String: Any])
        XCTAssertEqual(block["origin"] as? String, "program"); XCTAssertEqual(block["lock"] as? String, "typing")
        XCTAssertEqual(try evaluate(["--bundle", "com.example.chat", "--at", "2026-11-26T21:30"], c).json["verdict"] as? String, "block")
        XCTAssertEqual(try evaluate(["--bundle", "com.example.other", "--at", "22:00"], c).json["verdict"] as? String, "allow")
        // The same function `enforce` acts on: the live blocks give the verdict evaluate reports.
        let later = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: now)!
        var target = BlockingObservation(bundleIdentifier: "com.example.chat", pid: -1, windowFrame: nil, isBrowser: false,
                                         url: nil, privateWindow: false, at: later)
        target.isForeground = true
        let usage = c.usage(at: later)
        let decision = c.decide(target, blocks: c.blocks(at: later, usage: usage), usage: usage, freeze: nil,
                                unreadableSince: nil, titleUnreadableSince: nil)
        guard case .act(let acted, _, nil) = decision.outcome else { return XCTFail("expected an action") }
        XCTAssertEqual(acted.id, list.id)
        // Nothing was written: no session, no block.
        XCTAssertTrue(c.activeBlocks.isEmpty)
    }

    func testEvaluateNowWithoutAnAppInFrontIsNotFound() {
        let c = controller()
        assertError(.notFound) {
            _ = try GoalongBlockingEvaluation.handle(GoalongFocusCLI.parse(command: "blocking", arguments: ["evaluate", "--now"]),
                                                     controller: c, frontmost: { nil })
        }
    }

    // MARK: block-list delete

    private func show(_ id: UUID, _ c: BlockingController) throws -> String {
        let data = try GoalongBlockingConfiguration.handle(GoalongFocusCLI.parse(command: "block-list", arguments: ["show", id.uuidString]), controller: c)
        return try XCTUnwrap(decoded(data)["fingerprint"] as? String)
    }
    private func delete(_ id: UUID, _ hash: String, _ c: BlockingController) throws -> [String: Any] {
        try decoded(GoalongBlockingConfiguration.handle(
            GoalongFocusCLI.parse(command: "block-list", arguments: ["delete", id.uuidString, "--if-match", hash]), controller: c))
    }

    func testDeleteNeedsTheFingerprintAndRemovesAFreeList() throws {
        let list = BlockList(name: "Libre", sites: [.init(pattern: "video.example")])
        let c = controller(.init(lists: [list]))
        assertError(.conflict) { _ = try self.delete(list.id, String(repeating: "0", count: 64), c) }
        XCTAssertNotNil(c.list(list.id))
        let result = try delete(list.id, try show(list.id, c), c)
        XCTAssertEqual(result["deleted"] as? String, list.id.uuidString)
        XCTAssertNil(c.list(list.id))
        assertError(.notFound) { _ = try self.delete(list.id, String(repeating: "0", count: 64), c) }
    }

    func testDeleteRefusesAProtectedRangeOrALockedSessionWithoutAskingAnything() throws {
        let range = BlockProgramRange(weekdays: Set(1...7), startMinute: 21 * 60, endMinute: 23 * 60, lock: .password)
        let protected = BlockList(name: "Protégée", sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: [range]))
        let session = BlockList(name: "Séance", sites: [.init(pattern: "chat.example")])
        let credential = try XCTUnwrap(BlockPasswordLock.make("fixture", at: now))
        let c = controller(.init(lists: [protected, session], passwordLock: credential))
        var asked = false
        c.stopGrant = RuleStopGrant(uptime: { 1000 }, verifyPassword: { _ in asked = true; return .ok })
        assertError(.locked) { _ = try self.delete(protected.id, try self.show(protected.id, c), c) }
        _ = c.start(listIDs: [session.id], until: now.addingTimeInterval(3600), lock: .locked)
        assertError(.locked) { _ = try self.delete(session.id, try self.show(session.id, c), c) }
        XCTAssertNotNil(c.list(protected.id)); XCTAssertNotNil(c.list(session.id))
        XCTAssertFalse(asked, "the route never asks for the password")
    }

    // MARK: Braise

    private func braise() throws -> (BraiseRuntime, BraiseController) {
        let root = URL(fileURLWithPath: "/private/tmp/goalong-l5-braise-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let name = "l5-braise-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        let store = BraiseStore(directory: root.appendingPathComponent("Braise"), legacySettings: root.appendingPathComponent("missing"))
        let instant = now, calendar = self.calendar
        let runtime = BraiseRuntime(registersShortcut: false, defaults: defaults, factory: {
            try BraiseController(store: store, gamma: BraiseTestGamma(), runsTimers: false, clock: { instant }, calendar: calendar,
                                 continuous: { instant.timeIntervalSince1970 }, boot: { "l5-boot" }, hasPassword: { false },
                                 verifyPassword: { _ in .wrong(remaining: 3) })
        })
        _ = try runtime.handle(GoalongBraiseCLI.parse(["enable"]))
        let controller = try XCTUnwrap(runtime.controller)
        for range in controller.ranges.program.ranges { try controller.deleteRange(range.id) }
        addTeardownBlock { @MainActor in runtime.shutdown() }
        return (runtime, controller)
    }
    private func run(_ runtime: BraiseRuntime, _ args: [String]) throws -> [String: Any] {
        try decoded(runtime.handle(GoalongBraiseCLI.parse(args)))
    }

    func testBraiseAddSetAndEvaluateFollowTheEngine() throws {
        let (runtime, c) = try braise()
        _ = try run(runtime, ["schedule", "add", "1,2,3,4,5,6,7", "21:00", "23:00", "--intensity", "70", "--lock", "typing"])
        let range = try XCTUnwrap(c.ranges.program.ranges.last)
        XCTAssertEqual(range.lock, .typing); XCTAssertEqual(c.ranges.intensity(of: range.id), 0.7, accuracy: 0.001)
        // Not now (10:00): no red; at 22:00 the range gives its red and its brightness ceiling.
        let idle = try run(runtime, ["evaluate"])
        XCTAssertEqual(idle["red"] as? Bool, false); XCTAssertEqual((idle["ranges"] as? [Any])?.count, 0)
        let evening = try run(runtime, ["evaluate", "--at", "22:00"])
        XCTAssertEqual(evening["red"] as? Bool, true); XCTAssertEqual(evening["intensity"] as? Int, 70)
        XCTAssertTrue(evening["brightnessCeiling"] is NSNull); XCTAssertEqual(evening["lock"] as? String, "typing")
        // set: only the fields named change.
        _ = try run(runtime, ["schedule", "set", range.id.uuidString, "--intensity", "85", "--start", "20:00", "--end", "06:00"])
        let changed = try XCTUnwrap(c.ranges.program.ranges.first { $0.id == range.id })
        XCTAssertEqual(changed.startMinute, 20 * 60); XCTAssertEqual(changed.endMinute, 6 * 60); XCTAssertEqual(changed.lock, .typing)
        XCTAssertEqual(c.ranges.intensity(of: range.id), 0.85, accuracy: 0.001)
        XCTAssertEqual(try run(runtime, ["evaluate", "--at", "20:30"])["intensity"] as? Int, 85)
        assertError(.notFound) { _ = try self.run(runtime, ["schedule", "set", UUID().uuidString, "--intensity", "10"]) }
    }

    func testBraiseSetRefusesToWeakenAProtectedRangeAndNeverTouchesALockedOne() throws {
        let (runtime, c) = try braise()
        // A « Verrouillé » range in progress now (09:00–12:00).
        try c.saveRange(BlockProgramRange(weekdays: Set(1...7), startMinute: 9 * 60, endMinute: 12 * 60, lock: .locked), intensity: 0.8)
        let locked = try XCTUnwrap(c.ranges.program.ranges.last)
        for args in [["--intensity", "10"], ["--lock", "free"], ["--lock", "password"], ["--start", "11:00", "--end", "12:00"]] {
            XCTAssertThrowsError(try run(runtime, ["schedule", "set", locked.id.uuidString] + args), "\(args)") {
                XCTAssertEqual($0 as? GoalongFocusError, .locked, "\(args)")
            }
        }
        let kept = try XCTUnwrap(c.ranges.program.ranges.first { $0.id == locked.id })
        XCTAssertEqual(kept.startMinute, 9 * 60); XCTAssertEqual(kept.effectiveLock, .locked)
        XCTAssertEqual(c.ranges.intensity(of: locked.id), 0.8, accuracy: 0.001)
        XCTAssertEqual(try run(runtime, ["evaluate"])["red"] as? Bool, true)
        XCTAssertEqual(try run(runtime, ["evaluate"])["lock"] as? String, "locked")
        // A typing range later today: lowering its red needs a stop, so the command line refuses it.
        _ = try run(runtime, ["schedule", "add", "1,2,3,4,5,6,7", "21:00", "23:00", "--intensity", "70", "--lock", "typing"])
        let typing = try XCTUnwrap(c.ranges.program.ranges.last)
        if c.weakeningStop([BraiseController.RangeWrite(range: typing, intensity: 0.2)]) != nil {
            assertError(.locked) { _ = try self.run(runtime, ["schedule", "set", typing.id.uuidString, "--intensity", "20"]) }
            XCTAssertEqual(c.ranges.intensity(of: typing.id), 0.7, accuracy: 0.001)
        }
        // Raising it is never a weakening.
        _ = try run(runtime, ["schedule", "set", typing.id.uuidString, "--intensity", "90"])
        XCTAssertEqual(c.ranges.intensity(of: typing.id), 0.9, accuracy: 0.001)
    }
}
#endif
