#if os(macOS)
import EventKit
import XCTest
@testable import LocalHistoryApp

/// T-portage C4: the arithmetic of « Calendrier ».
final class CalendarLayoutTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Paris")!; value.locale = Locale(identifier: "fr_FR"); value.firstWeekday = 2
        return value
    }
    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, year: Int = 2_026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    private func block(_ id: String, _ start: Int, _ end: Int, kind: CalendarBlock.Kind = .own, done: Bool = false, free: Bool = false) -> CalendarBlock {
        CalendarBlock(id: id, day: "2026-10-23", date: date(10, 23), start: start, end: end, title: id, kind: kind, isDone: done, isFree: free)
    }
    private func event(_ id: String, _ start: Date, _ end: Date, allDay: Bool = false, free: Bool = false) -> GoalongCalendarEvent {
        GoalongCalendarEvent(id: id, start: start, end: end, allDay: allDay, availability: (free ? EKEventAvailability.free : .busy).rawValue, title: id, calendarName: "Travail", attendeeCount: 0)
    }

    func testTheViewsGoBackInThePast() {
        let today = date(10, 23)
        XCTAssertEqual(CalendarLayout.start(.week, showing: date(10, 1), calendar: calendar), date(10, 1))
        XCTAssertEqual(CalendarLayout.start(.month, showing: date(9, 12), calendar: calendar), date(9, 1))
        XCTAssertEqual(CalendarLayout.stepped(.week, from: today, by: -1, calendar: calendar), date(10, 16))
        XCTAssertEqual(CalendarLayout.stepped(.week, from: today, by: 1, calendar: calendar), date(10, 30))
        XCTAssertEqual(CalendarLayout.stepped(.month, from: date(10, 1), by: -1, calendar: calendar), date(9, 1))
        XCTAssertEqual(CalendarLayout.stepped(.month, from: date(12, 1), by: 1, calendar: calendar), date(1, 1, year: 2_027))
        XCTAssertFalse(CalendarLayout.isAtStart(.week, start: date(10, 16), today: today, calendar: calendar))
        XCTAssertTrue(CalendarLayout.isAtStart(.month, start: date(10, 1), today: today, calendar: calendar))
        XCTAssertFalse(CalendarLayout.isAtStart(.day, start: date(10, 24), today: today, calendar: calendar))
    }

    func testTheMonthDrawsWholeWeeksFromMonday() {
        let days = CalendarLayout.days(.month, from: date(10, 1), calendar: calendar)
        XCTAssertEqual(days.count % 7, 0)
        XCTAssertEqual(days.first, date(9, 28))
        XCTAssertEqual(days.last, date(11, 1))
        XCTAssertEqual(Set(days).count, days.count, "the 25-hour day of October is there once")
        XCTAssertEqual(CalendarLayout.days(.week, from: date(10, 23), calendar: calendar).last, date(10, 29))
    }

    func testAnEventOverMidnightIsOnBothDaysAndAnAllDayEventHasNoHour() {
        let days = CalendarLayout.build([date(10, 23), date(10, 24)], plans: [:],
                                        events: [event("train", date(10, 23, 22), date(10, 24, 1, 30)),
                                                 event("fete", date(10, 24), date(10, 25), allDay: true)], calendar: calendar)
        XCTAssertEqual(days[0].blocks.map { [$0.start, $0.end] }, [[1_320, 1_440]])
        XCTAssertEqual(days[1].blocks.map { [$0.start, $0.end] }, [[0, 90]])
        XCTAssertEqual(days.map { $0.anytime.map(\.title) }, [[], ["fete"]])
    }

    func testANarrowBlockKeepsItsName() {
        XCTAssertEqual(CalendarLayout.face(word: 60, hours: 68, width: 110, height: 78), .init(dot: true, hours: true, lines: 3))
        XCTAssertEqual(CalendarLayout.face(word: 72, hours: 68, width: 93, height: 78), .init(dot: false, hours: true, lines: 3), "the dot leaves before a word is cut")
        XCTAssertEqual(CalendarLayout.face(word: 36, hours: 68, width: 52, height: 38), .init(dot: false, hours: false, lines: 2), "the name takes the line of the hour")
        XCTAssertEqual(CalendarLayout.face(word: 60, hours: 68, width: 52, height: 78).lines, 1, "a word too long is never cut onto a second line")
        XCTAssertEqual(CalendarLayout.face(word: 20, hours: 68, width: 110, height: 28), .init(dot: true, hours: false, lines: 1))
    }

    /// The line of the hour is drawn inside the block it crosses, so that it stops around the words.
    func testTheLineOfTheHourCrossesOnlyTheBlockOfNow() {
        let height = CalendarLayout.height(540, 660)
        XCTAssertEqual(CalendarLayout.line(570, from: 540, height: height), CalendarLayout.hourHeight / 2)
        XCTAssertNil(CalendarLayout.line(540, from: 540, height: height)); XCTAssertNil(CalendarLayout.line(530, from: 540, height: height))
        XCTAssertNil(CalendarLayout.line(660, from: 540, height: height))
    }

    func testBlocksOfTheSameHourSitSideBySide() {
        let lanes = CalendarLayout.lanes([block("a", 540, 660), block("b", 600, 660), block("c", 660, 720), block("d", 800, 805), block("e", 810, 840)])
        XCTAssertEqual(lanes["a"], .init(index: 0, count: 2))
        XCTAssertEqual(lanes["b"], .init(index: 1, count: 2))
        XCTAssertEqual(lanes["c"], .init(index: 0, count: 1))
        XCTAssertEqual(lanes["e"]?.count, 2, "a short block is drawn half an hour high: nothing covers it")
    }

    func testARoutineAFreeEventAndADoneBlockTakeNoTime() {
        let blocks = [block("routine", 540, 600, kind: .routine), block("libre", 540, 600, kind: .agenda, free: true), block("fait", 540, 600, done: true)]
        XCTAssertNil(CalendarLayout.clash(blocks, start: 540, end: 600))
        XCTAssertEqual(CalendarLayout.clash(blocks + [block("pris", 590, 620)], start: 540, end: 600)?.id, "pris")
        XCTAssertNil(CalendarLayout.clash([block("pris", 600, 660)], start: 540, end: 600), "side by side is not a clash")
    }

    func testFreeTimeIsOnAQuarterAndEndsWithTheDay() {
        let blocks = [block("a", 540, 605), block("b", 630, 700)]
        XCTAssertEqual(CalendarLayout.free(blocks, from: 541, length: 15), 615)
        XCTAssertEqual(CalendarLayout.free(blocks, from: 541, length: 60), 705)
        XCTAssertNil(CalendarLayout.free(blocks, from: 1_400, length: 60))
    }

    func testADragDrawsQuartersNeverBeforeNowNorOverABlock() {
        let now = CalendarNow(date(10, 23, 9, 41), calendar: calendar)
        let later = CalendarDay(key: "2026-10-24", date: date(10, 24), blocks: [block("a", 660, 720)])
        func drawn(_ day: CalendarDay, _ from: Int, _ to: Int) -> [Int]? { CalendarLayout.stretch(day, from: from, to: to, now: now).map { [$0.start, $0.end] } }
        XCTAssertEqual(drawn(later, 780, 901), [780, 900])
        XCTAssertEqual(drawn(later, 900, 783), [780, 900], "upwards")
        XCTAssertEqual(drawn(later, 600, 800), [600, 660], "it stops at the block")
        XCTAssertEqual(drawn(later, 780, 600), [720, 780])
        XCTAssertEqual(drawn(later, 780, 782), [780, 795], "a quarter at least")
        XCTAssertNil(drawn(later, 690, 800), "from a block")
        let today = CalendarDay(key: "2026-10-23", date: date(10, 23))
        XCTAssertEqual(drawn(today, 540, 660), [585, 660])
        XCTAssertNil(drawn(today, 480, 540))
        XCTAssertNil(drawn(CalendarDay(key: "2026-10-22", date: date(10, 22)), 600, 700))
    }

    func testAClickOffersAnHourNeverBeforeNowNorOverABlock() {
        let now = CalendarNow(date(10, 23, 9, 41), calendar: calendar)
        var day = CalendarDay(key: "2026-10-23", date: date(10, 23), blocks: [block("a", 660, 720)])
        XCTAssertNil(CalendarLayout.offer(day, at: 8 * 60, now: now).map { [$0.start, $0.end] })
        XCTAssertEqual(CalendarLayout.offer(day, at: 9 * 60 + 40, now: now).map { [$0.start, $0.end] }, [585, 645])
        XCTAssertEqual(CalendarLayout.offer(day, at: 10 * 60 + 35, now: now).map { [$0.start, $0.end] }, [630, 660])
        XCTAssertNil(CalendarLayout.offer(day, at: 11 * 60, now: now).map { [$0.start, $0.end] })
        day.isUnreadable = true
        XCTAssertNil(CalendarLayout.offer(day, at: 14 * 60, now: now).map { [$0.start, $0.end] })
    }

    func testWhatWaitsIsWhatHasNoTimeYet() {
        var plan = FocusPlan(day: "2026-10-23")
        let whole = FocusPlanItem(title: "Entier", estimateMinutes: 60), half = FocusPlanItem(title: "Moitié", project: "Atlas", estimateMinutes: 90)
        let bare = FocusPlanItem(title: "Sans durée"), placed = FocusPlanItem(title: "Placé", estimateMinutes: 30)
        plan.items = [whole, half, bare, placed]
        var agenda = FocusAgenda(timeZoneID: "Europe/Paris")
        agenda.slots = [FocusAgendaSlot(itemID: half.id, title: "Moitié", startMinute: 600, endMinute: 630),
                        FocusAgendaSlot(itemID: placed.id, title: "Placé", startMinute: 660, endMinute: 690),
                        FocusAgendaSlot(title: "À replacer", startMinute: 700, endMinute: 730, state: .unscheduled)]
        plan.agenda = agenda
        let waiting = CalendarLayout.waiting(plan)
        XCTAssertEqual(waiting.map(\.title), ["Entier", "Moitié", "Sans durée", "À replacer"])
        XCTAssertEqual(waiting.map(\.minutes), [60, 60, nil, 30])
        XCTAssertEqual(CalendarLayout.waiting(plan, running: whole.id).count, 3, "the action being done does not wait")
    }

    func testTheMonthKeepsThreeLines() {
        let four = CalendarDay(key: "k", date: date(10, 23), blocks: (0..<4).map { block("\($0)", 540 + $0 * 60, 570 + $0 * 60) } + [block("r", 400, 420, kind: .routine)])
        XCTAssertEqual(CalendarLayout.monthItems(four).shown.count, 2)
        XCTAssertEqual(CalendarLayout.monthItems(four).shown.map(\.id), ["0", "1"], "what comes back every day never takes the line of the rest")
        XCTAssertEqual(CalendarLayout.monthItems(four).more, 3)
        XCTAssertEqual(CalendarLayout.monthItems(CalendarTypicalDay.hiding(four)).more, 2)
        XCTAssertEqual(CalendarLayout.monthItems(CalendarDay(key: "k", date: date(10, 23), blocks: Array(four.blocks.prefix(3)))).more, 0)
    }

    func testTheWordsOfThePeriod() {
        let today = date(10, 23)
        func text(_ span: CalendarSpan, _ start: Date) -> String { CalendarText.range(span, start: start, today: today, calendar: calendar) }
        XCTAssertEqual(text(.week, today), "23 – 29 octobre")
        XCTAssertEqual(text(.week, date(10, 30)), "30 octobre – 5 novembre")
        XCTAssertEqual(text(.day, today), "Aujourd’hui, 23 octobre")
        XCTAssertEqual(text(.day, date(10, 24)), "Demain, 24 octobre")
        XCTAssertEqual(text(.month, date(1, 1, year: 2_027)), "janvier 2027")
        XCTAssertEqual(CalendarText.hours(1_380, 1_440), "23:00–24:00")
    }

    func testTheWindowOfABlockStaysInsideThePage() {
        let page = CGSize(width: 1_000, height: 700)
        XCTAssertEqual(CalendarPage.place(CGRect(x: 100, y: 200, width: 120, height: 40), in: page, height: 200, under: false), CGPoint(x: 228, y: 200))
        XCTAssertEqual(CalendarPage.place(CGRect(x: 800, y: 200, width: 120, height: 40), in: page, height: 200, under: false), CGPoint(x: 472, y: 200))
        XCTAssertEqual(CalendarPage.place(CGRect(x: 100, y: 650, width: 120, height: 40), in: page, height: 200, under: false).y, 488)
        XCTAssertEqual(CalendarPage.place(CGRect(x: 850, y: 30, width: 90, height: 30), in: page, height: 200, under: true), CGPoint(x: 620, y: 68))
    }

    /// D2: the window of the plan is about today; another day opens in the page, unless it is already the one shown.
    func testTheLinkOfABlockLeadsToItsOwnDay() {
        let today = "2026-10-23"
        for span in CalendarSpan.allCases {
            XCTAssertEqual(CalendarPopover.planLink(today, today: today, span: span), .plan)
            XCTAssertEqual(CalendarPopover.planLink("2026-10-22", today: today, span: span), span == .day ? nil : .day)
            let later: CalendarPopover.PlanLink? = span == .day ? nil : .day
            XCTAssertEqual(CalendarPopover.planLink("2026-10-25", today: today, span: span), later)
        }
    }
}
#endif
