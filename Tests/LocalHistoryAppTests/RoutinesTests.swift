#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage D1: the routines, their file, and what plays them. A throwaway folder, no sound, a clock given by the test.
@MainActor final class RoutinesTests: XCTestCase {
    private var directory: URL!
    /// Friday.
    private let friday = HabitDay(key: "2026-10-23")!
    private var now = Date()
    private var seconds = 0.0
    private var heard: [String] = []
    private var planned: [String] = []

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("routines-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Habits")
        now = at(9)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: (friday + day).start())!
    }
    private var store: PageFileStore<RoutineBook> { .init(directory: directory, name: "routines") }
    private func center() -> RoutinesCenter { RoutinesCenter(store: store, clock: { self.now }) }
    private func checkin() -> CheckinCenter {
        CheckinCenter(store: .init(directory: directory, name: "checkin"), clock: { self.now }, plan: { title, day in self.planned.append("\(day.key) \(title)") })
    }
    private lazy var notes = QuickNotes(folder: directory.deletingLastPathComponent().appendingPathComponent("Notes"), clock: { self.now })
    private func player(_ routines: RoutinesCenter, _ checkin: CheckinCenter) -> RoutinePlayer {
        RoutinePlayer(centers: { (routines, checkin) }, notes: { self.notes }, uptime: { self.seconds }, flashes: 0, sound: { _, next in self.heard.append(next) })
    }
    private func routine(_ name: String, _ minute: Int, days: [Int] = Habit.everyDay, start: Routine.Start = .time) -> Routine {
        Routine(name: name, minute: minute, start: start, days: days, steps: [.init(name: "A", seconds: 60), .init(name: "B", seconds: 60)], created: friday - 30)
    }
    private func rules(_ book: RoutineBook, _ hour: Int, _ minute: Int = 0, day: Int = 0) -> RoutineRules {
        RoutineRules(book: book, today: friday + day, minute: hour * 60 + minute)
    }
    private func run(_ routine: Routine, _ day: HabitDay, done: Int = 2) -> RoutineRun {
        RoutineRun(day: day, minute: 420, seconds: 100, steps: routine.steps.enumerated().map { .init(id: $1.id, name: $1.name, by: $0 < done ? .you : nil) }, total: 2)
    }

    // MARK: The file

    func testNothingIsWrittenBeforeTheFirstRoutine() {
        XCTAssertTrue(center().routines.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
    func testTheReadyOnesAreSavedAndNoLongerOffered() throws {
        let center = center()
        XCTAssertTrue(center.add(.morning, training: false)); XCTAssertTrue(center.add(.evening, training: true))
        let saved = self.center().routines
        XCTAssertEqual(saved, center.routines); XCTAssertEqual(saved.map(\.steps.count), [6, 6]); XCTAssertTrue(saved.allSatisfy(\.isValid))
        XCTAssertTrue(center.templates.isEmpty)
        XCTAssertEqual(Routine.ready(.morning, training: true, today: friday).steps.count, 7, "the workout is there only with its page")
        XCTAssertEqual(RoutineText.size(saved[1]).replacingOccurrences(of: "\u{a0}", with: " ").replacingOccurrences(of: "\u{202f}", with: " "), "6 étapes · 16 min")
    }
    func testADamagedFileIsKeptBesideAndANewerOneIsNotTouched() throws {
        _ = center().add(.evening, training: false)
        let file = directory.appendingPathComponent("routines.json")
        try Data("{".utf8).write(to: file)
        let center = center()
        XCTAssertNotNil(center.notice)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains {
            $0 != "routines.json" && FileManager.default.contents(atPath: directory.appendingPathComponent($0).path) == Data("{".utf8)
        }, "kept beside")
        let newer = Data("{\"version\":99,\"routines\":[]}".utf8)
        try newer.write(to: file)
        let locked = self.center()
        XCTAssertTrue(locked.isReadOnly); XCTAssertFalse(locked.add(.morning, training: false))
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }
    func testADeletedRoutineComesBackWithItsDays() {
        let center = center(); _ = center.add(.morning, training: false)
        let value = center.routines[0]
        center.finish(RoutineRun(day: friday, minute: 420, seconds: 9, steps: [.init(id: value.steps[0].id, name: "A", by: .you)], total: 6), of: value.id)
        center.delete(value.id)
        XCTAssertTrue(self.center().routines.isEmpty); XCTAssertTrue(self.center().book.runs(value.id).isEmpty)
        center.undo?.restore()
        XCTAssertEqual(self.center().routines, [value]); XCTAssertEqual(self.center().book.runs(value.id).count, 1)
    }
    func testTheSheetLeftForBlocageComesBackOnceWithWhatWasTyped() {
        let center = center(); _ = center.add(.morning, training: false)
        let saved = center.routines[0]
        XCTAssertNil(center.takeParked())
        var draft = saved; draft.name = "Matin calme"; draft.minute = 400
        let parked = ParkedRoutine(isNew: false, first: saved, draft: draft, notifies: false)
        center.parked = parked
        XCTAssertEqual(center.routines, [saved]); XCTAssertEqual(self.center().routines, [saved], "nothing is written before its button")
        XCTAssertEqual(center.takeParked(), parked); XCTAssertNil(center.takeParked(), "once")
        let blank = Routine(name: "", minute: 1_110, days: Habit.everyDay, steps: [], created: friday)
        center.parked = ParkedRoutine(isNew: true, first: blank, draft: blank, notifies: true)
        XCTAssertEqual(center.takeParked()?.draft, blank, "a new one too, even empty")
        center.parked = parked; center.delete(saved.id)
        XCTAssertNil(center.takeParked(), "deleted meanwhile, it does not come back by itself")
        XCTAssertEqual(RoutineSheet.resume(parked).id, "resume-\(saved.id)")
    }
    func testAStepIsAddedMovedAndPutBack() {
        let center = center(); _ = center.add(.evening, training: false)
        let id = center.routines[0].id, step = Routine.Step(name: "Lire", seconds: 900)
        XCTAssertTrue(center.add(step, to: id))
        XCTAssertEqual(center.routines[0].steps.suffix(2).map(\.name), ["Lire", "Range ton téléphone"], "the phone stays last")
        center.move(step.id, in: id, by: -1)
        XCTAssertEqual(center.routines[0].steps[4], step)
        center.remove(step.id, from: id); XCTAssertFalse(center.routines[0].steps.contains(step))
        center.undo?.restore()
        XCTAssertEqual(self.center().routines[0].steps[4], step)
    }

    func testDeletingARoutineSaysThatItsQuestionsComeBack() throws {
        let checkin = checkin(); CheckinCenter.gallery = checkin; defer { CheckinCenter.gallery = nil }
        let center = center(); center.add(.morning, training: false)
        let id = center.routines[0].id
        XCTAssertTrue(center.delete(id))
        XCTAssertEqual(center.undo?.text, "« Routine du matin » : supprimée. \(CheckinKind.morning.title) : maintenant chaque jour dès \(GoalongUIFormat.time(minuteOfDay: CheckinRules.morning.lowerBound)).")
        center.undo?.restore(); checkin.pause(.morning, true); XCTAssertTrue(center.delete(id))
        XCTAssertEqual(center.undo?.text, "« Routine du matin » : supprimée.", "paused, they ask nothing")
    }

    // MARK: Which one, and when

    func testTheNextOneFollowsTheDay() {
        let morning = routine("Matin", 420), evening = routine("Soir", 1_320)
        var book = RoutineBook(routines: [evening, morning])
        XCTAssertEqual(rules(book, 5).next, .init(routine: morning, days: 0, isDue: false, isLive: false))
        XCTAssertEqual(rules(book, 6).due?.routine, morning, "from one hour before")
        XCTAssertEqual(rules(book, 13, 59).due?.routine, morning, "to seven hours after")
        XCTAssertEqual(rules(book, 14).next, .init(routine: evening, days: 0, isDue: false, isLive: false), "a morning missed is not asked in the afternoon")
        book.record(run(morning, friday), of: morning.id)
        XCTAssertEqual(rules(book, 9).next?.routine, evening); XCTAssertNil(rules(book, 9).due)
        book.record(run(evening, friday), of: evening.id)
        XCTAssertEqual(rules(book, 23).next, .init(routine: morning, days: 1, isDue: false, isLive: false))
        XCTAssertEqual(rules(book, 23).count.done, 2); XCTAssertEqual(rules(book, 23).count.due, 2)
    }
    func testAnEveningGoesOnAfterMidnight() {
        let evening = routine("Soir", 1_320), book = RoutineBook(routines: [evening])
        XCTAssertEqual(rules(book, 1, day: 1).due?.routine, evening)
        XCTAssertEqual(rules(book, 1, day: 1).day(evening), friday)
        XCTAssertEqual(rules(book, 4, day: 1).day(evening), friday + 1)
    }
    /// Added on a Saturday, for the days of work: nothing is asked this week, and it says when it begins.
    func testARoutineAddedOnADayOffSaysWhenItBegins() {
        var work = routine("Matin", 420, days: Habit.workDays)
        work = Routine(name: work.name, minute: 420, days: work.days, steps: work.steps, created: friday + 1)
        let rules = rules(RoutineBook(routines: [work]), 9, day: 1)
        XCTAssertEqual(rules.week(work).asked, 0); XCTAssertEqual(rules.first(work), friday + 3)
    }
    func testTheDaysOffAreNotMissed() {
        let work = routine("Matin", 420, days: Habit.workDays), rules = rules(RoutineBook(routines: [work]), 9, day: 1)
        XCTAssertNil(rules.next.flatMap { $0.days == 0 ? $0 : nil }); XCTAssertEqual(rules.next?.days, 2, "Saturday: Monday is next")
        XCTAssertEqual(rules.mark(work, friday + 1), .rest); XCTAssertEqual(rules.mark(work, friday), .missed)
        XCTAssertEqual(rules.count.due, 0)
    }
    func testTheFortnightCountsWhatWasFollowed() {
        let value = routine("Soir", 1_320)
        var book = RoutineBook(routines: [value])
        for day in [1, 2, 4] { book.record(run(value, friday - day, done: 1), of: value.id) }
        let rules = rules(book, 9), fortnight = rules.fortnight(value)
        XCTAssertEqual(fortnight.kept, 0, "half of the steps is not a day kept"); XCTAssertEqual(fortnight.asked, 13, "today is not over"); XCTAssertEqual(fortnight.seconds, 100)
        XCTAssertEqual(rules.skipped(value)?.step, value.steps[1]); XCTAssertEqual(rules.skipped(value)?.times, 3)
        XCTAssertEqual(rules.mark(value, friday - 1), .part(0.5))
    }

    // MARK: Playing

    func testARoutineIsFollowedToItsEnd() throws {
        let center = center(), checkin = checkin(), player = player(center, checkin)
        var value = routine("Matin", 420); value.steps[1].check = .timer
        center.save(value)
        player.start(value.id)
        XCTAssertEqual(player.step?.name, "A"); XCTAssertEqual(player.left, 60)
        seconds = 20; player.tick(); XCTAssertEqual(player.left, 40)
        player.pause(); seconds = 500; player.tick(); XCTAssertEqual(player.left, 40, "a pause stops the time")
        player.togglePause(); seconds = 510; player.done()
        XCTAssertEqual(heard, ["B"])
        seconds = 569; player.tick(); XCTAssertNil(player.ending)
        seconds = 570; player.tick()
        let run = try XCTUnwrap(player.ending?.run)
        XCTAssertEqual(run.steps.map(\.by), [.you, .timer]); XCTAssertEqual(run.seconds, 90); XCTAssertEqual(run.day, friday)
        XCTAssertEqual(self.center().book.run(value.id, friday), run); XCTAssertNil(self.center().book.place)
        player.close(); XCTAssertNil(player.routine); XCTAssertNil(center.rules.due)
    }
    func testADayCountsFromMoreThanHalfOfItsSteps() {
        var value = routine("Soir", 1_320); value.steps = (1...8).map { .init(name: "\($0)", seconds: 60) }
        func after(_ done: Int) -> RoutineRules {
            var book = RoutineBook(routines: [value])
            book.record(RoutineRun(day: friday, minute: 1_320, seconds: 60, steps: value.steps.enumerated().map { .init(id: $1.id, name: $1.name, by: $0 < done ? .you : nil) }, total: 8), of: value.id)
            return rules(book, 23)
        }
        let little = after(4), enough = after(5)
        XCTAssertEqual(little.count.done, 0); XCTAssertEqual(little.week(value).kept, 0); XCTAssertEqual(little.partial(value), "4 étapes sur 8")
        XCTAssertEqual(little.mark(value, friday), .part(0.5)); XCTAssertFalse(little.circle(value).done)
        XCTAssertTrue(little.isDone(value), "it is over for today: it is not proposed again"); XCTAssertNil(little.due)
        XCTAssertEqual(enough.count.done, 1); XCTAssertEqual(enough.week(value).kept, 1); XCTAssertNil(enough.partial(value)); XCTAssertEqual(enough.mark(value, friday), .done)
    }
    func testTheStepBeforeIsTakenBack() throws {
        let center = center(), player = player(center, checkin()), value = routine("Matin", 420)
        center.save(value); player.start(value.id)
        XCTAssertFalse(player.canGoBack, "nothing before the first step")
        player.skip(); XCTAssertEqual(player.step?.name, "B"); XCTAssertTrue(player.canGoBack)
        player.back(); XCTAssertEqual(player.step?.name, "A"); XCTAssertTrue(player.results.isEmpty); XCTAssertEqual(player.left, 60)
        XCTAssertNil(center.book.place)
        player.done(); player.skip(); XCTAssertEqual(player.ending?.run.done, 1)
        player.back(); XCTAssertNil(player.ending); XCTAssertEqual(player.step?.name, "B", "from the end too")
        XCTAssertEqual(center.book.run(value.id, friday)?.done, 1, "the day written stays until the end comes again")
        player.done(); XCTAssertEqual(try XCTUnwrap(center.book.run(value.id, friday)).done, 2); XCTAssertNil(center.book.place)
    }
    func testTheTickCanBeTakenBack() {
        let center = center(), checkin = checkin(), value = routine("Matin", 420)
        let player = RoutinePlayer(centers: { (center, checkin) }, notes: { self.notes }, uptime: { self.seconds }, flashes: 60, sound: { _, _ in })
        center.save(value); player.start(value.id); player.done()
        XCTAssertEqual(player.flash, .you); XCTAssertTrue(player.canGoBack)
        player.back(); XCTAssertNil(player.flash); XCTAssertEqual(player.step?.name, "A"); XCTAssertEqual(player.left, 60)
        player.close(); XCTAssertNil(center.book.place, "the tick taken back is not kept by the close")
    }
    /// A file written with a long step is still read by the Goalong from before: two hours, and no damaged file.
    func testAStepOfThreeHoursIsReadByTheOneBefore() throws {
        var value = routine("Sport", 1_000); value.steps[0].seconds = 10_800; value.steps[1].seconds = 2_700
        let center = center(); XCTAssertTrue(center.save(value))
        XCTAssertEqual(self.center().routines, [value])
        struct Before: Decodable { struct One: Decodable { struct Step: Decodable { let seconds: Int }; let steps: [Step] }; let routines: [One] }
        let file = directory.appendingPathComponent("routines.json"), before = try JSONDecoder().decode(Before.self, from: Data(contentsOf: file))
        XCTAssertEqual(before.routines.first?.steps.map(\.seconds), [7_200, 2_700])
        value.steps[0].seconds = 10_801; XCTAssertFalse(value.isValid)
        XCTAssertEqual(["1", " 45 ", "180", "0", "181", "", "1h"].map(RoutineText.minutes), [1, 45, 180, nil, nil, nil, nil])
    }
    func testAReadyRoutineKeepsWhatWasWritten() {
        let empty = Routine(name: "", minute: 1_110, days: Habit.everyDay, steps: [], created: friday)
        let morning = Routine.ready(.morning, training: false, today: friday), evening = Routine.ready(.evening, training: false, today: friday)
        var draft = empty; draft.name = "Lever"; draft.minute = 390
        draft.fill(from: morning, over: empty)
        XCTAssertEqual(draft.name, "Lever"); XCTAssertEqual(draft.minute, 390); XCTAssertEqual(draft.start, .time); XCTAssertEqual(draft.days, Habit.workDays); XCTAssertEqual(draft.steps, morning.steps)
        draft = empty; draft.fill(from: morning, over: empty); draft.fill(from: evening, over: morning)
        XCTAssertEqual(draft.name, "Soir"); XCTAssertEqual(draft.minute, 1_320); XCTAssertEqual(draft.days, Habit.everyDay); XCTAssertEqual(draft.steps, evening.steps)
        XCTAssertEqual(draft.id, empty.id)
    }
    func testTheLinesOfTheEveningWaitInTheNotes() {
        now = at(22)
        let center = center(), checkin = checkin(), player = player(center, checkin)
        center.save(Routine.ready(.evening, training: false, today: friday)); player.start(center.routines[0].id)
        player.keep(line: "Appeler Léa"); player.keep(line: "Appeler Léa"); player.keep(line: "Rendre le livre")
        XCTAssertEqual(notes.waiting.map(\.text), ["Appeler Léa", "Rendre le livre"], "never twice")
        player.removeLine(at: 2); XCTAssertEqual(notes.waiting.map(\.text), ["Appeler Léa"])
        let long = (1...60).map { "mot\($0)" }.joined(separator: " ")
        player.keep(line: long)
        XCTAssertEqual(player.lines.dropFirst(2).joined(separator: " "), long, "nothing is cut"); XCTAssertTrue(player.lines.allSatisfy { $0.count <= QuickNotes.longest })
        XCTAssertEqual(checkin.lines(on: friday), player.lines)
    }
    func testClosingKeepsThePlaceForTheDay() {
        let center = center(), player = player(center, checkin()), value = routine("Matin", 420)
        center.save(value)
        player.start(value.id); player.close()
        XCTAssertNil(center.book.place, "nothing was done: there is no place to keep")
        player.start(value.id); player.done(); player.close()
        XCTAssertEqual(center.rules.next?.isLive, true); XCTAssertEqual(center.rules.mark(value, friday), .part(0.5))
        player.start(value.id); XCTAssertEqual(player.step?.name, "B")
        player.close(); player.start(value.id, again: true); XCTAssertEqual(player.step?.name, "A")
        player.done(); player.close()
        now = at(8, day: 1); center.refresh()
        XCTAssertNil(center.book.place); XCTAssertEqual(center.book.run(value.id, friday)?.done, 1, "the day before keeps what was done")
    }
    func testARoutineWithEveryStepPassedIsNotADay() {
        let center = center(), player = player(center, checkin()), value = routine("Matin", 420)
        center.save(value); player.start(value.id); player.skip(); player.skip()
        XCTAssertNotNil(player.ending); XCTAssertNil(center.book.run(value.id, friday))
    }
    func testTheEveningWritesTheLinesTheAnswersAndTomorrow() {
        now = at(0, 30, day: 1)
        let center = center(), checkin = checkin(), player = player(center, checkin)
        var value = Routine.ready(.evening, training: false, today: friday - 1); value.steps = Array(value.steps.prefix(3))
        center.save(value); player.start(value.id)
        XCTAssertEqual(player.runDay, friday, "half past midnight is still Friday evening")
        player.keep(line: " Appeler Léa "); player.keep(line: "  "); player.done()
        XCTAssertEqual(checkin.lines(on: friday), ["Appeler Léa"])
        player.setFirst("Écrire l’intro")
        XCTAssertEqual(planned, ["2026-10-24 Écrire l’intro"])
        XCTAssertEqual(player.questions?.questions.contains { $0.id == CheckinQuestion.first }, false, "already chosen: not asked again")
        player.answer { $0.give(.scale(4)); $0.next() }
        player.answer { $0.skip() }; player.answer { $0.skip() }
        XCTAssertEqual(player.ending?.isTomorrowReady, true)
        XCTAssertEqual(checkin.book.record(.evening, friday)?.answers, ["energy": .scale(4), CheckinQuestion.first: .text("Écrire l’intro")])
        XCTAssertEqual(checkin.book.first(for: friday + 1), "Écrire l’intro")
    }

    func testWhatWasAnsweredTodayIsNotAskedAgain() {
        now = at(22)
        let center = center(), checkin = checkin(), player = player(center, checkin)
        var run = CheckinRun(.evening); run.give(.scale(3)); run.next(); run.skip(); run.skip(); run.give(.text("Écrire l’intro")); run.next()
        XCTAssertTrue(checkin.finish(run))
        let value = Routine.ready(.evening, training: false, today: friday)
        center.save(value); player.start(value.id)
        XCTAssertEqual(player.step?.kind, .notes); player.done(.goalong)
        XCTAssertEqual(player.step?.name, "Se brosser les dents", "Tomorrow and the questions of the evening are done")
        XCTAssertEqual(player.results.map(\.by), [.goalong, .goalong, .goalong]); XCTAssertNil(player.questions)
        XCTAssertEqual(player.already, ["Préparer demain", CheckinKind.evening.title], "and it is said")
        player.back(); XCTAssertEqual(player.step?.kind, .notes, "the step before is the last one the person saw")
        player.done(.goalong); XCTAssertEqual(player.already.count, 2)
        player.done(); XCTAssertTrue(player.already.isEmpty)
        player.close()
        var only = routine("Bilan", 1_330); only.steps = [.init(name: "Questions", seconds: 60, kind: .evening)]
        center.save(only); player.start(only.id)
        XCTAssertEqual(player.ending?.run.done, 1, "Nothing is left to do: it is done"); player.close()
        now = at(22, day: 1); center.refresh(); player.start(only.id)
        XCTAssertEqual(player.questions?.kind, .evening, "The next day they are asked"); XCTAssertNil(player.ending)
    }
    func testNothingTypedIsLost() {
        now = at(22)
        let center = center(), checkin = checkin(), player = player(center, checkin)
        var value = Routine.ready(.evening, training: false, today: friday); value.steps = Array(value.steps.prefix(3))
        center.save(value); player.start(value.id)
        player.draft = " Appeler Léa "; player.close()
        XCTAssertEqual(checkin.lines(on: friday), ["Appeler Léa"], "Closed before « Garder »")
        player.start(value.id); XCTAssertEqual(player.lines, ["Appeler Léa"]); XCTAssertEqual(player.draft, "")
        player.draft = "Rendre le livre"; player.skip()
        XCTAssertEqual(checkin.lines(on: friday), ["Appeler Léa", "Rendre le livre"], "« Passer » keeps it too")
        player.draft = "Écrire"; player.close(); XCTAssertEqual(player.draft, "")
        player.start(value.id); XCTAssertEqual(player.step?.kind, .tomorrow); XCTAssertEqual(player.draft, "Écrire")
        player.setFirst(player.draft); XCTAssertEqual(player.draft, "", "The next step starts empty")
        player.answer { $0.give(.scale(4)); $0.next() }; player.close(); player.start(value.id)
        XCTAssertEqual(player.questions?.index, 1); XCTAssertEqual(player.questions?.answers["energy"], .scale(4))
    }
    func testTomorrowIsReadyOnlyWhenSomethingWasDone() {
        now = at(22)
        let center = center(), checkin = checkin(), player = player(center, checkin), value = routine("Soir", 1_320)
        center.save(value); XCTAssertTrue(checkin.setFirst("Écrire l’intro", evening: friday))
        player.start(value.id); player.skip(); player.skip()
        XCTAssertEqual(player.ending?.isTomorrowReady, true); XCTAssertNil(player.ending?.words, "Every step was passed")
        player.close(); player.start(value.id); player.done(); player.skip()
        XCTAssertEqual(player.ending?.words, "Demain est prêt. Bonne nuit.")
    }
    func testTheNotesOfTonightAreChoicesForTomorrow() {
        XCTAssertEqual(RoutinePlayerView.choices(open: ["Atlas"], notes: ["Appeler Léa", "atlas"]), ["Atlas", "Appeler Léa"])
        XCTAssertEqual(RoutinePlayerView.choices(open: ["1", "2", "3", "4"], notes: ["5", "6"]).count, 5)
        XCTAssertEqual(RoutinePlayerView.choices(open: [], notes: []), [])
    }

    /// Over the whole window; closed from the menu bar, it leaves the window too.
    func testTheStageShowsOneMomentAndLeavesWithIt() {
        let center = center(), player = player(center, checkin()), value = routine("Matin", 420), stage = MomentStage()
        center.save(value)
        RoutinesCenter.gallery = center; RoutinePlayer.gallery = player
        defer { RoutinesCenter.gallery = nil; RoutinePlayer.gallery = nil }
        let layer = MomentLayer.make(stage)
        XCTAssertTrue(layer.isHidden, "hidden, it takes no click")
        stage.play(UUID(), go: { _, _ in }); XCTAssertNil(stage.moment, "a routine that is gone opens nothing")
        stage.play(value.id, go: { _, _ in })
        XCTAssertEqual(stage.moment, .routine(value.id)); XCTAssertFalse(layer.isHidden)
        player.done(); player.close()
        XCTAssertNil(stage.moment); XCTAssertTrue(layer.isHidden); XCTAssertEqual(center.rules.next?.isLive, true)
        stage.play(value.id, go: { _, _ in }); XCTAssertEqual(player.step?.name, "B")
        stage.close(); XCTAssertNil(player.routine); XCTAssertNotNil(center.book.place)
        stage.ask(.evening, go: { _, _ in }); XCTAssertFalse(layer.isHidden); stage.close(); XCTAssertTrue(layer.isHidden)
    }

    // MARK: Elsewhere

    func testTheCalendarShowsTheRoutinesFromTodayOn() throws {
        let value = routine("Soir", 1_320, days: Habit.workDays)
        let dates = (-1...2).map { (friday + $0).start() }, days = CalendarLayout.build(dates, plans: [:], events: [], calendar: .current)
        let rules = rules(RoutineBook(routines: [value, routine("Mac", 420, start: .mac)]), 9)
        let blocks = days.map { RoutineCalendar.adding(rules, to: $0, now: CalendarNow(self.now)).blocks }
        XCTAssertEqual(blocks.map(\.count), [0, 1, 0, 0], "yesterday, then a weekend off")
        let block = try XCTUnwrap(blocks[1].first)
        XCTAssertEqual([block.start, block.end], [1_320, 1_330]); XCTAssertEqual(block.routine, value.id); XCTAssertEqual(block.title, "Routine du soir")
        XCTAssertFalse(block.occupies, "a routine takes the place of nothing")
    }
    func testHomeOffersOneThing() {
        let checkin = checkin(), morning = Routine.ready(.morning, training: false, today: friday - 5)
        func moment(_ book: RoutineBook) -> HomeMoment? {
            HomeMoment.now(checkin: checkin, routines: RoutineRules(book: book, today: HabitDay(now), minute: RoutinesCenter.moment(now).minute), today: nil)
        }
        XCTAssertEqual(moment(RoutineBook()), .questions(.morning))
        var book = RoutineBook(routines: [morning])
        XCTAssertEqual(moment(book), .routine(morning, isLive: false), "the routine asks its own questions")
        book.record(RoutineRun(day: friday, minute: 420, seconds: 9, steps: [.init(id: morning.steps[0].id, name: "A", by: .you)], total: 6), of: morning.id)
        XCTAssertEqual(moment(book), .questions(.morning), "the questions were passed over")
        now = at(16); XCTAssertNil(moment(book))
        now = at(19); XCTAssertEqual(moment(book), .questions(.evening))
        XCTAssertNil(moment(RoutineBook(routines: [Routine.ready(.evening, training: false, today: friday)])), "the routine of 22 h will ask them")
    }
    func testTheWordsOfAMoment() {
        let morning = routine("Matin", 420, start: .wake), own = routine("Sport", 1_000, start: .mac)
        XCTAssertEqual(RoutineText.start(morning), "Au réveil, vers 07:00"); XCTAssertEqual(MenuBarRoutine.name(morning), "la routine du matin")
        XCTAssertEqual(MenuBarRoutine.name(routine("Routine du matin", 420)), "la routine du matin", "renamed by its sheet")
        XCTAssertEqual(MenuBarRoutine.name(own), "« Sport »"); XCTAssertEqual(RoutineText.title(own), "Sport")
        XCTAssertEqual(RoutineText.when(.init(routine: morning, days: 1, isDue: false, isLive: false), today: friday), "Demain à 07:00")
        XCTAssertEqual(RoutineText.when(.init(routine: morning, days: 3, isDue: false, isLive: false), today: friday), "Lundi à 07:00")
        XCTAssertEqual(RoutineText.length(30), "30 s"); XCTAssertEqual(RoutineText.length(0), "–")
    }
}
#endif
