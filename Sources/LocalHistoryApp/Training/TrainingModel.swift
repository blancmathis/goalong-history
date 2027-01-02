#if os(macOS)
import Foundation
import LocalHistoryCore

/// What ends a set: a time, a number of repetitions, or a distance (without a timer).
struct StepGoal: Codable, Equatable {
    enum Kind: String, Codable { case seconds, reps, metres }
    var kind: Kind
    var amount: Int

    static func seconds(_ value: Int) -> StepGoal { .init(kind: .seconds, amount: value) }
    static func reps(_ value: Int) -> StepGoal { .init(kind: .reps, amount: value) }
    static func metres(_ value: Int) -> StepGoal { .init(kind: .metres, amount: value) }

    /// What a set lasts, a repetition counted for four seconds; nil for a distance: no pace is known.
    var estimate: Int? {
        switch kind {
        case .seconds: return amount
        case .reps: return amount * 4
        case .metres: return nil
        }
    }
}

struct WorkoutStep: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var sets = 1
    var goal: StepGoal
    /// After each set, except the last one of the workout.
    var restSeconds = 0

    static let setsRange = 1...50
}

struct Workout: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var steps: [WorkoutStep]

    /// Every set and rest in order, without the rest that would end the workout.
    var segments: [WorkoutSegment] {
        var all: [WorkoutSegment] = []
        for (index, step) in steps.enumerated() {
            for set in 1...max(1, step.sets) {
                all.append(.init(name: step.name, goal: step.goal, step: index, set: set, of: step.sets))
                if step.restSeconds > 0 { all.append(.init(name: "Repos", goal: nil, rest: step.restSeconds, step: index, set: set, of: step.sets)) }
            }
        }
        if all.last?.isRest == true { all.removeLast() }
        return all
    }

    /// Nil as soon as one step is a distance: a length is written only when it is known.
    var seconds: Int? {
        var sum = 0
        for segment in segments { guard let part = segment.estimate else { return nil }; sum += part }
        return sum
    }

    /// « 45 min »; « 5 km » when the workout is that distance and nothing else; else nil.
    var measure: String? {
        if let seconds { return TrainingText.length(seconds) }
        return steps.count == 1 && steps[0].sets == 1 ? TrainingText.goal(steps[0].goal) : nil
    }
}

/// One set or one rest, as it is played and as it is drawn in the bar.
struct WorkoutSegment: Equatable {
    let name: String
    /// Nil: a rest.
    let goal: StepGoal?
    var rest = 0
    let step: Int
    let set: Int
    let of: Int

    var isRest: Bool { goal == nil }
    /// The timer; nil: the member says when it is done.
    var timer: Int? {
        guard let goal else { return rest }
        return goal.kind == .seconds ? goal.amount : nil
    }
    var estimate: Int? {
        guard let goal else { return rest }
        return goal.estimate
    }
    /// Its share of the bar. A distance has no known length: it is drawn like ten minutes.
    var weight: Double { Double(max(1, estimate ?? 600)) }
}

/// The workout of a day of the week. `since`: the first day it counts, so an earlier day is never « Manqué ».
struct PlannedWorkout: Codable, Equatable {
    var workoutID: UUID
    var since: String
}

struct TrainingBook: Codable, Equatable {
    var version = 1
    var workouts: [Workout] = []
    /// "1" (Monday) to "7" → its workout. The first chosen day makes the plan.
    var week: [String: PlannedWorkout] = [:]
    /// Beeps of the live session turned off by the member.
    var silent = false
}

struct TrainingRun: Codable, Equatable, Identifiable {
    var id = UUID()
    var workoutID: UUID?
    var workoutName: String
    var startedAt: Date
    /// yyyy-MM-dd of the start, on this Mac's clock.
    var day: String
    var activeSeconds: Int
    /// Ten minutes, or every step finished. Skipped steps do not count.
    var finished: Bool
    var stepsDone: Int
    var stepsTotal: Int
    /// 1 to 5, when the member said it.
    var effort: Int?
    /// What was done of each step. Absent from the runs kept before it.
    var steps: [TrainingRunStep]?
}

struct TrainingRunStep: Codable, Equatable {
    var name: String
    var goal: StepGoal
    var sets: Int
    var setsDone: Int
}

struct TrainingRuns: Codable, Equatable {
    var version = 1
    var runs: [TrainingRun] = []
}

enum TrainingText {
    static let shortDays = ["lun.", "mar.", "mer.", "jeu.", "ven.", "sam.", "dim."]
    static let longDays = ["Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi", "Dimanche"]

    /// « 9:51 », « 1:05:00 ».
    static func clock(_ seconds: Int) -> String {
        let whole = max(0, seconds), hours = whole / 3_600, minutes = whole / 60 % 60, left = whole % 60
        return hours == 0 ? "\(minutes):\(twoDigits(left))" : "\(hours):\(twoDigits(minutes)):\(twoDigits(left))"
    }
    private static func twoDigits(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
    /// « 45 min », « 1 h 05 »; at least a minute.
    static func length(_ seconds: Int) -> String { DashboardFormatters.duration(seconds: Double(max(60, seconds))) }

    /// What was really done: « moins d’une minute », else its length.
    static func spent(_ seconds: Int) -> String { seconds < 60 ? "moins d’une minute" : length(seconds) }

    static func distance(_ metres: Int) -> String {
        metres < 1_000 ? "\(metres) m" : "\((Double(metres) / 1_000).formatted(.number.locale(GoalongUIFormat.locale).precision(.fractionLength(0...3)))) km"
    }
    /// « 3:00 », « 12 répétitions », « 5 km ».
    static func goal(_ goal: StepGoal, short: Bool = false) -> String {
        switch goal.kind {
        case .seconds: return clock(goal.amount)
        case .reps: return short ? "\(goal.amount) rép." : FrenchCount.count(goal.amount, "répétition", "répétitions")
        case .metres: return distance(goal.amount)
        }
    }
    /// « 4 × 3:00 ».
    static func sets(_ step: WorkoutStep, short: Bool = false) -> String { (step.sets > 1 ? "\(step.sets) × " : "") + goal(step.goal, short: short) }
    /// « 4 × 3:00 · repos 1:00 ».
    static func summary(_ step: WorkoutStep) -> String {
        sets(step, short: true) + (step.restSeconds > 0 ? " · repos \(clock(step.restSeconds))" : "")
    }
    /// « Allure facile » → « allure facile » after a colon; « HIIT » stays as it is.
    static func inSentence(_ text: String) -> String {
        guard text.dropFirst().first?.isLowercase == true else { return text }
        return text.prefix(1).lowercased() + text.dropFirst()
    }
    static func segment(_ segment: WorkoutSegment) -> String {
        guard let goal = segment.goal else { return "Repos \(clock(segment.rest))" }
        return "\(segment.name) · \(self.goal(goal))"
    }
}
#endif
