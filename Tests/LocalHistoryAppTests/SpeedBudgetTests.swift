#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage V1. The page « Blocage » held a core for minutes: each update compared every site with every other, for
/// each card. These budgets count computations, not milliseconds, with data the size of a real member's: 11 lists,
/// 100 sites. The former code is kept here to prove the same answers; its time is printed (« V1-MESURE »).
@MainActor final class SpeedBudgetTests: XCTestCase {
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!; return calendar
    }
    /// Wednesday 2026-11-04, 10:00 in Paris.
    private let start = ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!

    private func lists(_ name: String = #function) -> [BlockList] {
        (0..<11).map { index in
            let ranges = [BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .password),
                          BlockProgramRange(weekdays: Set(1...5), startMinute: 1_260, endMinute: 420, lock: .password)]
            // The name of the test in the sites: nothing is already known from another test.
            let sites = (0..<100).map { site in
                site % 10 == 9 ? "m.\(name.prefix(20).filter(\.isLetter).lowercased())\(index)-\(site - 1).example" : "\(name.prefix(20).filter(\.isLetter).lowercased())\(index)-\(site).example"
            }
            return BlockList(name: "Liste \(index)", sites: sites.map { BlockSiteRule(pattern: $0) },
                             program: BlockProgram(ranges: Array(ranges.prefix(1 + index % 2))), quotaMinutesPerDay: index == 0 ? 600 : nil)
        }
    }
    private func milliseconds(_ work: () -> Void) -> Double {
        let from = ProcessInfo.processInfo.systemUptime; work(); return (ProcessInfo.processInfo.systemUptime - from) * 1_000
    }
    private func report(_ text: String) { print("V1-MESURE " + text) }

    // MARK: The former code

    private static func formerMatches(_ pattern: String, url: String) -> Bool {
        guard let normalized = BlockingRules.normalize(url), let pattern = BlockingRules.normalize(pattern) else { return false }
        let candidate = normalized.split(separator: "/", maxSplits: 1).map(String.init)
        let expected = pattern.split(separator: "/", maxSplits: 1).map(String.init)
        let exactAuthority = candidate[0].contains(":") || expected[0].contains(":")
        guard candidate[0] == expected[0] || (!exactAuthority && candidate[0].hasSuffix("." + expected[0])) else { return false }
        guard expected.count == 2 else { return true }
        guard candidate.count == 2 else { return false }
        return candidate[1] == expected[1] || candidate[1].hasPrefix(expected[1] + "/")
    }
    private static func formerReduced(_ sites: [BlockSiteRule]) -> Set<String> {
        let all = Set(sites.map(\.pattern))
        return all.filter { one in !all.contains { $0 != one && formerMatches($0, url: one) } }
    }

    // MARK: Same answers

    private let addresses = ["youtube.com", "www.youtube.com", "www.www.youtube.com", "m.youtube.com", "a.m.youtube.com", "notyoutube.com",
        "youtube.com/shorts", "youtube.com/shorts/", "youtube.com/shorts/abc", "youtube.com/shortsabc", "m.youtube.com/shorts/x", "YouTube.com/Shorts",
        "https://youtube.com/shorts?x=1", "youtube.com.", "com", "example.co.uk", "co.uk", "news.example.co.uk/a/b", "localhost:3000", "localhost:3001",
        "localhost:3000/app", "localhost", "127.0.0.1:3000", "[::1]:3000/app", "192.168.1.4", "ftp://youtube.com", "", "  ", "two words", "-bad.com", "youtube.com:8080",
        "youtube.com//x", "/youtube.com"]

    func testEveryRuleMatchesTheSameAddressesAsBefore() {
        for pattern in addresses {
            for url in addresses {
                XCTAssertEqual(BlockingRules.matches(BlockSiteRule(pattern: pattern), url: url), Self.formerMatches(pattern, url: url), "\(pattern) → \(url)")
            }
        }
        // The verdict of a whole list reads the address once: same answer as rule by rule.
        for url in addresses {
            let list = BlockList(name: "A", sites: ["m.youtube.com", "youtube.com/shorts", "localhost:3000", "co.uk"].map { BlockSiteRule(pattern: $0) },
                                 program: BlockProgram(ranges: []))
            let target = BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 1, windowFrame: .zero, isBrowser: true, url: url, privateWindow: false, at: start)
            let expected = BlockingRules.normalize(url).map { url in list.sites.contains { Self.formerMatches($0.pattern, url: url) } } ?? false
            XCTAssertEqual(BlockingRules.wouldBlock(target, list: list), expected, url)
        }
    }

    func testCoveredSitesAreTheSameAsBefore() {
        var seed: UInt64 = 7
        func next(_ count: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int(seed >> 33) % count }
        for _ in 0..<150 {
            let sites = (0..<(1 + next(12))).map { _ in BlockSiteRule(pattern: addresses[next(addresses.count)]) }
            XCTAssertEqual(BlocageThings.Target.reduced(sites), Self.formerReduced(sites), sites.map(\.pattern).joined(separator: " "))
        }
        XCTAssertEqual(BlocageThings.Target.reduced(addresses.map { BlockSiteRule(pattern: $0) }), Self.formerReduced(addresses.map { BlockSiteRule(pattern: $0) }))
    }

    func testKnownWindowsAreTheOnesOfTheMoment() {
        // The two clock changes, midnight, two zones, both ends of a repeated hour.
        let moments = ["2026-03-28T22:59:00Z", "2026-03-28T23:01:00Z", "2026-03-29T12:00:00Z", "2026-10-24T21:00:00Z", "2026-10-25T00:30:00Z", "2026-10-25T23:30:00Z", "2026-12-28T08:00:00Z"]
            .map { ISO8601DateFormatter().date(from: $0)! }
        let ranges = [(0, 1_440), (150, 170), (1_260, 420), (540, 150)]
        let known = BlockProgram(ranges: ranges.map { BlockProgramRange(weekdays: Set([1, 3, 6, 7]), startMinute: $0.0, endMinute: $0.1) })
        for zone in ["Europe/Paris", "America/New_York"] {
            var calendar = paris; calendar.timeZone = TimeZone(identifier: zone)!
            for policy in [Calendar.RepeatedTimePolicy.first, .last] {
                for moment in moments + moments.reversed() {
                    // New range ids: computed for this very call.
                    let fresh = BlockProgram(ranges: known.ranges.map { BlockProgramRange(weekdays: $0.weekdays, startMinute: $0.startMinute, endMinute: $0.endMinute) })
                    let a = BlockingSchedule.windows(of: known, at: moment, calendar: calendar, endPolicy: policy)
                    let b = BlockingSchedule.windows(of: fresh, at: moment, calendar: calendar, endPolicy: policy)
                    XCTAssertFalse(a.isEmpty)
                    XCTAssertEqual(a.map { [$0.start, $0.end] }, b.map { [$0.start, $0.end] }, "\(zone) \(moment)")
                }
            }
        }
        // A changed hour is another program, at once.
        var changed = known; changed.ranges[0].endMinute = 600
        XCTAssertNotEqual(BlockingSchedule.windows(of: changed, at: moments[6], calendar: paris).map(\.end),
                          BlockingSchedule.windows(of: known, at: moments[6], calendar: paris).map(\.end))
    }

    // MARK: Budgets

    /// The page redrawn 30 times, as when a daily limit counts: nothing is computed again.
    func testBlocagePageComputesOncePerChangeOfTheLists() throws {
        let now = start, lists = self.lists()
        var document = BlockingDocument(lists: lists)
        document.passwordLock = BlockPasswordLock.make("essai-fixe", at: now)
        document.usage = BlockDayUsage(day: BlockingController.dayKey(now))
        let blocking = BlockingController(document: document, clock: { now }, calendar: paris, continuous: { now.timeIntervalSince1970 }, runningApps: { [] })
        defer { blocking.shutdown() }
        let window = GalleryWindow(contentRect: NSRect(x: 0, y: 0, width: 1_000, height: 800), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let targets = BlocageThings.Target.computed
        let host = NSHostingView(rootView: BlocagePageNew(blocking: blocking, braise: nil, focus: nil, now: now))
        func turn() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002)); host.layoutSubtreeIfNeeded() }
        let first = milliseconds { window.contentView = host; turn() }
        XCTAssertEqual(BlocageThings.Target.computed - targets, lists.count, "one target per list")
        let before = (BlocageThings.Target.computed, BlocageThings.splitsComputed, BlockingSchedule.computed)
        let again = milliseconds { for _ in 0..<30 { blocking.objectWillChange.send(); turn() } } / 30
        XCTAssertEqual(BlocageThings.Target.computed, before.0)
        XCTAssertEqual(BlocageThings.splitsComputed, before.1)
        XCTAssertEqual(BlockingSchedule.computed, before.2)
        window.contentView = nil; window.close()
        // Before: two targets per list for the page, and again for the card of each list.
        let one = milliseconds { for list in lists { _ = Self.formerReduced(list.sites) } }
        report("page Blocage, 11 listes de 100 sites : première image \(Int(first)) ms, puis \(Int(again)) ms par mise à jour ; avant, sites comparés : \(Int(one)) ms par passage × \(2 * (1 + lists.count)) passages par mise à jour")
    }

    /// One changed list = one target computed, not eleven.
    func testAChangedListIsComputedAloneAndAtOnce() throws {
        var lists = self.lists()
        let rules: [BlockRule] = []
        _ = BlocageThings.split(rules, lists: lists)
        for list in lists { _ = BlocageThings.Target(list) }
        let before = BlocageThings.Target.computed
        lists[3].sites.append(BlockSiteRule(pattern: "nouveau.example"))
        for list in lists { _ = BlocageThings.Target(list) }
        XCTAssertEqual(BlocageThings.Target.computed - before, 1)
        XCTAssertEqual(BlocageThings.Target(lists[3])?.sites.contains("nouveau.example"), true)
    }

    /// One hour of blocking with a daily limit that counts, one look per second.
    func testOneHourOfObservationsReadsTheScheduleOnce() {
        var now = start
        let lists = self.lists()
        let blocking = BlockingController(document: BlockingDocument(lists: lists), clock: { now }, calendar: paris,
                                          continuous: { now.timeIntervalSince1970 }, runningApps: { [] })
        defer { blocking.shutdown() }
        func look() {
            now += 1
            blocking.observe(BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 1, windowFrame: .zero, isBrowser: true,
                                                 url: lists[0].sites[0].pattern + "/page", privateWindow: false, at: now))
            _ = blocking.timerInput
        }
        for _ in 0..<10 { look() }
        let windows = BlockingSchedule.computed, patterns = BlockingRules.SiteAddress.patterns.computed
        let spent = milliseconds { for _ in 0..<3_600 { look() } }
        XCTAssertEqual(BlockingSchedule.computed, windows, "the windows of the day are already known")
        XCTAssertEqual(BlockingRules.SiteAddress.patterns.computed, patterns, "each site is read once; a visited address is not kept")
        XCTAssertGreaterThan(blocking.frictionUsage?.quotaSecondsUsed[lists[0].id] ?? 0, 3_000, "the limit counts all along")
        let site = lists[0].sites[0].pattern + "/page"
        let match = milliseconds { for list in lists { for rule in list.sites { _ = Self.formerMatches(rule.pattern, url: site) } } }
        report("moteur de blocage, 1 h à un regard par seconde : \(Int(spent)) ms, soit \(String(format: "%.2f", spent / 36_000)) % d'un cœur ; avant, lire 1 100 sites une fois : \(Int(match)) ms")
    }

    func testAgendaMomentsAreComputedOnce() {
        let before = FocusDayPlanner.computed
        for _ in 0..<600 { for slot in 0..<40 { _ = FocusDayPlanner.date(day: "2031-05-06", minute: slot * 30, timeZoneID: "Europe/Paris") } }
        XCTAssertEqual(FocusDayPlanner.computed - before, 40)
        XCTAssertEqual(FocusDayPlanner.date(day: "2031-05-06", minute: 90, timeZoneID: "Europe/Paris"), ISO8601DateFormatter().date(from: "2031-05-05T23:30:00Z"))
        XCTAssertNil(FocusDayPlanner.date(day: "pas un jour", minute: 90, timeZoneID: "Europe/Paris"))
    }

    /// macOS took up to two seconds to give the free space: the main thread never asks for it.
    func testFreeSpaceIsReadAwayFromTheMainThread() {
        let runtime = SupportDiagnosticsRuntime(), reads = Reads()
        runtime.readFreeSpace = { reads.note(main: Thread.isMainThread); return 5_000_000_000 }
        runtime.updateFreeSpace(); runtime.updateFreeSpace()
        let limit = Date(timeIntervalSinceNow: 5)
        while runtime.freeSpace == nil, Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(runtime.freeSpace, 5_000_000_000)
        XCTAssertEqual(reads.all, [false], "one read at a time, never on the main thread")
        XCTAssertEqual(runtime.snapshot()[.freeSpaceMB], .count(4_768))
        XCTAssertEqual(reads.all.count, 1, "the report uses the known value")
    }
    private final class Reads: @unchecked Sendable {
        private let lock = NSLock(); private var values: [Bool] = []
        var all: [Bool] { lock.withLock { values } }
        func note(main: Bool) { lock.withLock { values.append(main) } }
    }
}
#endif
