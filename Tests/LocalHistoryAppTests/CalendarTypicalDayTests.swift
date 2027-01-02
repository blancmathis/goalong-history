#if os(macOS)
import EventKit
import XCTest
@testable import LocalHistoryApp

/// T-portage F1: « Calendrier » shows what happens once. The plans live in a folder of the test.
@MainActor final class CalendarTypicalDayTests: XCTestCase {
    private var root: URL!
    private var now = Date(timeIntervalSince1970: 1_792_741_260) // Friday 2026-10-23, 09:41 in Paris
    private var focus: ConcentrationController!
    private let backend = GoalongFakeCalendarBackend()
    private let today = "2026-10-23", tomorrow = "2026-10-24"
    private let work = FocusAgendaSlot(title: "Travail", startMinute: 540, endMinute: 720, fixed: true)
    private let lunch = FocusAgendaSlot(title: "Déjeuner", startMinute: 720, endMinute: 780, fixed: true)
    private let reading = FocusAgendaSlot(title: "Lecture", startMinute: 1_260, endMinute: 1_305)
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Paris")!; value.locale = Locale(identifier: "fr_FR"); value.firstWeekday = 2
        return value
    }

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("typical-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // `FocusStore` refuses a symlink anywhere in its path.
        let real = realpath(folder.path, nil)!
        defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real), isDirectory: true)
        focus = try ConcentrationController(store: FocusStore(directory: root.appendingPathComponent("Focus")), clock: { [unowned self] in now }, calendar: calendar)
        try focus.updateAgendaTemplate(FocusAgenda(timeZoneID: "Europe/Paris", slots: [work, lunch, reading]))
    }
    override func tearDown() async throws { focus = nil; try? FileManager.default.removeItem(at: root) }

    private func page(_ span: CalendarSpan = .week, defaults: UserDefaults? = nil) async -> CalendarModel {
        let model = CalendarModel(controller: focus, directory: root.appendingPathComponent("Focus"), source: GoalongCalendarSource(backend: backend),
                                  agendaEnabled: { true }, clock: { [unowned self] in now }, calendar: calendar, span: span, defaults: defaults)
        await model.load()
        return model
    }
    private var writer: CalendarPlanWriter { CalendarPlanWriter(controller: focus, timeZoneID: "Europe/Paris") }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))! }
    private func hours(_ day: String) throws -> [String: [Int]] {
        Dictionary(uniqueKeysWithValues: (try focus.plan(on: day).agenda?.slots ?? []).map { ($0.title, [$0.startMinute, $0.endMinute]) })
    }
    private func fields(_ title: String, _ start: Int, _ end: Int) -> CalendarPlanWriter.Fields { .init(title: title, start: start, end: end) }
    private func slot(_ title: String, _ day: String) throws -> FocusAgendaSlot { try XCTUnwrap(focus.plan(on: day).agenda?.slots.first { $0.title == title }) }
    private func event(_ title: String, _ offset: Int, _ start: Int = 9, _ end: Int = 10, allDay: Bool = false, in name: String = "Travail") -> GoalongRawCalendarEvent {
        .init(id: "\(title)|\(name)|\(start)", start: allDay ? day(offset) : calendar.date(bySettingHour: start, minute: 0, second: 0, of: day(offset))!,
              end: allDay ? day(offset + 1) : calendar.date(bySettingHour: end, minute: 0, second: 0, of: day(offset))!, allDay: allDay,
              availability: EKEventAvailability.busy.rawValue, title: title, calendarName: name, attendeeCount: 0)
    }
    private func titles(_ model: CalendarModel) -> [[String]] { model.days?.map { $0.blocks.map(\.title) } ?? [] }

    // MARK: Hidden, shown

    func testTheRepeatedDayIsHiddenInTheThreeViewsUntilTheSwitchIsOn() async throws {
        _ = try writer.add(fields("Dentiste", 960, 1_020), day: tomorrow)
        for span in CalendarSpan.allCases {
            let model = await page(span)
            XCTAssertTrue(model.hasTypical)
            XCTAssertEqual(Set(titles(model).flatMap { $0 }), span == .day ? [] : ["Dentiste"], span.title)
            model.showTypical(true)
            // The month also shows its past days: nothing is repeated there.
            let ahead = model.days?.filter { $0.key >= today }.map { $0.blocks.map(\.title) } ?? []
            XCTAssertFalse(ahead.isEmpty, span.title)
            XCTAssertTrue(ahead.allSatisfy { Set($0).isSuperset(of: ["Travail", "Déjeuner", "Lecture"]) }, span.title)
            model.showTypical(false)
            XCTAssertEqual(Set(titles(model).flatMap { $0 }), span == .day ? [] : ["Dentiste"], span.title)
        }
    }

    func testTheSwitchIsOffAtFirstAndKept() async throws {
        let name = "goalong-calendar-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = await page(defaults: defaults)
        XCTAssertFalse(first.showsTypical)
        first.showTypical(true)
        let second = await page(defaults: defaults)
        XCTAssertTrue(second.showsTypical)
        second.showTypical(false)
        XCTAssertFalse(defaults.bool(forKey: CalendarTypicalDay.key))
    }

    func testLookingWritesNothing() async throws {
        let before = focus.settings
        for span in CalendarSpan.allCases { let model = await page(span); model.showTypical(true); model.showTypical(false) }
        XCTAssertEqual(focus.settings, before)
        XCTAssertNil(try FocusStore(directory: root.appendingPathComponent("Focus")).plan(tomorrow))
    }

    func testASlotMovedOrRenamedForOneDayIsShown() async throws {
        _ = try writer.update(lunch.id, on: tomorrow, to: tomorrow, fields: fields("Déjeuner", 780, 840))
        _ = try writer.update(work.id, on: "2026-10-25", to: "2026-10-25", fields: fields("Travail au calme", 540, 720))
        let model = await page()
        XCTAssertEqual(titles(model), [[], ["Déjeuner"], ["Travail au calme"], [], [], [], []])
        XCTAssertEqual(model.days?[1].blocks.first?.kind, .own, "it can be moved again")
    }

    /// The slots pushed later today by the automatic adjustment were moved by nobody.
    func testASlotPushedByTheAutomaticAdjustmentStaysHidden() {
        var agenda = FocusAgenda(timeZoneID: "Europe/Paris", slots: [reading])
        agenda.slots[0].startMinute += 20; agenda.slots[0].endMinute += 20
        XCTAssertTrue(CalendarTypicalDay.isTypical(agenda.slots[0], in: agenda, template: [reading], hasBegun: true))
        XCTAssertFalse(CalendarTypicalDay.isTypical(agenda.slots[0], in: agenda, template: [reading], hasBegun: false), "on another day, a person did it")
        agenda.slots[0].fixed = true
        XCTAssertFalse(CalendarTypicalDay.isTypical(agenda.slots[0], in: agenda, template: [reading], hasBegun: true), "« Calendrier » fixes what a person moves")
    }

    func testASlotToPlaceAgainWaitsOnlyWithTheSwitch() async throws {
        var plan = try focus.plan(on: today)
        let index = try XCTUnwrap(plan.agenda?.slots.firstIndex { $0.id == reading.id })
        plan.agenda?.slots[index].state = .unscheduled
        plan.items = [FocusPlanItem(title: "Rapport", estimateMinutes: 60)]
        try focus.applyDayPlan(plan, expectedRevision: plan.effectiveRevision)
        let model = await page()
        XCTAssertEqual(model.waiting.map(\.title), ["Rapport"])
        model.showTypical(true)
        XCTAssertEqual(model.waiting.map(\.title), ["Rapport", "Lecture"])
    }

    func testTheEmptyPageSaysTheTruth() async throws {
        let model = await page()
        XCTAssertTrue(model.isEmpty); XCTAssertTrue(model.hasTypical); XCTAssertEqual(model.days?[1].hidden, 3)
        model.showTypical(true)
        XCTAssertTrue(model.isEmpty, "nothing more is planned")
        _ = try writer.add(fields("Dentiste", 960, 1_020), day: tomorrow)
        await model.load()
        XCTAssertFalse(model.isEmpty)
        try focus.updateAgendaTemplate(nil)
        let bare = await page()
        XCTAssertFalse(bare.hasTypical, "no switch when there is nothing to show")
    }

    // MARK: Making room

    func testABlockOverHiddenSlotsIsAcceptedAndUndoGivesEverythingBack() async throws {
        let model = await page(), before = try hours(tomorrow)
        model.draft = CalendarDraft(title: "Dentiste", date: day(1), start: 660, end: 780)
        await model.save()
        XCTAssertNil(model.refusal)
        XCTAssertEqual(try hours(tomorrow), ["Travail": [540, 660], "Dentiste": [660, 780], "Lecture": [1_260, 1_305]], "one shortened, one gone")
        XCTAssertEqual(titles(model)[1], ["Dentiste"], "what made room stays hidden")
        XCTAssertEqual(model.done?.text, "« Dentiste » : sam. 24 oct. à 11:00. Ta journée type s’adapte ce jour-là.")
        XCTAssertEqual(focus.settings.agendaTemplate?.slots, [work, lunch, reading], "the repeated day itself never changes")
        XCTAssertEqual(try hours("2026-10-25"), before, "nor another day")
        model.undo()
        XCTAssertEqual(try hours(tomorrow), before)
        XCTAssertEqual(titles(model)[1], [])
    }

    func testTheLongerSideStays() throws {
        _ = try writer.add(fields("Appel", 570, 600), day: tomorrow)
        XCTAssertEqual(try hours(tomorrow)["Travail"], [600, 720])
        _ = try writer.add(fields("Point", 660, 690), day: tomorrow)
        XCTAssertEqual(try hours(tomorrow)["Travail"], [600, 660])
    }

    func testABlockDraggedAcrossTheDayLeavesNoHoleBehind() async throws {
        let before = try hours(tomorrow)
        _ = try writer.add(fields("Dentiste", 960, 1_020), day: tomorrow)
        let model = await page()
        for minutes in [-240, 60] {
            let block = try XCTUnwrap(model.days?[1].blocks.first { $0.title == "Dentiste" })
            model.move(block, dayOffset: 0, minutes: minutes)
            XCTAssertEqual(model.drag?.refused, false)
            model.drop()
        }
        XCTAssertEqual(try hours(tomorrow)["Dentiste"], [780, 840])
        XCTAssertEqual(try hours(tomorrow)["Déjeuner"], before["Déjeuner"], "it was gone for a moment only")
        model.remove(try XCTUnwrap(model.days?[1].blocks.first))
        XCTAssertEqual(try hours(tomorrow), before)
    }

    func testASlotTakesItsTimeBackOnlyAsFarAsTheOthersAllow() throws {
        _ = try writer.add(fields("Appel", 540, 600), day: tomorrow)
        _ = try writer.add(fields("Point", 660, 720), day: tomorrow)
        XCTAssertEqual(try hours(tomorrow)["Travail"], [600, 660])
        _ = try writer.remove(slot("Point", tomorrow).id, on: tomorrow)
        XCTAssertEqual(try hours(tomorrow)["Travail"], [600, 720])
    }

    func testRenamingABlockMovesNothingElse() throws {
        _ = try writer.add(fields("Dentiste", 660, 780), day: tomorrow)
        let before = try hours(tomorrow)
        let change = try writer.update(slot("Dentiste", tomorrow).id, on: tomorrow, to: tomorrow, fields: fields("Docteur", 660, 780))
        XCTAssertFalse(change.madeRoom)
        XCTAssertEqual(try hours(tomorrow)["Travail"], before["Travail"])
    }

    func testTheSlotUnderWayAndARealBlockKeepTheirRefusal() async throws {
        try focus.startAgendaSlot(work.id)
        _ = try writer.add(fields("Dentiste", 960, 1_020), day: tomorrow)
        let model = await page()
        XCTAssertEqual(titles(model)[0], ["Travail"], "under way, it is shown: the refusal names something one can see")
        model.draft = CalendarDraft(title: "Appel", date: day(0), start: 660, end: 690)
        await model.save()
        XCTAssertEqual(model.refusal?.text, "Il y a déjà Travail, 09:00–12:00.")
        XCTAssertThrowsError(try writer.add(fields("Appel", 660, 690), day: today)) { XCTAssertEqual($0 as? CalendarPlanWriter.Failure, .running) }
        model.draft = CalendarDraft(title: "Appel", date: day(1), start: 990, end: 1_050)
        await model.save()
        XCTAssertEqual(model.refusal?.text, "Il y a déjà Dentiste, 16:00–17:00.")
        XCTAssertNil(try hours(tomorrow)["Appel"])
    }

    // MARK: The repeated day

    func testSavingTheWholePlanDoesNotMakeABlockRepeat() throws {
        _ = try writer.add(fields("Dentiste", 660, 780), day: tomorrow)
        let opened = try XCTUnwrap(focus.plan(on: tomorrow).agenda), template = try XCTUnwrap(focus.settings.agendaTemplate)
        XCTAssertEqual(CalendarTypicalDay.repeated(opened, opened: opened, template: template).slots, template.slots)
        var edited = opened
        let index = try XCTUnwrap(edited.slots.firstIndex { $0.id == reading.id })
        edited.slots[index].endMinute = 1_320
        edited.slots.append(FocusAgendaSlot(title: "Marche", startMinute: 450, endMinute: 480))
        let next = CalendarTypicalDay.repeated(edited, opened: opened, template: template)
        XCTAssertTrue(next.validTemplate)
        XCTAssertEqual(next.slots.map(\.title), ["Marche", "Travail", "Déjeuner", "Lecture"], "what was changed in the sheet repeats, as before")
        XCTAssertEqual(next.slots.last?.endMinute, 1_320)
        edited.slots.removeAll { $0.id == reading.id }
        XCTAssertFalse(CalendarTypicalDay.repeated(edited, opened: opened, template: template).slots.contains { $0.id == reading.id })
        XCTAssertEqual(CalendarTypicalDay.repeated(edited, opened: nil, template: nil), edited.repeatableTemplate)
    }

    // MARK: Taken out on purpose (T-portage K1)

    func testASlotTakenOutStaysOutOfThatDayOnly() throws {
        let out = try writer.remove(lunch.id, on: tomorrow)
        let dentist = try writer.add(fields("Dentiste", 660, 780), day: tomorrow)
        _ = try writer.remove(slot("Dentiste", tomorrow).id, on: tomorrow)
        XCTAssertEqual(try hours(tomorrow), ["Travail": [540, 720], "Lecture": [1_260, 1_305]], "the block gave the work back, not the lunch")
        XCTAssertThrowsError(try writer.undo(dentist))
        XCTAssertEqual(focus.settings.agendaTemplate?.slots, [work, lunch, reading])
        _ = try writer.add(fields("Dentiste", 660, 780), day: "2026-10-25")
        _ = try writer.remove(slot("Dentiste", "2026-10-25").id, on: "2026-10-25")
        XCTAssertEqual(try hours("2026-10-25")["Déjeuner"], [720, 780], "another day keeps it")
        XCTAssertThrowsError(try writer.undo(out))
        // Taken back at once, it is as before: a block gives it its time back.
        let day = "2026-10-26"
        try writer.undo(writer.remove(lunch.id, on: day))
        _ = try writer.add(fields("Dentiste", 720, 780), day: day); XCTAssertNil(try hours(day)["Déjeuner"])
        _ = try writer.remove(slot("Dentiste", day).id, on: day); XCTAssertEqual(try hours(day)["Déjeuner"], [720, 780])
    }

    func testASlotMovedToAnotherDayDoesNotComeBackBehindItAndCanBePutBack() throws {
        _ = try writer.update(lunch.id, on: tomorrow, to: "2026-10-25", fields: fields("Déjeuner", 960, 1_020))
        _ = try writer.add(fields("Dentiste", 720, 780), day: tomorrow)
        _ = try writer.remove(slot("Dentiste", tomorrow).id, on: tomorrow)
        XCTAssertNil(try hours(tomorrow)["Déjeuner"])
        var plan = try focus.plan(on: tomorrow), agenda = try XCTUnwrap(plan.agenda)
        XCTAssertEqual(agenda.removed, [lunch.id])
        XCTAssertNil(agenda.repeatableTemplate.removed); XCTAssertNil(CalendarTypicalDay.repeated(agenda, opened: agenda, template: focus.settings.agendaTemplate).removed)
        // « Tout le plan du jour » puts it back by hand: it is a slot like the others again.
        agenda.slots.append(lunch); plan.agenda = agenda
        try focus.applyDayPlan(plan, expectedRevision: plan.effectiveRevision)
        _ = try writer.update(lunch.id, on: tomorrow, to: tomorrow, fields: fields("Déjeuner", 780, 840))
        XCTAssertNil(try focus.plan(on: tomorrow).agenda?.removed)
    }

    func testAnOldPlanReadsTheSameAndAnAgentKeepsWhatWasTakenOut() throws {
        let old = try FocusJSON.encode(FocusAgenda(timeZoneID: "Europe/Paris", slots: [work]))
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("removed"), "nothing new is written for a day where nothing was taken out")
        XCTAssertEqual(try FocusJSON.encode(FocusJSON.decode(FocusAgenda.self, from: old)), old)

        _ = try writer.remove(lunch.id, on: tomorrow)
        let kept = try XCTUnwrap(focus.plan(on: tomorrow).agenda)
        for (id, sent) in [("same", kept), ("silent", { var value = kept; value.removed = nil; return value }())] {
            let agenda = try JSONSerialization.jsonObject(with: FocusJSON.encode(sent)), body = try JSONSerialization.data(withJSONObject: ["agenda": agenda])
            let next = try focus.patchPlan(day: tomorrow, expectedRevision: focus.plan(on: tomorrow).effectiveRevision, requestID: id, body: body)
            XCTAssertEqual(next.agenda?.removed, [lunch.id], id)
        }
        // The last shift taken back does not bring it back either.
        var plan = try focus.plan(on: tomorrow); plan.previousAgenda = FocusAgenda(timeZoneID: "Europe/Paris", slots: [work, lunch, reading])
        try focus.applyDayPlan(plan, expectedRevision: plan.effectiveRevision)
        let undone = try focus.undoPlan(on: tomorrow, expectedRevision: focus.plan(on: tomorrow).effectiveRevision, requestID: "undo")
        XCTAssertEqual(undone.agenda?.slots.map(\.title), ["Travail", "Lecture"]); XCTAssertEqual(undone.agenda?.removed, [lunch.id])
    }

    // MARK: macOS

    func testAnEventOfFiveDaysAWeekIsHiddenInEveryViewAndTakesNoTime() async throws {
        try focus.updateAgendaTemplate(nil)
        let monday = 3 // Monday the 26th
        backend.events = (0..<5).map { event("Point", monday + $0) } + (0..<5).map { event("Point", monday - 7 + $0) }
            + (0..<3).map { event("Salon", monday + $0, 14, 18) } + (0..<3).map { event("Sport", monday + $0 * 7, 19, 20) }
            + (0..<5).map { event("Réunion", monday + $0, 10 + $0, 11 + $0) }
        for span in CalendarSpan.allCases {
            let model = await page(span)
            XCTAssertFalse(titles(model).flatMap { $0 }.contains("Point"), span.title)
            XCTAssertTrue(model.hasTypical)
        }
        let model = await page()
        XCTAssertEqual(titles(model)[3], ["Réunion", "Salon", "Sport"], "three days, once a week, or five other hours: shown")
        model.draft = CalendarDraft(title: "Lire", date: day(monday), start: 540, end: 600)
        await model.save()
        XCTAssertNil(model.refusal)
        model.showTypical(true)
        XCTAssertEqual(Set(titles(model)[3]), ["Lire", "Point", "Réunion", "Salon", "Sport"])
    }

    func testAWeekWithADayOffStaysARepeatedEvent() {
        let days = [3, 4, 5, 6, 7, 10, 11, 13, 14, 17, 18, 19, 20, 21].map { offset -> GoalongCalendarEvent in
            let raw = event("Point", offset)
            return .init(id: "p", start: raw.start, end: raw.end, allDay: false, availability: raw.availability, title: "Point", calendarName: "Travail", attendeeCount: 0)
        }
        XCTAssertEqual(CalendarTypicalDay.daily(days, calendar: calendar).count, 14)
        XCTAssertEqual(CalendarTypicalDay.daily(Array(days.prefix(4)), calendar: calendar), [])
    }

    func testTheSameHolidayOfTwoCalendarsIsShownOnce() async throws {
        backend.events = [event("Jour de l'An", 1, allDay: true, in: "Jours fériés"), event("jour de l’an ", 1, allDay: true, in: "Fêtes"),
                          event("Anniversaire de Léo", 1, allDay: true), event("Jour de l'An", 2, allDay: true)]
        let model = await page()
        XCTAssertEqual(model.days?.map(\.anytime.count), [0, 2, 1, 0, 0, 0, 0])
    }
}
#endif
