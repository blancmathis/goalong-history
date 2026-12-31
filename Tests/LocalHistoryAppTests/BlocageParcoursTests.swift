#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// What the real use of « Blocage » found on 2026-12-30 (lot A).
@MainActor final class BlocageParcoursTests: XCTestCase {
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!; return calendar
    }
    /// Wednesday 2026-11-04, 10:00 in Paris.
    private let now = ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!

    override func setUp() async throws {
        await MainActor.run { GoalongNewInterface.currentOverride = true }
        addTeardownBlock { @MainActor in GoalongNewInterface.currentOverride = nil }
    }

    private func blocking(_ lists: [BlockList]) -> BlockingController {
        let now = now
        var document = BlockingDocument(lists: lists)
        document.passwordLock = BlockPasswordLock.make("essai-fixe", at: now)
        let value = BlockingController(document: document, clock: { now }, calendar: paris, continuous: { now.timeIntervalSince1970 }, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    /// Every day, all day: it runs whatever the time zone of the Mac that tests.
    private func list(_ name: String, _ lock: BlockLock) -> BlockList {
        BlockList(name: name, sites: [BlockSiteRule(pattern: "\(name.lowercased()).example")],
                  program: BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: lock)]))
    }
    private func thing(_ name: String, _ blocking: BlockingController) throws -> BlocageThing {
        let rules = BlockRules.current(blocking: blocking, braise: nil, now: now, calendar: paris)
        return try XCTUnwrap(BlocageThings.split(rules, lists: blocking.lists).things.first { $0.name == name })
    }

    // MARK: D10

    func testAStoppedSessionLeavesTheSheetAtOnce() throws {
        let root = URL(fileURLWithPath: "/private/tmp/goalong-parcours-a-" + UUID().uuidString), now = now
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = FocusStore(directory: root)
        var settings = FocusSettings(); settings.morningPrompt = false; settings.eveningPrompt = false; try store.saveSettings(settings)
        let focus = try ConcentrationController(store: store, clock: { now })
        try focus.startSession(intent: "Essai", mode: FocusMode(minutes: nil))
        let view = NSHostingView(rootView: BlocagesLive(blocking: nil, braise: nil, focus: focus, now: now, liveClock: false, showsError: true)
            .frame(width: 600).environment(\.goalongReduceMotion, true))
        view.frame = NSRect(x: 0, y: 0, width: 600, height: 600)
        // In a window, never visible in tests: without one, SwiftUI may keep the first drawing (hosted Mac, 2026-12-31).
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view; window.orderBack(nil)
        defer { window.close() }
        let before = BlocageAX.read(view) { $0.contains("concentration-stop") }
        XCTAssertTrue(before.contains("concentration-stop"), "\(before.sorted().prefix(60))")
        try focus.stopSession(surveillanceConfirmed: true)
        let after = BlocageAX.read(view) { !$0.contains("concentration-stop") && $0.contains("blocages-idle") }
        XCTAssertFalse(after.contains("concentration-stop"), "the same minute, the same controllers: the session must still go")
        XCTAssertTrue(after.contains("blocages-idle"), "\(after.sorted().prefix(60))")
    }

    // MARK: D11

    func testAStoppedRuleIsResumedWithoutAProofAndKeepsItsStop() throws {
        let value = blocking([list("Jeux", .typing), list("Vidéo", .free)])
        for name in ["Jeux", "Vidéo"] {
            let stop = try XCTUnwrap(BlocageStop.of(try thing(name, value), blocking: value, now: now, calendar: paris))
            XCTAssertNil(stop.submit(typed: stop.challenge(value), blocking: value))
        }
        XCTAssertTrue(value.activeBlocks.isEmpty)
        let stopped = try thing("Jeux", value).stopped(value)
        XCTAssertEqual(stopped.count, 1)
        XCTAssertNil(value.resumeStopped(stopped))
        XCTAssertEqual(value.activeBlocks.map(\.lock), [.typing], "only this rule blocks again, with its own stop")
        XCTAssertTrue(try thing("Jeux", value).stopped(value).isEmpty)
        XCTAssertEqual(try thing("Vidéo", value).stopped(value).count, 1)
        let stop = try XCTUnwrap(BlocageStop.of(try thing("Jeux", value), blocking: value, now: now, calendar: paris))
        XCTAssertNotNil(stop.submit(typed: "", blocking: value), "the text is asked again")
        XCTAssertNil(value.resumeStopped(stopped), "nothing left to resume")
    }

    func testTheRowOfAStoppedRuleOffersToResume() throws {
        let value = blocking([list("Jeux", .free)])
        func page() -> Set<String> { BlocageAX.read(BlocagePageNew(blocking: value, braise: nil, focus: nil, now: now), width: 1_000) }
        XCTAssertFalse(page().contains("blocages-resume-0"))
        XCTAssertNil(try XCTUnwrap(BlocageStop.of(try thing("Jeux", value), blocking: value, now: now, calendar: paris)).submit(blocking: value))
        let stopped = page()
        XCTAssertTrue(stopped.contains("blocages-resume-0")); XCTAssertTrue(stopped.contains("Reprendre le blocage de Jeux"))
        XCTAssertFalse(stopped.contains("blocages-stop-0"))
    }

    // MARK: D29

    func testARuleThatOnlyWatchesOffersNoListToBlock() throws {
        let range = JevSurveillanceRange(weekdays: Set(1...7), startMinute: 600, endMinute: 720, lock: .free, settings: JevInterventionSettings())
        let rule = try XCTUnwrap(BlockRules.rules(.init(jev: [range], now: now, calendar: paris)).first)
        var draft = BlockRuleDraft(rule)
        XCTAssertEqual(BlockRuleEditor.wordsWithoutList(rule, draft: draft), "Surveiller")
        XCTAssertNil(BlockRuleEditor.wordsWithoutList(nil, draft: draft), "a new rule keeps the usual sentence")
        draft.surveillance = nil
        XCTAssertNil(BlockRuleEditor.wordsWithoutList(rule, draft: draft), "nothing left: a list can be chosen")
        let sheet = BlocageAX.read(BlockRuleEditor(subject: .rule(rule), blocking: blocking([list("Jeux", .free)]), braise: nil, focus: nil, now: now,
                                                   sessionDraft: FocusComposerDraft(), onClose: {}), width: BlockRuleEditor.sheetWidth)
        XCTAssertTrue(sheet.contains("block-rule-no-list")); XCTAssertTrue(sheet.contains("block-rule-when"))
        for id in ["block-rule-action", "block-rule-lists"] { XCTAssertFalse(sheet.contains(id), id) }
    }

    // MARK: D30, D31, D32

    func testTheDaysAreSpaced() {
        let chips = NSHostingView(rootView: BlocageDayChips(days: .constant([1, 2, 3])))
        XCTAssertGreaterThanOrEqual(chips.fittingSize.width, 7 * 28 + 6 * 4)
    }

    func testAStrictRuleInProgressSaysWhatCanChange() throws {
        let value = blocking([list("Jeux", .typing)])
        var next = try XCTUnwrap(value.lists.first)
        next.program.ranges[0].endMinute = 1_200
        XCTAssertEqual(value.editCheck(next), .refused("Tant que cette règle protégée est en cours, on peut ajouter des heures, pas en retirer."))
    }

    func testAnEndKeepsItsMinuteWhenTheClocksDifferALittle() {
        let end = now.addingTimeInterval(8 * 3_600)
        for drift in [0.001, 0.4, 1.5] {
            let early = end.addingTimeInterval(-drift)
            XCTAssertEqual(BlockingFormat.endTime(early), BlockingFormat.endTime(end))
            XCTAssertEqual(BlockingFormat.until(early, now: now, calendar: paris), BlockingFormat.until(end, now: now, calendar: paris))
        }
        XCTAssertNotEqual(BlockingFormat.endTime(end.addingTimeInterval(-30)), BlockingFormat.endTime(end), "a real end keeps its own minute")
    }

    // MARK: The access

    func testThePageSaysWhenTheAccessIsMissing() {
        let sites = [list("Jeux", .free)], apps = [BlockList(name: "Apps", apps: [BlockAppRule(bundleIdentifier: "fixture.app", name: "App")])]
        XCTAssertNotNil(BlocagePageNew.accessText(available: false, lists: sites))
        XCTAssertNil(BlocagePageNew.accessText(available: true, lists: sites))
        XCTAssertNil(BlocagePageNew.accessText(available: false, lists: apps), "an app is blocked without this access")
    }
}
#endif
