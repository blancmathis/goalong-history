#if os(macOS)
import XCTest
@testable import LocalHistoryCore
@testable import LocalHistoryApp

/// T-portage A1: « Lancer en un clic », « Faire autre chose », the blue of the chart, the sides of the Calendrier.
@MainActor final class HomeFocusTests: XCTestCase {
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Paris")!
        return value
    }()
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }
    private let social = UUID(), gone = UUID()
    private var names: [UUID: String] { [social: "Réseaux sociaux"] }
    private func past(_ intent: String, _ start: Date, mode: FocusMode = FocusMode(minutes: 25), lists: [UUID] = [], lock: Bool = false) -> FocusSession {
        FocusSession(intent: intent, mode: mode, blockListIds: lists, lock: lock, startedAt: start, events: [.init(kind: .start, at: start)])
    }

    // MARK: Ready sessions

    func testThePreparedOnesComeFirstThenTheLastUsed() {
        var writing = PreparedSession(name: "Écriture"); writing.span = .minutes(50); writing.listIDs = [social]
        let values = HomeReadySession.make(prepared: [writing], recent: [past("Ancienne", at(1, 9)), past("Relire", at(4, 9)), past("Relire", at(3, 9)),
                                                                         past("Mails", at(2, 9))], lists: names, now: at(5, 9))
        XCTAssertEqual(values.map(\.title), ["Écriture", "Relire", "Mails"], "three at most, the same one once, the latest first")
        XCTAssertTrue(values[0].detail.contains("Réseaux sociaux"))
        XCTAssertEqual(values[0].session.intent, "Écriture", "the start needs an intent")
        XCTAssertTrue(HomeReadySession.make(prepared: [], recent: [], lists: names, now: at(5, 9)).isEmpty)
    }

    func testNothingLockedOrIncompleteStartsInOneClick() {
        var locked = PreparedSession(name: "Verrouillée"); locked.lock = .locked
        var code = PreparedSession(name: "Mot de passe"); code.lock = .password
        var hard = PreparedSession(name: "Difficile"); hard.lock = .typing
        var mac = PreparedSession(name: "Tout le Mac"); mac.wholeMac = true
        var red = PreparedSession(name: "Écran rouge"); red.red = true
        var lost = PreparedSession(name: "Liste effacée"); lost.listIDs = [gone]
        var long = PreparedSession(name: "Trop longue"); long.span = .minutes(600)
        let recent = [past("Sans fin", at(4, 9), mode: FocusMode(minutes: nil)), past("Verrouillée", at(4, 10), lists: [social], lock: true)]
        XCTAssertEqual(HomeReadySession.make(prepared: [locked, code, hard, mac, red, lost, long], recent: recent, lists: names, now: at(5, 9)), [])
    }

    func testAPastPomodoroStartsAgainWithItsOwnLengths() throws {
        let mode = FocusMode(kind: .pomodoro, minutes: nil, workMinutes: 45, shortBreakMinutes: 7, longBreakMinutes: 20, longBreakEvery: 3, cycles: 2)
        let value = try XCTUnwrap(HomeReadySession.make(prepared: [], recent: [past("Écrire", at(4, 9), mode: mode)], lists: names, now: at(5, 9)).first)
        let again = value.session.composer.mode
        XCTAssertEqual(again.kind, .pomodoro)
        XCTAssertEqual([again.workMinutes, again.shortBreakMinutes, again.longBreakMinutes, again.longBreakEvery], [45, 7, 20, 3])
        XCTAssertEqual(again.cycles, 2)
        XCTAssertEqual(PreparedSessionLauncher.path(value.session, hasFocus: true, hasBlocking: true, hasBraise: false, lists: []), .focus)
    }

    // MARK: The card « Aujourd’hui »

    private func plan(_ slots: [FocusAgendaSlot]) -> FocusPlan {
        var plan = FocusPlan(day: "2026-10-05"), agenda = FocusAgenda(timeZoneID: calendar.timeZone.identifier)
        agenda.slots = slots; plan.agenda = agenda
        return plan
    }

    func testAnotherSlotIsProposedOnlyWhenThePlanCanStartIt() {
        let now = FocusAgendaSlot(title: "Écrire", startMinute: 540, endMinute: 600), next = FocusAgendaSlot(title: "Relire", startMinute: 660, endMinute: 720)
        let done = FocusAgendaSlot(title: "Marche", startMinute: 480, endMinute: 510, state: .done)
        let today = HomeToday.make(plan: plan([done, now, next]), now: at(5, 9, 10), calendar: calendar)
        XCTAssertEqual(HomeFocusSheet.slots(today).map(\.title), ["Relire"])
        var running = now; running.state = .active
        XCTAssertEqual(HomeFocusSheet.slots(HomeToday.make(plan: plan([done, running, next]), now: at(5, 9, 10), calendar: calendar)), [])
        XCTAssertEqual(HomeFocusSheet.slots(nil), [])
    }

    func testAPomodoroWithoutAnEndSaysWhenItsPauseComes() {
        let session = past("Écrire", at(5, 9), mode: FocusMode(kind: .pomodoro, minutes: nil))
        let work = FocusPhase(kind: .work, cycle: 1, startedAt: at(5, 9), endsAt: at(5, 9, 25))
        func rest(_ phase: FocusPhase?) -> String? {
            HomeToday.make(plan: plan([]), session: session, phase: phase, now: at(5, 9, 10), calendar: calendar).now?.remaining
        }
        XCTAssertEqual(rest(work), "Pause dans " + GoalongUIFormat.timerLength(15 * 60))
        XCTAssertEqual(rest(nil), "Sans fin prévue")
    }

    // MARK: Health in the chart

    private func day(_ day: Int, work: ClosedRange<Int>) -> GoalongLocalAnalytics.Day {
        let segment = GoalongLocalAnalytics.Segment(start: at(day, work.lowerBound), end: at(day, work.upperBound), kind: .work, application: "Xcode",
                                                    bundleIdentifier: "com.apple.dt.Xcode", host: nil)
        return .init(date: at(day, 0), end: at(day + 1, 0), state: .ready, segments: [segment], eventCount: 1, classifierVersions: [])
    }

    func testAWorkoutIsBesideTheWorkAndNeverInTheTotal() {
        let period = GoalongLocalAnalytics.Period(days: [day(4, work: 9...11), day(5, work: 9...10)])
        let workouts = [HomeSummary.Workout(start: at(4, 18), seconds: 2_400), .init(start: at(1, 18), seconds: 999)]
        let value = HomeSummary.make(period, previous: nil, workouts: workouts, now: at(5, 12), calendar: calendar)
        let without = HomeSummary.make(period, previous: nil, now: at(5, 12), calendar: calendar)
        XCTAssertEqual(value.parts.health, 2_400, "the one of another week is left out")
        XCTAssertEqual(value.bars.map(\.parts.health), [2_400, 0])
        XCTAssertEqual(value.parts.work, without.parts.work); XCTAssertEqual(value.parts.total, without.parts.total)
        XCTAssertEqual(without.parts.health, 0)
        XCTAssertEqual(HomeChart.both(value.bars[0].parts), HomeChart.both(without.bars[0].parts) + " · " + GoalongAnalyticsFormatting.duration(2_400) + " de santé")
        XCTAssertTrue(HomeChart.spoken(value.bars[0]).contains(" sur le Mac · ")); XCTAssertTrue(HomeChart.spoken(value.bars[0]).contains("de santé"))
        XCTAssertFalse(HomeChart.spoken(value.bars[1]).contains("santé"))
    }

    func testAWorkoutFillsTheHoursItWentThrough() {
        let value = HomeSummary.make(.init(days: [day(5, work: 9...10)]), previous: nil, workouts: [.init(start: at(5, 7, 45), seconds: 1_800)],
                                     now: at(5, 12), calendar: calendar)
        let hours = Dictionary(uniqueKeysWithValues: value.bars.map { (calendar.component(.hour, from: $0.id), $0.parts.health) })
        XCTAssertEqual(hours[7], 900); XCTAssertEqual(hours[8], 900); XCTAssertEqual(hours[9], 0)
    }

    // MARK: Calendrier

    private let today = HabitDay(key: "2026-10-05")!
    private func goal(_ title: String, _ side: GoalSide = .time, under: Goal? = nil, status: Goal.Status = .active, due: Int? = nil) -> Goal {
        Goal(id: UUID(), title: title, side: side, parentID: under?.id, status: status, due: due.map { today + $0 }, created: today - 30)
    }
    private func block(_ title: String, _ kind: CalendarBlock.Kind = .own, project: String? = nil) -> CalendarBlock {
        CalendarBlock(id: title, day: "2026-10-05", date: at(5, 0), start: 540, end: 600, title: title, kind: kind, project: project)
    }

    func testTheColourOfABlockIsTheOneOfItsGoal() {
        let race = goal("Semi-marathon", .health), site = goal("Refaire le site"), long = goal("Sortie longue", .time, under: race)
        var book = GoalBook(); book.goals = [race, site, long, goal("Abandonné", status: .dropped)]
        book.actions = [GoalAction(id: UUID(), goalID: site.id, title: "Choisir les images")]
        let sides = CalendarSides(goals: GoalRules(book: book, today: today), workouts: ["Haut du corps"])
        XCTAssertEqual(sides.side(block("refaire LE site ")), .time)
        XCTAssertEqual(sides.side(block("Choisir les images")), .time)
        XCTAssertEqual(sides.side(block("Maquette", project: "Refaire le site")), .time)
        XCTAssertEqual(sides.side(block("Sortie longue")), .health, "the goal at the top says the side")
        XCTAssertEqual(sides.side(block("Haut du corps")), .health)
        XCTAssertNil(sides.side(block("Abandonné"))); XCTAssertNil(sides.side(block("Dentiste"))); XCTAssertNil(sides.side(block("")))
        XCTAssertNil(sides.side(block("Refaire le site", .agenda)), "an event of macOS stays grey")
        XCTAssertNil(sides.side(block("Refaire le site", .routine)))
    }

    func testTheDeadlinesAreThoseFromTheDayShownOn() {
        var book = GoalBook()
        book.goals = [goal("Plus tard", due: 40), goal("Demain", .health, due: 1), goal("Aujourd’hui", due: 0), goal("Sans date"),
                      goal("Fini", status: .finished, due: 3), goal("En retard", due: -2)]
        let rules = GoalRules(book: book, today: today)
        XCTAssertEqual(CalendarDeadline.make(rules, from: today).map(\.title), ["Aujourd’hui", "Demain", "Plus tard"])
        XCTAssertEqual(CalendarDeadline.make(rules, from: today + 1).map(\.title), ["Demain", "Plus tard"])
        XCTAssertEqual(CalendarDeadline.make(rules, from: today + 1).first?.side, .health)
        XCTAssertEqual(CalendarDeadline.make(GoalRules(book: GoalBook(), today: today), from: today), [])
    }

    // MARK: Questions and routines

    func testTheQuestionsSayWhyAndTheDayIsHealth() {
        let morning = CheckinKind.morning.questions, evening = CheckinKind.evening.questions
        XCTAssertNotNil(morning[0].why); XCTAssertNil(morning[1].why); XCTAssertNotNil(morning[2].why)
        XCTAssertEqual(evening.first { $0.id == "day" }?.side, .health)
    }

    func testAStepWithoutHelpReadsAsBefore() throws {
        let old = Data(#"{"id":"6F1C1B0E-3B0C-4A53-9C53-0F0C5B8A7D11","name":"Marcher","seconds":600,"kind":"own","check":"tap"}"#.utf8)
        var step = try JSONDecoder().decode(Routine.Step.self, from: old)
        XCTAssertNil(step.help); XCTAssertTrue(step.isValid)
        step.help = "Prends la rue calme."
        XCTAssertEqual(try JSONDecoder().decode(Routine.Step.self, from: JSONEncoder().encode(step)), step)
        step.help = String(repeating: "a", count: Routine.helpLimit + 1)
        XCTAssertFalse(step.isValid)
    }

    // MARK: Nothing prepared yet, and the answer of the morning

    /// D6: the sheet is never empty, and what it offers really starts in one click.
    func testWithoutAnySessionTwoAreOffered() {
        let values = HomeReadySession.offered([])
        XCTAssertEqual(values.map(\.title), ["25 minutes", "50 minutes"], "never two lines of the same name")
        XCTAssertEqual(values.map(\.detail), ["Rien à bloquer · Libre", "Rien à bloquer · Libre"], "the length is said once")
        XCTAssertEqual(values.map(\.session.intent), ["Concentration", "Concentration"])
        XCTAssertEqual(values.map { $0.session.minutes(now: at(5, 9)) }, [25, 50]); XCTAssertEqual(Set(values.map(\.id)).count, 2)
        XCTAssertEqual(HomeReadySession.make(prepared: values.map(\.session), recent: [], lists: [:], now: at(5, 9)), values, "free, without a list, complete")
        for value in values {
            XCTAssertEqual(PreparedSessionLauncher.path(value.session, hasFocus: true, hasBlocking: false, hasBraise: false, lists: []), .focus)
        }
        let own = HomeReadySession.make(prepared: [PreparedSession(name: "Écriture")], recent: [], lists: [:], now: at(5, 9))
        XCTAssertEqual(HomeReadySession.offered(own), own)
    }

    func testTheOnlyThingToFinishIsTheAnswerOfThisMorning() {
        let day = HabitDay(at(5, 9)), book = CheckinBook(records: [
            CheckinRecord(kind: .morning, day: day, minute: 500, answers: ["one": .text("Envoyer le devis"), "rest": .scale(3)]),
            CheckinRecord(kind: .evening, day: day + 1, minute: 1_200, answers: ["one": .text("Le soir")]),
            CheckinRecord(kind: .morning, day: day + 2, minute: 500, answers: ["rest": .scale(3)])
        ])
        XCTAssertEqual(HomeTodayCard.only(book, day), "Envoyer le devis")
        XCTAssertNil(HomeTodayCard.only(book, day + 1)); XCTAssertNil(HomeTodayCard.only(book, day + 2), "skipped: nothing is shown")
        XCTAssertTrue(CheckinKind.morning.questions.contains { $0.id == "one" }, "the answer is read by the id of its question")
    }
}
#endif
