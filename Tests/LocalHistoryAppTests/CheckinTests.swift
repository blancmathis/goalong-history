#if os(macOS)
import Darwin
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage D1: the questions of the morning and of the evening. A throwaway folder.
@MainActor final class CheckinTests: XCTestCase {
    private var directory: URL!
    private let friday = HabitDay(key: "2026-10-23")!
    private var now = Date()
    private var planned: [String] = []

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("checkin-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Checkin")
        now = at(9)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: (friday + day).start())!
    }
    private func center() -> CheckinCenter {
        CheckinCenter(store: .init(directory: directory, name: "checkin"), clock: { self.now }, plan: { title, day in self.planned.append("\(day.key) \(title)") })
    }

    func testTheHoursOfTheQuestions() {
        XCTAssertNil(CheckinRules.asked(minute: 7 * 60 + 59, dayIsOver: false)); XCTAssertEqual(CheckinRules.asked(minute: 8 * 60, dayIsOver: false), .morning)
        XCTAssertNil(CheckinRules.asked(minute: 15 * 60, dayIsOver: false)); XCTAssertEqual(CheckinRules.asked(minute: 15 * 60, dayIsOver: true), .evening)
        XCTAssertEqual(CheckinRules.asked(minute: 11 * 60, dayIsOver: true), .morning, "a short plan does not end the morning")
        XCTAssertEqual(CheckinRules.asked(minute: 18 * 60 + 30, dayIsOver: false), .evening)
        XCTAssertEqual(CheckinRules.day(.evening, today: friday, minute: 60), friday - 1); XCTAssertEqual(CheckinRules.day(.evening, today: friday, minute: 240), friday)
    }
    func testTheAnswersAreSavedOnceAtTheEnd() {
        let center = center()
        XCTAssertEqual(center.asked(dayIsOver: false), .morning)
        var run = CheckinRun(.morning)
        XCTAssertFalse(run.canGoOn)
        run.give(.scale(2)); run.next(); run.give(.scale(5)); run.back(); XCTAssertEqual(run.answer, .scale(2)); run.next(); run.next()
        run.give(.text("  ")); XCTAssertFalse(run.canGoOn); run.skip(); XCTAssertTrue(run.isOver)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path), "nothing is written before the end")
        XCTAssertTrue(center.finish(run))
        XCTAssertEqual(self.center().book.record(.morning, friday)?.answers, ["rest": .scale(2), "energy": .scale(5)])
        XCTAssertNil(center.asked(dayIsOver: false)); XCTAssertTrue(planned.isEmpty)
    }
    func testNoAnswerWritesNothingAndIsAskedAgain() {
        let center = center(); var run = CheckinRun(.morning)
        while !run.isOver { run.skip() }
        XCTAssertTrue(center.finish(run)); XCTAssertEqual(center.asked(dayIsOver: false), .morning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
    func testTheFirstThingOfTomorrow() {
        now = at(23); let center = center(); var run = CheckinRun(.evening)
        while !run.isLast { run.skip() }
        run.give(.text(" Relire le contrat ")); run.next()
        XCTAssertTrue(center.finish(run))
        XCTAssertEqual(center.book.first(for: friday + 1), "Relire le contrat"); XCTAssertEqual(planned, ["2026-10-24 Relire le contrat"])
    }
    /// Opened again, the questions show what was answered; « Passer » leaves it, an emptied field erases it.
    func testAnsweredQuestionsOpenWithTheirAnswers() {
        let center = center(); var run = center.run(.morning)
        run.give(.scale(2)); run.next(); run.give(.scale(5)); run.next(); run.give(.text("Lire")); run.next(); XCTAssertTrue(center.finish(run))
        run = center.run(.morning); XCTAssertEqual(run.answer, .scale(2)); XCTAssertTrue(run.canGoOn)
        run.skip(); run.give(.scale(1)); run.next(); XCTAssertEqual(run.answer, .text("Lire")); run.skip(); XCTAssertTrue(center.finish(run))
        XCTAssertEqual(center.book.record(.morning, friday)?.answers, ["rest": .scale(2), "energy": .scale(1), "one": .text("Lire")])
        run = center.run(.morning); run.skip(); run.give(.scale(4)); run.skip(); run.give(.text(" ")); run.skip(); XCTAssertTrue(center.finish(run))
        XCTAssertEqual(center.book.record(.morning, friday)?.answers, ["rest": .scale(2), "energy": .scale(1)])
        now = at(9, day: 1); XCTAssertNil(center.run(.morning).answer, "another day starts empty")
    }
    func testTheCursorGoesAfterTheAnswerAlreadyThere() throws {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 300, height: 80), styleMask: [.titled], backing: .buffered, defer: true); window.isReleasedWhenClosed = false
        let field = NSTextField(string: "Bien avancé"); field.frame = .init(x: 10, y: 10, width: 200, height: 24); window.contentView?.addSubview(field)
        XCTAssertFalse(FieldCursor.moveToTheEnd(in: window)); XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView); XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 11))
        XCTAssertTrue(FieldCursor.moveToTheEnd(in: window)); XCTAssertEqual(editor.selectedRange(), NSRange(location: 11, length: 0))
        editor.setSelectedRange(NSRange(location: 0, length: 4)); XCTAssertFalse(FieldCursor.moveToTheEnd(in: window)); XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 4))
    }
    func testTheFirstThingIsPlannedOnce() {
        now = at(23); let center = center(); XCTAssertTrue(center.setFirst("Relire le contrat", evening: friday))
        var run = center.run(.evening); while !run.isOver { run.skip() }
        XCTAssertTrue(center.finish(run)); XCTAssertEqual(planned, ["2026-10-24 Relire le contrat"])
        XCTAssertEqual(center.book.first(for: friday + 1), "Relire le contrat")
        run = center.run(.evening); while !run.isLast { run.skip() }
        run.give(.text("Courir")); run.next(); XCTAssertTrue(center.finish(run)); XCTAssertEqual(planned.last, "2026-10-24 Courir")
    }
    /// The card keeps the height of its tallest question: the room kept for each answer is at least the answer itself.
    func testEveryAnswerFitsInTheRoomKeptForIt() {
        let owns = OwnQuestion.Kind.allCases.map { OwnQuestion(text: "Une question ?", kind: $0, options: ["Un", "Deux", "Trois"], other: $0 == .choice ? true : nil) }
        var runs = CheckinKind.allCases.map { CheckinRun($0) } + [CheckinRun(QuestionSet(name: "Lecture", questions: owns, created: friday), day: friday)]
        for index in runs.indices {
            while !runs[index].isOver {
                let run = runs[index], question = run.question
                let view = NSHostingView(rootView: CheckinAnswerView(run: .constant(run), onSubmit: {}).frame(width: 488))
                let kept = CheckinRoom.height(question, in: run, notes: 0)
                XCTAssertLessThanOrEqual(view.fittingSize.height, kept + 1, question.id + " " + question.title)
                XCTAssertGreaterThan(kept, 0)
                runs[index].skip()
            }
        }
    }
    func testTheNotesOfTonightComeWithTheFirstThingOfTomorrow() throws {
        now = at(20); let evening = CheckinRun(.evening), morning = CheckinRun(.morning)
        XCTAssertEqual(evening.questions.map { CheckinTonight.isShown($0, in: evening) }, [false, false, false, true])
        XCTAssertFalse(morning.questions.contains { CheckinTonight.isShown($0, in: morning) })
        XCTAssertEqual(CheckinTonight.height(0), 0); XCTAssertGreaterThan(CheckinTonight.height(4), CheckinTonight.height(3))
        XCTAssertEqual(CheckinTonight.more(5), "et 2 autres, à trier juste après"); XCTAssertEqual(CheckinTonight.sort(1), "Trier ta note de ce soir →")
        let base = directory.deletingLastPathComponent(), notes = QuickNotes(folder: base.appendingPathComponent("Notes"), clock: { self.now })
        let focus = try ConcentrationController(store: FocusStore(directory: base.appendingPathComponent("Focus")), clock: { self.now }, blocking: { nil })
        XCTAssertTrue(notes.add("Relire le contrat")); XCTAssertTrue(notes.add("Appeler Léa"))
        TomorrowPlan.add("Relire le contrat", on: friday + 1, controller: focus)
        notes.choose("relire le contrat", for: friday + 1, controller: focus)
        XCTAssertEqual(notes.waiting.map(\.text), ["Appeler Léa"], "Chosen for tomorrow: it is sorted")
        let kept = try XCTUnwrap(notes.document.notes.first), slot = try XCTUnwrap(try focus.plan(on: (friday + 1).key).agenda?.slots.first)
        XCTAssertEqual(kept.place, .tomorrow); XCTAssertEqual(kept.day, "2026-10-24"); XCTAssertEqual(kept.slotID, slot.id); XCTAssertEqual(kept.minute, slot.startMinute)
        notes.choose("Autre chose", for: friday + 1, controller: focus); XCTAssertEqual(notes.waiting.count, 1)
    }
    func testPausedQuestionsAreNoLongerAsked() {
        let center = center(); center.pause(.morning, true)
        XCTAssertNil(self.center().asked(dayIsOver: false)); now = at(20); XCTAssertEqual(self.center().asked(dayIsOver: false), .evening)
        now = at(9); center.pause(.morning, false); XCTAssertEqual(self.center().asked(dayIsOver: false), .morning)
    }
    func testADamagedFileIsKeptAndANewerOneIsNotTouched() throws {
        _ = center().keep(["Une idée"], on: friday)
        let file = directory.appendingPathComponent("checkin.json")
        try Data("{".utf8).write(to: file)
        XCTAssertNotNil(center().notice)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains {
            $0 != "checkin.json" && FileManager.default.contents(atPath: directory.appendingPathComponent($0).path) == Data("{".utf8)
        }, "kept beside")
        let newer = Data("{\"version\":99}".utf8); try newer.write(to: file)
        let locked = center(); XCTAssertTrue(locked.isReadOnly); XCTAssertNil(locked.asked(dayIsOver: false)); XCTAssertFalse(locked.keep(["x"], on: friday))
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }
    func testTheFirstThingGoesInThePlanOnce() throws {
        let store = FocusStore(directory: directory.deletingLastPathComponent().appendingPathComponent("Focus"))
        let focus = try ConcentrationController(store: store, clock: { self.now }, blocking: { nil })
        let day = friday + 1
        TomorrowPlan.add("Relire le contrat", on: day, controller: focus); TomorrowPlan.add("relire le contrat", on: day, controller: focus)
        let slots = try focus.plan(on: day.key).agenda?.slots ?? []
        XCTAssertEqual(slots.map(\.title), ["Relire le contrat"]); XCTAssertEqual(slots.first?.startMinute, 540); XCTAssertEqual(slots.first?.endMinute, 600)
        TomorrowPlan.add("Autre chose", on: day, controller: focus)
        XCTAssertEqual(try focus.plan(on: day.key).agenda?.slots.map(\.startMinute).min(), 480, "before the first slot")
    }
}
#endif
