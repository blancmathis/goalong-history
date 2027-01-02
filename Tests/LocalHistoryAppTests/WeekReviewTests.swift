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
        XCTAssertEqual(WeekSentence(work: work, change: nil, isCurrent: true).text, "Tu as travaillé \(WeekReviewText.duration(3_600)) de plus que la semaine d’avant, sur 2 jours comparables.")
    }
    func testAWeekWithoutAnyMeasureHasNoFigure() {
        let none = WeekWork(week(monday, Array(repeating: .nothing, count: 5)), before: [], today: friday)
        XCTAssertNil(none.seconds); XCTAssertNil(none.change)
        XCTAssertEqual(WeekSentence(work: none, change: nil, isCurrent: true).text, "Goalong n’a rien mesuré cette semaine.")
        XCTAssertEqual(WeekReviewText.gaps(none), "Sans mesure : 4 jours")
        XCTAssertTrue(none.isUnseen, "the sentence already says it: no count of days under it")
        let unsorted = WeekWork(week(monday, [.unsorted]), before: [], today: monday)
        XCTAssertFalse(unsorted.isUnseen)
        XCTAssertEqual(WeekSentence(work: unsorted, change: nil, isCurrent: false).text, "Ton temps n’est pas encore classé cette semaine-là.")
    }
    func testTodayAndADayReadInPartAreNotCompared() {
        var days = week(monday, [.time(3_600), .time(3_600), .time(3_600), .time(3_600), .time(60)])
        days[0].isPartial = true
        let work = WeekWork(days, before: week(monday - 7, Array(repeating: .time(3_600), count: 7)), today: friday)
        XCTAssertEqual(work.change, .init(seconds: 0, days: 3)); XCTAssertEqual(work.partial, [monday])
        XCTAssertEqual(WeekSentence(work: work, change: nil, isCurrent: true).strong, WeekReviewText.duration(14_460), "nothing changed: the total is the figure")
        let whole = WeekWork(week(monday, Array(repeating: .time(7_200), count: 7)), before: week(monday - 7, Array(repeating: .time(3_600), count: 7)), today: monday + 9)
        XCTAssertEqual(whole.change, .init(seconds: 25_200, days: 7)); XCTAssertNil(WeekReviewText.gaps(whole))
        XCTAssertTrue(WeekSentence(work: whole, change: nil, isCurrent: false).text.hasSuffix("de plus que la semaine d’avant."))
    }

    func testTheTimeToClassifyIsSaid() {
        var days = week(monday, [.time(3_600), .unsorted, .time(60)]); days[0].toClassify = 5_400; days[1].toClassify = 1_800
        let work = WeekWork(days, before: [], today: friday)
        XCTAssertEqual(work.toClassify, 7_200); XCTAssertEqual(WeekReviewText.toClassify(work), "\(WeekReviewText.duration(7_200)) à classer")
        days[0].toClassify = 60; days[1].toClassify = 0
        XCTAssertNil(WeekReviewText.toClassify(WeekWork(days, before: [], today: friday)), "A minute changes nothing")
    }

    /// A choice is asked for a week that can still follow it, by its real name.
    func testTheQuestionIsAboutAWeekThatIsNotOver() {
        XCTAssertEqual(WeekAfter(monday, today: friday), .coming); XCTAssertEqual(WeekAfter(monday, today: monday + 6), .coming)
        XCTAssertEqual(WeekAfter(monday, today: monday + 7), .current); XCTAssertEqual(WeekAfter(monday, today: monday + 13), .current)
        XCTAssertEqual(WeekAfter(monday, today: monday + 14), .over)
        XCTAssertEqual(WeekAfter.current.question, "Quel objectif d’abord cette semaine ?"); XCTAssertEqual(WeekAfter.coming.note, "Note pour la semaine prochaine")
    }
    func testAGoalIsReadWholeInItsChoice() {
        XCTAssertEqual(WeekReviewPage.short("Courir un semi-marathon en moins de deux heures"), "Courir un semi-marathon en moins de deux heures")
        XCTAssertEqual(WeekReviewPage.short(String(repeating: "a", count: 90)).count, 64)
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
    /// 2027-01-02 (41): « Rien de demandé cette semaine » with a routine done and a habit to do today.
    func testTheRoutinesAndWhatIsAskedTodayAreThere() {
        let read = Habit(name: "Lire", kind: .simple, created: friday, targets: [.init(from: friday, weekdays: Habit.everyDay)])
        var book = HabitBook(); book.habits = [read]
        let habits = HabitRules(book: book, measures: .init(first: friday, isLoaded: true), today: friday)
        var morning = Routine.ready(.allCases[0], training: false, today: friday); morning.name = "Matin"; morning.days = Habit.everyDay
        var evening = morning; evening.id = UUID(); evening.name = "Plus tard"; evening.days = [(friday + 1).weekday]
        var routines = RoutineBook(routines: [morning, evening])
        let waiting = WeekHabit.all(habits, RoutineRules(book: routines, today: friday, minute: 720), week: monday)
        XCTAssertEqual(waiting.count, 3); XCTAssertEqual(waiting.filter { $0.due == .today }.count, 2); XCTAssertEqual(waiting.filter { $0.due == .later }.count, 1)
        XCTAssertEqual(WeekReviewText.habit(waiting.first { $0.id == read.id }!), "à faire aujourd’hui")
        XCTAssertEqual(WeekReviewText.habit(waiting.first { $0.id == evening.id }!), "prévu cette semaine")
        routines.runs[morning.id.uuidString] = [RoutineRun(day: friday, minute: 480, seconds: 60, steps: morning.steps.map { .init(id: $0.id, name: $0.name, by: .you) }, total: morning.steps.count)]
        let done = WeekHabit.all(habits, RoutineRules(book: routines, today: friday, minute: 720), week: monday)
        XCTAssertEqual(done.first?.id, morning.id, "the best kept first"); XCTAssertEqual(done.first.map(WeekReviewText.habit), "1 sur 1 jour")
        XCTAssertTrue(WeekHabit.all(habits, RoutineRules(book: routines, today: friday, minute: 720), week: monday - 7).isEmpty, "before they existed")
    }
    /// 2027-01-02 (42): « Travail 9 min » with hours to classify.
    func testTheMonthSaysWhatIsLeftToClassify() {
        let first = HabitDay(key: "2026-10-01")!
        var days = week(first, [.time(540), .unsorted]); days[1].toClassify = 7_200
        func names(_ days: [WeekWork.Day]) -> [String] { WeekReviewMonth.figures(MonthWork(days, before: [], today: friday), scores: [], before: "septembre").map(\.name) }
        XCTAssertEqual(MonthWork(days, before: [], today: friday).toClassify, 7_200)
        XCTAssertTrue(names(days).contains("Reste à classer"))
        days[1].toClassify = 120; XCTAssertFalse(names(days).contains("Reste à classer"), "a few minutes are not worth a line")
        XCTAssertEqual(WeekReviewText.noGoal(isBlank: true, isCurrent: true), "Aucun objectif pour l’instant")
        XCTAssertEqual(WeekReviewText.noGoal(isBlank: false, isCurrent: true), "Aucun objectif en cours ce mois-ci")
        XCTAssertEqual(WeekReviewText.noGoal(isBlank: false, isCurrent: false), "Aucun objectif ce mois-là")
    }
    /// 2027-01-02 (38): every answer, the last one first, one question at a time.
    func testEveryAnswerIsFoundAgain() {
        let set = UUID(), water = UUID()
        let checkin = [CheckinRecord(kind: .morning, day: friday, minute: 500, answers: ["energy": .scale(4), "one": .text("Écrire"), "old": .text("Gardé")]),
                       CheckinRecord(kind: .evening, day: friday - 1, minute: 30, answers: ["energy": .scale(2)]),
                       CheckinRecord(kind: .morning, day: friday - 1, minute: 500, answers: ["energy": .scale(3)])]
        let own = [QuestionRecord(set: set, name: "Santé", day: friday - 1, minute: 1_200, session: nil,
                                  entries: [.init(id: water, question: "Tu as bu combien ?", text: "2 litres", theme: .work)])]
        let all = PastAnswers.all(checkin, own)
        XCTAssertEqual(all.map(\.title), ["Questions du matin", "Questions du soir", "Santé", "Questions du matin"], "the evening answered after midnight is the last of its day")
        XCTAssertEqual(all[0].lines.map(\.text), ["4/5", "Écrire", "Gardé"]); XCTAssertEqual(all[0].lines.last?.name, "Question retirée")
        XCTAssertEqual(PastAnswers.themes(all).map(\.title), ["Questions du matin", "Questions du soir", "Santé"])
        XCTAssertEqual(PastAnswers.only("morning/energy", all).flatMap(\.lines).map(\.text), ["4/5", "3/5"])
        XCTAssertEqual(PastAnswers.only(water.uuidString, all).map(\.day), [friday - 1]); XCTAssertEqual(PastAnswers.only(nil, all), all)
        XCTAssertEqual(PastAnswers.name(friday, today: friday), "Aujourd’hui"); XCTAssertEqual(PastAnswers.name(friday - 1, today: friday), "Hier")
        XCTAssertEqual(PastAnswers.name(monday, today: friday), "Lundi 19 octobre")
        XCTAssertEqual(PastAnswers.name(HabitDay(key: "2025-10-01")!, today: friday), "Mercredi 1er octobre 2025")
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
    func testTheReviewOpensInTheJournalOnTheWeekOfThatDay() {
        let route = WeekReviewRoute()
        XCTAssertNil(route.place)
        route.show(friday); XCTAssertEqual(route.place, .week(monday))
        route.close(); XCTAssertNil(route.place)
        WeekReviewCenter.gallery = center(); defer { WeekReviewCenter.gallery = nil }
        route.showMonth(); XCTAssertEqual(route.place, .month(HabitDay(key: "2026-09-01")!), "the 23rd: October is not over")
    }

    // MARK: Six weeks, the sentence, the month

    private func goalDays(_ start: HabitDay, _ count: Int, _ seconds: [UUID: TimeInterval]) -> [WeekGoalDay] { (0..<count).map { .init(day: start + $0, seconds: seconds) } }

    func testTheBarsNeverShowAnUnknownWeekAsZero() {
        let site = Goal(id: UUID(), title: "Site", created: monday - 90), rules = GoalRules(book: GoalBook(goals: [site]), today: friday)
        var days = goalDays(monday - 14, 7, [site.id: 600]) + goalDays(monday - 7, 7, [:]) + goalDays(monday, 5, [site.id: 1_200])
        days[0].isMeasured = false; days[0].seconds = [:]
        let bars = WeekGoalBars.pick(rules, days: days, week: monday, first: nil)
        XCTAssertEqual(bars.count, 1)
        XCTAssertEqual(bars[0].bars.map(\.week), (0..<6).map { monday - 35 + 7 * $0 })
        XCTAssertEqual(bars[0].bars.map(\.value), [nil, nil, nil, 3_600, 0, 6_000], "measured without this goal is zero, not measured is not")
        XCTAssertEqual(bars[0].missing, 1); XCTAssertNil(bars[0].target); XCTAssertEqual(bars[0].top, 6_000)
        XCTAssertEqual(WeekReviewText.value(nil, .time), "–")
        XCTAssertEqual(bars[0].labelled, [3, 5], "the first known, the greatest, the last")
        let hours: [Double] = [2, 3, 9, 4, 5, 6]
        let weeks = hours.enumerated().map { WeekGoalBars.Bar(week: monday - 35 + 7 * $0.offset, value: $0.element * 3_600) }
        let six = WeekGoalBars(id: site.id, title: "Site", side: bars[0].side, kind: .time, bars: weeks)
        XCTAssertEqual(six.labelled, [0, 2, 5])
        XCTAssertTrue(WeekReviewText.bar(bars[0].bars[0], .time).hasSuffix("pas mesuré"))
        XCTAssertTrue(WeekGoalBars.pick(rules, days: goalDays(monday, 5, [:]), week: monday, first: nil).isEmpty)
    }
    func testTwoGoalsAtMostOneOfEachSideAndTheChosenOneFirst() {
        func goal(_ title: String, _ side: GoalSide = .time) -> Goal { Goal(id: UUID(), title: title, side: side, created: monday - 90) }
        let site = goal("Site"), book = goal("Livre"), run = goal("Course", .health)
        var values = goal("Épargne"); values.measure = .init(name: "", unit: "€", target: 900)
        var goals = GoalBook(goals: [site, book, run, values])
        goals.set(values.id, 300, on: monday - 7); goals.set(values.id, 450, on: monday + 1)
        let rules = GoalRules(book: goals, today: friday), days = goalDays(monday, 4, [site.id: 7_200, book.id: 3_600, run.id: 900])
        XCTAssertEqual(WeekGoalBars.pick(rules, days: days, week: monday, first: nil).map(\.title), ["Site", "Course"])
        XCTAssertEqual(WeekGoalBars.pick(rules, days: days, week: monday, first: book.id).map(\.title), ["Livre", "Course"])
        let typed = WeekGoalBars.pick(rules, days: [], week: monday, first: nil)
        XCTAssertEqual(typed.map(\.title), ["Épargne"])
        XCTAssertEqual(typed[0].bars.map(\.value), [nil, nil, nil, nil, 300, 450]); XCTAssertEqual(typed[0].top, 900)
        XCTAssertEqual(WeekReviewText.target(typed[0]), "Cible : \(GoalText.quantity(900, "€"))")
        XCTAssertEqual(typed[0].missing, 0, "a value is typed, not measured")
    }
    func testTheSentenceComparesOnlyTheDaysKnownInBothWeeks() throws {
        let site = Goal(id: UUID(), title: "Site", created: monday - 90), book = GoalBook(goals: [site])
        var days = goalDays(monday - 7, 7, [site.id: 1_800]) + goalDays(monday, 5, [site.id: 3_600])
        days[1].isMeasured = false
        let change = try XCTUnwrap(WeekGoalChange.greatest(book, days: days, week: monday, today: friday))
        XCTAssertEqual(change, .init(title: "Site", seconds: 5_400, days: 3), "neither Tuesday nor today")
        let work = WeekWork(week(monday, [.time(3_600)]), before: [], today: friday)
        XCTAssertEqual(WeekSentence(work: work, change: change, isCurrent: true).text,
                       "Tu as passé \(WeekReviewText.duration(5_400)) de plus sur « Site » que la semaine d’avant, sur 3 jours comparables.")
        XCTAssertNil(WeekGoalChange.greatest(book, days: goalDays(monday, 5, [site.id: 3_600]), week: monday, today: friday), "nothing to compare to")
    }
    func testAMonthAveragesOnlyTheDaysKnown() {
        XCTAssertEqual(WeekReviewRules.first(of: friday).key, "2026-10-01"); XCTAssertEqual(WeekReviewRules.next(HabitDay(key: "2026-12-01")!).key, "2027-01-01")
        XCTAssertEqual(WeekReviewRules.next(HabitDay(key: "2026-02-01")!).key, "2026-03-01")
        XCTAssertEqual(WeekReviewRules.month(HabitDay(key: "2026-10-27")!).key, "2026-10-01"); XCTAssertEqual(WeekReviewRules.month(HabitDay(key: "2026-10-26")!).key, "2026-09-01")
        let first = HabitDay(key: "2026-10-01")!
        let work = MonthWork(week(first, [.time(3_600), .nothing] + Array(repeating: .time(7_200), count: 5)), before: week(first - 30, Array(repeating: .time(5_400), count: 5)), today: friday)
        XCTAssertEqual(work.seconds, 39_600); XCTAssertEqual(work.days, 6); XCTAssertEqual(work.missing, 1); XCTAssertEqual(work.average, 6_600)
        XCTAssertEqual(WeekReviewText.change(work, before: "septembre"), "↑ \(WeekReviewText.duration(1_200)) depuis septembre")
        let few = MonthWork(week(first, [.time(3_600)]), before: [], today: friday)
        XCTAssertNil(few.average); XCTAssertNil(WeekReviewText.change(few, before: "septembre"))
    }
    func testANoteIsSortedInPlaceAndCanComeBack() throws {
        let notes = QuickNotes(folder: directory, clock: { self.friday.start().addingTimeInterval(20 * 3_600) })
        notes.add("Lire l’article")
        let id = try XCTUnwrap(notes.waiting.first?.id)
        notes.put(id, .later); XCTAssertEqual(notes.later.map(\.id), [id])
        XCTAssertTrue(notes.put(id, .dropped)); XCTAssertTrue(notes.later.isEmpty)
        XCTAssertTrue(notes.putBack(id, plan: nil, to: .later)); XCTAssertEqual(notes.later.map(\.id), [id])
        XCTAssertTrue(notes.sendToTomorrow(id, plan: nil)); XCTAssertEqual(notes.note(id)?.day, (friday + 1).key)
        XCTAssertTrue(notes.putBack(id, plan: nil, to: .later)); XCTAssertEqual(notes.later.map(\.id), [id])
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
        XCTAssertEqual(JournalRoundDay.all(rules, on: monday - 1), [.init(id: round.id, title: "Sortir une app · 1re fois", steps: [], state: "Fini")])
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
