#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage D3: Journal › Tendances › Entraînement. What it counts, and what it refuses to say without enough weeks.
@MainActor final class TrainingHistoryTests: XCTestCase {
    /// A Wednesday, at noon.
    private var now: Date { Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 9, hour: 12))! }
    private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: now)! }
    private let boxing = Workout(name: "Boxe", steps: [WorkoutStep(name: "a", sets: 1, goal: .seconds(60), restSeconds: 0)])
    private let running = Workout(name: "Course", steps: [WorkoutStep(name: "a", sets: 1, goal: .seconds(60), restSeconds: 0)])
    private func run(_ workout: Workout, _ offset: Int, minutes: Int = 30, finished: Bool = true, effort: Int? = nil) -> TrainingRun {
        TrainingRun(workoutID: workout.id, workoutName: workout.name, startedAt: day(offset), day: GoalongSystemSourceFiles.dayKey(day(offset)), activeSeconds: minutes * 60,
                    finished: finished, stepsDone: 1, stepsTotal: 1, effort: effort)
    }
    /// Boxing on Monday since six weeks, running on Friday since last week.
    private var book: TrainingBook {
        var book = TrainingBook(workouts: [boxing, running])
        book.week["1"] = .init(workoutID: boxing.id, since: GoalongSystemSourceFiles.dayKey(day(-44)))
        book.week["5"] = .init(workoutID: running.id, since: GoalongSystemSourceFiles.dayKey(day(-7)))
        return book
    }
    private func history(_ runs: [TrainingRun], book: TrainingBook? = nil, name: String? = nil) -> TrainingHistory {
        TrainingHistory(book: book ?? self.book, runs: runs, starts: GoalongTrends.weekStarts(count: 12, now: now, calendar: .current), now: now, name: name)
    }

    func testAWeekSaysWhatWasDoneMissedAndComes() throws {
        let history = history([run(boxing, -2), run(boxing, -9, minutes: 20, finished: false), run(running, -10)])
        let last = try XCTUnwrap(history.weeks.last ?? nil), before = try XCTUnwrap(history.weeks[10])
        XCTAssertEqual([last.done, last.missed, last.next], [1, 0, 1], "Friday comes")
        XCTAssertEqual([before.done, before.missed, before.next], [0, 2, 0], "a run that was stopped does not tick the day; Friday was missed")
        XCTAssertEqual(before.entries.map(\.isMissed), [true, false], "the stopped run says the missed Monday itself")
        XCTAssertNil(history.weeks[0], "before the first trace there is no week at zero")
        XCTAssertEqual(history.known.count, 7); XCTAssertTrue(history.hasPlan); XCTAssertFalse(history.hasEffort)
        XCTAssertTrue(self.history([], book: TrainingBook()).known.isEmpty)
    }

    func testOneWorkoutOnItsOwn() {
        let runs = [run(boxing, -2, minutes: 33), run(boxing, -9, minutes: 30), run(running, -3)]
        let only = history(runs, name: "boxe")
        XCTAssertEqual(Set(only.entries.map(\.name)), ["Boxe"]); XCTAssertEqual(Set(history(runs).names), ["Boxe", "Course"])
        XCTAssertEqual(only.entries.first?.change, 180); XCTAssertEqual(TrainingHistoryText.change(only.entries[0])?.replacingOccurrences(of: "\u{00A0}", with: " "), "3 min de plus")
        XCTAssertNil(only.entries.first { $0.date < day(-8) && !$0.isMissed }?.change, "the first time compares to nothing")
    }

    func testNothingIsComparedWithoutEnoughWeeks() throws {
        XCTAssertNil(history([run(boxing, -2)], book: TrainingBook()).usual(.sessions)); XCTAssertNil(history([run(boxing, -2)], book: TrainingBook()).change(.time))
        let runs = (0..<6).map { run(boxing, -2 - 7 * $0, minutes: 60 - 5 * $0, effort: $0 == 0 ? nil : 5) }, history = history(runs, book: TrainingBook())
        XCTAssertEqual(try XCTUnwrap(history.usual(.sessions)), 1)
        XCTAssertGreaterThan(try XCTUnwrap(history.change(.time)).value, 0)
        XCTAssertNil((history.weeks.last ?? nil)?.effort, "no answer is not an effort of zero"); XCTAssertTrue(history.hasEffort)
    }

    func testTheDayMissedTheMost() {
        XCTAssertEqual(history([run(running, -44)]).mostMissed(), 1)
        XCTAssertNil(history([run(boxing, -2), run(boxing, -9), run(boxing, -16), run(boxing, -23), run(boxing, -30), run(boxing, -37)]).mostMissed(), "once is not a habit")
    }

    func testTheStepsOfARunAreKeptAndAnOldFileStillReads() throws {
        var player = try XCTUnwrap(WorkoutPlayer(Workout(name: "x", steps: [WorkoutStep(name: "Squats", sets: 3, goal: .reps(10), restSeconds: 0), WorkoutStep(name: "Gainage", sets: 2, goal: .seconds(30), restSeconds: 0)]), now: 0))
        _ = player.done(1); _ = player.done(2)
        XCTAssertEqual(player.steps.map(\.setsDone), [2, 0]); XCTAssertEqual(player.steps.map(TrainingHistoryText.step), ["2 séries sur 3", "Pas fait"])
        let old = #"{"id":"3F2B8C1E-5D4A-4B6E-9F00-1234567890AB","workoutName":"Boxe","startedAt":0,"day":"2026-09-07","activeSeconds":600,"finished":true,"stepsDone":1,"stepsTotal":1}"#
        XCTAssertNil(try JSONDecoder().decode(TrainingRun.self, from: Data(old.utf8)).steps)
    }

    func testADayOpensItsLastFinishedRun() {
        let first = run(boxing, -2), stopped = run(boxing, -2, finished: false)
        XCTAssertEqual(TrainingPast.run(on: day(-2), in: [first, stopped]), first.id); XCTAssertNil(TrainingPast.run(on: day(-3), in: [first]))
    }
}
#endif
