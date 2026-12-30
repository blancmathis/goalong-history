#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Moins de » in Objectifs, and the programmes on the page of a goal. A throwaway folder, a clock and a day given by the test.
@MainActor final class LessTests: XCTestCase {
    /// What the reader answers. Nothing for a day: it cannot be read.
    private final class Seen: @unchecked Sendable { var days: [HabitDay: LessReading] = [:]; var asked: [HabitDay] = [] }

    private var root: URL!
    private var now = HabitDay(key: "2026-10-23")!.start().addingTimeInterval(9 * 3_600)
    private var today: HabitDay { HabitDay(now) }
    private let seen = Seen()
    private let video = LessThing.site("youtube.com"), editor = LessThing(name: "Dessin", bundle: "test.dessin")

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("less-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The store follows no symbolic link: `/var` is one.
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private var directory: URL { root.appendingPathComponent("Goals") }
    private func center() -> LessCenter {
        let seen = seen
        return LessCenter(store: .init(directory: directory, name: "less"), clock: { self.now }) { day in seen.asked.append(day); return seen.days[day] }
    }
    private func settle(_ center: LessCenter) async { while center.isReading { await Task.yield() } }
    private func reading(_ minutes: Double, unseen: Double = 0) -> LessReading {
        LessReading(isMeasured: true, unseen: unseen * 60, sites: ["m.youtube.com": minutes * 60, "notyoutube.com": 9_000])
    }

    // MARK: The sentence

    func testASentenceGivesTheNameAndTheTime() {
        XCTAssertEqual(LessPhrase.read("moins de YouTube"), LessPhrase(name: "YouTube"))
        XCTAssertEqual(LessPhrase.read("Moins d’Instagram par jour."), LessPhrase(name: "Instagram"))
        XCTAssertEqual(LessPhrase.read("moins de temps sur TikTok"), LessPhrase(name: "TikTok"))
        XCTAssertEqual(LessPhrase.read("au plus 30 min de TikTok par jour"), LessPhrase(name: "TikTok", minutes: 30))
        XCTAssertEqual(LessPhrase.read("passer moins de 1 h 15 sur YouTube"), LessPhrase(name: "YouTube", minutes: 75))
        XCTAssertEqual(LessPhrase.read("pas plus d’1 h de youtube.com par jour"), LessPhrase(name: "youtube.com", minutes: 60))
        XCTAssertEqual(LessPhrase.read("moins de 30 min par jour sur TikTok"), LessPhrase(name: "TikTok", minutes: 30))
        XCTAssertEqual(LessPhrase.read("moins d’une heure de TikTok"), LessPhrase(name: "TikTok", minutes: 60))
        XCTAssertEqual(LessPhrase.read("pas plus d'une demi-heure par jour sur YouTube"), LessPhrase(name: "YouTube", minutes: 30))
        XCTAssertEqual(LessPhrase.read("au plus une heure et demie de YouTube"), LessPhrase(name: "YouTube", minutes: 90))
        XCTAssertEqual(LessPhrase.read("45 minutes de Reddit par jour maximum"), LessPhrase(name: "Reddit", minutes: 45))
    }
    func testAGoalStaysAGoal() {
        for text in ["lire 12 livres", "courir un semi en moins de 1 h 45", "moins de 75 kg", "peser moins de 75 kg", "30 min de lecture par jour", ""] {
            XCTAssertNil(LessPhrase.read(text), text)
        }
        // Read, but nobody knows an app or a site with this name.
        XCTAssertEqual(LessPhrase.read("moins de stress"), LessPhrase(name: "stress"))
        XCTAssertNil(LessPhrase.find("stress", apps: []))
    }
    func testAFigureAloneIsMinutes() {
        XCTAssertEqual(LessPhrase.minutes("45"), 45); XCTAssertEqual(LessPhrase.minutes(" 1 h 15 "), 75); XCTAssertEqual(LessPhrase.minutes("2 heures"), 120)
        XCTAssertEqual(LessPhrase.minutes(LessText.minutes(75)), 75)
        XCTAssertNil(LessPhrase.minutes("0")); XCTAssertNil(LessPhrase.minutes("1500")); XCTAssertNil(LessPhrase.minutes("bientôt")); XCTAssertNil(LessPhrase.minutes(""))
    }
    func testTheNameIsAnAppThenASite() {
        let apps = [BlockAppRule(bundleIdentifier: "test.dessin", name: "Dessin"), BlockAppRule(bundleIdentifier: "test.tiktok", name: "TikTok")]
        XCTAssertEqual(LessPhrase.find("dessin", apps: apps), .thing(editor))
        XCTAssertEqual(LessPhrase.find("tiktok", apps: apps), .thing(LessThing(name: "TikTok", bundle: "test.tiktok")))
        XCTAssertEqual(LessPhrase.find("TikTok", apps: []), .thing(.site("tiktok.com")))
        XCTAssertEqual(LessPhrase.find("YouTube", apps: []), .thing(video))
        XCTAssertEqual(LessPhrase.find("https://www.example.com", apps: []), .thing(.site("example.com")))
        XCTAssertEqual(LessPhrase.find("youtube.com/shorts", apps: []), .page)
    }

    // MARK: The time

    func testTimeIsTheFrontAppOrTheSiteWithItsSubdomains() {
        let start = today.start()
        func piece(_ from: Double, _ minutes: Double, _ kind: GoalongLocalAnalytics.Kind, _ bundle: String?, _ host: String? = nil) -> GoalongLocalAnalytics.Segment {
            .init(start: start.addingTimeInterval(from * 60), end: start.addingTimeInterval((from + minutes) * 60), kind: kind, application: bundle, bundleIdentifier: bundle, host: host)
        }
        let day = GoalongLocalAnalytics.Day(date: start, end: (today + 1).start(), state: .ready, segments: [
            piece(0, 10, .other, "test.navigateur", "www.youtube.com"), piece(10, 5, .unclassified, "test.navigateur", "m.youtube.com"),
            piece(15, 7, .work, "test.navigateur", "notyoutube.com"), piece(22, 20, .work, "test.dessin"), piece(42, 30, .idle, "test.dessin"), piece(72, 4, .concealed, nil),
        ], eventCount: 6, classifierVersions: [])
        let value = LessRules.reading(day)
        XCTAssertTrue(value.isMeasured); XCTAssertEqual(value.seconds(video), 900); XCTAssertEqual(value.seconds(editor), 1_200); XCTAssertEqual(value.unseen, 240)
        XCTAssertEqual(value.seconds(LessThing(name: "Navigateur", bundle: "test.navigateur")), 1_320)
        // The browser is not proposed: its sites are.
        XCTAssertEqual(LessRules.ideas(value, without: []).map(\.key), ["app:test.dessin", "site:youtube.com", "site:notyoutube.com", "site:m.youtube.com"])
        XCTAssertFalse(LessRules.ideas(value, without: ["app:test.dessin"]).contains(editor))
        XCTAssertFalse(LessRules.reading(.init(date: start, end: start, state: .noSource, segments: [], eventCount: 0, classifierVersions: [])).isMeasured)
    }

    func testADayWithoutMeasureIsNeverUnderTheMaximum() {
        let limit = LessLimit(thing: video, minutes: 30, created: today - 5)
        let readings: [HabitDay: LessReading] = [today - 5: reading(10), today - 4: LessReading(), today - 3: reading(20, unseen: 60), today - 2: reading(31), today - 1: reading(30)]
        let week = LessRules.week(limit, readings, today: today)
        XCTAssertEqual(week.map(\.mark), [.before, .before, .under, .unmeasured, .unsure, .over, .under])
        XCTAssertEqual(LessText.week(week), "2 jours sur 3 sous le maximum · 2 jours sans mesure complète")
        XCTAssertEqual(LessText.week(Array(week[3...4])), "2 jours sans mesure complète")
        let missing = LessRules.day(limit, today, LessReading(), today: today)
        XCTAssertEqual(missing.mark, .unmeasured); XCTAssertEqual(LessText.rest(missing), "Pas de mesure")
        XCTAssertEqual(LessText.rest(LessRules.day(limit, today, nil, today: today)), "")
    }

    func testALowerMaximumCountsNowAndAHigherOneTomorrow() {
        var limit = LessLimit(thing: video, minutes: 60, created: today - 3)
        limit.set(30, today: today)
        XCTAssertEqual([today - 1, today, today + 1].map(limit.maximum), [60, 30, 30])
        limit.set(90, today: today)
        XCTAssertEqual([today - 1, today, today + 1].map(limit.maximum), [60, 30, 90])
        XCTAssertNotNil(LessText.tomorrow(limit, today: today)); XCTAssertNil(LessText.tomorrow(limit, today: today + 1))
        limit.set(20, today: today)
        XCTAssertEqual([today - 1, today, today + 1].map(limit.maximum), [60, 20, 20])
        // The day it is made, it is only corrected.
        var new = LessLimit(thing: video, minutes: 15, created: today)
        new.set(45, today: today)
        XCTAssertEqual(new.maximum(on: today), 45); XCTAssertNil(new.before)
    }

    // MARK: The file

    func testItIsKeptInItsOwnFileAndAnOldFileStillReads() throws {
        let center = center()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertTrue(center.save(video, minutes: 30)); XCTAssertTrue(center.save(video, minutes: 45))
        XCTAssertEqual(center.book.limits.map(\.minutes), [45])
        XCTAssertEqual(self.center().book, center.book)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("goals.json").path))
        let old = #"{"version":1,"limits":[{"id":"00000000-0000-0000-0000-000000000001","thing":{"name":"youtube.com","site":"youtube.com"},"minutes":20,"created":"2026-10-01"}]}"#
        try Data(old.utf8).write(to: directory.appendingPathComponent("less.json"))
        XCTAssertEqual(self.center().book.limits.first?.maximum(on: today), 20)
        try Data(#"{"version":2,"limits":"autre"}"#.utf8).write(to: directory.appendingPathComponent("less.json"))
        let later = self.center()
        XCTAssertTrue(later.isReadOnly); XCTAssertNotNil(later.notice); XCTAssertFalse(later.save(video, minutes: 10))
    }
    func testRemovingCanBeTakenBack() throws {
        let center = center()
        center.save(video, minutes: 30); center.save(editor, minutes: 60)
        let undo = try XCTUnwrap(center.remove(center.book.limits[0].id))
        XCTAssertEqual(center.book.limits.map(\.thing), [editor])
        undo.restore()
        XCTAssertEqual(center.book.limits.map(\.thing), [video, editor])
        XCTAssertFalse(center.save(LessThing(name: "Rien"), minutes: 30)); XCTAssertFalse(center.save(video, minutes: 0))
    }

    // MARK: The banner

    private func ask(_ center: LessCenter, after seconds: TimeInterval = 20) async -> [MomentNotice] {
        now += seconds
        _ = center.notices(at: now, calendar: .current)
        await settle(center)
        now += 20
        return center.notices(at: now, calendar: .current)
    }

    func testItSpeaksWhenItIsOverAndReadsOnlyWhenItCanBe() async {
        let center = center()
        let none = await ask(center)
        XCTAssertTrue(none.isEmpty); XCTAssertTrue(seen.asked.isEmpty)
        seen.days[today] = reading(20)
        center.save(video, minutes: 30)
        let under = await ask(center)
        XCTAssertTrue(under.isEmpty); XCTAssertEqual(seen.asked.count, 1)
        // Ten minutes are left: not read again before.
        _ = await ask(center, after: 300)
        XCTAssertEqual(seen.asked.count, 1)
        seen.days[today] = reading(31)
        let over = await ask(center, after: 400)
        XCTAssertEqual(seen.asked.count, 2)
        XCTAssertEqual(over.map(\.what), [.less(center.book.limits[0].id)]); XCTAssertEqual(over.first?.day, today); XCTAssertEqual(over.first?.isClosing, true)
        XCTAssertEqual(over.first?.title, "\(LessText.minutes(31)) sur youtube.com aujourd’hui")
        // Tomorrow starts from nothing.
        now = (today + 1).start().addingTimeInterval(8 * 3_600)
        let tomorrow = await ask(center)
        XCTAssertTrue(tomorrow.isEmpty)
    }
    func testNothingIsSaidWithoutMeasureNorWhenItWasAlreadyOver() async {
        let center = center()
        seen.days[today] = LessReading()
        center.save(video, minutes: 30)
        let unmeasured = await ask(center)
        XCTAssertTrue(unmeasured.isEmpty)
        seen.days[today] = reading(50)
        center.refresh(); await settle(center)
        center.save(video, minutes: 15)
        XCTAssertEqual(center.book.limits[0].quiet, today)
        let already = await ask(center, after: 400)
        XCTAssertTrue(already.isEmpty)
    }
    func testTheBannerIsShownOnceADayEvenAfterARestart() async {
        final class Screen: MomentNoticePresenting {
            var shown: [String] = []
            var act: ((MomentNoticeAnswer) -> Void)?
            func show(_ notice: MomentNotice, canWait: Bool, act: @escaping (MomentNoticeAnswer) -> Void) { shown.append(notice.title); self.act = act; XCTAssertFalse(canWait) }
            func close() { act = nil }
        }
        let screen = Screen()
        func make(_ less: LessCenter) -> MomentNoticeCenter {
            MomentNoticeCenter(store: .init(directory: root.appendingPathComponent("Habits"), name: "notices"), clock: { self.now }, presenter: screen, isOn: { true }, isHeld: { false }) { now, _ in
                less.notices(at: now, calendar: .current)
            }
        }
        seen.days[today] = reading(40)
        let first = center()
        first.save(video, minutes: 30)
        // Written while the time was not read yet: it can still speak today.
        for less in [first, center()] {
            let banners = make(less)
            for _ in 0..<4 { banners.look(); await settle(less); now += 20 }
            screen.act?(.gone)
            banners.look()
        }
        XCTAssertEqual(screen.shown.count, 1)
    }

    // MARK: Bloquer

    private func always() -> BlockProgram { BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440)]) }

    func testBlockingFillsTheEditorOfBlocageAndNeverGivesMoreTime() {
        XCTAssertEqual(LessBlocage.way(video, minutes: 30, lists: []), .list(.init(BlockList(name: "youtube.com", sites: [BlockSiteRule(pattern: "youtube.com")]))))
        let other = BlockList(name: "Vidéos", sites: ["youtube.com", "example.com"].map { BlockSiteRule(pattern: $0) }, program: always(), quotaMinutesPerDay: 10)
        guard case .list = LessBlocage.way(video, minutes: 30, lists: [other]) else { return XCTFail("a list with another content is not this site") }
        var list = BlockList(name: "YouTube", sites: [BlockSiteRule(pattern: "youtube.com")], program: always(), quotaMinutesPerDay: 20)
        for (asked, expected) in [(30, 20), (10, 10)] {
            guard case .limits(let id, let limits) = LessBlocage.way(video, minutes: asked, lists: [other, list]) else { return XCTFail("the list is there") }
            XCTAssertEqual(id, list.id); XCTAssertEqual(limits.quota, expected)
        }
        XCTAssertEqual(LessBlocage.maximum(video, lists: [other, list]), 20); XCTAssertNil(LessBlocage.maximum(video, lists: [other])); XCTAssertNil(LessBlocage.maximum(editor, lists: [list]))
        list.action = .slowDown
        XCTAssertEqual(LessBlocage.way(video, minutes: 30, lists: [list]), .page)
    }

    // MARK: The programmes of a goal

    func testAGoalShowsItsProgrammesAndOpensThem() throws {
        let goal = UUID(), store = PageFileStore<RoundBook>(directory: root.appendingPathComponent("Rounds"), name: "rounds")
        let steps = (1...3).map { Round.Step(name: "Étape \($0)", day: $0 * 2) }
        var one = Round(name: "Sortir une app", every: 12, goalID: goal, start: today - 2, steps: steps)
        one.done[steps[0].id.uuidString] = .init(day: today - 1, due: today - 1)
        let single = Round(name: "Changer les draps", every: 14, goalID: goal, start: today), other = Round(name: "Autre", every: 14, start: today)
        try store.save(RoundBook(rounds: [one, other, single]))
        let center = RoundsCenter(store: store, clock: { self.now })
        RoundsCenter.gallery = center; defer { RoundsCenter.gallery = nil }
        XCTAssertEqual(GoalRoundsCard.own(center.rounds, goal).map(\.name), ["Sortir une app", "Changer les draps"])
        XCTAssertTrue(GoalRoundsCard.own(center.rounds, UUID()).isEmpty)
        let figures = GoalRoundsCard.figures(one, center.rules), simple = GoalRoundsCard.figures(single, center.rules)
        XCTAssertEqual([figures.got, figures.of], ["1", "3"]); XCTAssertEqual([simple.got, simple.of], ["0", "1"])
        var section: DashboardSection?
        GoalsLinks.showRound(one.id) { section = $0 }
        XCTAssertEqual(section, .habits); XCTAssertEqual(center.unfolded, one.id)
    }

    /// D49: « Moins de » is in « Réduire » on Accueil too, and a day without measure is not a zero.
    func testAccueilShowsTheTimeOfEachLess() {
        let limit = LessLimit(thing: video, minutes: 30, created: today - 5)
        func less(_ reading: LessReading?) -> HomeLess { HomeLess(limit: limit, day: LessRules.day(limit, today, reading, today: today)) }
        let seen = less(reading(12))
        XCTAssertEqual(seen.id, limit.id); XCTAssertEqual(seen.usedText, LessText.minutes(12)); XCTAssertEqual(seen.limitText, LessText.minutes(30)); XCTAssertEqual(seen.fraction, 0.4, accuracy: 0.001)
        XCTAssertTrue(seen.spoken.hasPrefix("\(video.name) : "))
        let unseen = less(LessReading())
        XCTAssertEqual(unseen.usedText, "–"); XCTAssertEqual(unseen.fraction, 0); XCTAssertTrue(unseen.spoken.contains("pas de mesure"))
    }
}
#endif
