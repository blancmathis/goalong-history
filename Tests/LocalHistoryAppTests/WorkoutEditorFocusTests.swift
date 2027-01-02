#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// Walk of 2027-01-02, n° 2, 4 and 11: where the letters go in « Nouvelle séance » and « Modifier la séance », with real keys.
@MainActor final class WorkoutEditorFocusTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("editor-" + UUID().uuidString)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder!) }
    }
    private func store() -> TrainingStore { let folder = folder!; let store = TrainingStore(folder: { folder }); store.reload(); return store }
    private func open(_ workout: Workout?, _ store: TrainingStore, onClose: @escaping () -> Void = {}) -> NSWindow {
        let window = RealClick.window(WorkoutEditorSheet(workout: workout, store: store, onClose: onClose).goalongControls(), width: 620)
        XCTAssertTrue(RealClick.wait { RealClick.hasField(window) }, "a field has the keyboard")
        RealClick.pump(0.6)
        return window
    }

    func testANewWorkoutIsWrittenInOneLine() {
        let store = store()
        var closed = false
        let window = open(nil, store) { closed = true }
        defer { window.close() }
        RealClick.type("Footing 5 km", in: window); RealClick.pump(0.2)
        RealClick.press("workout-save", in: window)
        XCTAssertTrue(RealClick.wait { closed })
        XCTAssertEqual(store.book.workouts.map(\.name), ["Footing 5 km"]); XCTAssertEqual(store.book.workouts.first?.steps.first?.goal, .metres(5_000))
    }

    func testTheNameOfAWorkoutIsNotErasedByTheFirstLetter() {
        let store = store(), workout = Workout(name: "Boxe", steps: [.init(name: "Sac", goal: .seconds(60))])
        XCTAssertTrue(store.save(workout, days: [], now: GoalongToday.now))
        let window = open(workout, store)
        defer { window.close() }
        RealClick.type("s", in: window); RealClick.pump(0.2); RealClick.press("workout-save", in: window); RealClick.pump(0.3)
        XCTAssertEqual(store.book.workouts.first?.name, "Boxes")
    }

    func testAStepThatIsAddedIsNamedAtOnce() {
        let store = store(), workout = Workout(name: "Boxe", steps: [.init(name: "Sac", goal: .seconds(60))])
        XCTAssertTrue(store.save(workout, days: [], now: GoalongToday.now))
        let window = open(workout, store)
        defer { window.close() }
        RealClick.press("workout-add", in: window); RealClick.pump(0.6)
        RealClick.type("Corde", in: window); RealClick.pump(0.2); RealClick.press("workout-save", in: window); RealClick.pump(0.3)
        XCTAssertEqual(store.book.workouts.first?.steps.map(\.name), ["Sac", "Corde"]); XCTAssertEqual(store.book.workouts.first?.name, "Boxe")
    }

    func testAWorkoutWithoutANameTakesItsWords() {
        let steps = WorkoutTextReader.read("5 min d’échauffement, 4 x 3 min de sac de frappe avec 1 min de repos").steps
        XCTAssertEqual(WorkoutEditorSheet.name(from: "footing 5 km", steps: steps) { _ in false }, "Footing 5 km")
        XCTAssertEqual(WorkoutEditorSheet.name(from: "footing 5 km", steps: steps) { $0 == "Footing 5 km" }, "Footing 5 km 2")
        XCTAssertEqual(WorkoutEditorSheet.name(from: "", steps: steps) { _ in false }, "Échauffement, Sac de frappe")
        XCTAssertEqual(WorkoutEditorSheet.name(from: "footing", steps: []) { _ in false }, "")
    }

    func testAWrongValueSaysWhatIsExpected() {
        var draft = WorkoutEditorSheet.Draft(.init(name: "Sac", goal: .seconds(60)))
        XCTAssertNil(WorkoutEditorSheet.expected(draft))
        draft.sets = "xyz"; XCTAssertEqual(WorkoutEditorSheet.expected(draft), "Séries : un nombre de 1 à 50, comme 4.")
    }
}
#endif
