#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp

/// T-060 B: a quiet banner about 5 min before a block starts, only for the app or site in front that it would block.
/// Disposable controllers, fake backend: never the installed app, never a window.
@MainActor final class BlockingUpcomingWarningTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    /// A Wednesday (ISO weekday 3), 10:00 UTC.
    private let start = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")!
    private func page(_ at: Date, _ url: String = "chess.example/game", activation: Bool = false) -> BlockingObservation {
        var value = BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 42000, windowFrame: nil, isBrowser: true, url: url,
                                        privateWindow: false, at: at)
        value.isActivation = activation
        return value
    }
    private func list(range: (Int, Int)?, lock: BlockLock? = .locked, quota: Int? = nil) -> BlockList {
        var value = BlockList(name: "Travail — distractions", sites: [.init(pattern: "chess.example")], quotaMinutesPerDay: quota)
        if let range { value.program.ranges = [BlockProgramRange(weekdays: [3], startMinute: range.0, endMinute: range.1, lock: lock)] }
        return value
    }
    private func controller(_ list: BlockList, now: @escaping () -> Date, backend: UpcomingBackend) -> BlockingController {
        let c = BlockingController(document: .init(lists: [list]), clock: now, backend: backend, calendar: calendar,
                                   continuous: { now().timeIntervalSince1970 }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in c.shutdown() }
        return c
    }

    func testWarnsOnceAboutFiveMinutesBeforeAProgramRangeForEveryLock() {
        for lock in [BlockLock.free, .typing, .password, .locked] {
            var now = start; let backend = UpcomingBackend()
            let c = controller(list(range: (10 * 60 + 10, 11 * 60), lock: lock), now: { now }, backend: backend)
            c.observe(page(now, activation: true))
            XCTAssertTrue(backend.warnings.isEmpty, "10 min ahead: too early (\(lock))")
            now = now.addingTimeInterval(5 * 60 + 1); c.observe(page(now, activation: true))
            XCTAssertEqual(backend.warnings.map(\.name), ["Travail — distractions"], "\(lock)")
            XCTAssertEqual(backend.warnings.first?.minutes, 5)
            XCTAssertEqual(backend.warnings.first.map { BlockingFormat.time($0.start) }, BlockingFormat.time(start.addingTimeInterval(10 * 60)))
            now = now.addingTimeInterval(30); c.observe(page(now, activation: true))
            now = now.addingTimeInterval(30); c.observe(page(now, "chess.example/other", activation: true))
            XCTAssertEqual(backend.warnings.count, 1, "once per block (\(lock))")
            now = now.addingTimeInterval(5 * 60); c.observe(page(now, activation: true))
            XCTAssertEqual(backend.warnings.count, 1, "no warning once the block runs (\(lock))")
        }
    }

    func testWarnsBeforeAScheduledSession() {
        let now = start; let backend = UpcomingBackend()
        let c = controller(list(range: nil), now: { now }, backend: backend)
        XCTAssertNotNil(c.schedule(listIDs: [c.lists[0].id], start: now.addingTimeInterval(3 * 60), end: now.addingTimeInterval(3600), lock: .free))
        c.observe(page(now, activation: true))
        XCTAssertEqual(backend.warnings.map(\.minutes), [3])
    }

    func testNoWarningForWhatTheBlockWouldNotBlock() {
        let now = start
        let other = UpcomingBackend()
        controller(list(range: (10 * 60 + 4, 11 * 60)), now: { now }, backend: other).observe(page(now, "docs.example/a", activation: true))
        XCTAssertTrue(other.warnings.isEmpty, "the site in front is not in the list")
        let quota = UpcomingBackend()
        controller(list(range: (10 * 60 + 4, 11 * 60), quota: 30), now: { now }, backend: quota).observe(page(now, activation: true))
        XCTAssertTrue(quota.warnings.isEmpty, "quota time left: the range does not block yet")
        let background = UpcomingBackend()
        var hidden = page(now, activation: true); hidden.isForeground = false
        controller(list(range: (10 * 60 + 4, 11 * 60)), now: { now }, backend: background).observe(hidden)
        XCTAssertTrue(background.warnings.isEmpty, "only the app or site in front")
        let running = UpcomingBackend()
        let c = controller(list(range: (10 * 60 + 4, 11 * 60)), now: { now }, backend: running)
        c.start(listIDs: [c.lists[0].id], until: now.addingTimeInterval(120), lock: .free)
        c.observe(page(now, activation: true))
        XCTAssertTrue(running.warnings.isEmpty, "already blocked now: no warning")
    }

    func testNoticeText() {
        XCTAssertEqual(BlockingUpcomingNotice.title(minutes: 1), "Blocage dans 1 minute")
        XCTAssertEqual(BlockingUpcomingNotice.title(minutes: 5), "Blocage dans 5 minutes")
        XCTAssertEqual(BlockingUpcomingNotice.line(listName: "Travail", start: start),
                       "« Travail » bloque cette app ou ce site à \(BlockingFormat.time(start)).")
    }
}

@MainActor private final class UpcomingBackend: BlockingEnforcementBackend {
    var accessibilityAvailable = true, canLockScreen = false
    var browsers: [BlockingBrowserSupport] = []
    var appStillBlocked: ((BlockingObservation) -> Bool)?
    var onBlockPresented: ((BlockingObservation, UUID) -> BlockingListFeedback?)?
    var warnings: [(name: String, start: Date, minutes: Int)] = []
    func observeBrowser(_ target: BlockingObservation) {}
    func updateProtection(locked: Bool) -> BlockingProtectionState { .init() }
    func blockApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) {}
    func blockSlowDownApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) {}
    func blockSite(_ target: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void) {}
    func softLimitWarning(_ target: BlockingObservation, listName: String, minutesLeft: Int) {}
    func upcomingBlockWarning(_ target: BlockingObservation, listName: String, start: Date, minutes: Int) {
        warnings.append((listName, start, minutes))
    }
    func clearSite() {}
    func updateFreeze(_ freeze: BlockFreeze?) {}
    func returnToShield() {}
    func shutdown() {}
}
#endif
