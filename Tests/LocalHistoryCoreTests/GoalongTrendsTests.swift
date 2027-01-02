import Foundation
import XCTest
@testable import LocalHistoryCore

/// Journal › Tendances: weeks made of days. An absence is never a zero, and every list adds up to what was measured.
final class GoalongTrendsTests: XCTestCase {
    private typealias Segment = GoalongLocalAnalytics.Segment
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "Europe/Paris")!; return value
    }
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    /// Lengths in minutes, one after the other from 09:00.
    private func day(_ date: Date, _ parts: [(app: String, minutes: Double, kind: GoalongLocalAnalytics.Kind, task: String?, host: String?)] = [],
                     state: GoalongLocalAnalytics.State = .ready) -> GoalongTrendDay {
        var clock = date.addingTimeInterval(9 * 3_600)
        let segments = parts.map { part -> Segment in
            defer { clock += part.minutes * 60 }
            return Segment(start: clock, end: clock + part.minutes * 60, kind: part.kind, application: part.app,
                           bundleIdentifier: "fixture." + part.app, host: part.host, task: part.task)
        }
        return GoalongTrendDay(.init(date: date, end: date.addingTimeInterval(86_400), state: state, segments: segments,
                                     eventCount: segments.count, classifierVersions: []))
    }
    private func work(_ date: Date, _ minutes: Double) -> GoalongTrendDay { day(date, [("Figma", minutes, .work, nil, nil)]) }
    /// Whole weeks of work, in minutes; nil is a week without any measure. The current week comes last.
    private func trends(_ minutes: [Double?], firstDay: Date? = nil) -> GoalongTrends {
        let starts = GoalongTrends.weekStarts(count: minutes.count, now: date(2026, 7, 15, 12), calendar: calendar)
        return GoalongTrends(weeks: zip(starts, minutes).enumerated().map { index, week in
            GoalongTrendWeek(start: week.0, days: week.1.map { [work(week.0, $0)] } ?? [day(week.0, state: .noSource)],
                             isCurrent: index == minutes.count - 1, firstDay: firstDay)
        })
    }

    func testAWeekWithoutMeasureIsAnAbsenceNotZero() {
        let week = trends([nil, 60]).read[0]
        for metric in GoalongTrendMetric.allCases { XCTAssertEqual(week.value(metric), .nothing) }
        XCTAssertEqual(week.measuredDays, 0)
    }

    func testTimeNobodyClassifiedIsNotZeroWork() {
        let monday = date(2026, 7, 13)
        let week = GoalongTrendWeek(start: monday, days: [day(monday, [("Figma", 30, .unclassified, nil, nil)])], isCurrent: true, firstDay: nil)
        XCTAssertEqual(week.value(.work), .unclassified(1_800)); XCTAssertEqual(week.value(.other), .unclassified(1_800))
        let mixed = GoalongTrendWeek(start: monday, days: [day(monday, [("Discord", 10, .other, nil, nil)])], isCurrent: true, firstDay: nil)
        XCTAssertEqual(mixed.value(.work), .seconds(0), "Classified, and none of it is work: a true zero")
        XCTAssertEqual(mixed.value(.other), .seconds(600))
    }

    func testADayReadInPartCountsForItsPartAndIsSaid() {
        let monday = date(2026, 7, 6)
        let week = GoalongTrendWeek(start: monday, days: [work(monday, 60), day(date(2026, 7, 7), [("Figma", 90, .work, nil, nil)], state: .incomplete)],
                                    isCurrent: false, firstDay: nil)
        XCTAssertEqual(week.parts.work, 9_000, "The same total as in the journal of that day"); XCTAssertEqual(week.measuredDays, 2); XCTAssertEqual(week.partialDays, 1)
        XCTAssertFalse(day(monday, state: .incomplete).isMeasured, "Nothing could be read: an absence")
    }

    func testAMonthMeasuredOnAFewDaysIsNotCompared() {
        func month(_ month: Int, _ count: Int, _ measured: Int) -> GoalongTrendWeek {
            let days = (1...count).map { $0 <= measured ? work(date(2026, month, $0), 60) : day(date(2026, month, $0), state: .noSource) }
            return GoalongTrendWeek(start: date(2026, month, 1), days: days, isCurrent: false, firstDay: nil)
        }
        let few = month(4, 30, 5), enough = month(5, 31, 10), full = month(6, 30, 20)
        XCTAssertFalse(few.isWhole); XCTAssertTrue(enough.isWhole)
        XCTAssertEqual(few.value(.work), .seconds(18_000), "Its time is still shown")
        let year = GoalongTrends(weeks: [few, enough, full])
        XCTAssertEqual(year.usual(.work), 54_000, "Ten and twenty hours; not the five of April")
        XCTAssertEqual(year.change(.work)?.seconds, 36_000); XCTAssertEqual(year.change(.work)?.weeksAgo, 2)
    }

    func testAWeekHardlyMeasuredIsNotCompared() {
        /// Seven days of work, in minutes; nil is a day without any measure.
        func week(_ first: Int, _ minutes: [Double?], current: Bool = false) -> GoalongTrendWeek {
            GoalongTrendWeek(start: date(2026, 6, first), days: minutes.enumerated().map { index, value in
                let start = date(2026, 6, first + index)
                return value.map { work(start, $0) } ?? day(start, state: .noSource)
            }, isCurrent: current, firstDay: nil)
        }
        let full = week(1, [300, 300, 300, 300, 300, nil, nil]), thin = week(8, [nil, 60, nil, 2, 3, nil, 1]), four = week(15, [120, 120, 120, 120, nil, nil, nil]), five = week(15, [120, 120, 120, 120, 120, nil, nil])
        XCTAssertFalse(full.isThin); XCTAssertTrue(thin.isThin, "One real day and three glances"); XCTAssertTrue(four.isThin, "Five days at least"); XCTAssertFalse(five.isThin)
        XCTAssertTrue(five.isWhole); XCTAssertFalse(thin.isWhole); XCTAssertEqual(thin.value(.work), .seconds(3_960), "Its time is still shown")
        let empty = week(8, Array(repeating: nil, count: 7)), current = week(22, [60, nil, nil, nil, nil, nil, nil], current: true)
        let trends = GoalongTrends(weeks: [full, thin, thin, empty, current])
        XCTAssertNil(trends.change(.work), "« 24 h de moins » said how little was measured, not how little was worked")
        XCTAssertNil(trends.usual(.work)); XCTAssertEqual(trends.thinWeeks, 2, "Neither the week without any measure nor the current one")
    }

    func testAWeekWhoseTimeIsToSortIsNotCompared() {
        func week(_ first: Int, work: Double, toSort: Double) -> GoalongTrendWeek {
            GoalongTrendWeek(start: date(2026, 6, first), days: (0..<7).map {
                day(date(2026, 6, first + $0), [("Figma", work, .work, nil, nil), ("Safari", toSort, .unclassified, nil, "exemple.fr")])
            }, isCurrent: false, firstDay: nil)
        }
        let sorted = week(1, work: 300, toSort: 100), unsorted = week(8, work: 60, toSort: 340)
        XCTAssertFalse(sorted.isUnsorted, "A quarter is still fine"); XCTAssertTrue(sorted.isWhole)
        XCTAssertTrue(unsorted.isUnsorted); XCTAssertFalse(unsorted.isWhole); XCTAssertEqual(unsorted.value(.work), .seconds(25_200), "Its time is still shown")
        let current = GoalongTrendWeek(start: date(2026, 6, 15), days: [], isCurrent: true, firstDay: nil)
        let trends = GoalongTrends(weeks: [sorted, unsorted, unsorted, current])
        XCTAssertNil(trends.change(.work)); XCTAssertNil(trends.usual(.work)); XCTAssertEqual(trends.unsortedWeeks, 2); XCTAssertEqual(trends.thinWeeks, 0)
    }

    func testTheTimeToClassifyIsNamedByItsSiteElseItsApplication() {
        let value = day(date(2026, 7, 13), [("Safari", 20, .unclassified, nil, "exemple.fr"), ("Safari", 5, .work, nil, "github.com"), ("Safari", 3, .unclassified, nil, nil),
                                            ("Notes", 10, .unclassified, nil, nil), ("Notes", 30, .work, nil, nil), ("Figma", 40, .work, nil, nil)])
        XCTAssertEqual(value.toClassify.map(\.id), ["app:fixture.Notes", "app:fixture.Safari", "site:exemple.fr"])
        XCTAssertEqual(value.toClassify.map(\.parts.unclassified), [600, 180, 1_200], "Only what nobody classified")
        XCTAssertEqual(value.toClassify.reduce(0) { $0 + $1.parts.total }, value.parts.unclassified)
        XCTAssertEqual(value.browsers, ["app:fixture.Safari"])
    }

    func testTheHabitLeavesOutTheCurrentTheEmptyAndTheFirstWeek() {
        XCTAssertEqual(trends([60, nil, 120, 600]).usual(.work), 5_400)
        XCTAssertNil(trends([60, nil, 600]).usual(.work), "One whole week is not a habit")
        let starts = GoalongTrends.weekStarts(count: 4, now: date(2026, 7, 15, 12), calendar: calendar)
        let joined = calendar.date(byAdding: .day, value: 3, to: starts[0])!
        let weeks = GoalongTrends(weeks: starts.enumerated().map { index, start in
            GoalongTrendWeek(start: start, days: [work(index == 0 ? joined : start, Double(60 * (index + 1)))], isCurrent: index == 3, firstDay: joined)
        })
        XCTAssertEqual(weeks.read[0].journalStart, joined); XCTAssertNil(weeks.read[1].journalStart)
        XCTAssertEqual(weeks.usual(.work), 9_000, "Weeks two and three only")
        XCTAssertNil(GoalongTrends(weeks: [nil] + trends([60, 60, 60]).weeks).usual(.work), "Not before every week is read")
    }

    func testTheChangeComparesTheLastWeeksWithTheFirst() {
        let twelve = trends([60, 60, 60, 0.5, 90, 90, 90, 90, 120, 120, 120, 5])
        XCTAssertEqual(twelve.change(.work), .init(seconds: 3_600, weeksAgo: 12))
        XCTAssertEqual(trends([60, 90, 100, 5]).change(.work), .init(seconds: 2_400, weeksAgo: 4))
        XCTAssertEqual(trends([nil, nil, 60, 90, 100, 5]).change(.work)?.weeksAgo, 4, "Only as far back as the first measure")
        XCTAssertNil(trends([60, 5]).change(.work))
    }

    func testTheLongestSessionIsTheLongestOfTheWeek() {
        let monday = date(2026, 7, 6)
        let split = day(monday, [("Figma", 40, .work, nil, nil), ("Discord", 60, .other, nil, nil), ("Figma", 50, .work, nil, nil)])
        XCTAssertEqual(split.longest, 3_000, accuracy: 1)
        let week = GoalongTrendWeek(start: monday, days: [split, work(date(2026, 7, 7), 45)], isCurrent: false, firstDay: nil)
        XCTAssertEqual(week.value(.longest), .seconds(split.longest))
    }

    func testRowsAddUpToTheMeasuredTime() {
        let days = [
            day(date(2026, 7, 6), [("Figma", 40, .work, "Atlas", nil), ("Safari", 20, .work, nil, "github.com"), ("Safari", 10, .other, nil, "youtube.com")]),
            day(date(2026, 7, 7), [("Figma", 15, .work, "Atlas", nil), ("Notes", 5, .unclassified, nil, nil), ("Safari", 7, .unclassified, nil, "github.com")]),
            day(date(2026, 7, 8), [("Figma", 99, .work, "Atlas", nil)], state: .noSource),
        ]
        let measured = days.filter(\.isMeasured).reduce(0) { $0 + $1.parts.total }
        XCTAssertEqual(measured, 97 * 60)
        for grouping in [GoalongTrends.Grouping.task, .application, .day] {
            XCTAssertEqual(GoalongTrends.rows(days, by: grouping).reduce(0) { $0 + $1.parts.total }, measured, accuracy: 0.001, "\(grouping)")
        }
        XCTAssertEqual(GoalongTrends.rows(days, by: .task).map(\.id), ["task:Atlas", "untasked", "other", "unclassified"])
        let sites = GoalongTrends.rows(days, by: .website)
        XCTAssertEqual(sites.map(\.id), ["site:github.com", "site:youtube.com"])
        XCTAssertEqual(sites[0].parts, .init(work: 1_200, unclassified: 420))
        XCTAssertEqual(GoalongTrends.rows(days, by: .day).map(\.kind), [.day(date(2026, 7, 7)), .day(date(2026, 7, 6))])
    }

    func testWeeksStartOnMondayAcrossAClockChange() {
        // Clocks go back on 25 October 2026, a Sunday.
        for now in [date(2026, 10, 25, 23), date(2026, 10, 26), date(2026, 11, 1, 12)] {
            let starts = GoalongTrends.weekStarts(count: 12, now: now, calendar: calendar)
            XCTAssertEqual(starts.count, 12)
            for start in starts {
                XCTAssertEqual(calendar.component(.weekday, from: start), 2); XCTAssertEqual(calendar.startOfDay(for: start), start)
            }
            let days = GoalongTrends.days(from: starts[11], now: now, calendar: calendar)
            XCTAssertEqual(days.last, calendar.startOfDay(for: now), "The current week stops today")
            XCTAssertEqual(GoalongTrends.days(from: starts[10], now: now, calendar: calendar).count, 7)
        }
        XCTAssertEqual(GoalongTrends.weekStarts(count: 1, now: date(2026, 10, 25, 23), calendar: calendar), [date(2026, 10, 19)])
        XCTAssertEqual(GoalongTrends.weekStarts(count: 1, now: date(2026, 10, 26), calendar: calendar), [date(2026, 10, 26)])
    }
}
