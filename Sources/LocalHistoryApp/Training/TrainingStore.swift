#if os(macOS)
import Foundation
import LocalHistoryCore

/// The workouts, the week, what was done and the goals served. Three files of its own folder: nothing of Blocking/, Focus/ or the history.
@MainActor final class TrainingStore: ObservableObject {
    static let shared = TrainingStore()
    static let damagedText = "Un fichier d’Entraînement était illisible. Il est gardé à côté, rien n’est effacé."
    static let saveFailedText = "L’enregistrement n’a pas marché. Rien n’a changé."

    enum DayState { case none, done, missed }
    private struct Deleted { let workout: Workout; let index: Int; let week: [String: PlannedWorkout] }

    @Published private(set) var book = TrainingBook()
    @Published private(set) var runs: [TrainingRun] = []
    @Published private(set) var goalBook = WorkoutGoalBook()
    @Published var notice: String?
    /// The last action, until « Annuler » takes it back or its bar goes.
    @Published var undo: PageUndo?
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

    /// A day of this week that went by before it was put in the plan, without a workout: nothing was planned on it.
    func wasNotPlanned(weekday: Int, now: Date, calendar: Calendar = .current) -> Bool {
        let today = Self.weekday(now, calendar: calendar)
        guard let planned = book.week[String(weekday)], weekday < today, state(weekday: weekday, now: now, calendar: calendar) != .done,
              let day = calendar.date(byAdding: .day, value: weekday - today, to: now) else { return false }
        return GoalongSystemSourceFiles.dayKey(day) < planned.since
    }

    /// What these days take from other workouts, one a day: « Sam. passe de « Boxe » à « Vélo ». » Nil: nothing.
    func handover(_ days: Set<Int>, to id: UUID?, name: String) -> String? {
        var others: [(name: String, days: [String])] = []
        for day in days.sorted() {
            guard let other = workout(weekday: day), other.id != id else { continue }
            if let index = others.firstIndex(where: { $0.name == other.name }) { others[index].days.append(TrainingText.shortDays[day - 1]) } else { others.append((other.name, [TrainingText.shortDays[day - 1]])) }
        }
        guard !others.isEmpty else { return nil }
        return others.map { other in
            other.days.joined(separator: ", ").capitalizedFirst + (other.days.count > 1 ? " passent" : " passe") + " de « \(other.name) » à « \(name) »."
        }.joined(separator: " ")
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
        let before = chosenGoals(workout.id), week = book.week, moved = handover(days, to: workout.id, name: workout.name)
        guard setGoals(goals, of: workout.id) else { return false }
        if save(workout, days: days, now: now) {
            if let moved { undo = PageUndo(text: moved) { [weak self] in self?.giveBack(days, as: week, from: workout.id) } }
            return true
        }
        let said = notice
        _ = setGoals(before, of: workout.id)
        notice = said
        return false
    }
    /// The days taken from another workout go back to it; the workout that took them stays.
    private func giveBack(_ days: Set<Int>, as week: [String: PlannedWorkout], from id: UUID) {
        _ = change { book in
            for key in days.map(String.init) {
                guard let before = week[key], before.workoutID != id, book.week[key]?.workoutID == id,
                      book.workouts.contains(where: { $0.id == before.workoutID }) else { continue }
                book.week[key] = before
            }
        }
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
        if change({ $0.workouts.remove(at: index); $0.week = $0.week.filter { $0.value.workoutID != id } }) {
            undo = PageUndo(text: "Séance « \(gone.workout.name) » supprimée.") { [weak self] in self?.putBack(gone) }
        }
    }

    private func putBack(_ gone: Deleted) {
        guard workout(gone.workout.id) == nil else { return }
        _ = change { book in
            book.workouts.insert(gone.workout, at: min(gone.index, book.workouts.count))
            book.week.merge(gone.week) { current, _ in current }
        }
    }

    func setSilent(_ silent: Bool) { _ = change { $0.silent = silent } }

    /// Adds a run, or replaces the one with the same id (its effort).
    @discardableResult func record(_ run: TrainingRun) -> Bool {
        var next = runs
        if let index = next.firstIndex(where: { $0.id == run.id }) { next[index] = run } else { next.append(run) }
        return keep(next)
    }

    /// A run leaves the file; « Annuler » puts it back, then does `also`.
    @discardableResult func remove(_ run: TrainingRun, text: String, also: @escaping @MainActor () -> Void = {}) -> Bool {
        guard runs.contains(where: { $0.id == run.id }) else { return true }
        guard keep(runs.filter { $0.id != run.id }) else { return false }
        undo = PageUndo(text: text) { [weak self] in if self?.record(run) == true { also() } }
        return true
    }

    /// The length and the effort of a run, said again by the member. `finished` stays as it was measured: a rule
    /// « tant que » reads it, and a length typed by hand must not open what it closes.
    @discardableResult func correct(_ run: TrainingRun, seconds: Int, effort: Int?) -> Bool {
        var next = run
        (next.activeSeconds, next.effort) = (seconds, effort)
        guard next != run else { return true }
        guard record(next) else { return false }
        undo = PageUndo(text: "Séance « \(run.workoutName) » corrigée.") { [weak self] in _ = self?.record(run) }
        return true
    }

    private func keep(_ next: [TrainingRun]) -> Bool {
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
