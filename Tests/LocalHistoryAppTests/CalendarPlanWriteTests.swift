#if os(macOS)
import EventKit
import XCTest
@testable import LocalHistoryApp

/// T-portage C4: what « Calendrier » writes, always in a folder of the test and never in the agenda of macOS.
@MainActor final class CalendarPlanWriteTests: XCTestCase {
    private var root: URL!
    private var now = Date(timeIntervalSince1970: 1_792_741_260) // Friday 2026-10-23, 09:41 in Paris
    private var focus: ConcentrationController!
    private let backend = GoalongFakeCalendarBackend()
    private let today = "2026-10-23", tomorrow = "2026-10-24"
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Paris")!; value.locale = Locale(identifier: "fr_FR"); value.firstWeekday = 2
        return value
    }

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // `FocusStore` refuses a symlink anywhere in its path.
        let real = realpath(folder.path, nil)!
        defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real), isDirectory: true)
        focus = try ConcentrationController(store: FocusStore(directory: root.appendingPathComponent("Focus")), clock: { [unowned self] in now }, calendar: calendar)
    }
    override func tearDown() async throws { focus = nil; try? FileManager.default.removeItem(at: root) }

    private func page(_ span: CalendarSpan = .week, agenda: Bool = true) async -> CalendarModel {
        let model = CalendarModel(controller: focus, directory: root.appendingPathComponent("Focus"), source: GoalongCalendarSource(backend: backend),
                                  agendaEnabled: { agenda }, clock: { [unowned self] in now }, calendar: calendar, span: span, defaults: nil)
        await model.load()
        return model
    }
    private var writer: CalendarPlanWriter { CalendarPlanWriter(controller: focus, timeZoneID: "Europe/Paris") }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))! }
    private func at(_ hour: Int, _ minute: Int = 0, day offset: Int = 0) -> Date { calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day(offset))! }
    private func slots(_ day: String) throws -> [FocusAgendaSlot] { try focus.plan(on: day).agenda?.slots ?? [] }
    private func fields(_ title: String, _ start: Int, _ end: Int) -> CalendarPlanWriter.Fields { .init(title: title, start: start, end: end) }

    func testAddingABlockWritesAFixedSlotAndUndoTakesItBack() async throws {
        let model = await page()
        model.draft = CalendarDraft(date: day(1), start: 600, end: 660)
        await model.save()
        XCTAssertEqual(model.refusal, .noName)
        model.draft?.title = "  Écrire le guide "
        await model.save()
        let slot = try XCTUnwrap(slots(tomorrow).first)
        XCTAssertEqual(slot.title, "Écrire le guide")
        XCTAssertTrue(slot.fixed)
        XCTAssertNil(model.panel)
        XCTAssertNotNil(model.block(CalendarBlock.id(slot: slot.id, day: tomorrow)), "on the page at once")
        XCTAssertEqual(model.done?.text, "« Écrire le guide » : sam. 24 oct. à 10:00.")
        XCTAssertEqual(model.done?.undoes, true)
        model.undo()
        XCTAssertEqual(try slots(tomorrow), [])
        XCTAssertNil(model.done)
    }

    func testAGoalOpensTheEditorWithItsName() async throws {
        CalendarModel.wanted = "Lancer la v2"
        let model = await page()
        model.addWanted()
        for _ in 0..<200 where model.draft == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(model.panel, .editor); XCTAssertEqual(model.draft?.title, "Lancer la v2"); XCTAssertEqual(model.draft?.isNew, true)
        XCTAssertNil(CalendarModel.wanted)
        model.close(); model.addWanted()
        XCTAssertNil(model.panel, "asked once, opened once")
    }

    /// R10a: closed by Escape or a click elsewhere, a block begun is found again; « Annuler » forgets it.
    func testABlockBegunIsFoundAgainUnlessCancelled() async throws {
        let model = await page(), last = try XCTUnwrap(model.days?.last)
        model.add(on: last, at: 840); XCTAssertEqual(model.draft?.title, "")
        model.draft?.title = "Appeler Paul"; model.close(); XCTAssertNil(model.draft)
        model.add(on: last, at: 600)
        XCTAssertEqual(model.draft?.title, "Appeler Paul"); XCTAssertEqual(model.draft?.start, 600, "the hours are those just chosen")
        model.abandon(); model.add(on: last, at: 840)
        XCTAssertEqual(model.draft?.title, "")
    }

    func testATakenHourIsRefusedAndTheNextFreeOneIsOffered() async throws {
        backend.events = [.init(id: "e", start: at(10, day: 1), end: at(11, 20, day: 1), allDay: false, availability: EKEventAvailability.busy.rawValue,
                                title: "Atelier", calendarName: "Travail", attendeeCount: 0)]
        let model = await page()
        model.draft = CalendarDraft(title: "Lire", date: day(1), start: 630, end: 690)
        await model.save()
        XCTAssertEqual(model.refusal?.text, "Il y a déjà Atelier, 10:00–11:20.")
        XCTAssertEqual(model.refusal?.instead, 690)
        XCTAssertEqual(try slots(tomorrow), [])
        await model.takeInstead()
        XCTAssertEqual(try slots(tomorrow).map { [$0.startMinute, $0.endMinute] }, [[690, 750]])
    }

    func testThePastAndAnEndBeforeTheStartAreRefused() async throws {
        let model = await page()
        model.draft = CalendarDraft(title: "Lire", date: day(0), start: 540, end: 600)
        await model.save()
        XCTAssertEqual(model.refusal, .past)
        model.draft = CalendarDraft(title: "Lire", date: day(0), start: 720, end: 700)
        await model.save()
        XCTAssertEqual(model.refusal, .endBeforeStart)
        XCTAssertEqual(try slots(today), [])
    }

    func testRenamingABlockThatStartedIsNotRefusedForThePast() async throws {
        _ = try writer.add(fields("Lire", 540, 660), day: today)
        let model = await page()
        model.modify(try XCTUnwrap(model.days?.first?.blocks.first))
        model.draft?.title = "Relire"
        await model.save()
        XCTAssertEqual(try slots(today).map(\.title), ["Relire"])
    }

    func testMovingToAnotherDayTakesTheActionAlongAndUndoBringsItBack() throws {
        let item = try focus.addPlanItem(title: "Rapport", day: today, estimateMinutes: 60)
        let waiting = try XCTUnwrap(CalendarLayout.waiting(focus.plan(on: today)).first)
        let placed = try writer.place(waiting, from: today, to: today, start: 660, length: 60)
        XCTAssertEqual(placed.before.map(\.day), [today])
        let slot = try XCTUnwrap(slots(today).first)
        XCTAssertEqual(slot.itemID, item.id)
        let change = try writer.update(slot.id, on: today, to: tomorrow, fields: fields("Rapport", 600, 660))
        XCTAssertEqual(try slots(today), [])
        XCTAssertEqual(try focus.plan(on: today).items.first?.status, .moved)
        XCTAssertEqual(try focus.plan(on: tomorrow).items.map(\.id), [item.id])
        XCTAssertEqual(try slots(tomorrow).map(\.itemID), [item.id])
        try writer.undo(change)
        XCTAssertEqual(try slots(today).map(\.id), [slot.id])
        XCTAssertEqual(try focus.plan(on: today).items.first?.status, .open)
        XCTAssertEqual(try slots(tomorrow), [])
        XCTAssertEqual(try focus.plan(on: tomorrow).items, [])
    }

    func testMovingOnePartOfAnActionLeavesTheRestWithItsTime() throws {
        let item = try focus.addPlanItem(title: "Rapport", day: today, estimateMinutes: 120)
        for start in [660, 780] {
            let waiting = try XCTUnwrap(CalendarLayout.waiting(focus.plan(on: today)).first)
            _ = try writer.place(waiting, from: today, to: today, start: start, length: 60)
        }
        let first = try XCTUnwrap(slots(today).first)
        _ = try writer.update(first.id, on: today, to: tomorrow, fields: fields("Rapport", 660, 720))
        let left = try focus.plan(on: today), there = try focus.plan(on: tomorrow)
        XCTAssertEqual(left.items.first?.status, .open)
        XCTAssertEqual(left.items.first?.estimateMinutes, 60)
        XCTAssertEqual(left.agenda?.slots.map(\.startMinute), [780])
        XCTAssertEqual(there.items.first?.estimateMinutes, 60)
        XCTAssertNotEqual(there.items.first?.id, item.id)
        XCTAssertEqual(there.agenda?.slots.first?.itemID, there.items.first?.id)
    }

    func testUndoRefusesWhenThePlanMovedOn() throws {
        let change = try writer.add(fields("Lire", 720, 780), day: today)
        _ = try writer.add(fields("Marcher", 800, 830), day: today)
        XCTAssertThrowsError(try writer.undo(change)) { XCTAssertEqual($0 as? CalendarPlanWriter.Failure, .movedOn) }
        XCTAssertEqual(try slots(today).count, 2)
    }

    func testARoutineIsShownWithTheSwitchAndMakesRoomThatDayOnly() async throws {
        var template = FocusAgenda(timeZoneID: "Europe/Paris")
        template.slots = [FocusAgendaSlot(title: "Marche", startMinute: 450, endMinute: 480)]
        try focus.updateAgendaTemplate(template)
        let model = await page()
        model.showTypical(true)
        XCTAssertEqual(model.days?[1].blocks.map(\.kind), [.routine])
        model.draft = CalendarDraft(title: "Lire", date: day(1), start: 465, end: 525)
        await model.save()
        XCTAssertNil(model.refusal, "a routine leaves its time")
        XCTAssertEqual(try slots(tomorrow).map { [$0.startMinute, $0.endMinute] }, [[450, 465], [465, 525]])
        XCTAssertEqual(model.days?[1].blocks.map(\.kind), [.routine, .own])
        XCTAssertEqual(model.days?[2].blocks.map(\.kind), [.routine], "the other days still follow the repeated day")
    }

    func testDraggingABlockSnapsToAQuarterAndRefusesATakenHour() async throws {
        _ = try writer.add(fields("Lire", 720, 780), day: today)
        _ = try writer.add(fields("Marcher", 840, 900), day: today)
        let model = await page()
        let block = try XCTUnwrap(model.days?.first?.blocks.first { $0.title == "Lire" })
        XCTAssertTrue(model.canMove(block))
        model.move(block, dayOffset: 1, minutes: 22)
        XCTAssertEqual(model.drag?.start, 735)
        XCTAssertEqual(model.drag?.date, day(1))
        model.drop()
        XCTAssertEqual(try slots(tomorrow).map { [$0.startMinute, $0.endMinute] }, [[735, 795]])
        XCTAssertEqual(try slots(today).map(\.title), ["Marcher"])
        let moved = try XCTUnwrap(model.days?[1].blocks.first)
        model.move(moved, dayOffset: -1, minutes: 90)
        XCTAssertEqual(model.drag?.refused, true)
        model.drop()
        XCTAssertEqual(try slots(today).map(\.title), ["Marcher"])
        XCTAssertEqual(model.done?.text, "Il y a déjà Marcher. Rien n’a bougé.")
        model.move(moved, dayOffset: 0, minutes: 60); model.cancelDrag(); model.move(moved, dayOffset: 0, minutes: 75)
        XCTAssertNil(model.drag, "after Échap the rest of the gesture does nothing")
        model.drop()
        XCTAssertEqual(try slots(tomorrow).map(\.startMinute), [735])
    }

    func testTheAgendaIsReadOnlyAndNeverAsked() async throws {
        backend.events = [.init(id: "e", start: at(14), end: at(15), allDay: false, availability: EKEventAvailability.busy.rawValue,
                                title: "Atelier", calendarName: "Travail", attendeeCount: 0)]
        let model = await page()
        let event = try XCTUnwrap(model.days?.first?.blocks.first)
        XCTAssertEqual(event.kind, .agenda)
        XCTAssertFalse(model.canMove(event))
        model.modify(event); XCTAssertNil(model.draft)
        model.remove(event); XCTAssertNil(model.done)
        XCTAssertEqual(backend.requests, [], "the page asks nothing to macOS")
        let without = await page(agenda: false)
        XCTAssertEqual(without.agenda, .notLinked)
        XCTAssertEqual(without.days?.first?.blocks, [])
        backend.setPermissions(events: .permissionDenied, reminders: .permissionDenied)
        let refused = await page()
        XCTAssertEqual(refused.agenda, .denied)
        // One title of an event never reaches the plan files.
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for file in files { if let text = try? String(contentsOf: file, encoding: .utf8) { XCTAssertFalse(text.contains("Atelier"), file.lastPathComponent) } }
    }

    func testAnUnreadablePlanIsSaidAndNeverWrittenOver() async throws {
        _ = try writer.add(fields("Lire", 720, 780), day: tomorrow)
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let file = try XCTUnwrap(files.first { $0.lastPathComponent.contains(tomorrow) && $0.pathExtension == "json" })
        let broken = Data("{".utf8)
        try broken.write(to: file)
        let model = await page()
        XCTAssertEqual(model.unreadableDays.map(\.key), [tomorrow])
        XCTAssertFalse(model.isEmpty)
        model.draft = CalendarDraft(title: "Courir", date: day(1), start: 900, end: 960)
        await model.save()
        XCTAssertEqual(model.refusal?.text, "Le plan de ce jour ne se lit pas : rien n’y est écrit.")
        XCTAssertEqual(try Data(contentsOf: file), broken)
    }

    func testFindingAnHourForWhatWaits() async throws {
        try focus.addPlanItem(title: "Rapport", day: today, estimateMinutes: 45)
        backend.events = [.init(id: "e", start: at(9), end: at(12), allDay: false, availability: EKEventAvailability.busy.rawValue,
                                title: "Atelier", calendarName: "Travail", attendeeCount: 0)]
        let model = await page()
        XCTAssertEqual(model.waiting.map(\.title), ["Rapport"])
        await model.find(model.waiting[0])
        XCTAssertEqual(try slots(today).map { [$0.startMinute, $0.endMinute] }, [[720, 765]])
        XCTAssertEqual(model.waiting, [])
        model.undo()
        XCTAssertEqual(model.waiting.map(\.title), ["Rapport"])
    }

    /// D12: the days before are there, to be read only.
    func testThePastShowsAndIsNeverChanged() async throws {
        let real = now
        now = at(8, 0, day: -3)
        let old = FocusCalendar.dayKey(now, calendar: calendar)
        _ = try ConcentrationController(store: FocusStore(directory: root.appendingPathComponent("Focus")), clock: { [unowned self] in now }, calendar: calendar)
        focus = nil
        focus = try ConcentrationController(store: FocusStore(directory: root.appendingPathComponent("Focus")), clock: { [unowned self] in now }, calendar: calendar)
        _ = try writer.add(fields("Dentiste", 600, 660), day: old)
        now = real
        let model = await page()
        model.step(-1); await model.load()
        XCTAssertEqual(model.days?.map(\.key).last, "2026-10-22")
        XCTAssertFalse(model.isAtStart)
        let past = try XCTUnwrap(model.days?.first { $0.key == old }), block = try XCTUnwrap(past.blocks.first)
        XCTAssertEqual(block.title, "Dentiste")
        XCTAssertFalse(model.canMove(block)); XCTAssertFalse(model.canBegin(block)); XCTAssertFalse(model.canFinish(block))
        model.add(on: past, at: 840); XCTAssertNil(model.draft)
        model.sketch(on: past, from: 840, to: 900); XCTAssertNil(model.sketch)
        model.show(.month); model.step(-1); await model.load()
        XCTAssertEqual(model.start, calendar.date(from: DateComponents(year: 2_026, month: 9, day: 1)))
        model.showToday(); XCTAssertTrue(model.isAtStart)
    }

    /// D4: Otto keeps his place after the first block.
    func testTheWelcomeStaysAfterTheFirstBlock() async throws {
        let model = await page()
        XCTAssertTrue(model.opensEmpty)
        model.draft = CalendarDraft(title: "Lire", date: day(1), start: 600, end: 660)
        await model.save(); await model.load()
        XCTAssertFalse(model.isEmpty); XCTAssertTrue(model.opensEmpty)
        model.step(1); await model.load(); model.step(-1); await model.load()
        XCTAssertFalse(model.opensEmpty)
    }

    /// D1: over the limit nothing is cut, and nothing is written.
    func testALongNameIsSaidAndNeverCut() async throws {
        let model = await page(), name = String(repeating: "a", count: 130), tooLong = String(repeating: "b", count: 152)
        model.draft = CalendarDraft(title: tooLong, date: day(1), start: 600, end: 660)
        XCTAssertEqual(model.draft?.nameOver, 12)
        await model.save()
        XCTAssertEqual(model.draft?.title, tooLong); XCTAssertEqual(try slots(tomorrow), [])
        XCTAssertEqual(model.refusal, .engine(GoalText.tooLong(12)))
        model.draft?.title = name
        await model.save()
        XCTAssertEqual(try slots(tomorrow).map(\.title), [name])
    }

    /// D3: « 10 min avant » is kept, moves with the block, and an older file reads as before.
    func testTheReminderIsKeptWithItsMinutes() async throws {
        let model = await page()
        var draft = CalendarDraft(title: "Train", date: day(1), start: 600, end: 660)
        XCTAssertEqual(CalendarReminder.of(draft, guided: false), .none); XCTAssertEqual(CalendarReminder.of(draft, guided: true), .onTime)
        CalendarReminder.before.set(&draft)
        XCTAssertEqual(CalendarReminder.of(draft, guided: false), .before)
        model.draft = draft
        await model.save()
        let block = try XCTUnwrap(model.days?[1].blocks.first)
        XCTAssertEqual(block.slot?.reminderMinute, 590)
        model.move(block, dayOffset: 0, minutes: 60); model.drop()
        XCTAssertEqual(try slots(tomorrow).map(\.reminderMinute), [650])
        let text = try XCTUnwrap(String(data: JSONEncoder().encode(slots(tomorrow)[0]), encoding: .utf8))
        func read(_ value: String) throws -> FocusAgendaSlot { try JSONDecoder().decode(FocusAgendaSlot.self, from: Data(value.utf8)) }
        XCTAssertEqual(try read(text).reminderLead, 10)
        XCTAssertNil(try read(text.replacingOccurrences(of: "\"reminderLead\":10", with: "\"reminderLead\":9000")).reminderLead)
        XCTAssertNil(try read(text.replacingOccurrences(of: "\"reminderLead\":10", with: "\"autre\":1")).reminderLead)
    }

    /// Not tried by the walk of the 2nd: « Annuler » after a drag.
    func testUndoPutsADraggedBlockBack() async throws {
        _ = try writer.add(fields("Lire", 720, 780), day: today)
        let model = await page(), block = try XCTUnwrap(model.days?.first?.blocks.first)
        model.move(block, dayOffset: 1, minutes: 60); model.drop(); await model.load()
        XCTAssertEqual(try slots(tomorrow).map(\.startMinute), [780]); XCTAssertEqual(model.done?.undoes, true)
        model.undo()
        XCTAssertEqual(try slots(today).map(\.startMinute), [720]); XCTAssertEqual(try slots(tomorrow), [])
        XCTAssertEqual(model.days?.first?.blocks.map(\.title), ["Lire"]); XCTAssertNil(model.done)
    }

    // MARK: « Ta journée »

    /// D11: « Commencer » for what runs now or starts in less than a quarter of an hour.
    func testStartIsOfferedOnlyWhenItIsTime() async throws {
        _ = try writer.add(fields("Bientôt", 595, 615), day: today) // 09:55, it is 09:41
        _ = try writer.add(fields("Plus tard", 840, 900), day: today)
        let model = await page(.day), blocks = try XCTUnwrap(model.today?.blocks)
        XCTAssertEqual(blocks.map(model.canBegin), [true, false])
        XCTAssertEqual(blocks.map(model.canFinish), [false, false])
        now = at(9, 39); model.tick()
        XCTAssertFalse(model.canBegin(blocks[0]))
    }
    func testAThingWithoutAnHourIsWrittenDoneReopenedAndRemoved() async throws {
        let model = await page(.day)
        XCTAssertFalse(model.addLoose("  ")); XCTAssertFalse(model.addLoose(String(repeating: "a", count: 141)))
        XCTAssertTrue(model.addLoose("Appeler la mairie")); XCTAssertTrue(model.addLoose("Ranger"))
        XCTAssertEqual(model.waiting.map(\.title), ["Appeler la mairie", "Ranger"])
        model.finish(model.waiting[0]); await model.load()
        XCTAssertEqual(model.finished.map(\.title), ["Appeler la mairie"]); XCTAssertEqual(model.waiting.map(\.title), ["Ranger"])
        model.reopen(try XCTUnwrap(model.finished.first))
        XCTAssertEqual(model.finished, []); XCTAssertEqual(model.waiting.count, 2)
        model.remove(try XCTUnwrap(model.waiting.first { $0.title == "Ranger" }))
        XCTAssertEqual(model.waiting.map(\.title), ["Appeler la mairie"]); XCTAssertEqual(model.done?.undoes, true)
        model.undo()
        XCTAssertEqual(Set(model.waiting.map(\.title)), ["Appeler la mairie", "Ranger"])
    }
    func testAnAgentGetsItsAnswer() async throws {
        var plan = focus.plan
        plan.processes = [FocusAgentProcess(title: "Essai", status: .waitingForYou, question: "A ou B ?")]
        try focus.applyDayPlan(plan, expectedRevision: plan.effectiveRevision)
        let model = await page(.day), agent = try XCTUnwrap(model.agents.first)
        XCTAssertFalse(model.answer(agent, " ")); XCTAssertTrue(model.answer(agent, "A"))
        XCTAssertEqual(try focus.plan(on: today).processes?.first?.answer, "A"); XCTAssertEqual(model.agents.first?.needsAnswer, false)
    }

    func testMidnightMovesThePageToTheNewDay() async throws {
        let model = await page()
        now = at(0, 1, day: 1)
        model.tick()
        XCTAssertEqual(model.now.key, tomorrow)
        XCTAssertEqual(model.start, day(0))
        XCTAssertTrue(model.isAtStart)
    }
}
#endif
