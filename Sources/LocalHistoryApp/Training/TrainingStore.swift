#if os(macOS)
import Foundation
import LocalHistoryCore

/// The workouts, the week, what was done and the goals served. Three files of its own folder: nothing of Blocking/, Focus/ or the history.
@MainActor final class TrainingStore: ObservableObject {
    static let shared = TrainingStore()
    static let damagedText = "Un fichier d’Entraînement était illisible. Il est gardé à côté, rien n’est effacé."
    static let saveFailedText = "L’enregistrement n’a pas marché. Rien n’a changé."

    enum DayState { case none, done, missed }
    struct Deleted: Equatable { let workout: Workout; let index: Int; let week: [String: PlannedWorkout] }

    @Published private(set) var book = TrainingBook()
    @Published private(set) var runs: [TrainingRun] = []
    @Published private(set) var goalBook = WorkoutGoalBook()
    @Published var notice: String?
    /// The last workout deleted, until it is put back or the notice is closed.
    @Published var deleted: Deleted?
    private let folder: () -> URL
    private var bookFile: KeptJSONFile<TrainingBook> { .init(url: folder().appendingPathComponent("workouts.json")) }
    private var runsFile: KeptJSONFile<TrainingRuns> { .init(url: folder().appendingPathComponent("runs.json")) }

    private var goalsFile: KeptJSONFile<WorkoutGoalBook> { .init(url: folder().appendingPathComponent("workout-goals.json")) }

    init(folder: @escaping () -> URL = { AppPaths.applicationSupportDirectory.appendingPathComponent("Training", isDirectory: true) }) {
        self.folder = folder
    }

    /// Reads the files again; writes nothing.
    func reload() {
        func value<Value: Codable>(_ loaded: KeptJSONFile<Value>.Loaded, empty: Value) -> Value {
            switch loaded {
            case .missing: return empty
            case .value(let value): return value
            case .damaged(let previous): if notice == nil { notice = Self.damagedText }; return previous ?? empty
            }
        }
        let nextBook = value(bookFile.load(), empty: TrainingBook()), nextRuns = value(runsFile.load(), empty: TrainingRuns()).runs
        if nextBook != book { book = nextBook }
        if nextRuns != runs { runs = nextRuns }
        let nextGoals = value(goalsFile.load(), empty: WorkoutGoalBook())
        if nextGoals != goalBook { goalBook = nextGoals }
    }

    // MARK: Reading

    var isBlank: Bool { book.workouts.isEmpty }
    var hasPlan: Bool { !book.week.isEmpty }

    func workout(_ id: UUID) -> Workout? { book.workouts.first { $0.id == id } }
    /// 1 (Monday) to 7.
    func workout(weekday: Int) -> Workout? { book.week[String(weekday)].flatMap { workout($0.workoutID) } }
    func days(of id: UUID) -> Set<Int> { Set(book.week.filter { $0.value.workoutID == id }.compactMap { Int($0.key) }) }
    /// Nil: nothing was chosen, the habit with the name of the workout answers.
    func chosenGoals(_ id: UUID) -> [UUID]? { goalBook.goals[id.uuidString] }
    func isNameTaken(_ name: String, except id: UUID?) -> Bool {
        book.workouts.contains { $0.id != id && $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    nonisolated static func weekday(_ date: Date, calendar: Calendar = .current) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 + 1 }

    func todaysWorkout(now: Date) -> Workout? { workout(weekday: Self.weekday(now)) }
    /// Planned today and not done: the dot of the menu.
    func due(now: Date) -> Workout? {
        let today = Self.weekday(now)
        return state(weekday: today, now: now) == .done ? nil : workout(weekday: today)
    }

    /// A day of this week. Done: a finished run of that day's workout, on that day.
    func state(weekday: Int, now: Date, calendar: Calendar = .current) -> DayState {
        guard let planned = book.week[String(weekday)],
              let day = calendar.date(byAdding: .day, value: weekday - Self.weekday(now, calendar: calendar), to: now) else { return .none }
        let key = GoalongSystemSourceFiles.dayKey(day)
        if runs.contains(where: { $0.finished && $0.day == key && $0.workoutID == planned.workoutID }) { return .done }
        return weekday < Self.weekday(now, calendar: calendar) && key >= planned.since ? .missed : .none
    }

    /// The day shown first: today, else the next planned one, else the first planned one.
    func firstDay(now: Date) -> Int? {
        let today = Self.weekday(now), planned = (1...7).filter { workout(weekday: $0) != nil }
        return planned.first { $0 >= today } ?? planned.first
    }

    // MARK: Writing

    /// Adds or replaces a workout and gives it these days; a day that belonged to another workout changes hands.
    func save(_ workout: Workout, days: Set<Int>, now: Date) -> Bool {
        change { book in
            if let index = book.workouts.firstIndex(where: { $0.id == workout.id }) { book.workouts[index] = workout } else { book.workouts.append(workout) }
            for day in 1...7 {
                let key = String(day), mine = book.week[key]?.workoutID == workout.id
                if days.contains(day), !mine { book.week[key] = .init(workoutID: workout.id, since: GoalongSystemSourceFiles.dayKey(now)) }
                if !days.contains(day), mine { book.week[key] = nil }
            }
        }
    }

    /// The same, with the goals it serves: all of it is kept, or nothing is.
    func save(_ workout: Workout, days: Set<Int>, goals: [UUID]?, now: Date) -> Bool {
        let before = chosenGoals(workout.id)
        guard setGoals(goals, of: workout.id) else { return false }
        if save(workout, days: days, now: now) { return true }
        let said = notice
        _ = setGoals(before, of: workout.id)
        notice = said
        return false
    }
    private func setGoals(_ goals: [UUID]?, of id: UUID) -> Bool {
        var next = goalBook
        next.goals[id.uuidString] = goals
        guard next != goalBook else { return true }
        do { try goalsFile.save(next); goalBook = next; return true } catch { notice = Self.saveFailedText; return false }
    }

    /// The workout and its days leave; what was done stays in runs.json, its goals in their file for « Annuler ».
    func delete(_ id: UUID) {
        guard let index = book.workouts.firstIndex(where: { $0.id == id }) else { return }
        let gone = Deleted(workout: book.workouts[index], index: index, week: book.week.filter { $0.value.workoutID == id })
        if change({ $0.workouts.remove(at: index); $0.week = $0.week.filter { $0.value.workoutID != id } }) { deleted = gone }
    }

    func undoDelete() {
        guard let gone = deleted, workout(gone.workout.id) == nil else { deleted = nil; return }
        if change({ book in
            book.workouts.insert(gone.workout, at: min(gone.index, book.workouts.count))
            book.week.merge(gone.week) { current, _ in current }
        }) { deleted = nil }
    }

    func setSilent(_ silent: Bool) { _ = change { $0.silent = silent } }

    /// Adds a run, or replaces the one with the same id (its effort).
    @discardableResult func record(_ run: TrainingRun) -> Bool {
        var next = runs
        if let index = next.firstIndex(where: { $0.id == run.id }) { next[index] = run } else { next.append(run) }
        do { try runsFile.save(.init(runs: next)); runs = next; return true } catch { notice = Self.saveFailedText; return false }
    }

    /// The file first: the page never shows what is not kept.
    @discardableResult private func change(_ edit: (inout TrainingBook) -> Void) -> Bool {
        var next = book
        edit(&next)
        guard next != book else { return true }
        do { try bookFile.save(next); book = next; notice = nil; return true } catch { notice = Self.saveFailedText; return false }
    }
}
#endif
