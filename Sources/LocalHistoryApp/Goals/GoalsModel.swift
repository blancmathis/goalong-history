#if os(macOS)
import Foundation

/// A goal, in the words of the person: finished one day, or kept going without an end.
struct Goal: Codable, Identifiable, Equatable {
    enum Status: String, Codable { case active, paused, finished, dropped }
    enum Kind: String, Codable, CaseIterable { case finish, ongoing }
    /// What the person counts for it, typed by hand.
    struct Measure: Codable, Equatable {
        var name = ""
        /// « € », « % », « min », or the thing counted: « livres », « par semaine ».
        var unit = ""
        var target: Double?
        var lowerIsBetter = false
        var isValid: Bool {
            name.count <= Goal.nameLimit && unit.count <= 40 && target.map { $0.isFinite && abs($0) <= Goal.largest } != false
        }
    }

    let id: UUID
    var title: String
    /// Said by a goal without a parent; the ones under it follow (`GoalRules.side`).
    var side: GoalSide = .time
    var parentID: UUID?
    var status: Status = .active
    var kind: Kind = .finish
    /// « Fini quand » / « Ça va bien quand ».
    var doneWhen = ""
    /// Why it matters, written on the phone (T-mobile D7). Nil: nothing was written. No page of the Mac shows it yet.
    var why: String?
    var due: HabitDay?
    let created: HabitDay
    /// The day it was finished, paused or dropped.
    var closed: HabitDay?
    var measure: Measure?

    static let nameLimit = 90, sentenceLimit = 240, largest = 1e12

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= Self.nameLimit
            && doneWhen.count <= Self.sentenceLimit && (why?.count ?? 0) <= Self.sentenceLimit && parentID != id && measure?.isValid != false
    }
}

/// One value a day at most: the last one typed.
struct GoalPoint: Codable, Equatable { let day: HabitDay; var value: Double }

struct GoalAction: Codable, Identifiable, Equatable {
    let id: UUID
    let goalID: UUID
    var title: String
    var done: HabitDay?
}

struct GoalBook: PageBook {
    static let current = 1
    var version = 1
    var goals: [Goal] = []
    /// By identifier of the goal, oldest first.
    var points: [String: [GoalPoint]] = [:]
    var actions: [GoalAction] = []
    /// The day Otto was told « Pas maintenant »: nothing more until the next.
    var quiet: HabitDay?

    var isValid: Bool {
        let ids = Set(goals.map(\.id))
        return ids.count == goals.count && goals.allSatisfy(\.isValid) && Set(actions.map(\.id)).count == actions.count
            && actions.allSatisfy { ids.contains($0.goalID) && !$0.title.isEmpty && $0.title.count <= Goal.nameLimit }
            && goals.allSatisfy { goal in goal.parentID.map(ids.contains) != false && !loops(goal) }
            && points.allSatisfy { key, values in
                UUID(uuidString: key).map(ids.contains) == true && values.allSatisfy { $0.value.isFinite && abs($0.value) <= Goal.largest }
                    && zip(values, values.dropFirst()).allSatisfy { $0.day < $1.day }
            }
    }
    private func loops(_ goal: Goal) -> Bool {
        var next = goal.parentID, steps = 0
        while let id = next {
            steps += 1
            if id == goal.id || steps > goals.count { return true }
            next = goals.first { $0.id == id }?.parentID
        }
        return false
    }

    func goal(_ id: UUID?) -> Goal? { id.flatMap { id in goals.first { $0.id == id } } }
    func values(_ id: UUID) -> [GoalPoint] { points[id.uuidString] ?? [] }

    mutating func update(_ id: UUID, _ edit: (inout Goal) -> Void) {
        if let index = goals.firstIndex(where: { $0.id == id }) { edit(&goals[index]) }
    }
    mutating func set(_ id: UUID, _ value: Double, on day: HabitDay) {
        var values = values(id).filter { $0.day != day }
        values.insert(GoalPoint(day: day, value: value), at: values.firstIndex { $0.day > day } ?? values.count)
        points[id.uuidString] = values
    }
}
#endif
