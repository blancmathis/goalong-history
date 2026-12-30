#if os(macOS)
import Ambiance
import XCTest
@testable import LocalHistoryCore
@testable import LocalHistoryApp

/// T-portage D2: the quick note. Temporary folders only.
@MainActor final class QuickNotesTests: XCTestCase {
    private var now = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: 15))!
    private func folder() -> URL {
        let url = URL(fileURLWithPath: "/private/tmp/notes-d2-" + UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func notes(_ folder: URL) -> QuickNotes { QuickNotes(folder: folder, clock: { self.now }) }
    private func focus() throws -> ConcentrationController {
        let store = FocusStore(directory: folder())
        return try ConcentrationController(store: store, clock: { self.now }, calendar: .current)
    }
    private var tomorrow: String { FocusCalendar.dayKey(Calendar.current.date(byAdding: .day, value: 1, to: now)!) }

    func testOneLineIsKeptAndReadAgain() throws {
        let folder = folder(), notes = notes(folder)
        XCTAssertFalse(notes.add("  \n ")); XCTAssertTrue(notes.document.notes.isEmpty)
        XCTAssertTrue(notes.add("  Répondre\nà  Camille\u{07} "))
        now += 60; XCTAssertTrue(notes.add(String(repeating: "a", count: 300)))
        XCTAssertEqual(notes.waiting.map(\.text), ["Répondre à Camille", String(repeating: "a", count: 120)])
        let again = self.notes(folder)
        XCTAssertEqual(again.document, notes.document); XCTAssertNil(again.problem)
        again.put(again.waiting[1].id, .dropped)
        XCTAssertEqual(again.texts(on: now), ["Répondre à Camille"], "a dropped line is not part of the day")
        XCTAssertEqual(again.texts(on: now - 86_400), [])
        now += 86_400
        XCTAssertEqual(again.waiting.map(\.text), ["Répondre à Camille"], "not sorted: still there tomorrow")
    }

    func testAFailedWriteIsSaidAndNothingIsShown() throws {
        let folder = folder()
        try Data("x".utf8).write(to: folder)
        let notes = notes(folder)
        XCTAssertFalse(notes.add("Camille")); XCTAssertEqual(notes.problem, QuickNotes.unsaved); XCTAssertTrue(notes.waiting.isEmpty)
    }

    func testADamagedFileIsPutAside() throws {
        let folder = folder(), notes = notes(folder)
        notes.add("Une"); notes.add("Deux")
        try Data("{".utf8).write(to: folder.appendingPathComponent("notes.json"))
        let again = self.notes(folder)
        XCTAssertEqual(again.document.notes.first?.text, "Une", "the copy before"); XCTAssertEqual(again.problem, QuickNotes.damaged)
        XCTAssertTrue(again.add("Trois")); XCTAssertNil(again.problem)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(try files.contains { try Data(contentsOf: folder.appendingPathComponent($0)) == Data("{".utf8) }, "never deleted: \(files)")
    }

    func testTomorrowIsAPlaceInThePlan() throws {
        let notes = notes(folder()), focus = try focus()
        let writer = CalendarPlanWriter(controller: focus)
        _ = try writer.add(.init(title: "Réunion", start: 590, end: 645), day: tomorrow)
        notes.add("Appeler le garage")
        let id = notes.waiting[0].id
        XCTAssertTrue(notes.sendToTomorrow(id, plan: focus))
        let slot = try XCTUnwrap(focus.plan(on: tomorrow).agenda?.slots.first { $0.title == "Appeler le garage" })
        XCTAssertEqual(slot.startMinute, 660); XCTAssertEqual(slot.endMinute, 690)
        XCTAssertEqual(notes.note(id)?.slotID, slot.id); XCTAssertTrue(notes.waiting.isEmpty)
        XCTAssertEqual(QuickNotes.state(of: notes.note(id)!), "Demain, \(GoalongUIFormat.time(minuteOfDay: 660))")
        XCTAssertTrue(notes.putBack(id, plan: focus))
        XCTAssertEqual(try focus.plan(on: tomorrow).agenda?.slots.map(\.title), ["Réunion"]); XCTAssertEqual(notes.waiting.map(\.id), [id])
        XCTAssertTrue(notes.sendToTomorrow(id, plan: focus))
        now += 86_400
        XCTAssertTrue(notes.waiting.isEmpty, "its slot has it now")
    }

    func testWithoutAPlanTheNoteComesBackTomorrow() {
        let notes = notes(folder())
        notes.add("Appeler le garage")
        let id = notes.waiting[0].id
        XCTAssertTrue(notes.sendToTomorrow(id, plan: nil)); XCTAssertTrue(notes.waiting.isEmpty)
        XCTAssertEqual(QuickNotes.state(of: notes.note(id)!), "Demain soir")
        now += 86_400
        XCTAssertEqual(notes.waiting.map(\.id), [id])
        XCTAssertTrue(notes.put(id, .later)); XCTAssertEqual(notes.later.map(\.id), [id]); XCTAssertTrue(notes.waiting.isEmpty)
    }

    func testAFullDayHasNoRoom() {
        var plan = FocusPlan(day: tomorrow), agenda = FocusAgenda(timeZoneID: TimeZone.current.identifier)
        XCTAssertEqual(QuickNotes.freeStart(in: plan), 600)
        agenda.slots = [FocusAgendaSlot(title: "Voyage", startMinute: 480, endMinute: 1_310, fixed: true)]
        plan.agenda = agenda
        XCTAssertNil(QuickNotes.freeStart(in: plan))
    }

    // MARK: Menu bar

    func testTheTwoNewRoomsGoBackToTheMainOne() {
        GoalongNewInterface.currentOverride = true
        QuickNotes.gallery = notes(folder()); OttoQuestions.gallery = OttoQuestions()
        defer { GoalongNewInterface.currentOverride = nil; QuickNotes.gallery = nil; OttoQuestions.gallery = nil }
        var opened: [DashboardSection] = []
        let defaults = UserDefaults(suiteName: "notes-d2")!
        defer { defaults.removePersistentDomain(forName: "notes-d2") }
        let model = MenuBarPanelModel(
            state: CaptureState(isGloballyPaused: { false }), modules: GoalongModuleStore(defaults: defaults), concentration: { nil },
            ambianceModule: AmbianceModule(settings: AmbianceSettings(defaults: defaults), supportDirectory: { URL(fileURLWithPath: "/private/tmp/notes-d2-none") }),
            blocking: { nil }, clock: { self.now }, onTogglePause: {}, onOpenSection: { opened.append($0) }, onOpenDay: {}, onShowClassicMenu: {})
        for room in [MenuBarRoom.note, .ask] {
            model.show(room); XCTAssertTrue(model.stepBack()); XCTAssertEqual(model.room, .main)
        }
        model.openNotes()
        XCTAssertEqual(opened, [.home]); XCTAssertTrue(QuickNotes.current.sheetIsOpen)
    }

    func testTheLineOfAccueilSaysWhatWaitsAndWhen() {
        XCTAssertEqual(QuickNotes.count(1), "1 note pour ce soir"); XCTAssertEqual(QuickNotes.count(2), "2 notes pour ce soir")
    }
}
#endif
