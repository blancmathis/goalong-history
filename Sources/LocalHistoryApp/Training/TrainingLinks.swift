#if os(macOS)
import Foundation

/// The links from « Entraînement » to the pages of other lots. Nil: the page does not exist here, so its button is absent.
@MainActor struct TrainingLinks {
    static var shared = TrainingLinks()

    /// Journal › Tendances › Entraînement.
    var openPast: (() -> Void)?
    /// The same, on one day.
    var openResult: ((Date) -> Void)?
    /// Today's planned workout is done, for a habit « Plan d’entraînement ». Called once a day.
    var plannedWorkoutDone: ((_ name: String, _ day: Date) -> Void)?
}
#endif
