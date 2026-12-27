#if os(macOS)
import Darwin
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
