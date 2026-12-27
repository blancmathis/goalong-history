#if os(macOS)
import Foundation
import LocalHistoryCore

/// The line « Course demain. … » (T-portage D3): what the plan of « Entraînement » asks to eat. Only what the person wrote:
/// their workout, their day, and their own figure of proteins. Without a plan there is no line.
struct FoodAdvice: Equatable {
    /// The day and the workout: closed once, this one does not come back.
    let id: String
    let text: String

    /// Tomorrow or the day after, like the mock-up: the meals of the evening before still change something.
    init?(_ day: FoodDay, targets: FoodTargets, now: Date, calendar: Calendar = .current, planned: (_ weekday: Int) -> Workout?) {
        for ahead in 1...2 {
            guard let date = calendar.date(byAdding: .day, value: ahead, to: now), let workout = planned(TrainingStore.weekday(date, calendar: calendar)), Self.isLong(workout) else { continue }
            id = GoalongSystemSourceFiles.dayKey(date) + " " + workout.id.uuidString
            let when = ahead == 1 ? "demain" : TrainingText.longDays[TrainingStore.weekday(date, calendar: calendar) - 1].lowercased()
            let evening = ahead == 1 ? "ce soir" : "demain soir"
            let missing = targets.protein.map { Double($0) - day.total.protein } ?? 0
            text = "\(workout.name) \(when). " + (missing > 20
                ? "Il te manque environ \(GoalongUIFormat.number(missing.rounded())) g de protéines aujourd’hui, puis des glucides \(evening)."
                : "Mange des glucides \(evening).")
            return
        }
        return nil
    }

    /// The workouts that carbohydrates carry: a run or a sparring by its name, or five kilometres in its steps.
    static func isLong(_ workout: Workout) -> Bool {
        let words = Set(workout.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).components(separatedBy: CharacterSet.letters.inverted))
        if !words.isDisjoint(with: ["course", "courses", "courir", "footing", "jogging", "run", "running", "trail", "marathon", "sparring"]) { return true }
        return workout.steps.reduce(0) { $0 + ($1.goal.kind == .metres ? $1.goal.amount * $1.sets : 0) } >= 5_000
    }
}
#endif
