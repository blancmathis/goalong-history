#if os(macOS)
import Foundation

/// `Training/workout-goals.json`: the goals chosen for a workout. A file of its own: an older Goalong writes `workouts.json`
/// whole, and would drop what it does not know.
struct WorkoutGoalBook: Codable, Equatable {
    var version = 1
    /// By identifier of the workout. Missing: the habit with its name answers. Empty: no goal, said by the member.
    var goals: [String: [UUID]] = [:]
}

/// A goal under the name of a workout.
struct WorkoutGoal: Equatable, Identifiable {
    let id: UUID
    let name: String
    let side: GoalSide

    /// The goals chosen for the workout, else those of the habit with its name. A goal that ended is not shown.
    static func shown(chosen: [UUID]?, habit: [UUID], rules: GoalRules) -> [WorkoutGoal] {
        var seen: Set<UUID> = []
        return (chosen ?? habit).compactMap { id in
            guard seen.insert(id).inserted, let goal = rules.book.goal(id), goal.status == .active else { return nil }
            return WorkoutGoal(id: id, name: goal.title, side: rules.side(goal))
        }
    }
}

extension HabitsCenter {
    /// What the habit with this name serves: the one a workout ticks when it is done.
    func goals(ofHabit name: String) -> [UUID] {
        habits.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }?.goalIDs ?? []
    }
}
#endif
