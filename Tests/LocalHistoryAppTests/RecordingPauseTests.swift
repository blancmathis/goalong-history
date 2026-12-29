#if os(macOS)
import LocalHistoryCore
import XCTest
@testable import LocalHistoryApp

/// S2: the pause of the recording ends by itself, unless it was asked without an end.
final class RecordingPauseTests: XCTestCase {
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }
    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        paris.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    private func defaults() -> UserDefaults {
        let name = "goalong-recording-pause-\(UUID().uuidString)", value = UserDefaults(suiteName: name)!
        addTeardownBlock { value.removePersistentDomain(forName: name) }
        return value
    }
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("goalong-recording-pause-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testTheEndOfEachLength() {
        let afternoon = at(12, 28, 14, 32)
        func end(_ length: RecordingPauseLength, _ now: Date) -> Date? { length.end(from: now, calendar: paris) }
        XCTAssertEqual(end(.hour, afternoon), at(12, 28, 15, 32))
        XCTAssertEqual(end(.evening, afternoon), at(12, 28, 18))
        XCTAssertEqual(end(.morning, afternoon), at(12, 29, 7))
        XCTAssertNil(end(.open, afternoon))
        XCTAssertEqual(RecordingPauseLength.choices(now: afternoon, calendar: paris), [.hour, .evening, .morning, .open])
        XCTAssertEqual(RecordingPauseLength.choices(now: at(12, 28, 18), calendar: paris), [.hour, .morning, .open])
    }

    func testAroundMidnightAndTheNight() {
        XCTAssertEqual(RecordingPauseLength.hour.end(from: at(12, 28, 23, 30), calendar: paris), at(12, 29, 0, 30))
        XCTAssertEqual(RecordingPauseLength.morning.end(from: at(12, 31, 23, 59), calendar: paris), paris.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 7)))
        XCTAssertEqual(RecordingPauseLength.morning.end(from: at(12, 29, 0, 30), calendar: paris), at(12, 29, 7), "the night is not over")
        XCTAssertEqual(RecordingPauseLength.morning.title(now: at(12, 29, 0, 30), calendar: paris), "Jusqu’à ce matin")
        XCTAssertEqual(RecordingPauseLength.morning.end(from: at(12, 29, 6, 30), calendar: paris), at(12, 30, 7))
        XCTAssertEqual(RecordingPauseWindow.moment(at(12, 29, 0, 30), now: at(12, 28, 23, 30), calendar: paris), "demain, 00:30")
    }

    /// The end is a local hour: the night of a change of clocks is an hour longer or shorter.
    func testTheChangeOfClocksKeepsTheHour() throws {
        let spring = at(3, 28, 22), autumn = at(10, 24, 22)
        let springEnd = try XCTUnwrap(RecordingPauseLength.morning.end(from: spring, calendar: paris))
        let autumnEnd = try XCTUnwrap(RecordingPauseLength.morning.end(from: autumn, calendar: paris))
        XCTAssertEqual(springEnd, at(3, 29, 7)); XCTAssertEqual(springEnd.timeIntervalSince(spring), 8 * 3_600)
        XCTAssertEqual(autumnEnd, at(10, 25, 7)); XCTAssertEqual(autumnEnd.timeIntervalSince(autumn), 10 * 3_600)
        XCTAssertEqual(RecordingPauseLength.hour.end(from: at(3, 29, 1, 30), calendar: paris), at(3, 29, 3, 30), "one real hour")
    }

    /// The pause of 13 December: made before pauses had an end. No date is stored, so nothing ever lifts it.
    func testAPauseWithoutAnEndNeverEndsByItself() {
        let store = defaults()
        store.set(true, forKey: BackgroundContinuityPreferences.manualPauseKey)
        let preferences = BackgroundContinuityPreferences(defaults: store)
        XCTAssertTrue(preferences.manuallyPaused); XCTAssertEqual(preferences.manualPause, RecordingPauseWindow())
        for now in [at(1, 1, 0), at(12, 28, 12), at(12, 28, 12).addingTimeInterval(20 * 365 * 86_400)] {
            XCTAssertEqual(RecordingPauseStep.next(global: GoalongGlobalPause(), byHand: preferences.manualPause, now: now), .wait(byHand: nil, until: nil))
        }
        var everything = GoalongGlobalPause(); everything.paused = true; everything.changedAt = at(12, 13, 23)
        XCTAssertEqual(RecordingPauseStep.next(global: everything, byHand: nil, now: at(12, 28, 12)), .wait(byHand: nil, until: nil))
    }

    func testRestartAndSleepEndAPauseThatIsOver() {
        let store = defaults(), start = at(12, 28, 14), end = at(12, 28, 15)
        let before = BackgroundContinuityPreferences(defaults: store)
        before.manuallyPaused = true; before.manualPause = RecordingPauseWindow(start: start, end: end)
        // Another launch, or the Mac waking up: only the stored dates count.
        let after = BackgroundContinuityPreferences(defaults: store)
        XCTAssertTrue(after.manuallyPaused); XCTAssertEqual(after.manualPause, RecordingPauseWindow(start: start, end: end))
        func step(_ now: Date) -> RecordingPauseStep { .next(global: GoalongGlobalPause(), byHand: after.manualPause, now: now) }
        XCTAssertEqual(step(at(12, 28, 14, 59)), .wait(byHand: nil, until: end))
        XCTAssertEqual(step(end), .endByHand)
        XCTAssertEqual(step(at(12, 30, 9)), .endByHand)
        XCTAssertEqual(RecordingPauseStep.next(global: GoalongGlobalPause(), byHand: nil, now: at(12, 30, 9)), .wait(byHand: nil, until: nil), "not paused, or not allowed to record")
        after.manuallyPaused = false
        XCTAssertEqual(before.manualPause, RecordingPauseWindow(), "a resumed pause leaves no end for the next one")
    }

    /// The Mac's clock goes back a day: the pause keeps its length instead of lasting a day more.
    func testAClockThatGoesBackDoesNotStretchThePause() {
        let window = RecordingPauseWindow(start: at(12, 28, 14), end: at(12, 28, 15)), back = at(12, 27, 14, 10)
        let moved = RecordingPauseWindow(start: back, end: at(12, 27, 15, 10))
        XCTAssertEqual(RecordingPauseStep.next(global: GoalongGlobalPause(), byHand: window, now: back), .wait(byHand: moved, until: moved.end))
        XCTAssertEqual(moved.following(clock: at(12, 27, 14, 30)), moved)
        var everything = GoalongGlobalPause(); everything.paused = true
        everything.changedAt = window.start; everything.endsAt = window.end
        XCTAssertEqual(RecordingPauseStep.next(global: everything, byHand: nil, now: back), .moveEverything(end: moved.end!))
    }

    func testTheFullStopEndsFirstAndADamagedOneNever() throws {
        let root = try root(), start = at(12, 28, 14), end = at(12, 28, 18)
        let paused = try GoalongGlobalPause.setPaused(true, in: root, recordingWasPaused: true, endsAt: end, now: start)
        XCTAssertEqual(paused.endsAt, end); XCTAssertEqual(GoalongGlobalPause.load(in: root), paused)
        let byHand = RecordingPauseWindow(start: start, end: at(12, 28, 15))
        XCTAssertEqual(RecordingPauseStep.next(global: paused, byHand: byHand, now: at(12, 28, 16)), .wait(byHand: nil, until: end), "the full stop goes on")
        XCTAssertEqual(RecordingPauseStep.next(global: paused, byHand: byHand, now: end), .endEverything)
        let same = try GoalongGlobalPause.setPaused(true, in: root)
        XCTAssertEqual(same, paused, "pausing again without an end keeps the one chosen")
        let longer = try GoalongGlobalPause.setPaused(true, in: root, endsAt: at(12, 29, 7), now: at(12, 28, 17))
        XCTAssertEqual(longer.endsAt, at(12, 29, 7)); XCTAssertTrue(longer.recordingWasPaused)
        let resumed = try GoalongGlobalPause.setPaused(false, in: root)
        XCTAssertNil(resumed.endsAt); XCTAssertFalse(GoalongGlobalPause.isPaused(in: root))
        var damaged = paused; damaged.invalid = true
        XCTAssertEqual(RecordingPauseStep.next(global: damaged, byHand: byHand, now: at(12, 30, 9)), .wait(byHand: nil, until: nil))
    }

    /// A pause file written before pauses had an end is read as it is.
    func testAFormerPauseFileHasNoEnd() throws {
        let root = try root()
        let text = #"{"version":1,"paused":true,"revision":"r1","changedAt":786000000,"recordingWasPaused":false,"invalid":false}"#
        try Data(text.utf8).write(to: GoalongGlobalPause.file(in: root))
        let pause = GoalongGlobalPause.load(in: root)
        XCTAssertTrue(pause.paused); XCTAssertFalse(pause.invalid); XCTAssertNil(pause.endsAt)
    }

    func testTheWords() {
        let now = at(12, 28, 14, 32)
        XCTAssertEqual(HomePause.sentence(since: at(12, 13, 23, 58), now: now, calendar: paris), "Rien n’est enregistré depuis le 13 décembre.")
        XCTAssertEqual(HomePause.sentence(since: at(12, 28, 14), until: at(12, 28, 15), now: now, calendar: paris), "Rien n’est enregistré depuis 14:00. Reprise à 15:00.")
        XCTAssertEqual(HomePause.sentence(since: at(12, 28, 14), until: at(12, 29, 7), now: now, calendar: paris), "Rien n’est enregistré depuis 14:00. Reprise demain, 07:00.")
        XCTAssertEqual(RecordingPauseWindow.title("Suspendu", end: at(12, 29, 7), now: now, calendar: paris), "Suspendu jusqu’à demain, 07:00")
        XCTAssertEqual(RecordingPauseWindow.title("Suspendu", end: nil, now: now, calendar: paris), "Suspendu")
        XCTAssertEqual(RecordingPauseLength.current(end: at(12, 28, 18), now: now, calendar: paris), .evening)
        XCTAssertEqual(RecordingPauseLength.current(end: at(12, 28, 15, 30), now: now, calendar: paris), .hour)
        XCTAssertEqual(RecordingPauseLength.current(end: nil, now: now, calendar: paris), .open)
    }
}
#endif
