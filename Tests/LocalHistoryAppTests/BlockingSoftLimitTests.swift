#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-060 L3: soft limit on quota lists (warning, one daily grace, grace-only sites). Disposable controllers, fake
/// backend: never the installed app, never a window.
@MainActor final class BlockingSoftLimitTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let start = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")!
    private func page(_ at: Date, _ url: String = "video.example/watch") -> BlockingObservation {
        BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 42000, windowFrame: nil, isBrowser: true, url: url,
                            privateWindow: false, at: at)
    }
    private func list(soft: BlockSoftLimit?, quota: Int? = 10) -> BlockList {
        var value = BlockList(name: "Vidéo", sites: [.init(pattern: "video.example"), .init(pattern: "news.example")], quotaMinutesPerDay: quota)
        value.softLimit = soft
        return value
    }
    private func controller(_ list: BlockList, used: Double, now: @escaping () -> Date, backend: SoftBackend? = nil) -> BlockingController {
        let usage = BlockDayUsage(day: BlockingController.dayKey(now(), calendar: calendar), quotaSecondsUsed: [list.id: used])
        let c = BlockingController(document: .init(lists: [list], usage: usage), clock: now, backend: backend, calendar: calendar,
                                   continuous: { now().timeIntervalSince1970 }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in c.shutdown() }
        c.start(listIDs: [list.id], until: now().addingTimeInterval(8 * 3600), lock: .free)
        return c
    }
    private func blocked(_ c: BlockingController, _ target: BlockingObservation) -> Bool {
        let decision = c.decide(target, blocks: c.activeBlocks, usage: c.usage(at: target.at), freeze: nil,
                                unreadableSince: nil, titleUnreadableSince: nil)
        if case .act = decision.outcome { return true }
        return false
    }

    func testDecodeIsTolerantAndValidationBoundsEveryField() throws {
        let decoded = try JSONDecoder().decode(BlockSoftLimit.self, from: Data(#"{"graceMinutes":5,"future":1}"#.utf8))
        XCTAssertEqual(decoded, BlockSoftLimit(graceMinutes: 5))
        let old = try JSONDecoder().decode(BlockList.self, from: JSONEncoder().encode(BlockList(name: "A", quotaMinutesPerDay: 5)))
        XCTAssertNil(old.softLimit)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(BlockSoftLimit(warnMinutes: 3)), as: UTF8.self).contains("graceSites"))
        XCTAssertTrue(BlockSoftLimit(warnMinutes: 1, graceMinutes: 30, graceSites: [.init(pattern: "a.example")]).valid)
        XCTAssertFalse(BlockSoftLimit(warnMinutes: 0).valid)
        XCTAssertFalse(BlockSoftLimit(graceMinutes: 31).valid)
        XCTAssertFalse(BlockSoftLimit(graceSites: [.init(pattern: "a.example")]).valid, "sites need a grace")
        XCTAssertFalse(BlockingRules.validate(BlockingDocument(lists: [list(soft: .init(warnMinutes: 5), quota: nil)])))
        XCTAssertTrue(BlockingRules.validate(BlockingDocument(lists: [list(soft: .init(warnMinutes: 5))])))
    }

    func testUnderLockOnlyHarderGraceChangesPassAndWarningIsFree() {
        let now = start
        var locked = list(soft: .init(warnMinutes: 5, graceMinutes: 10, graceSites: [.init(pattern: "video.example"), .init(pattern: "news.example")]))
        locked.program.lockedUntil = now.addingTimeInterval(3600)
        let c = controller(locked, used: 0, now: { now })
        func attempt(_ soft: BlockSoftLimit?) -> String? { var next = locked; next.softLimit = soft; return c.save(next) }
        XCTAssertNotNil(attempt(.init(warnMinutes: 5, graceMinutes: 15, graceSites: locked.softLimit!.graceSites)))
        XCTAssertNotNil(attempt(.init(warnMinutes: 5, graceMinutes: 10)), "emptying grace sites = everything allowed")
        XCTAssertNotNil(attempt(.init(warnMinutes: 5, graceMinutes: 10, graceSites: [.init(pattern: "video.example"), .init(pattern: "other.example")])))
        XCTAssertNil(attempt(.init(warnMinutes: 20, graceMinutes: 10, graceSites: locked.softLimit!.graceSites)), "warning is free")
        XCTAssertNil(attempt(.init(warnMinutes: 20, graceMinutes: 5, graceSites: [.init(pattern: "video.example")])))
        XCTAssertNil(attempt(.init(warnMinutes: 20)))
        locked = c.lists[0]
        XCTAssertNotNil(attempt(.init(warnMinutes: 20, graceMinutes: 1)), "adding a grace under lock")
    }

    func testWarningShowsOnceADayAboveZeroOnly() {
        var now = start; let early = SoftBackend(), backend = SoftBackend(), spent = SoftBackend()
        controller(list(soft: .init(warnMinutes: 5)), used: 4 * 60, now: { now }, backend: early).observe(page(now))
        XCTAssertTrue(early.warnings.isEmpty, "6 min left > 5")
        controller(list(soft: .init(warnMinutes: 5)), used: 600, now: { now }, backend: spent).observe(page(now))
        XCTAssertTrue(spent.warnings.isEmpty, "nothing left: no warning")
        let c = controller(list(soft: .init(warnMinutes: 5)), used: 6 * 60, now: { now }, backend: backend)
        c.observe(page(now))
        XCTAssertEqual(backend.warnings.map(\.minutes), [4])
        XCTAssertEqual(backend.warnings.first?.name, "Vidéo")
        XCTAssertEqual(c.usage(at: now).softWarned, [c.lists[0].id])
        now = now.addingTimeInterval(60); c.observe(page(now, "news.example/a"))
        XCTAssertEqual(backend.warnings.count, 1, "once per day per list")
        XCTAssertEqual(BlockingSoftLimitNotice.line(listName: "Vidéo", minutesLeft: 1), "« Vidéo » : plus que 1 minute aujourd’hui.")
        XCTAssertEqual(BlockingSoftLimitNotice.line(listName: "Vidéo", minutesLeft: 4), "« Vidéo » : plus que 4 minutes aujourd’hui.")
    }

    func testGraceIsOfferedOnceQuotaIsUsedTakenOnceAndEnds() {
        var now = start; let backend = SoftBackend()
        let early = controller(list(soft: .init(graceMinutes: 5)), used: 9 * 60, now: { now })
        XCTAssertNil(early.graceOffer(listID: early.lists[0].id), "quota not used yet")
        XCTAssertFalse(early.startGrace(listID: early.lists[0].id))
        let c = controller(list(soft: .init(graceMinutes: 5)), used: 10 * 60, now: { now }, backend: backend)
        let id = c.lists[0].id
        XCTAssertTrue(blocked(c, page(now)))
        c.observe(page(now))
        XCTAssertEqual(backend.lastPresentation?.graceMinutes, 5)
        XCTAssertEqual(BlockedSiteVeil.graceButton(5), "Finir en cours (+5 min)")
        backend.onGrace?()
        XCTAssertTrue(c.graceUsedToday(listID: id))
        XCTAssertNotNil(c.graceRunningEnd(listID: id))
        XCTAssertFalse(blocked(c, page(now)))
        XCTAssertFalse(c.startGrace(listID: id), "once per day")
        now = now.addingTimeInterval(5 * 60 - 1); XCTAssertFalse(blocked(c, page(now)))
        now = now.addingTimeInterval(1); XCTAssertTrue(blocked(c, page(now)), "the block returns at the end")
        XCTAssertNil(c.graceOffer(listID: id))
        c.observe(page(now)); XCTAssertNil(backend.lastPresentation?.graceMinutes)
    }

    func testGraceSitesAllowOnlyMatchingAddresses() {
        let now = start
        let c = controller(list(soft: .init(graceMinutes: 10, graceSites: [.init(pattern: "video.example")])), used: 600, now: { now })
        XCTAssertTrue(c.startGrace(listID: c.lists[0].id))
        XCTAssertFalse(blocked(c, page(now, "video.example/watch")))
        XCTAssertTrue(blocked(c, page(now, "news.example/a")), "the rest of the list stays blocked")
    }

    func testGraceIsPersistedPerDayAndResetsTheNextDay() throws {
        var now = start
        let root = URL(fileURLWithPath: "/private/tmp/blocking-soft-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = BlockingStore(directory: root), value = list(soft: .init(graceMinutes: 5))
        _ = try store.save(BlockingDocument(lists: [value], usage: BlockDayUsage(day: BlockingController.dayKey(now, calendar: calendar),
                                                                                  quotaSecondsUsed: [value.id: 600])), now: now)
        let c = BlockingController(clock: { now }, store: store, calendar: calendar, continuous: { now.timeIntervalSince1970 }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in c.shutdown() }
        c.start(listIDs: [value.id], until: now.addingTimeInterval(30 * 3600), lock: .free)
        XCTAssertTrue(c.startGrace(listID: value.id))
        XCTAssertNotNil(try store.load().usage?.graceStarts?[value.id])
        now = now.addingTimeInterval(24 * 3600); c.refresh()
        XCTAssertFalse(c.graceUsedToday(listID: value.id))
    }

    func testEvaluateShowsTheGraceAndAgreesWithEnforce() throws {
        let now = start
        let c = controller(list(soft: .init(warnMinutes: 3, graceMinutes: 5)), used: 600, now: { now })
        func evaluate() throws -> [String: Any] {
            let data = try GoalongBlockingEvaluation.handle(GoalongFocusCLI.parse(command: "blocking",
                arguments: ["evaluate", "--bundle", "com.apple.Safari", "--url", "https://video.example/watch"]), controller: c, frontmost: { nil })
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let before = try evaluate()
        XCTAssertNotEqual(before["verdict"] as? String, "allow")
        let grace = try XCTUnwrap((before["quota"] as? [String: Any])?["grace"] as? [String: Any])
        XCTAssertEqual(grace["available"] as? Bool, true); XCTAssertEqual(grace["usedToday"] as? Bool, false)
        XCTAssertTrue(c.startGrace(listID: c.lists[0].id))
        let during = try evaluate()
        XCTAssertEqual(during["verdict"] as? String, "allow")
        XCTAssertEqual((during["reason"] as? [String: Any])?["code"] as? String, "grace")
        let running = try XCTUnwrap((during["quota"] as? [String: Any])?["grace"] as? [String: Any])
        XCTAssertEqual(running["running"] as? Bool, true); XCTAssertNotNil(running["end"])
    }

    func testCLIValidatesSoftLimit() throws {
        func input(_ soft: Any) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["list": ["id": UUID().uuidString, "name": "Vidéo", "mode": "block", "sites": [["pattern": "video.example"]],
                                                        "apps": [], "program": ["ranges": []], "quotaMinutesPerDay": 10, "softLimit": soft] as [String: Any]])
        }
        XCTAssertNoThrow(try GoalongFocusCLI.validateBlockListInput(input(["warnMinutes": 5, "graceMinutes": 10, "graceSites": [["pattern": "video.example"]]])))
        XCTAssertThrowsError(try GoalongFocusCLI.validateBlockListInput(input(["graceMinutes": 31])))
        XCTAssertThrowsError(try GoalongFocusCLI.validateBlockListInput(input(["other": 1])))
        XCTAssertThrowsError(try GoalongFocusCLI.validateBlockListInput(input(["graceSites": [["host": "x"]]])))
    }
}

@MainActor private final class SoftBackend: BlockingEnforcementBackend {
    var accessibilityAvailable = true, canLockScreen = false
    var browsers: [BlockingBrowserSupport] = []
    var appStillBlocked: ((BlockingObservation) -> Bool)?
    var onBlockPresented: ((BlockingObservation, UUID) -> BlockingListFeedback?)?
    var warnings: [(name: String, minutes: Int)] = []
    var lastPresentation: BlockingVeilPresentation?
    var onGrace: (() -> Void)?
    func observeBrowser(_ target: BlockingObservation) {}
    func updateProtection(locked: Bool) -> BlockingProtectionState { .init() }
    func blockApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) {}
    func blockSlowDownApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) {}
    func blockSite(_ target: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void) {
        lastPresentation = presentation
    }
    func blockSite(_ target: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void, onGrace: @escaping () -> Void) {
        lastPresentation = presentation; self.onGrace = onGrace
    }
    func softLimitWarning(_ target: BlockingObservation, listName: String, minutesLeft: Int) { warnings.append((listName, minutesLeft)) }
    func clearSite() {}
    func updateFreeze(_ freeze: BlockFreeze?) {}
    func returnToShield() {}
    func shutdown() {}
}
#endif
