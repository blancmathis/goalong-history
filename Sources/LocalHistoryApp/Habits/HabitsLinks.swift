#if os(macOS)
import Foundation

/// What the other pages may ask of the habits, and what this page may ask of them.
@MainActor enum HabitsLinks {
    /// Adds a habit to tick every day, « moment » being « Après le café ». False: it could not be saved.
    /// The same name twice stays one habit.
    static func createSimple(nom: String, moment: String) -> Bool { HabitsCenter.current.createSimple(name: nom, moment: moment) }
    /// This habit exists already: the button of the other page can say so.
    static func exists(nom: String) -> Bool {
        HabitsCenter.current.habits.contains { $0.name.compare(nom, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }
}
#endif
