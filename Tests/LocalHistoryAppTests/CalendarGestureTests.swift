#if os(macOS)
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// T-portage R8b: the calendar with real clicks and keys where a test can send them, in a window nobody sees.
@MainActor final class CalendarGestureTests: XCTestCase {
    private var root: URL!
    private let now = Date(timeIntervalSince1970: 1_792_741_260) // Friday 2026-10-23, 09:41 in Paris
    private var focus: ConcentrationController!
    private var window: NSWindow!
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Paris")!; value.locale = Locale(identifier: "fr_FR"); value.firstWeekday = 2
        return value
    }
    private final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true }; override var canBecomeKey: Bool { true } }

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-gesture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let real = realpath(folder.path, nil)!
        defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real), isDirectory: true)
        focus = try ConcentrationController(store: FocusStore(directory: root.appendingPathComponent("Focus")), clock: { [now] in now }, calendar: calendar)
    }
    override func tearDown() async throws {
        window?.orderOut(nil); window = nil; focus = nil
        try? FileManager.default.removeItem(at: root)
    }
    private func page(_ span: CalendarSpan) async -> CalendarModel {
        let model = CalendarModel(controller: focus, directory: root.appendingPathComponent("Focus"), source: GoalongCalendarSource(backend: GoalongFakeCalendarBackend()),
                                  agendaEnabled: { false }, clock: { [now] in now }, calendar: calendar, span: span, defaults: nil)
        await model.load()
        return model
    }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))! }

    private struct Host: View {
        @ObservedObject var calendar: CalendarModel
        @FocusState private var focus: String?
        var body: some View {
            CalendarMonth(calendar: calendar, days: calendar.days ?? [], month: calendar.start, focus: $focus)
                .frame(width: 1_000, height: 640, alignment: .top)
        }
    }
    private func show<Content: View>(_ view: Content, _ size: CGSize) {
        window = KeyWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        wait(0.3)
    }
    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    /// `y` from the top of the window.
    private func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
        let point = CGPoint(x: x, y: window.contentView!.bounds.height - y)
        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return XCTFail("no event") }
        window.sendEvent(event); wait(0.03)
    }

    /// D5: two hours drawn are two hours in the editor, with the outline during the gesture. Events made by a test reach buttons and
    /// fields, never SwiftUI's own gestures (see `GoalongControlsInteractionTests`): this starts from where the pointer is in the day.
    func testADragOverTheFreePartOpensTheEditorWithItsLength() async throws {
        let model = await page(.day)
        model.step(1); await model.load()
        let next = try XCTUnwrap(model.days?.first), minute = { CalendarLayout.minute(at: $0, from: 7) }
        XCTAssertEqual(next.date, day(1))
        for y in [122, 160, 201] as [CGFloat] { model.sketch(on: next, from: minute(119), to: minute(y)) }
        XCTAssertEqual(model.sketch, .init(date: day(1), start: 600, end: 720)); XCTAssertNil(model.panel)
        model.endSketch()
        XCTAssertNil(model.sketch)
        XCTAssertEqual(model.draft.map { [$0.start, $0.end] }, [600, 720]); XCTAssertEqual(model.draft?.date, day(1)); XCTAssertEqual(model.panel, .editor)
    }
    func testAClickStillOffersAnHour() async throws {
        let model = await page(.day)
        model.step(1); await model.load()
        model.add(on: try XCTUnwrap(model.days?.first), at: CalendarLayout.half(at: 285, from: 7))
        XCTAssertEqual(model.draft.map { [$0.start, $0.end] }, [840, 900])
    }
    /// D13: the middle of a cell answers, not only its number.
    func testTheWholeCellOfTheMonthAnswers() async throws {
        let model = await page(.month)
        show(Host(calendar: model), CGSize(width: 1_000, height: 640))
        // Fifth week (26 October to 1 November), third column.
        mouse(.leftMouseDown, 362, 565); mouse(.leftMouseUp, 362, 565); wait(0.1)
        XCTAssertEqual(model.panel, .editor); XCTAssertEqual(model.draft?.date, day(5)); XCTAssertEqual(model.draft?.start, 540)
    }
    /// « Ta journée »: a real click on a moment opens its small window; three things are written one after the other.
    func testTheSheetOfTheDayAnswersClicksAndKeepsTheKeyboard() async throws {
        let writer = CalendarPlanWriter(controller: focus, timeZoneID: "Europe/Paris")
        _ = try writer.add(.init(title: "Lire", start: 840, end: 900), day: "2026-10-23")
        let model = await page(.day), size = CalendarTodaySheet.size
        show(CalendarTodaySheet(calendar: model, onJournal: { _ in }, onSettings: {}, onClose: {}), size)
        // The line of now, then the only moment: under the title (22 + 26 + 2 + 17 + 12).
        mouse(.leftMouseDown, 300, 114); mouse(.leftMouseUp, 300, 114); wait(0.1)
        XCTAssertEqual(model.panel, model.today?.blocks.first.map { .detail($0.id) })
        model.close(); wait(0.1)
        mouse(.leftMouseDown, 150, size.height - 72); mouse(.leftMouseUp, 150, size.height - 72); wait(0.1)
        for text in ["a\r", "b\r"] {
            for character in text.map(String.init) {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, characters: character, charactersIgnoringModifiers: character,
                                                   isARepeat: false, keyCode: character == "\r" ? 36 : 0) else { return XCTFail("no event") }
                window.sendEvent(event); wait(0.1)
            }
        }
        XCTAssertEqual(model.waiting.map(\.title), ["a", "b"])
    }
    /// One moment from 09:15 to 10:30, with an action or not; then a real click on its button, at 09:41.
    private func begin(action: Bool, hold: FocusHold?) async throws -> FocusAgendaSlot.State? {
        let item = FocusPlanItem(title: "Écrire le guide", estimateMinutes: 45), old = try focus.plan(on: "2026-10-23")
        var plan = old
        plan.items = action ? [item] : []
        plan.agenda = FocusAgenda(timeZoneID: "Europe/Paris")
        plan.agenda?.slots = [FocusAgendaSlot(itemID: action ? item.id : nil, title: item.title, startMinute: 555, endMinute: 630, fixed: true)]
        try focus.applyDayPlan(plan, expectedRevision: old.effectiveRevision)
        let model = await page(.day)
        XCTAssertEqual(model.today?.blocks.map(model.canBegin), [true])
        show(CalendarTodaySheet(calendar: model, onJournal: { _ in }, onSettings: {}, onClose: {}).environment(\.focusHold, hold), CalendarTodaySheet.size)
        // Under the title (79), a row of 44; its button ends 24 from the right.
        mouse(.leftMouseDown, 520, 101); mouse(.leftMouseUp, 520, 101); wait(0.1)
        XCTAssertNil(model.panel, "the button, not the row")
        return try focus.plan(on: "2026-10-23").agenda?.slots.first?.state
    }
    /// R13: while the recording is suspended no session starts; a break still does.
    func testASuspendedRecordingHoldsTheSession() async throws {
        let state = try await begin(action: true, hold: FocusHold(way: .paused))
        XCTAssertEqual(state, .planned); XCTAssertNil(focus.currentSession)
    }
    func testASuspendedRecordingHoldsNoBreak() async throws {
        let state = try await begin(action: false, hold: FocusHold(way: .paused))
        XCTAssertEqual(state, .active); XCTAssertNil(focus.currentSession)
    }
    func testWithoutAHoldTheSessionStarts() async throws {
        _ = try await begin(action: true, hold: nil)
        XCTAssertEqual(focus.currentSession?.intent, "Écrire le guide")
    }
    /// D2: the red line goes with the first letter.
    func testTypingANameTakesTheRefusalAway() async throws {
        let model = await page(.week)
        await model.addAtFirstFree(); await model.save()
        XCTAssertEqual(model.refusal, .noName)
        show(CalendarEditor(calendar: model).padding(18).frame(width: 320, height: 300, alignment: .top), CGSize(width: 320, height: 300))
        mouse(.leftMouseDown, 120, 39); mouse(.leftMouseUp, 120, 39); wait(0.1)
        for character in ["L", "i", "r", "e"] {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: character, charactersIgnoringModifiers: character,
                                               isARepeat: false, keyCode: 0) else { return XCTFail("no event") }
            window.sendEvent(event); wait(0.03)
        }
        XCTAssertEqual(model.draft?.title, "Lire"); XCTAssertNil(model.refusal)
    }
    /// D26: « Annuler » of the one line of every page.
    func testUndoAnswersARealClick() {
        var undone = 0
        let bar = NSHostingView(rootView: PageDoneBar(text: "« Lire » : supprimé.") { undone += 1 }), size = bar.fittingSize
        show(PageDoneBar(text: "« Lire » : supprimé.") { undone += 1 }, size)
        mouse(.leftMouseDown, size.width - 60, 21); mouse(.leftMouseUp, size.width - 60, 21); wait(0.1)
        XCTAssertEqual(undone, 1)
    }
}
#endif
