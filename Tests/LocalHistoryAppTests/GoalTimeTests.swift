#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The time of the Journal counts for a goal: said by hand, never guessed, never a false zero.
@MainActor final class GoalTimeTests: XCTestCase {
    private typealias Segment = GoalongLocalAnalytics.Segment
    private typealias Seen = (app: String, host: String?, key: String, task: String?, minutes: Double)
    private var root: URL!
    /// A Friday, at 18:00.
    private let friday = HabitDay(key: "2026-10-23")!
    private var now = HabitDay(key: "2026-10-23")!.start().addingTimeInterval(18 * 3_600)

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("goal-time-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The store follows no symbolic link: `/var` is one.
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private var directory: URL { root.appendingPathComponent("Goals") }
    private var file: URL { directory.appendingPathComponent("goal-time.json") }
    private func center() -> GoalsCenter {
        GoalsCenter(store: PageFileStore<GoalBook>(directory: directory, name: "goals"), clock: { self.now })
    }
    private func add(_ center: GoalsCenter, _ text: String, under: UUID? = nil) throws -> UUID {
        try XCTUnwrap(center.add(text, GoalPhrase.read(text, today: HabitDay(now)), side: .time, under: under))
    }

    private let seen: [Seen] = [
        ("Figma", nil, "accueil", "Atlas", 30), ("Safari", "www.exemple.fr", "revue", "Atlas", 20), ("Figma", nil, "bouton", "Atlas", 10),
        ("Notes", nil, "idees", "Lancement", 15), ("Messages", nil, "salon", nil, 25),
    ]
    /// One after the other from 09:00. No task: outside work.
    private func analytics(_ seen: [Seen], on day: HabitDay, state: GoalongLocalAnalytics.State = .ready) -> GoalongLocalAnalytics.Day {
        var clock = day.start().addingTimeInterval(9 * 3_600)
        let segments = seen.map { one -> Segment in
            let start = clock
            clock += one.minutes * 60
            return Segment(start: start, end: clock, kind: one.task == nil ? .other : .work, application: one.app, bundleIdentifier: "fixture." + one.app,
                           host: one.host, contextKey: one.key, task: one.task)
        }
        return GoalongLocalAnalytics.Day(date: day.start(), end: (day + 1).start(), state: state, segments: segments, eventCount: segments.count, classifierVersions: [])
    }
    private func minutes(_ goal: UUID, _ rules: GoalTimeRules, on day: HabitDay? = nil) -> Double {
        let day = day ?? friday
        return (GoalTimeDay(analytics(seen, on: day), date: day, rules: rules).parts[goal]?.seconds ?? 0) / 60
    }
    private func count(_ key: String) throws -> JournalCount {
        let day = JournalDay(analytics(seen, on: friday))
        return try XCTUnwrap(JournalCount(try XCTUnwrap(day.blocks.blocks.flatMap(\.visits).first { $0.contextKey == key }), day: day))
    }

    // MARK: The totals of the list

    func testTheTotalOfASideSaysTheDaysWithoutMeasure() throws {
        let center = center(), goal = try add(center, "Lancer la v2"), small = try add(center, "Écrire la page", under: goal)
        let health = try XCTUnwrap(center.add("Semi-marathon", side: .health))
        center.time.change { $0.set(.task, "atlas", goal: small, shown: friday.start(), now: now); $0.set(.task, "lancement", goal: health, shown: friday.start(), now: now) }
        let rules = center.rules
        XCTAssertEqual(rules.family(.time), [goal, small]); XCTAssertEqual(rules.family(.health), [health])
        XCTAssertEqual(rules.lastSevenDays, (0..<7).map { friday - 6 + $0 })

        let days = rules.lastSevenDays.map { day in
            GoalTimeDay(day == friday - 2 || day == friday - 1 ? analytics([], on: day, state: .noSource) : analytics(seen, on: day), date: day, rules: center.time.rules)
        }
        let time = GoalTimeSummary(days, goals: rules.family(.time), today: friday), sport = GoalTimeSummary(days, goals: rules.family(.health), today: friday)
        XCTAssertEqual(time.week, 5 * 60 * 60); XCTAssertEqual(sport.week, 5 * 15 * 60)
        XCTAssertEqual(GoalTimeText.total(time), "\(DashboardFormatters.duration(seconds: 5 * 3_600)) en 7 jours · 2 jours sans mesure")
        XCTAssertEqual(GoalTimeText.total(GoalTimeSummary(Array(days.prefix(4)), goals: rules.family(.time), today: friday)),
                       "\(DashboardFormatters.duration(seconds: 4 * 3_600)) en 7 jours")
        let none = GoalTimeSummary([GoalTimeDay(analytics([], on: friday - 1, state: .noSource), date: friday - 1, rules: center.time.rules)], goals: [goal], today: friday)
        XCTAssertNil(none.week); XCTAssertEqual(GoalTimeText.total(none), "Pas de mesure en 7 jours", "never a zero")
    }

    // MARK: The answers

    func testTheMostPreciseAnswerWins() {
        let site = UUID(), app = UUID(), task = UUID(), window = UUID(), day = friday.start()
        var book = GoalTimeBook()
        book.set(.application, "fixture.figma", goal: app, shown: day, now: now)
        book.set(.application, "fixture.safari", goal: app, shown: day, now: now)
        XCTAssertEqual(minutes(app, GoalTimeRules(book)), 40, "a page is not the time of its browser")
        book.set(.site, "exemple.fr", goal: site, shown: day, now: now)
        XCTAssertEqual(minutes(site, GoalTimeRules(book)), 20)
        book.set(.task, "atlas", goal: task, shown: day, now: now)
        XCTAssertEqual(minutes(task, GoalTimeRules(book)), 60); XCTAssertEqual(minutes(app, GoalTimeRules(book)), 0)
        book.set(.window, "bouton", goal: window, shown: day, now: now); book.set(.window, "accueil", goal: nil, shown: day, now: now)
        let rules = GoalTimeRules(book)
        XCTAssertEqual(minutes(window, rules), 10); XCTAssertEqual(minutes(task, rules), 20, "« Aucun objectif » is an answer")
        XCTAssertTrue(book.isValid)
    }

    func testOnlyWorkCounts() {
        let goal = UUID()
        var book = GoalTimeBook()
        book.set(.window, "salon", goal: goal, shown: friday.start(), now: now); book.set(.application, "fixture.messages", goal: goal, shown: friday.start(), now: now)
        XCTAssertEqual(minutes(goal, GoalTimeRules(book)), 0)
    }

    func testARowThenAlwaysThenNoMore() throws {
        let center = center(), goal = try add(center, "Atlas public"), other = try add(center, "Autre")
        let day = friday.start(), row = try count("accueil")
        XCTAssertTrue(row.apply(goal: goal, always: [], day: day, center: center.time))
        XCTAssertEqual(minutes(goal, center.time.rules), 30, "this window only")
        XCTAssertEqual(row.goalHabits(goal, center.time.rules), [])

        row.apply(goal: other, always: [.place], day: day, center: center.time)
        XCTAssertEqual(minutes(other, center.time.rules), 40, "every window of Figma, the answered one too"); XCTAssertEqual(minutes(goal, center.time.rules), 0)
        XCTAssertEqual(minutes(other, center.time.rules, on: friday - 3), 40, "the other days too")
        XCTAssertEqual(row.goalHabits(other, center.time.rules), [.place])

        row.stopGoal(.place, day: day, center: center.time)
        XCTAssertEqual(minutes(other, center.time.rules), 30, "the row keeps its goal, the rest of Figma does not")

        try count("revue").apply(goal: goal, always: [.task], day: day, center: center.time)
        XCTAssertEqual(minutes(goal, center.time.rules), 60, "the whole task")
        try count("revue").apply(goal: nil, always: [], day: day, center: center.time)
        XCTAssertEqual(minutes(goal, center.time.rules), 40); XCTAssertEqual(center.time.rules.rule(.task, "atlas"), goal, "the habit stays")
    }

    func testTheRowOfTheJournalSaysItsGoalAndTheTotalStays() throws {
        let center = center(), goal = try add(center, "Atlas public"), before = JournalDay(analytics(seen, on: friday))
        let block = try XCTUnwrap(before.blocks.blocks.first { $0.task == "Atlas" }), verdicts = GoalongWorkVerdicts([:])
        let row = try XCTUnwrap(JournalCount(block, day: before, verdicts: verdicts))
        XCTAssertNil(JournalGoals(center.book, time: center.time.rules, verdicts: verdicts).name(block))
        row.apply(goal: goal, always: [.task], day: friday.start(), center: center.time)
        XCTAssertEqual(JournalGoals(center.book, time: center.time.rules, verdicts: verdicts).name(block), "Atlas public")
        XCTAssertEqual(JournalDay(analytics(seen, on: friday)).work, before.work)
        XCTAssertEqual(center.rules.choices(.time).map(\.goal.id), [goal]); XCTAssertTrue(center.rules.choices(.health).isEmpty)
    }

    // MARK: A goal that stops

    func testAnEndedGoalKeepsItsTimeAndTakesNoMore() throws {
        let center = center(), goal = try add(center, "Atlas public"), next = try add(center, "Suite")
        try count("accueil").apply(goal: goal, always: [.task], day: friday.start(), center: center.time)
        center.finish(goal)
        XCTAssertEqual(minutes(goal, center.time.rules), 60); XCTAssertEqual(minutes(goal, center.time.rules, on: friday + 1), 0)
        // Another goal takes the task from there: the past stays.
        now += 2 * 86_400
        let later = JournalDay(analytics(seen, on: friday + 2))
        let row = try XCTUnwrap(later.blocks.blocks.flatMap(\.visits).first { $0.contextKey == "accueil" })
        try XCTUnwrap(JournalCount(row, day: later)).apply(goal: next, always: [.task], day: (friday + 2).start(), center: center.time)
        XCTAssertEqual(minutes(goal, center.time.rules), 60); XCTAssertEqual(minutes(next, center.time.rules), 0)
        XCTAssertEqual(minutes(next, center.time.rules, on: friday + 2), 60)
        XCTAssertTrue(center.time.book.isValid)
    }

    func testAPauseCountsNothingUnlessItIsSaidAfter() throws {
        let center = center(), goal = try add(center, "Atlas public")
        try count("accueil").apply(goal: goal, always: [.task], day: friday.start(), center: center.time)
        center.pause(goal); now += 3 * 86_400; center.resume(goal)
        XCTAssertEqual(minutes(goal, center.time.rules), 60); XCTAssertEqual(minutes(goal, center.time.rules, on: friday + 1), 0, "during the pause")
        XCTAssertEqual(minutes(goal, center.time.rules, on: friday + 4), 60)
        now += 60
        try count("accueil").apply(goal: nil, always: [], day: friday.start(), center: center.time)
        try count("accueil").apply(goal: goal, always: [], day: (friday + 1).start(), center: center.time)
        XCTAssertEqual(minutes(goal, center.time.rules, on: friday + 1), 30, "said by hand after the pause")
    }

    func testAnEndTakenBackAtOnceLeavesNoTrace() {
        let day = friday, id = UUID()
        var goal = Goal(id: id, title: "Atlas", side: .time, created: day - 9), book = GoalTimeBook()
        book.set(.task, "atlas", goal: id, shown: day.start(), now: now)
        goal.status = .finished; goal.closed = day; book.follow([goal], now: now)
        XCTAssertEqual(book.stoppedAt(id), now)
        goal.status = .active; goal.closed = nil; book.follow([goal], now: now + 20)
        XCTAssertTrue(book.stops.isEmpty)
        // Ended by a Goalong that did not know this file: its whole last day counts.
        goal.status = .finished; goal.closed = day - 2; book.follow([goal], now: now)
        XCTAssertEqual(book.stoppedAt(id), (day - 1).start()); XCTAssertTrue(book.isValid)
    }

    func testATaskKeepsItsGoalUnderItsNewName() {
        let one = UUID(), two = UUID()
        var book = GoalTimeBook()
        book.set(.task, "atlas", goal: one, shown: friday.start(), now: now)
        book.renameTask("Atlas", to: "Atlas 2")
        XCTAssertEqual(GoalTimeRules(book).rule(.task, "atlas 2"), one); XCTAssertNil(GoalTimeRules(book).rule(.task, "atlas"))
        book.set(.task, "lancement", goal: two, shown: friday.start(), now: now)
        book.renameTask("Atlas 2", to: "Lancement")
        XCTAssertEqual(GoalTimeRules(book).rule(.task, "lancement"), two, "a name that has its answer keeps it"); XCTAssertEqual(book.links.count, 1)
    }

    // MARK: What the page says

    func testADayWithoutAMeasureIsNotAZero() {
        let goal = UUID(), monday = friday.monday
        var book = GoalTimeBook()
        book.set(.task, "atlas", goal: goal, shown: friday.start(), now: now)
        let rules = GoalTimeRules(book)
        func day(_ date: HabitDay, _ seen: [Seen], _ state: GoalongLocalAnalytics.State = .ready) -> GoalTimeDay {
            GoalTimeDay(analytics(seen, on: date, state: state), date: date, rules: rules)
        }
        let notes: [Seen] = [seen[3]]
        let summary = GoalTimeSummary([day(monday, [], .noSource), day(monday + 1, seen), day(monday + 2, seen, .incomplete), day(monday + 3, [], .noSource), day(friday, notes)],
                                      goals: [goal], today: friday)
        XCTAssertEqual(summary.today, 0, "measured, and nothing for this goal"); XCTAssertEqual(summary.week, 7_200)
        XCTAssertEqual(summary.unmeasured, [monday, monday + 3]); XCTAssertEqual(summary.partial, [monday + 2])
        XCTAssertEqual(summary.places.map(\.id), ["app:fixture.figma", "site:exemple.fr"]); XCTAssertEqual(summary.places.map(\.seconds), [4_800, 2_400])
        XCTAssertEqual(summary.tasks.map(\.task), ["Atlas"])
        XCTAssertEqual(GoalTimeText.missing(summary, isCurrent: true), "Pas de mesure lundi et jeudi. Lu en partie mercredi : il peut en manquer.")

        let none = GoalTimeSummary([day(monday, [], .noSource), day(friday, [], .noSource)], goals: [goal], today: friday)
        XCTAssertNil(none.today); XCTAssertNil(none.week); XCTAssertEqual(none.unmeasured, [monday], "today is not over")
        XCTAssertEqual(GoalTimeText.missing(none, isCurrent: true), "Goalong n’a encore rien mesuré cette semaine.")
    }

    func testABigGoalHasTheTimeOfTheOnesUnderIt() throws {
        let center = center(), top = try add(center, "Grand"), child = try add(center, "Petit", under: top), old = try add(center, "Fini", under: child)
        center.finish(old)
        XCTAssertEqual(center.rules.family(top), [top, child, old]); XCTAssertEqual(center.rules.family(child), [child, old])
        let goal = try XCTUnwrap(center.book.goal(top)), ended = try XCTUnwrap(center.book.goal(old))
        XCTAssertEqual(center.rules.timeDays(goal), Array(friday.monday.week.prefix(5)))
        now += 7 * 86_400; center.refresh()
        XCTAssertEqual(center.rules.timeDays(ended), Array(friday.monday.week.prefix(5)), "the week it ended in")
        XCTAssertEqual(GoalTimeText.period(ended, days: center.rules.timeDays(ended), today: center.rules.today), "Semaine du 19 octobre")
        XCTAssertEqual(center.rules.timeDays(goal).first, friday.monday + 7)
    }

    // MARK: The file

    func testNothingIsWrittenBeforeTheFirstAnswerAndAllIsReadAgain() throws {
        let center = center(), goal = try add(center, "Atlas public")
        center.pause(goal); center.resume(goal)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try count("accueil").apply(goal: goal, always: [.place, .task], day: friday.start(), center: center.time)
        center.finish(goal)
        XCTAssertEqual(self.center().time.book, center.time.book); XCTAssertEqual(self.center().time.rules, center.time.rules)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("Atlas public"), "no name of a goal, no title of a window")
    }

    func testALaterVersionIsLeftAlone() throws {
        let first = self.center(), goal = try add(first, "Atlas public"), later = Data("{\"version\":9,\"links\":\"autre\"}".utf8)
        try later.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let center = self.center()
        XCTAssertTrue(center.time.isReadOnly); XCTAssertNotNil(center.time.notice)
        XCTAssertFalse(try count("accueil").apply(goal: goal, always: [], day: friday.start(), center: center.time))
        XCTAssertEqual(try Data(contentsOf: file), later); XCTAssertFalse(center.isReadOnly, "the goals themselves still work")
    }

    // MARK: The days, through the reader of the Journal

    func testThePageReadsTheDaysOfTheJournal() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("events"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var clock = (friday - 1).start().addingTimeInterval(9 * 3_600), events: [HistoryEvent] = []
        for step in 0...80 {
            events.append(HistoryEvent(id: "goal-\(step)", sessionID: "goal", timestamp: clock, kind: step == 0 ? .applicationActivated : .heartbeat,
                app: AppSnapshot(name: "Figma", bundleIdentifier: "fixture.Figma", processIdentifier: 7),
                window: WindowSnapshot(title: "Accueil", role: "AXWindow", subrole: "AXStandardWindow"),
                metadata: ForegroundUsageObservation(observedAt: clock, idleSeconds: 2, isForegroundVisible: true).metadata(at: clock)))
            clock += 30
        }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let lines = try events.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: root.appendingPathComponent("events/2026-10-22.jsonl"))
        let label = GoalongWorkContext.Label(application: "Figma", bundleIdentifier: "fixture.Figma", host: nil, title: GoalongWorkContext.displayTitle("Accueil"))
        let verdicts = GoalongWorkVerdicts([label.key: .init(verdict: .work, task: "Atlas")]), goal = UUID(), now = now
        var book = GoalTimeBook()
        book.set(.task, "atlas", goal: goal, shown: friday.start(), now: now)
        let reader = GoalongAnalyticsReader(root: root, now: { now }), model = GoalTimeModel(reader: reader)
        await model.load([friday - 1, friday], goals: [goal], today: friday, verdicts: verdicts, rules: GoalTimeRules(book))
        let summary = try XCTUnwrap(model.summary)
        XCTAssertFalse(model.failed); XCTAssertNil(summary.today, "nothing was measured today")
        let day = try await reader.focusDay((friday - 1).start(), verdicts: verdicts)
        XCTAssertGreaterThan(day.seconds(.work), 0); XCTAssertEqual(try XCTUnwrap(summary.week), day.seconds(.work), accuracy: 0.001, "the same time as the Journal")
        XCTAssertEqual(GoalTimeModel.inFlight, 0)
    }
}
#endif
