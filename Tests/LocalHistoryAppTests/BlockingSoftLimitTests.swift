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

    /// T-portage N1: what `block-list get` gives for « Prévenir avant » can be put back.
    func testCLIAcceptsTheWarningOfARange() throws {
        func input(_ warn: Any) throws -> Data {
            let range: [String: Any] = ["id": UUID().uuidString, "weekdays": [1, 2], "startMinute": 540, "endMinute": 720, "warnMinutes": warn]
            return try JSONSerialization.data(withJSONObject: ["list": ["id": UUID().uuidString, "name": "Vidéo", "mode": "block", "sites": [["pattern": "video.example"]],
                                                                        "apps": [], "program": ["ranges": [range]]] as [String: Any]])
        }
        for warn in [15, 30, 60] { XCTAssertNoThrow(try GoalongFocusCLI.validateBlockListInput(input(warn))) }
        XCTAssertNoThrow(try GoalongFocusCLI.validateBlockListInput(input(NSNull())))
        XCTAssertThrowsError(try GoalongFocusCLI.validateBlockListInput(input(7)))
        XCTAssertThrowsError(try GoalongFocusCLI.validateBlockListInput(input("30")))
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

/// r59: a quota list counts this Mac plus the imported devices of the same day. Only stricter, never looser.
@MainActor final class BlockingSharedQuotaTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let start = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")!
    private func page(_ at: Date) -> BlockingObservation {
        BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 42000, windowFrame: nil, isBrowser: true, url: "video.example/watch",
                            privateWindow: false, at: at)
    }
    private func pixel(_ day: String, _ list: UUID, _ seconds: Double) throws -> GoalongDeviceUsageDay {
        let json = """
        {"schema":1,"device":{"id":"pixel-11","name":"Pixel 11","platform":"android"},
         "days":[{"day":"\(day)","screenOnSeconds":\(seconds),"listUsage":[{"listId":"\(list.uuidString)","seconds":\(seconds)}]}]}
        """
        return try XCTUnwrap(GoalongDeviceUsageFile.parse(Data(json.utf8)).days.first)
    }
    private func controller(soft: BlockSoftLimit? = nil, mac: Double, backend: SoftBackend? = nil) -> BlockingController {
        var list = BlockList(name: "Vidéo", sites: [.init(pattern: "video.example")], quotaMinutesPerDay: 10)
        list.softLimit = soft
        let now = start
        let usage = BlockDayUsage(day: BlockingController.dayKey(now, calendar: calendar), quotaSecondsUsed: [list.id: mac])
        let c = BlockingController(document: .init(lists: [list], usage: usage), clock: { now }, backend: backend, calendar: calendar,
                                   continuous: { now.timeIntervalSince1970 }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in c.shutdown() }
        c.start(listIDs: [list.id], until: now.addingTimeInterval(8 * 3600), lock: .free)
        return c
    }
    private func blocked(_ c: BlockingController) -> Bool {
        let target = page(start)
        let decision = c.decide(target, blocks: c.activeBlocks, usage: c.usage(at: target.at), freeze: nil,
                                unreadableSince: nil, titleUnreadableSince: nil)
        if case .act = decision.outcome { return true }
        return false
    }

    func testQuotaCountsTheOtherDevicesOfTheDay() throws {
        let c = controller(mac: 4 * 60), id = c.lists[0].id
        XCTAssertFalse(blocked(c), "4 min of 10 on this Mac alone")
        let day = c.todayUsage().day
        let phone = try pixel(day, id, 6 * 60)
        c.deviceUsageReader = { $0 == day ? [phone] : [] }
        c.refreshOtherDevices()
        XCTAssertEqual(BlockingRules.quotaSecondsUsedTotal(id, usage: c.todayUsage()), 600)
        XCTAssertTrue(blocked(c), "4 min Mac + 6 min Pixel = the 10 min quota")
        XCTAssertEqual(c.otherDeviceShares[id]?.map(\.deviceID), ["pixel-11"])
        let split = try XCTUnwrap(c.quotaSplitLine(listID: id))
        XCTAssertTrue(split.hasPrefix("Ce Mac 4"), split); XCTAssertTrue(split.contains("Pixel 11 6"), split)
        XCTAssertEqual(c.activeBlocks.first?.quotaSecondsLeft[id] ?? 1, 0, accuracy: 0.5)
    }

    func testASmallerOrMissingImportNeverGivesTimeBack() throws {
        let c = controller(mac: 0), id = c.lists[0].id, day = c.todayUsage().day
        var phone = [try pixel(day, id, 10 * 60)]
        c.deviceUsageReader = { _ in phone }
        c.refreshOtherDevices(); XCTAssertTrue(blocked(c))
        phone = [try pixel(day, id, 60)]; c.refreshOtherDevices()
        XCTAssertEqual(c.todayUsage().otherDevicesSeconds?[id], 600, "re-import of a smaller day: kept at the highest")
        XCTAssertTrue(blocked(c))
        phone = []; c.refreshOtherDevices()
        XCTAssertTrue(blocked(c), "file removed: still counted today")
        phone = [try pixel(day, id, 25 * 3600)]; c.refreshOtherDevices()
        XCTAssertEqual(c.todayUsage().otherDevicesSeconds?[id], BlockingRules.otherDevicesSecondsCap, "bounded so the file stays valid")
        XCTAssertTrue(BlockingRules.validPlusUsage(c.todayUsage()))
        var bad = c.todayUsage(); bad.otherDevicesSeconds = [id: -1]
        XCTAssertFalse(BlockingRules.validPlusUsage(bad))
        bad.otherDevicesSeconds = [id: .infinity]; XCTAssertFalse(BlockingRules.validPlusUsage(bad))
        let other = try pixel("2026-11-24", id, 600)
        let next = controller(mac: 0); next.deviceUsageReader = { $0 == "2026-11-24" ? [other] : [] }; next.refreshOtherDevices()
        XCTAssertFalse(blocked(next), "another day's use never counts today")
    }

    func testWarningAndGraceUseTheTotal() throws {
        let backend = SoftBackend()
        let c = controller(soft: .init(warnMinutes: 5), mac: 3 * 60, backend: backend), id = c.lists[0].id
        let phone = try pixel(c.todayUsage().day, id, 3 * 60)
        c.deviceUsageReader = { _ in [phone] }; c.refreshOtherDevices()
        c.observe(page(start))
        XCTAssertEqual(backend.warnings.map(\.minutes), [4], "3 min Mac + 3 min Pixel: 4 min left of 10")
        let g = controller(soft: .init(graceMinutes: 5), mac: 5 * 60), gid = g.lists[0].id
        XCTAssertNil(g.graceOffer(listID: gid))
        let half = try pixel(g.todayUsage().day, gid, 5 * 60)
        g.deviceUsageReader = { _ in [half] }; g.refreshOtherDevices()
        XCTAssertEqual(g.graceOffer(listID: gid), 5, "the grace opens once the total is used")
        XCTAssertTrue(g.startGrace(listID: gid)); XCTAssertFalse(blocked(g))
    }

    func testQuotaUsageCommandGivesThePerDeviceSplit() throws {
        let c = controller(mac: 4 * 60), id = c.lists[0].id, day = c.todayUsage().day
        let phone = try pixel(day, id, 6 * 60)
        c.deviceUsageReader = { $0 == day ? [phone] : [] }
        let request = try GoalongFocusCLI.parse(command: "blocking", arguments: ["quota-usage", "--json"])
        XCTAssertEqual(try request.validated(), request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: GoalongBlockingEvaluation.handle(request, controller: c)) as? [String: Any])
        XCTAssertEqual(object["day"] as? String, day)
        let list = try XCTUnwrap((object["lists"] as? [[String: Any]])?.first)
        XCTAssertEqual(list["listId"] as? String, id.uuidString)
        XCTAssertEqual(list["quotaMinutes"] as? Int, 10)
        XCTAssertEqual(list["usedSecondsByDevice"] as? [String: Int], ["mac": 240, "pixel-11": 360])
        XCTAssertEqual(list["usedSecondsTotal"] as? Int, 600)
        XCTAssertEqual(list["countedSecondsTotal"] as? Int, 600)
        let past = try GoalongFocusCLI.parse(command: "blocking", arguments: ["quota-usage", "--day", "2026-11-24", "--json"])
        let old = try XCTUnwrap(JSONSerialization.jsonObject(with: GoalongBlockingEvaluation.handle(past, controller: c)) as? [String: Any])
        XCTAssertEqual(((old["lists"] as? [[String: Any]])?.first?["usedSecondsByDevice"] as? [String: Int]), ["mac": 0])
        XCTAssertThrowsError(try GoalongFocusCLI.parse(command: "blocking", arguments: ["quota-usage", "--day", "hier"]))
        XCTAssertThrowsError(try GoalongFocusCLI.parse(command: "blocking", arguments: ["quota-usage", "--json", "--json"]))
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
