#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore
import LocalHistoryQueryCLI

/// T-portage R16: what the engines no longer compute again gives the same answer, on many invented cases. The former code
/// is kept here, word for word, as the judge; each test prints the former and the new time.
final class RepeatedWorkTests: XCTestCase {
    /// The code before R16.
    private enum Former {
        static func address(_ raw: String) -> (authority: String, path: String?, exact: Bool)? {
            guard let normalized = BlockingRules.normalize(raw) else { return nil }
            let parts = normalized.split(separator: "/", maxSplits: 1).map(String.init)
            return (parts[0], parts.count == 2 ? parts[1] : nil, parts[0].contains(":"))
        }
        static func matches(_ rule: BlockSiteRule, _ other: (authority: String, path: String?, exact: Bool)) -> Bool {
            guard let mine = address(rule.pattern) else { return false }
            guard other.authority == mine.authority || (!mine.exact && !other.exact && other.authority.hasSuffix("." + mine.authority)) else { return false }
            guard let path = mine.path else { return true }
            guard let candidate = other.path else { return false }
            return candidate == path || candidate.hasPrefix(path + "/")
        }
        static func matchesKeyword(_ keyword: String, text: String) -> Bool {
            let words = BlockingRules.foldKeyword(keyword).split(whereSeparator: { $0.isWhitespace })
            guard !words.isEmpty else { return false }
            let sequence = words.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[^\\p{L}\\p{N}]+")
            guard let expression = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + sequence + "(?![\\p{L}\\p{N}])") else { return false }
            let target = BlockingRules.foldKeyword(text)
            return expression.firstMatch(in: target, range: NSRange(target.startIndex..., in: target)) != nil
        }
        /// A browser page with no rule on the browser itself.
        static func explain(_ target: BlockingObservation, list: BlockList, title: String?) -> BlockingMatchExplanation {
            guard !BlockingRules.exempt(target) else { return .init(blocked: false, reason: .exempt) }
            if target.isInternalPage { return .init(blocked: false, reason: .internalPage) }
            let rawURL = target.url, url = rawURL.flatMap(BlockingRules.normalize), address = url.flatMap(Former.address)
            if list.mode == .block, let address, let rule = list.exceptions?.first(where: { matches($0, address) }) {
                return .init(blocked: false, reason: .exception(rule.pattern))
            }
            for keyword in list.keywords ?? [] {
                if let text = url ?? rawURL, matchesKeyword(keyword, text: text) { return .init(blocked: true, reason: .keyword(keyword, .url)) }
                if target.titleKeywordMatches.contains(BlockingRules.foldKeyword(keyword)) || title.map({ matchesKeyword(keyword, text: $0) }) == true {
                    return .init(blocked: true, reason: .keyword(keyword, .title))
                }
            }
            guard rawURL != nil else { return .init(blocked: false, reason: .unreadableURL) }
            if let address, let rule = list.sites.first(where: { matches($0, address) }) {
                return .init(blocked: list.mode == .block, reason: .siteRule(rule.pattern))
            }
            return .init(blocked: list.mode == .allowOnly, reason: list.mode == .allowOnly ? .unlistedSite : .noMatch)
        }
        static func crossings(limits: FocusLimits, dailySeconds: Double, weeklySeconds: Double, hasDefinition: Bool,
                              at now: Date, calendar: Calendar, marks: [FocusLimitMark]) -> [FocusLimitMark] {
            let day = FocusCalendar.dayKey(now, calendar: calendar), week = FocusCalendar.weekKey(now, calendar: calendar)
            var candidates: [FocusLimitMark] = []
            if let hours = limits.dailyHours, dailySeconds >= Double(hours * 3600) { candidates.append(.init(kind: "daily", period: day, at: now, usesActiveTime: !hasDefinition)) }
            if let hours = limits.weeklyHours, weeklySeconds >= Double(hours * 3600) { candidates.append(.init(kind: "weekly", period: week, at: now, usesActiveTime: !hasDefinition)) }
            if let minute = limits.endMinute, limits.weekdays.contains(BlockingSchedule.isoWeekday(now, calendar: calendar)),
               calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now) >= minute {
                candidates.append(.init(kind: "endOfDay", period: day, at: now, usesActiveTime: !hasDefinition))
            }
            return candidates.filter { candidate in !marks.contains { $0.kind == candidate.kind && $0.period == candidate.period } }
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
    private static let hosts = ["example.com", "www.example.com", "m.example.com", "video.example", "EXEMPLE.fr", "news.exemple.fr", "a.b.c.example.org",
                                "localhost:3000", "localhost", "127.0.0.1:8080", "[::1]:5000", "192.168.1.1", "-bad.example", "exam ple.com", "", "xn--caf-dma.example",
                                "café.example", "example.com.", "example.com:8443", "notexample.com"]
    private static let paths = ["", "/", "/shorts", "/Shorts/abc", "/shortsale", "/r/Jeux", "/r/jeux/top/", "/%C3%A9tude", "/étude/cours", "/a//b", "/watch?v=1#x"]
    private static let words = ["jeux", "shorts", "étude", "etude", "video", "r jeux", "C++", "échecs en ligne", "  ", "exam", "example"]
    private static let titles: [String?] = [nil, "Jeux vidéo — les échecs en ligne", "Une etude de C++", "", "EXAMPLE"]

    private func address(_ random: inout Seeded) -> String {
        ["", "https://", "http://", "ftp://", "HTTPS://"].randomElement(using: &random)! + Self.hosts.randomElement(using: &random)! + Self.paths.randomElement(using: &random)!
    }
    private func list(_ random: inout Seeded, index: Int) -> BlockList {
        func rules(_ most: Int) -> [BlockSiteRule] { (0..<Int.random(in: 0...most, using: &random)).map { _ in BlockSiteRule(pattern: address(&random)) } }
        var value = BlockList(name: "Liste \(index)", mode: Bool.random(using: &random) ? .block : .allowOnly, sites: rules(12), apps: [])
        if Bool.random(using: &random) { value.exceptions = rules(3) }
        if Bool.random(using: &random) { value.keywords = (0..<Int.random(in: 0...4, using: &random)).map { _ in Self.words.randomElement(using: &random)! } }
        return value
    }
    private func seconds(_ body: () -> Void) -> Double {
        let start = ProcessInfo.processInfo.systemUptime; body(); return ProcessInfo.processInfo.systemUptime - start
    }
    private func say(_ text: String) { FileHandle.standardError.write(Data("[repeated-work] \(text)\n".utf8)) }

    func testEveryDecisionIsTheFormerOne() {
        var random = Seeded(state: 16), cases = 0, blocked = 0, different: [String] = []
        for round in 0..<400 {
            let lists = (0..<6).map { list(&random, index: $0) }
            for _ in 0..<6 {
                var target = BlockingObservation(bundleIdentifier: "navigateur", pid: -1, windowFrame: nil, isBrowser: true,
                                                 url: Int.random(in: 0..<12, using: &random) == 0 ? nil : address(&random), privateWindow: false, at: .distantPast)
                target.isInternalPage = Int.random(in: 0..<20, using: &random) == 0
                if Bool.random(using: &random) { target.titleKeywordMatches = [BlockingRules.foldKeyword(Self.words.randomElement(using: &random)!)] }
                let title = Self.titles.randomElement(using: &random)!
                // The engine asks about the same observation again and again, and about copies with another address.
                var copy = target; copy.url = address(&random)
                for list in lists { for asked in [target, copy, target] {
                    let was = Former.explain(asked, list: list, title: title), now = BlockingRules.explain(asked, list: list, title: title)
                    cases += 1; if now.blocked { blocked += 1 }
                    if was != now { different.append("\(round): \(asked.url ?? "nil") \(list.sites.map(\.pattern)): \(was) / \(now)") }
                } }
            }
        }
        XCTAssertEqual(different, [], "\(different.count) of \(cases)")
        XCTAssertGreaterThan(blocked, cases / 20); XCTAssertLessThan(blocked, cases * 19 / 20)
        say("decisions compared: \(cases), \(blocked) blocked, \(different.count) different")
    }

    /// One sample of the engine: the same page, asked six times about each of five lists of 200 sites and 10 keywords.
    func testASampleReadsItsAddressOnce() {
        let lists = (0..<5).map { index -> BlockList in
            var value = BlockList(name: "Liste \(index)", mode: .block, sites: (0..<200).map { BlockSiteRule(pattern: "site\($0)-\(index).example/partie") }, apps: [])
            value.keywords = (0..<10).map { "mot\($0) cle\(index)" }
            return value
        }
        func sample() -> BlockingObservation {
            BlockingObservation(bundleIdentifier: "navigateur", pid: -1, windowFrame: nil, isBrowser: true, url: "https://docs.exemple.fr/page/12", privateWindow: false, at: .distantPast)
        }
        var found = 0
        for list in lists { found += BlockingRules.wouldBlock(sample(), list: list) ? 1 : 0 } // the patterns are read once for good
        let expressions = BlockingRules.keywordExpressions.computed, patterns = BlockingRules.SiteAddress.patterns.computed
        let former = seconds { for _ in 0..<3 { let target = sample(); for _ in 0..<6 { for list in lists { found += Former.explain(target, list: list, title: nil).blocked ? 1 : 0 } } } } / 3
        let new = seconds { for _ in 0..<30 { let target = sample(); for _ in 0..<6 { for list in lists { found += BlockingRules.wouldBlock(target, list: list) ? 1 : 0 } } } } / 30
        XCTAssertEqual(found, 0)
        XCTAssertEqual(BlockingRules.keywordExpressions.computed, expressions); XCTAssertEqual(BlockingRules.SiteAddress.patterns.computed, patterns)
        XCTAssertLessThan(new, former / 3)
        say(String(format: "one sample, 5 lists of 200 sites: %.2f ms, was %.2f ms (patterns already read by heart before R16: see the note)", new * 1_000, former * 1_000))
    }

    func testAnEqualObservationStaysEqualOnceRead() {
        let one = BlockingObservation(bundleIdentifier: "b", pid: 1, windowFrame: nil, isBrowser: true, url: "example.com", privateWindow: false, at: .distantPast)
        let two = BlockingObservation(bundleIdentifier: "b", pid: 1, windowFrame: nil, isBrowser: true, url: "example.com", privateWindow: false, at: .distantPast)
        _ = BlockingRules.wouldBlock(one, list: BlockList(name: "L", mode: .block, sites: [BlockSiteRule(pattern: "example.com")], apps: []))
        XCTAssertEqual(one, two)
    }

    func testValidationAcceptsAndRefusesTheSameLists() {
        var random = Seeded(state: 61), accepted = 0, different = 0
        for index in 0..<3_000 {
            var value = list(&random, index: index); value.keywords = nil
            // Half of the lists hold only good patterns: else nearly all are refused.
            if Bool.random(using: &random) {
                value.sites = value.sites.filter { BlockingRules.normalize($0.pattern) != nil }
                value.exceptions = value.exceptions.map { $0.compactMap { BlockingRules.normalize($0.pattern).map { BlockSiteRule(pattern: $0) } } }
            }
            var bare = value; bare.sites = []; bare.exceptions = nil
            let was = BlockingRules.validate(BlockingDocument(lists: [bare])) && value.sites.allSatisfy { BlockingRules.normalize($0.pattern) != nil }
                && (value.exceptions ?? []).allSatisfy { BlockingRules.normalize($0.pattern) == $0.pattern }
            let now = BlockingRules.validate(BlockingDocument(lists: [value]))
            if was != now { different += 1 }; if now { accepted += 1 }
        }
        XCTAssertEqual(different, 0); XCTAssertGreaterThan(accepted, 500); XCTAssertLessThan(accepted, 2_900)
        let big = BlockingDocument(lists: [BlockList(name: "Grande", mode: .block, sites: (0..<2_000).map { BlockSiteRule(pattern: "grand\($0).example") }, apps: [])])
        let first = seconds { XCTAssertTrue(BlockingRules.validate(big)) }, next = seconds { XCTAssertTrue(BlockingRules.validate(big)) }
        XCTAssertLessThan(next, first / 2)
        say(String(format: "a save, 2000 sites: %.2f ms, was %.2f ms", next * 1_000, first * 1_000))
    }

    /// Every time zone of the Mac, around the changes of hour and of day, forwards and backwards.
    func testTheDayOfAMomentIsTheFormerOne() {
        var different: [String] = [], asked = 0, computed = 0
        var random = Seeded(state: 7)
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            guard let zone = TimeZone(identifier: identifier) else { continue }
            var calendar = Calendar(identifier: Bool.random(using: &random) ? .gregorian : .buddhist); calendar.timeZone = zone
            var memo = CivilDayMemo()
            var moments = (0..<30).map { Date(timeIntervalSince1970: 1_798_880_000 + Double($0) * 1_800) }
            let change = zone.nextDaylightSavingTimeTransition(after: Date(timeIntervalSince1970: 1_798_880_000)) ?? Date(timeIntervalSince1970: 1_325_240_000)
            moments += (-8..<8).map { change.addingTimeInterval(Double($0) * 1_200) }
            moments += moments.suffix(5).reversed()
            for moment in moments {
                asked += 1
                let was = GoalongFocusCalendar.dayKey(moment, calendar: calendar), now = memo.key(moment, calendar: calendar)
                if was != now { different.append("\(identifier) \(moment): \(was) / \(now)") }
            }
            computed += memo.computed
        }
        XCTAssertEqual(different, []); XCTAssertLessThan(computed, asked / 5)
        say("day keys asked \(asked), computed \(computed)")
    }

    func testAnotherTimeZoneChangesTheDayAtOnce() {
        var memo = CivilDayMemo(), paris = Calendar(identifier: .gregorian), auckland = Calendar(identifier: .gregorian)
        paris.timeZone = TimeZone(identifier: "Europe/Paris")!; auckland.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        let evening = ISO8601DateFormatter().date(from: "2027-01-02T18:00:00Z")!
        XCTAssertEqual(memo.key(evening, calendar: paris), "2027-01-02"); XCTAssertEqual(memo.key(evening, calendar: auckland), "2027-01-03")
        XCTAssertEqual(memo.key(evening, calendar: paris), "2027-01-02")
    }

    func testTheLimitsOfTheDayAreTheFormerOnes() {
        var random = Seeded(state: 99), different = 0, crossed = 0
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        var marks: [FocusLimitMark] = []
        for _ in 0..<4_000 {
            var limits = FocusLimits()
            if Bool.random(using: &random) { limits.dailyHours = Int.random(in: 2...16, using: &random) }
            if Bool.random(using: &random) { limits.weeklyHours = Int.random(in: 10...80, using: &random) }
            if Bool.random(using: &random) { limits.endMinute = Int.random(in: 0..<1_440, using: &random); limits.weekdays = Set((1...7).filter { _ in Bool.random(using: &random) }) }
            let now = Date(timeIntervalSince1970: 1_798_000_000 + Double.random(in: 0..<40_000_000, using: &random))
            let daily = Double.random(in: 0..<70_000, using: &random), weekly = Double.random(in: 0..<300_000, using: &random), defined = Bool.random(using: &random)
            let was = Former.crossings(limits: limits, dailySeconds: daily, weeklySeconds: weekly, hasDefinition: defined, at: now, calendar: calendar, marks: marks)
            let new = FocusLimitRules.crossings(limits: limits, dailySeconds: daily, weeklySeconds: weekly, hasDefinition: defined, at: now, calendar: calendar, marks: marks)
            if was != new { different += 1 }
            if !limits.any { XCTAssertEqual(was, []) }
            crossed += new.count; marks = Array((marks + new).suffix(20))
        }
        XCTAssertEqual(different, 0); XCTAssertGreaterThan(crossed, 500)
        let none = FocusLimits(), now = Date(timeIntervalSince1970: 1_798_000_000)
        let former = seconds { for _ in 0..<500 { _ = Former.crossings(limits: none, dailySeconds: 1, weeklySeconds: 1, hasDefinition: true, at: now, calendar: calendar, marks: []) } }
        let new = seconds { for _ in 0..<500 { _ = FocusLimitRules.crossings(limits: none, dailySeconds: 1, weeklySeconds: 1, hasDefinition: true, at: now, calendar: calendar, marks: []) } }
        say(String(format: "a refresh without limits: %.4f ms, was %.4f ms", new * 2, former * 2))
    }

    /// The capsule is asked at each sample and each second; it is laid out only when it shows something else.
    @MainActor func testTheCapsuleIsDrawnOnlyWhenItChanges() {
        let start = Date(timeIntervalSince1970: 1_798_880_000)
        var now = start, list = BlockList(name: "Vidéo", mode: .block, sites: [BlockSiteRule(pattern: "video.example")], apps: [])
        list.quotaMinutesPerDay = 60
        let block = BlockingActiveBlock(id: UUID(), listIDs: [list.id], start: start.addingTimeInterval(-60), end: start.addingTimeInterval(7_200), lock: .free, origin: .manual)
        var ends: [UUID: Date] = [list.id: start.addingTimeInterval(1_800)]
        let hud = BlockingTimerHUD(clock: { now }) {
            BlockingTimerInput(lists: [list], activeBlocks: [block], usage: BlockDayUsage(day: "2027-01-02"), pauseEnds: ends, target: nil)
        }
        defer { hud.hide() }
        var texts = Set<String>()
        for tick in 0..<240 { // one minute, asked every 250 ms
            now = start.addingTimeInterval(Double(tick) / 4)
            let timer = BlockingVisibleTimer(kind: .breakTime, listID: list.id, listName: list.name, remaining: ends[list.id]!.timeIntervalSince(now))
            texts.insert(timer.text + timer.accessibilityLabel)
            hud.update()
        }
        XCTAssertEqual(hud.draws, texts.count); XCTAssertLessThanOrEqual(hud.draws, 61)
        say("capsule asked 240 times in a minute, drawn \(hud.draws) times")
        ends = [:]; hud.update() // hidden
        ends = [list.id: now.addingTimeInterval(600)]; let before = hud.draws; hud.update()
        XCTAssertEqual(hud.draws, before + 1, "Another time is drawn at once")
    }
}
#endif
