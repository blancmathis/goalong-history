#if os(macOS)
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// T-portage R8b: the calendar with real mouse and keyboard events, in a window nobody sees.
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
            VStack(spacing: 0) {
                if calendar.span == .month { CalendarMonth(calendar: calendar, days: calendar.days ?? [], month: calendar.start, focus: $focus) }
                else { CalendarWeek(calendar: calendar, days: calendar.days ?? [], focus: $focus, onDay: { _ in }) }
                Spacer(minLength: 0)
            }
            .frame(width: 1_000, height: 800, alignment: .top)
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
    private func drag(_ x: CGFloat, _ from: CGFloat, _ to: CGFloat) {
        mouse(.leftMouseDown, x, from)
        for step in 1...6 { mouse(.leftMouseDragged, x, from + (to - from) * CGFloat(step) / 6) }
    }
    /// One day, no name above it: the hours start 27 pt under the top, 40 pt each, from 7 h.
    private func y(_ hour: CGFloat) -> CGFloat { 27 + (hour - 7) * 40 }

    /// D5: two hours drawn are two hours in the editor, with the outline during the gesture.
    func testADragOverTheFreePartOpensTheEditorWithItsLength() async throws {
        let model = await page(.day)
        model.step(1); await model.load()
        show(Host(calendar: model), CGSize(width: 1_000, height: 800))
        drag(400, y(10), y(12))
        XCTAssertEqual(model.sketch, .init(date: day(1), start: 600, end: 720))
        mouse(.leftMouseUp, 400, y(12)); wait(0.1)
        XCTAssertNil(model.sketch)
        XCTAssertEqual(model.draft.map { [$0.start, $0.end] }, [600, 720]); XCTAssertEqual(model.draft?.date, day(1)); XCTAssertEqual(model.panel, .editor)
    }
    func testAClickStillOffersAnHour() async throws {
        let model = await page(.day)
        model.step(1); await model.load()
        show(Host(calendar: model), CGSize(width: 1_000, height: 800))
        mouse(.leftMouseDown, 400, y(14) + 5); mouse(.leftMouseUp, 400, y(14) + 5); wait(0.1)
        XCTAssertEqual(model.draft.map { [$0.start, $0.end] }, [840, 900])
    }
    /// D13: the middle of a cell answers, not only its number.
    func testTheWholeCellOfTheMonthAnswers() async throws {
        let model = await page(.month)
        show(Host(calendar: model), CGSize(width: 1_000, height: 800))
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
