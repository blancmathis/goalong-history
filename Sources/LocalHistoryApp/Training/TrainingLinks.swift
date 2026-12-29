#if os(macOS)
import Foundation

/// The links from « Entraînement » to the pages of other lots. Nil: the page does not exist here, so its button is absent.
@MainActor struct TrainingLinks {
    /// The habit with the name of the workout is ticked with it.
    static var shared = TrainingLinks(plannedWorkoutDone: { HabitsCenter.current.tick(name: $0, on: $1) })
    /// « Objectifs », on this goal. Nil: the tags of the goals are not buttons.
    var openGoal: ((UUID) -> Void)?

    /// Journal › Tendances › Entraînement.
    var openPast: (() -> Void)?
    /// The same, on one day.
    var openResult: ((Date) -> Void)?
    /// Today's planned workout is done, for a habit « Plan d’entraînement ». Called once a day.
    var plannedWorkoutDone: ((_ name: String, _ day: Date) -> Void)?
}
#endif
