#if os(macOS)
import Foundation

/// What the other pages may ask of the habits, and what this page may ask of them.
@MainActor enum HabitsLinks {
    /// Adds a habit to tick every day, « moment » being « Après le café ». False: it could not be saved.
    /// The same name twice stays one habit.
    static func createSimple(nom: String, moment: String) -> Bool { HabitsCenter.current.createSimple(name: nom, moment: moment) }
    /// Takes this habit out; Habitudes offers « Annuler », which brings its ticks back. False: it could not be saved.
    static func remove(nom: String) -> Bool {
        let center = HabitsCenter.current
        guard let habit = center.habits.first(where: { $0.kind == .simple && $0.name.compare(nom, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame })
        else { return true }
        center.delete(habit.id)
        return !center.habits.contains { $0.id == habit.id }
    }
    /// This habit exists already: the button of the other page can say so.
    static func exists(nom: String) -> Bool {
        HabitsCenter.current.habits.contains { $0.name.compare(nom, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }
}
#endif
