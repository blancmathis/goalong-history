#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The rules of objectifs-habitudes-spec.md §7.4 to 7.6 and home-spec.md §3.3, with the cases checked in the mock-up.
final class HabitsRulesTests: XCTestCase {
    /// Friday 23 October 2026.
    private let friday = HabitDay(key: "2026-10-23")!
    private var monday: HabitDay { friday.monday }

    private func rules(_ habits: [Habit], ticks: [Int: [HabitDay]] = [:], work: [HabitDay: Double] = [:], unseen: [HabitDay: Double] = [:],
                       sessions: [HabitDay: Double] = [:], first: HabitDay? = nil, today: HabitDay? = nil) -> HabitRules {
        var book = HabitBook(habits: habits)
        for (index, days) in ticks { for day in days { book.set(habits[index].id, on: day, done: true) } }
        let measures = HabitMeasures(work: Dictionary(uniqueKeysWithValues: work.map { ($0.key, .init(value: $0.value, unseen: unseen[$0.key] ?? 0)) }),
                                     sessions: sessions.mapValues { .init(value: $0) }, first: first ?? friday - 34, isLoaded: true)
        return HabitRules(book: book, measures: measures, today: today ?? friday)
    }

    // MARK: Days

    func testADayIsTheSameInEveryTimeZoneAndAcrossAChangeOfHour() {
        XCTAssertEqual(friday.key, "2026-10-23"); XCTAssertEqual(friday.weekday, 5); XCTAssertEqual(monday.key, "2026-10-19")
        XCTAssertEqual((friday + 2).key, "2026-10-25", "the night of 25 hours in Paris")
        XCTAssertEqual((friday + 3).key, "2026-10-26")
        XCTAssertNil(HabitDay(key: "2026-02-30")); XCTAssertNil(HabitDay(key: "2026-1-3")); XCTAssertNil(HabitDay(key: "hier"))
        var paris = Calendar(identifier: .gregorian); paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        var tokyo = paris; tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let evening = friday.start(calendar: paris).addingTimeInterval(20 * 3_600)
        XCTAssertEqual(HabitDay(evening, calendar: paris), friday); XCTAssertEqual(HabitDay(evening, calendar: tokyo), friday + 1)
        XCTAssertEqual(HabitDay((friday + 2).start(calendar: paris), calendar: paris), friday + 2)
        var buddhist = Calendar(identifier: .buddhist); buddhist.timeZone = paris.timeZone
        XCTAssertEqual(HabitDay(evening, calendar: buddhist), friday)
    }

    // MARK: Today

    /// « 2 sur 7 faites aujourd’hui »; the count per week is shown, never counted.
    func testTwoOfSevenToday() {
        let ticked = (1...5).map { Habit.simple("H\($0)", from: monday - 7) }
        let work = Habit.time("Travail", minutes: 360, days: Habit.workDays, from: monday - 7)
        let calls = Habit.count("Appels", times: 1, per: .day, from: monday - 7)
        let sessions = Habit.count("Séances", times: 12, per: .week, from: monday - 7)
        let weekend = Habit.simple("Marche", days: [6, 7], from: monday - 7)
        let value = rules(ticked + [work, calls, sessions, weekend], ticks: [0: [friday], 1: [friday]], work: [friday: 325], sessions: [friday: 0])
        XCTAssertEqual(value.day.done, 2); XCTAssertEqual(value.day.due, 7)
    }

    func testAMeasuredHabitIsDoneAtItsTarget() {
        let work = Habit.time("Travail", minutes: 360, days: Habit.workDays, from: monday)
        XCTAssertEqual(rules([work], work: [friday: 360]).mark(work, friday), .done)
        XCTAssertEqual(rules([work], work: [friday: 90]).mark(work, friday), .part(0.25))
        XCTAssertEqual(rules([work], work: [friday: 0]).mark(work, friday), .open)
        XCTAssertEqual(rules([work], work: [monday: 0]).mark(work, monday), .missed)
        XCTAssertEqual(rules([work]).mark(work, friday + 1), .rest, "Saturday is not asked")
        XCTAssertEqual(rules([work]).mark(work, monday - 1), .rest, "before the habit")
    }

    func testATickOnADayOffIsDoneAndADayBeforeTheHabitIsNotAsked() {
        let run = Habit.simple("Course", days: Habit.threeDays, from: monday + 1)
        let value = rules([run], ticks: [0: [monday + 1, monday + 2]])
        XCTAssertEqual(value.mark(run, monday), .rest); XCTAssertEqual(value.mark(run, monday + 1), .done)
        XCTAssertEqual(value.mark(run, friday), .open); XCTAssertEqual(value.week(run, of: friday), .init(got: 2, aim: 2))
    }

    // MARK: A day that was not measured

    /// Recording paused, Goalong closed, permission lost: neither done nor missed, out of the count, the score and the series.
    func testADayNotMeasuredIsNeutral() {
        let work = Habit.time("Travail", minutes: 360, days: Habit.workDays, from: monday - 7)
        let value = rules([work], work: [monday: 360, monday + 1: 360, friday: 360])
        XCTAssertEqual(value.mark(work, monday + 2), .unmeasured)
        XCTAssertFalse(value.isMiss(work, monday + 2)); XCTAssertNil(value.score(monday + 2))
        XCTAssertEqual(value.streak(work), .init(days: 3)); XCTAssertEqual(value.series, 3)
        let today = rules([work, .simple("Lire", from: monday)])
        XCTAssertEqual(today.day.due, 1); XCTAssertEqual(today.day.done, 0)
        XCTAssertNil(rules([work]).week(work, of: friday), "no measured day: no figure")
        XCTAssertNil(rules([work]).mean(days: 7)); XCTAssertNil(rules([work]).score(friday))
    }

    /// Four hours seen and three hours unknown may have been the six that were asked.
    func testAHoleThatMayHaveBeenEnoughIsNotAMiss() {
        let work = Habit.time("Travail", minutes: 360, days: Habit.workDays, from: monday - 7)
        XCTAssertEqual(rules([work], work: [monday: 240], unseen: [monday: 180]).mark(work, monday), .unmeasured)
        XCTAssertEqual(rules([work], work: [monday: 240], unseen: [monday: 60]).mark(work, monday), .part(240.0 / 360))
        XCTAssertEqual(rules([work], work: [monday: 360], unseen: [monday: 180]).mark(work, monday), .done)
    }

    func testNoDefinitionOfWorkIsNeverZero() {
        let work = Habit.time("Travail", minutes: 360, days: Habit.everyDay, from: monday)
        var measures = HabitMeasures(work: [monday: .init(value: 0)], first: monday, isLoaded: true)
        measures.needsDefinition = true
        let value = HabitRules(book: HabitBook(habits: [work]), measures: measures, today: friday)
        XCTAssertEqual(value.mark(work, monday), .unmeasured); XCTAssertNil(value.week(work, of: friday))
    }

    // MARK: Week, streak

    func testTheWeekSumsWhatEachKindCounts() {
        let paragraph = Habit.simple("Écrire", from: monday - 7)
        let work = Habit.time("Travail", minutes: 360, days: Habit.workDays, from: monday - 7)
        let sessions = Habit.count("Séances", times: 12, per: .week, from: monday - 7)
        let calls = Habit.count("Appels", times: 2, per: .day, from: monday - 7)
        let value = rules([paragraph, work, sessions, calls], ticks: [0: [monday, monday + 1, monday + 2, monday + 3]],
                          work: [monday: 300, monday + 1: 371, monday + 2: 200, friday: 325], sessions: [monday: 3, monday + 1: 4, friday: 4])
        XCTAssertEqual(value.week(paragraph, of: friday), .init(got: 4, aim: 7))
        XCTAssertEqual(value.week(work, of: friday), .init(got: 1_196, aim: 1_800), "19 h 56 / 30 h")
        XCTAssertEqual(value.week(sessions, of: friday), .init(got: 11, aim: 12))
        XCTAssertEqual(value.week(calls, of: friday), .init(got: 11, aim: 14))
        XCTAssertEqual(value.aim(sessions, friday), 3, "12 a week: 3 a day, over five days")
    }

    /// « Étirements », 5 d’affilée: one miss keeps the count, today not done yet is left aside.
    func testFiveInARowWithOneMiss() {
        let stretch = Habit.simple("Étirements", from: friday - 11)
        let done = [friday - 6, friday - 5, friday - 4, friday - 2, friday - 1]
        let value = rules([stretch], ticks: [0: done + [friday - 10, friday - 11]])
        XCTAssertEqual(value.streak(stretch), .init(days: 5))
        XCTAssertFalse(value.missedTwice(stretch))
        XCTAssertEqual(HabitText.streak(.init(days: 5)), "5 d’affilée"); XCTAssertNil(HabitText.streak(.init(days: 0)))
    }

    func testTwoMissesInARowStartAgainAndADayOffDoesNotCount() {
        let run = Habit.simple("Course", days: Habit.threeDays, from: monday - 14)
        XCTAssertEqual(rules([run], ticks: [0: [monday - 14, monday - 12, monday - 10, monday - 7]]).streak(run), .init(days: 0))
        XCTAssertEqual(rules([run], ticks: [0: [monday - 14, monday - 12, monday - 10, monday - 7, monday - 5, monday]]).streak(run), .init(days: 6),
                       "a Friday missed, then a Wednesday: a done Monday between them")
    }

    func testAMeasuredStreakSaysWhenItMayBeLonger() {
        let work = Habit.time("Travail", minutes: 60, days: Habit.everyDay, from: friday - 200)
        let all = Dictionary(uniqueKeysWithValues: (0..<35).map { (friday - $0, 60.0) })
        XCTAssertEqual(rules([work], work: all).streak(work), .init(days: 35, isAtLeast: true))
    }

    // MARK: Targets

    /// A new target starts today: yesterday is still judged by the old one.
    func testAChangedTargetLeavesThePastAlone() {
        var work = Habit.time("Travail", minutes: 360, days: Habit.workDays, from: monday - 7)
        work.aim(.init(from: friday, weekdays: Habit.workDays, minutes: 180))
        XCTAssertEqual(work.targets.count, 2)
        let value = rules([work], work: [monday: 200, friday: 200])
        XCTAssertEqual(value.mark(work, monday), .part(200.0 / 360)); XCTAssertEqual(value.mark(work, friday), .done)
        work.aim(.init(from: friday, weekdays: Habit.workDays, minutes: 180))
        XCTAssertEqual(work.targets.count, 2, "the same aim adds nothing")
        work.aim(.init(from: friday, weekdays: Habit.workDays, minutes: 240))
        XCTAssertEqual(work.targets.map(\.minutes), [360, 240], "twice the same day: one target")
        XCTAssertTrue(work.isValid)
    }

    // MARK: Score

    /// 5 h 25 of 6 h is 64 of 71, a paragraph not written 0 of 29: the day is at 64.
    func testTheScoreOfTheDay() throws {
        XCTAssertEqual(HabitScore.points([.time, .simple]), [71, 29])
        let work = Habit.time("Travail", minutes: 360, days: Habit.workDays, from: monday)
        let paragraph = Habit.simple("Écrire un paragraphe", from: monday)
        let score = try XCTUnwrap(rules([work, paragraph], work: [friday: 325]).score(friday))
        XCTAssertEqual(score.lines.map(\.got), [64, 0]); XCTAssertEqual(score.lines.map(\.of), [71, 29]); XCTAssertEqual(score.total, 64)
        XCTAssertEqual(score.lines[0].measure, "5\u{00A0}h\u{00A0}25 sur 6\u{00A0}h")
    }

    func testThePointsAlwaysMakeOneHundredAndOnlyDoneGivesThemAll() {
        for times in 0...4 { for others in 0...7 where times + others > 0 {
            let points = HabitScore.points(Array(repeating: .time, count: times) + Array(repeating: .count, count: others))
            XCTAssertEqual(points.reduce(0, +), 100, "\(times) \(others)"); XCTAssertTrue(points.allSatisfy { $0 > 0 })
        } }
        XCTAssertEqual(HabitScore.got(71, fraction: 0.999), 70); XCTAssertEqual(HabitScore.got(71, fraction: 1), 71); XCTAssertEqual(HabitScore.got(0, fraction: 0.5), 0)
    }

    func testTheWeekIsTheMeanOfTheFinishedDays() {
        XCTAssertEqual(HabitRules.mean([38, 71, 100, 79, 100, 100]), 81); XCTAssertNil(HabitRules.mean([]))
        let read = Habit.simple("Lire", from: friday - 3)
        let value = rules([read], ticks: [0: [friday - 3, friday - 1, friday]])
        XCTAssertEqual(value.mean(days: 7), 67, "three finished days, today left out")
        XCTAssertNil(rules([Habit.simple("Lire", from: friday)], ticks: [0: [friday]]).mean(days: 7), "nothing finished: no score, not zero")
        XCTAssertNil(rules([Habit.simple("Marche", days: [7], from: monday)]).score(friday), "nothing asked today")
    }

    func testHealthIsABonusUnlessThereIsNothingElse() {
        let run = Habit.simple("Course", from: monday), read = Habit.simple("Lire", from: monday)
        let value = rules([run, read], ticks: [1: [friday]])
        XCTAssertEqual(value.score(friday) { $0.id == run.id }?.total, 100)
        XCTAssertEqual(rules([run], ticks: [0: [friday]]).score(friday) { _ in true }?.total, 100)
    }

    /// « Une journée compte quand tu atteins au moins un objectif du jour. »
    func testTheSeriesOfDays() {
        let read = Habit.simple("Lire", days: Habit.workDays, from: friday - 20), walk = Habit.simple("Marche", days: Habit.workDays, from: friday - 20)
        let done = [monday - 3, monday, monday + 1, monday + 3]
        XCTAssertEqual(rules([read, walk], ticks: [0: done, 1: [monday + 2]]).series, 5, "the weekend asked nothing, today is not over")
        XCTAssertEqual(rules([read, walk], ticks: [0: done, 1: [monday + 2, friday]]).series, 6)
        XCTAssertEqual(rules([read], ticks: [0: done]).series, 1, "Wednesday broke it")
        XCTAssertEqual(rules([]).series, 0)
    }

    // MARK: Advice

    func testTheEasierTargetIsTheUsualTime() {
        let work = Habit.time("Travail", minutes: 360, days: Habit.everyDay, from: friday - 8)
        let minutes: [Double] = [250, 240, 230, 220, 215, 200, 100, 90]
        let days = Dictionary(uniqueKeysWithValues: minutes.enumerated().map { (friday - ($0.offset + 1), $0.element) })
        // Rank 62 % of eight, largest first: the fifth, 215 min, down to 3 h 30.
        XCTAssertEqual(rules([work], work: days).easier(work), 210)
        var hard = days; hard[friday - 1] = 400
        XCTAssertNil(rules([work], work: hard).easier(work), "done yesterday: nothing to say")
        XCTAssertNil(rules([work], work: [friday - 1: 10, friday - 2: 20]).easier(work), "under 30 min")
        XCTAssertNil(rules([work], work: [friday - 1: 200]).easier(work), "one miss, the other days not measured")
        var book = HabitBook(habits: [work]); book.refused[work.id.uuidString] = friday - 2
        let measures = rules([work], work: days).measures
        XCTAssertNil(HabitRules(book: book, measures: measures, today: friday).advice)
        book.refused[work.id.uuidString] = friday - 7
        XCTAssertEqual(HabitRules(book: book, measures: measures, today: friday).advice?.minutes, 210)
    }

    // MARK: Words

    func testTheWordsOfAHabit() {
        var stretch = Habit.simple("Étirements", anchor: "Après ma course", from: monday); stretch.mini = "2 min"
        XCTAssertEqual(HabitText.detail(stretch), "Après ma course · au minimum 2 min")
        XCTAssertEqual(HabitText.detail(.simple("Lire", days: Habit.threeDays, from: monday)), "3× par semaine · lun., mer., ven.")
        XCTAssertEqual(HabitText.detail(.time("Travail", minutes: 360, days: Habit.workDays, from: monday)), "6\u{00A0}h par jour · En semaine")
        XCTAssertEqual(HabitText.detail(.count("Séances", times: 12, per: .week, from: monday)), "12 par semaine")
    }

    func testTheHoursTypedByHand() {
        for (text, minutes) in ["4": 240, "4,5": 270, "4 h 30": 270, "4h": 240, "90 min": 90, "1 h 05 min": 65, "0,5": 30] {
            XCTAssertEqual(HabitDraft.minutes(text), minutes, text)
        }
        for text in ["", "0", "25", "h", "4 h 75", "beaucoup", "-1", "nan", "inf"] { XCTAssertNil(HabitDraft.minutes(text), text) }
        // 5 h 25 shows as « 5,4 »: saving without touching it keeps 325 min.
        let work = Habit.time("Travail", minutes: 325, days: Habit.workDays, from: monday)
        XCTAssertEqual(HabitDraft(work).habit(today: friday), work)
    }

    func testTheDraftSaysWhatIsMissing() {
        XCTAssertNotNil(HabitDraft(new: "  ").problem); XCTAssertNil(HabitDraft(new: "Lire").problem)
        var draft = HabitDraft(new: "Lire"); draft.weekdays = []
        XCTAssertNotNil(draft.problem); XCTAssertNil(draft.habit(today: friday))
        draft.kind = .count; draft.times = "0"
        XCTAssertNotNil(draft.problem)
        draft.times = "3"
        XCTAssertEqual(draft.habit(today: friday)?.target, .init(from: friday, weekdays: Habit.everyDay, times: 3, per: .week, by: .person))
    }
}
#endif
