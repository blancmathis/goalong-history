#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Bilan de la semaine » and the steps of a round in the Journal (T-portage W1).
@MainActor final class WeekReviewTests: XCTestCase {
    private var directory: URL!
    /// Monday 19 October 2026; the clock says Friday 23.
    private let monday = HabitDay(key: "2026-10-19")!
    private var friday: HabitDay { monday + 4 }

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("week-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Checkin")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    private func center() -> WeekReviewCenter {
        WeekReviewCenter(store: .init(directory: directory, name: "weeks"), clock: { self.friday.start().addingTimeInterval(9 * 3_600) })
    }
    private func week(_ start: HabitDay, _ seen: [WeekWork.Seen]) -> [WeekWork.Day] { seen.enumerated().map { .init(day: start + $0.offset, seen: $0.element) } }

    // MARK: Work

    func testADayWithoutAMeasureIsSaidAndNeverCountsAsZero() {
        let work = WeekWork(week(monday, [.time(3_600), .nothing, .unsorted, .time(7_200), .nothing]), before: week(monday - 7, Array(repeating: .time(3_600), count: 7)), today: friday)
        XCTAssertEqual(work.seconds, 10_800)
        XCTAssertEqual(work.missing, [monday + 1], "today is not over: it is not missing yet")
        XCTAssertEqual(work.unsorted, [monday + 2])
        XCTAssertEqual(work.change, .init(seconds: 3_600, days: 2), "only the days known in both weeks")
        XCTAssertEqual(WeekReviewText.gaps(work), "Sans mesure : mardi · Pas classé : mercredi")
        XCTAssertTrue(WeekReviewText.change(work.change!).hasSuffix("de plus que la semaine d’avant, sur 2 jours comparables"))
    }
    func testAWeekWithoutAnyMeasureHasNoFigure() {
        let none = WeekWork(week(monday, Array(repeating: .nothing, count: 5)), before: [], today: friday)
        XCTAssertNil(none.seconds); XCTAssertNil(none.change)
        XCTAssertEqual(WeekReviewText.total(none), "Pas mesuré")
        XCTAssertEqual(WeekReviewText.gaps(none), "Sans mesure : 4 jours")
        XCTAssertEqual(WeekReviewText.total(WeekWork(week(monday, [.unsorted]), before: [], today: monday)), "Pas encore classé")
    }
    func testTodayAndADayReadInPartAreNotCompared() {
        var days = week(monday, [.time(3_600), .time(3_600), .time(3_600), .time(3_600), .time(60)])
        days[0].isPartial = true
        let work = WeekWork(days, before: week(monday - 7, Array(repeating: .time(3_600), count: 7)), today: friday)
        XCTAssertEqual(work.change, .init(seconds: 0, days: 3)); XCTAssertEqual(work.partial, [monday])
        XCTAssertEqual(WeekReviewText.change(work.change!), "Autant que la semaine d’avant, sur 3 jours comparables")
        let whole = WeekWork(week(monday, Array(repeating: .time(7_200), count: 7)), before: week(monday - 7, Array(repeating: .time(3_600), count: 7)), today: monday + 9)
        XCTAssertEqual(whole.change, .init(seconds: 25_200, days: 7)); XCTAssertNil(WeekReviewText.gaps(whole))
        XCTAssertTrue(WeekReviewText.change(whole.change!).hasSuffix("que la semaine d’avant"))
    }

    // MARK: Goals, habits, evenings

    func testAGoalMovesByAValueAnActionAStepOrTime() {
        func goal(_ title: String, _ measure: Goal.Measure? = nil) -> Goal { Goal(id: UUID(), title: title, created: monday - 30, measure: measure) }
        let books = goal("Lire", .init(name: "Livres", unit: "livres", target: 20)), less = goal("Alléger", .init(name: "Poids", unit: "kg", target: 70, lowerIsBetter: true))
        let site = goal("Site"), quiet = goal("Piano"), back = goal("Épargne", .init(name: "", unit: "€", target: 900))
        var book = GoalBook()
        book.goals = [books, less, site, quiet, back]
        book.set(books.id, 12, on: monday - 3); book.set(books.id, 15, on: monday + 2)
        book.set(less.id, 80, on: monday); book.set(less.id, 79, on: monday + 3)
        book.set(back.id, 500, on: monday - 1); book.set(back.id, 400, on: monday + 1)
        book.actions = [GoalAction(id: UUID(), goalID: site.id, title: "Écrire", done: monday), GoalAction(id: UUID(), goalID: site.id, title: "Avant", done: monday - 1),
                        GoalAction(id: UUID(), goalID: quiet.id, title: "Pas faite", done: nil)]
        var round = Round(name: "Sortir", every: 12, goalID: site.id, start: monday, steps: [.init(name: "Dessiner")])
        round.done[round.steps[0].id.uuidString] = .init(day: monday + 1, due: monday + 1)
        let rows = WeekGoal.all(book, rounds: [round], time: [site.id: 3_600, quiet.id: 20], week: monday)
        XCTAssertEqual(rows.map(\.title), ["Lire", "Alléger", "Site"], "a value that went back, or a few seconds, is not progress")
        XCTAssertEqual(rows[0].facts, ["12 → 15 livres"]); XCTAssertEqual(rows[1].facts, ["80 → 79 kg"])
        XCTAssertEqual(Array(rows[2].facts.suffix(2)), ["1 action faite", "1 étape faite"]); XCTAssertEqual(rows[2].facts.count, 3)
        XCTAssertEqual(WeekGoal.all(book, rounds: [round], time: [:], week: monday - 7).map(\.title), ["Site"], "the week before has only its own action")
    }
    func testAHabitCountsTheDaysAskedAndSaysTheOnesNotSeen() {
        let walk = Habit(name: "Marcher", kind: .simple, created: monday - 20, targets: [.init(from: monday - 20, weekdays: Habit.everyDay)])
        let work = Habit(name: "Travailler", kind: .time, created: monday - 20, targets: [.init(from: monday - 20, weekdays: Habit.everyDay, minutes: 60)])
        var book = HabitBook()
        book.habits = [work, walk]
        book.checks[walk.id.uuidString] = [monday, monday + 1, monday + 3]
        var measures = HabitMeasures(first: monday - 20, isLoaded: true)
        measures.work = [monday: .init(value: 90), monday + 1: .init(value: 10)]
        let rows = WeekHabit.all(HabitRules(book: book, measures: measures, today: friday), week: monday)
        XCTAssertEqual(rows.map(\.name), ["Marcher", "Travailler"], "the best kept first")
        XCTAssertEqual([rows[0].done, rows[0].asked, rows[0].unseen], [3, 4, 0], "today can still be done")
        XCTAssertEqual([rows[1].done, rows[1].asked, rows[1].unseen], [1, 2, 2])
        XCTAssertEqual(WeekReviewText.habit(rows[0]), "3 sur 4 jours")
        XCTAssertEqual(WeekReviewText.habit(rows[1]), "1 sur 2 jours · 2 jours sans mesure")
        XCTAssertTrue(WeekHabit.all(HabitRules(book: book, measures: measures, today: friday), week: monday - 70).isEmpty, "before they existed")
    }
    func testTheEveningsKeepWhatWasWritten() {
        let records = [CheckinRecord(kind: .evening, day: monday + 2, minute: 1_200, answers: ["day": .scale(4)]),
                       CheckinRecord(kind: .evening, day: monday, minute: 1_200, answers: ["moved": .text("La page"), "day": .scale(3)]),
                       CheckinRecord(kind: .evening, day: monday + 1, minute: 1_200, answers: ["energy": .scale(2)]),
                       CheckinRecord(kind: .morning, day: monday, minute: 500, answers: ["one": .text("Écrire")]),
                       CheckinRecord(kind: .evening, day: monday + 7, minute: 1_200, answers: ["moved": .text("Après")])]
        XCTAssertEqual(WeekEvening.all(records, week: monday), [.init(day: monday, text: "La page", score: 3), .init(day: monday + 2, text: nil, score: 4)])
    }

    // MARK: The file

    func testTheAnswersAreOptionalAndKeptByWeek() throws {
        let center = center(), goal = UUID()
        XCTAssertTrue(center.keep("  ", goal: nil, week: monday))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("weeks.json").path), "nothing to keep, nothing written")
        XCTAssertTrue(center.keep(" Commencer tôt ", goal: goal, week: friday))
        XCTAssertEqual(self.center().book.entry(monday), .init(week: monday, answer: "Commencer tôt", goal: goal))
        XCTAssertTrue(center.keep("", goal: nil, week: monday)); XCTAssertNil(self.center().book.entry(monday))
    }
    func testAFileOfALaterVersionIsLeftAlone() throws {
        XCTAssertTrue(center().keep("Oui", goal: nil, week: monday))
        let file = directory.appendingPathComponent("weeks.json"), later = Data("{\"version\":9,\"entries\":[]}".utf8)
        try later.write(to: file)
        let center = center()
        XCTAssertTrue(center.isReadOnly); XCTAssertNotNil(center.notice)
        XCTAssertFalse(center.keep("Non", goal: nil, week: monday)); XCTAssertEqual(try Data(contentsOf: file), later)
    }

    // MARK: Opening

    func testTheWeekToLookBackOn() {
        XCTAssertEqual(WeekReviewRules.week(friday), monday); XCTAssertEqual(WeekReviewRules.week(monday + 6), monday)
        XCTAssertEqual(WeekReviewRules.week(monday + 7), monday); XCTAssertEqual(WeekReviewRules.week(monday + 10), monday)
        XCTAssertEqual(WeekReviewText.dates(monday), "Du 19 au 25 octobre")
        XCTAssertEqual(WeekReviewText.dates(HabitDay(key: "2026-10-26")!), "Du 26 octobre au 1er novembre")
    }
    func testTheReviewOpensOverTheWindowAndLeadsToADay() {
        let stage = MomentStage()
        var opened: [String] = []
        stage.review(friday) { section, day in opened.append(section.rawValue + (day.map { HabitDay($0).key } ?? "")) }
        XCTAssertEqual(stage.moment, .week(monday))
        stage.go(.history, monday.start()); XCTAssertEqual(opened, [DashboardSection.history.rawValue + "2026-10-19"])
        stage.close(); XCTAssertNil(stage.moment)
    }

    // MARK: Rounds in the Journal

    func testTheStepsOfADayWithWhereTheRoundStood() {
        var round = Round(name: "Sortir une app", every: 12, number: 2, title: "Liste", start: monday, steps: [.init(name: "Choisir", day: 1), .init(name: "Dessiner", day: 2), .init(name: "Écrire", day: 5)])
        for (index, day) in [0, 1].enumerated() { round.done[round.steps[index].id.uuidString] = .init(day: monday + day, due: monday + day) }
        round.past = [.init(number: 1, title: "", start: monday - 12, days: 12, left: 0, late: []), ]
        let sheets = Round(name: "Changer les draps", every: 14, start: monday, closed: monday + 1)
        let rules = RoundRules(book: RoundBook(rounds: [round, sheets]), today: friday)
        XCTAssertEqual(JournalRoundDay.all(rules, on: monday), [.init(id: round.id, title: "Sortir une app · Liste", steps: ["Choisir"], state: "1 sur 3")])
        XCTAssertEqual(JournalRoundDay.all(rules, on: monday + 1).map(\.state), ["2 sur 3", "Fait"])
        XCTAssertEqual(JournalRoundDay.all(rules, on: monday - 1), [.init(id: round.id, title: "Sortir une app · tour 1", steps: [], state: "Tour terminé")])
        XCTAssertTrue(JournalRoundDay.all(rules, on: monday + 2).isEmpty)
    }
    func testARoundLeftBeforeItsEndIsNotSaidDone() {
        var round = Round(name: "Sortir une app", every: 12, number: 2, start: monday, steps: [.init(name: "Choisir")])
        round.past = [.init(number: 1, title: "", start: monday - 5, days: 5, left: 1, late: [])]
        var sheets = Round(name: "Changer les draps", every: 14, number: 2, start: monday)
        sheets.past = [.init(number: 1, title: "", start: monday - 5, days: 6, left: 0, late: [])]
        let rules = RoundRules(book: RoundBook(rounds: [round, sheets]), today: friday)
        XCTAssertTrue(JournalRoundDay.all(rules, on: monday - 1).isEmpty)
        XCTAssertTrue(JournalRoundDay.all(rules, on: monday).isEmpty, "replaced the same day: it may never have been done")
    }
}
#endif
