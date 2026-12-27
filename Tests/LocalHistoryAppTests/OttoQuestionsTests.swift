#if os(macOS)
import XCTest
@testable import LocalHistoryCore
@testable import LocalHistoryApp

/// T-portage D2: Otto asks one thing, computed from the plan and the notes.
@MainActor final class OttoQuestionsTests: XCTestCase {
    private var now = at(11, 10)
    private static func at(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: hour, minute: minute))!
    }
    private let item = FocusPlanItem(title: "Finir la RFC")
    private func plan(_ slots: [FocusAgendaSlot]) -> FocusPlan {
        var agenda = FocusAgenda(timeZoneID: TimeZone.current.identifier)
        agenda.slots = slots
        var value = FocusPlan(day: FocusCalendar.dayKey(now), items: [item])
        value.agenda = agenda
        return value
    }
    private var over: FocusAgendaSlot { FocusAgendaSlot(itemID: item.id, title: item.title, startMinute: 615, endMinute: 660, fixed: true) }
    private func next(_ plan: FocusPlan, waiting: Int = 0, routines: Set<UUID> = [], adjusts: Bool = false, settled: Set<String> = []) -> OttoQuestion? {
        OttoQuestion.next(plan: plan, now: now, waiting: waiting, routines: routines, adjustsAlone: adjusts, settled: settled)
    }
    private func folder() -> URL {
        let url = URL(fileURLWithPath: "/private/tmp/otto-d2-" + UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAPastSlotIsAskedOnce() throws {
        let first = over, value = try XCTUnwrap(next(plan([first])))
        XCTAssertEqual(value.subject, .slotOver(first.id))
        XCTAssertEqual(value.line, "« Finir la RFC » était prévu de \(GoalongUIFormat.time(minuteOfDay: 615)) à \(GoalongUIFormat.time(minuteOfDay: 660)).")
        XCTAssertEqual(value.ask, "C’est fait ?")
        now = Self.at(11, 4); XCTAssertNil(next(plan([over])), "five minutes of grace")
        now = Self.at(15, 1); XCTAssertNil(next(plan([over])), "too old to ask")
        now = Self.at(11, 10)
        let slot = over
        XCTAssertNil(next(plan([slot]), settled: ["slot-\(slot.id.uuidString)"]))
        XCTAssertNil(next(plan([slot]), settled: ["slot-a", "task-b"]), "two a day")
        XCTAssertNotNil(next(plan([slot]), settled: ["slot-a", OttoQuestion.notesID]))
    }

    func testARoutineARestOrAMovedSlotIsNotAsked() {
        let done = { () -> FocusAgendaSlot in var slot = self.over; slot.state = .done; return slot }()
        XCTAssertNil(next(plan([done])))
        for title in ["Déjeuner", "Pause dehors", "Réveil et marche"] {
            XCTAssertNil(next(plan([FocusAgendaSlot(title: title, startMinute: 615, endMinute: 660)])), title)
        }
        let routine = FocusAgendaSlot(title: "Trier les messages", startMinute: 615, endMinute: 660)
        XCTAssertNotNil(next(plan([routine]))); XCTAssertNil(next(plan([routine]), routines: [routine.id]))
        XCTAssertNil(next(plan([routine]), adjusts: true), "the plan moves it alone"); XCTAssertNotNil(next(plan([over]), adjusts: true), "a fixed one stays")
        var closed = plan([over]); closed.items[0].status = .dropped
        XCTAssertNil(next(closed))
    }

    func testTheEveningAsksForTheNotesThenWhatIsLeft() {
        now = Self.at(17, 59)
        XCTAssertNil(next(plan([]), waiting: 2))
        now = Self.at(18, 0)
        XCTAssertEqual(next(plan([]), waiting: 1)?.line, "Une note t’attend pour ce soir.")
        XCTAssertEqual(next(plan([]), waiting: 2)?.line, "2 notes t’attendent pour ce soir.")
        let left = next(plan([]), waiting: 2, settled: [OttoQuestion.notesID])
        XCTAssertEqual(left?.subject, .taskLeft(item.id)); XCTAssertEqual(left?.ask, "Le mettre à demain ?")
        XCTAssertNil(next(plan([FocusAgendaSlot(itemID: item.id, title: item.title, startMinute: 1_140, endMinute: 1_200)])), "its slot is still to come")
        now += 86_400
        XCTAssertNil(next(FocusPlan(day: "2026-10-05", items: [item])), "yesterday’s plan")
    }

    func testAnAnswerChangesThePlanAndCanBeTakenBack() throws {
        let notes = QuickNotes(folder: folder(), clock: { self.now }), center = OttoQuestions()
        let focus = try ConcentrationController(store: FocusStore(directory: folder()), clock: { self.now }, calendar: .current)
        now = Self.at(9)
        let slot = over
        try focus.applyDayPlan(plan([slot]), expectedRevision: focus.plan.effectiveRevision)
        now = Self.at(11, 10); focus.refresh()
        center.update(focus, notes: notes, now: now)
        XCTAssertEqual(center.question?.subject, .slotOver(slot.id))
        center.yes(notes: notes, now: now) { XCTFail("not the notes") }
        XCTAssertEqual(focus.plan.agenda?.slots.first?.state, .done); XCTAssertEqual(focus.plan.items.first?.status, .done)
        XCTAssertEqual(center.reply?.text, "« Finir la RFC » est fait."); XCTAssertNil(center.question); XCTAssertNil(center.problem)
        center.undo(notes: notes, now: now)
        XCTAssertNil(center.problem)
        XCTAssertEqual(focus.plan.agenda?.slots.first?.state, .planned); XCTAssertEqual(focus.plan.items.first?.status, .open)
        XCTAssertEqual(center.question?.subject, .slotOver(slot.id), "asked again")
        center.no(notes: notes, now: now)
        XCTAssertNil(center.question); XCTAssertNil(center.reply)

        now = Self.at(18, 30); focus.refresh()
        notes.add("Appeler le garage"); center.update(focus, notes: notes, now: now)
        XCTAssertEqual(center.question?.subject, .notes(1))
        var opened = false
        center.yes(notes: notes, now: now) { opened = true }
        XCTAssertTrue(opened)
        XCTAssertEqual(center.question?.subject, .taskLeft(item.id))
        center.yes(notes: notes, now: now) {}
        let tomorrow = FocusCalendar.dayKey(now + 86_400)
        XCTAssertEqual(focus.plan.items.first?.status, .moved); XCTAssertEqual(try focus.plan(on: tomorrow).items.map(\.title), ["Finir la RFC"])
        center.undo(notes: notes, now: now)
        XCTAssertEqual(focus.plan.items.first?.status, .open); XCTAssertEqual(try focus.plan(on: tomorrow).items.count, 0)
        center.no(notes: notes, now: now); XCTAssertNil(center.question, "nothing left to decide")
    }

    func testASessionKeepsHimQuiet() throws {
        let notes = QuickNotes(folder: folder(), clock: { self.now }), center = OttoQuestions()
        let focus = try ConcentrationController(store: FocusStore(directory: folder()), clock: { self.now }, calendar: .current)
        now = Self.at(18, 30); focus.refresh(); notes.add("Appeler le garage")
        try focus.startSession(intent: "Écrire", mode: FocusMode(minutes: 30))
        center.update(focus, notes: notes, now: now); XCTAssertNil(center.question)
        try focus.stopSession()
        center.update(focus, notes: notes, now: now); XCTAssertEqual(center.question?.subject, .notes(1))
        center.update(nil, notes: notes, now: now); XCTAssertNil(center.question)
    }

    func testWhatIsAnsweredIsRememberedForTheDay() throws {
        let name = "otto-d2-" + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let notes = QuickNotes(folder: folder(), clock: { self.now })
        now = Self.at(18, 30); notes.add("Appeler le garage")
        let focus = try ConcentrationController(store: FocusStore(directory: folder()), clock: { self.now }, calendar: .current)
        let center = OttoQuestions(defaults: defaults)
        center.update(focus, notes: notes, now: now); center.no(notes: notes, now: now)
        let again = OttoQuestions(defaults: defaults)
        again.update(focus, notes: notes, now: now); XCTAssertNil(again.question)
        now += 86_400; focus.refresh()
        again.update(focus, notes: notes, now: now); XCTAssertEqual(again.question?.subject, .notes(1), "a new day")
    }
}
#endif
