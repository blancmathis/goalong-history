#if os(macOS)
import Foundation
import LocalHistoryCore

/// Journal › Tendances › Entraînement (T-portage D3): what was done, week by week, from what « Entraînement » keeps.
/// Pure: the plan, the runs and the day come in. A day counts as planned from the day it was put in the week, never before.
struct TrainingHistory: Equatable {
    enum Metric: String, CaseIterable, Identifiable {
        case sessions, time, effort
        var id: String { rawValue }
        var title: String { self == .sessions ? "Séances" : self == .time ? "Durée" : "Effort" }
    }
    /// A run, or a planned day that went by without one.
    struct Entry: Equatable, Identifiable {
        let id: String
        let date: Date
        let name: String
        let run: TrainingRun?
        /// Seconds more or less than the finished run before it of the same workout.
        var change: Int?
        var isMissed: Bool { run == nil }
    }
    struct Week: Equatable {
        let start: Date
        let isCurrent: Bool
        /// The newest first.
        let entries: [Entry]
        let missed: Int
        let next: Int

        var finished: [TrainingRun] { entries.compactMap(\.run).filter(\.finished) }
        var done: Int { finished.count }
        var total: Int { done + missed + next }
        var isPlanned: Bool { missed + next > 0 }
        var seconds: Int { finished.reduce(0) { $0 + $1.activeSeconds } }
        /// Minutes × how hard it felt. Nil: no run of the week has an answer.
        var effort: Double? {
            let felt = finished.filter { $0.effort != nil }
            return felt.isEmpty ? nil : felt.reduce(0) { $0 + Double($1.activeSeconds) / 60 * Double($1.effort ?? 0) / 10 }
        }
        func value(_ metric: Metric) -> Double? {
            switch metric {
            case .sessions: return Double(done)
            case .time: return Double(seconds)
            case .effort: return effort
            }
        }
    }
    /// The oldest first. Nil: before the first trace of « Entraînement ».
    let weeks: [Week?]
    let hasPlan: Bool
    /// The names to choose from, the most done first.
    let names: [String]

    var known: [Week] { weeks.compactMap { $0 } }
    var entries: [Entry] { known.reversed().flatMap(\.entries) }
    var hasEffort: Bool { known.contains { $0.effort != nil } }

    init(book: TrainingBook, runs: [TrainingRun], starts: [Date], now: Date, name: String? = nil, calendar: Calendar = .current) {
        func key(_ date: Date) -> String { GoalongSystemSourceFiles.dayKey(date) }
        let today = key(now), workouts = Dictionary(book.workouts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let plan = book.week.compactMap { day, planned -> (weekday: Int, id: UUID, since: String, name: String)? in
            guard let weekday = Int(day), let title = workouts[planned.workoutID] else { return nil }
            return (weekday, planned.workoutID, planned.since, title)
        }
        let changes = Self.changes(runs)
        func isSame(_ other: String) -> Bool { name.map { $0.compare(other, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame } ?? true }
        // Before the first run and the first planned day, nothing was recorded: not a week at zero.
        let first = (runs.map(\.day) + plan.map(\.since)).min()
        var counts: [String: Int] = [:]
        weeks = starts.map { start -> Week? in
            let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }, keys = days.map(key)
            guard let first, let last = keys.last, last >= first, let monday = keys.first, monday <= today else { return nil }
            let mine = runs.filter { keys.contains($0.day) }
            var entries = mine.map { run in
                Entry(id: run.id.uuidString, date: run.startedAt, name: run.workoutName, run: run, change: changes[run.id])
            }
            var missed = 0, next = 0
            for planned in plan where isSame(planned.name) && keys.indices.contains(planned.weekday - 1) {
                let day = keys[planned.weekday - 1]
                guard day >= planned.since, !mine.contains(where: { $0.finished && $0.day == day && $0.workoutID == planned.id }) else { continue }
                guard day < today else { next += 1; continue }
                missed += 1
                // Started, not finished: its own line says it.
                if !mine.contains(where: { $0.day == day && $0.workoutID == planned.id }) {
                    entries.append(Entry(id: day + planned.id.uuidString, date: days[planned.weekday - 1], name: planned.name, run: nil))
                }
            }
            for entry in entries { counts[entry.name, default: 0] += 1 }
            return Week(start: start, isCurrent: keys.contains(today), entries: entries.filter { isSame($0.name) }.sorted { $0.date > $1.date }, missed: missed, next: next)
        }
        for planned in plan where counts[planned.name] == nil { counts[planned.name] = 0 }
        names = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        hasPlan = !plan.isEmpty
    }

    /// For each finished run, the seconds more or less than the one before it of the same workout.
    static func changes(_ runs: [TrainingRun]) -> [UUID: Int] {
        var last: [String: Int] = [:], all: [UUID: Int] = [:]
        for run in runs.sorted(by: { $0.startedAt < $1.startedAt }) where run.finished {
            let id = run.workoutID?.uuidString ?? run.workoutName
            if let before = last[id] { all[run.id] = run.activeSeconds - before }
            last[id] = run.activeSeconds
        }
        return all
    }

    /// The full weeks that count for what is usual: not the one under way, not the one of the first day.
    private var full: [Week] { known.enumerated().filter { !$0.element.isCurrent && ($0.offset > 0 || weeks.first != .some(nil)) }.map(\.element) }
    /// The mean of the full weeks; nil under two of them.
    func usual(_ metric: Metric) -> Double? {
        let values = full.compactMap { $0.value(metric) }
        return values.count < 2 ? nil : values.reduce(0, +) / Double(values.count)
    }
    /// What the last weeks have more or less than the first ones; nil under four full weeks.
    func change(_ metric: Metric) -> (value: Double, weeksAgo: Int)? {
        let values = full.compactMap { week in week.value(metric).map { (week.start, $0) } }
        guard values.count >= 4, let first = values.first?.0, let index = weeks.firstIndex(where: { $0?.start == first }) else { return nil }
        let count = min(3, values.count / 2)
        func mean(_ part: ArraySlice<(Date, Double)>) -> Double { part.reduce(0) { $0 + $1.1 } / Double(part.count) }
        return (mean(values.suffix(count)) - mean(values.prefix(count)), weeks.count - 1 - index)
    }

    /// The weekday missed more than any other, two times at least. 1 is Monday.
    func mostMissed(calendar: Calendar = .current) -> Int? {
        let days = Dictionary(grouping: entries.filter(\.isMissed), by: { TrainingStore.weekday($0.date, calendar: calendar) }).mapValues(\.count)
        guard let most = days.max(by: { $0.value < $1.value }), most.value >= 2, days.values.filter({ $0 == most.value }).count == 1 else { return nil }
        return most.key
    }
}

enum TrainingHistoryText {
    typealias Sentence = (before: String, figure: String, after: String)

    static func number(_ metric: TrainingHistory.Metric, _ value: Double) -> String {
        metric == .time ? DashboardFormatters.duration(seconds: value) : GoalongUIFormat.number(value.rounded())
    }
    /// « 4 sur 6 », « 2 h 10 », « 38 ». An absence is « – ».
    static func value(_ week: TrainingHistory.Week?, _ metric: TrainingHistory.Metric) -> String {
        guard let week, let value = week.value(metric) else { return JournalTrendsText.absent }
        return number(metric, value) + (metric == .sessions && week.isPlanned ? " sur \(week.total)" : "")
    }
    /// Under the large figure: which week, and against what is usual.
    static func note(_ week: TrainingHistory.Week?, _ metric: TrainingHistory.Metric, usual: Double?) -> String {
        guard let week, let value = week.value(metric) else { return "rien d’enregistré" }
        if week.isCurrent { return "jusqu’ici" + (usual.map { " · d’habitude " + number(metric, $0) } ?? "") }
        guard let usual else { return "" }
        let gap = metric == .time ? value - usual : value.rounded() - usual.rounded()
        guard abs(gap) >= (metric == .time ? 60 : 1) else { return "comme d’habitude" }
        return number(metric, abs(gap)) + " de \(gap > 0 ? "plus" : "moins") que d’habitude"
    }
    static func detail(_ week: TrainingHistory.Week?, start: Date, _ metric: TrainingHistory.Metric, usual: Double?) -> String {
        let note = note(week, metric, usual: usual)
        if week?.isCurrent == true { return "cette semaine " + note }
        return JournalTrendsText.week(start) + (note.isEmpty ? "" : " · " + note)
    }

    /// « Tu as fait **53 séances sur 71**. Tu rates surtout la séance du jeudi. »
    static func sentence(_ history: TrainingHistory, _ metric: TrainingHistory.Metric) -> Sentence? {
        guard !history.known.isEmpty else { return nil }
        if metric == .sessions {
            let done = history.known.reduce(0) { $0 + $1.done }, missed = history.known.reduce(0) { $0 + $1.missed }
            guard done + missed > 0 else { return nil }
            let figure = FrenchCount.count(done, "séance", "séances") + (missed > 0 ? " sur \(done + missed)" : "")
            let most = history.mostMissed().map { " Tu rates surtout la séance du \(TrainingText.longDays[$0 - 1].lowercased())." } ?? ""
            return ("Tu as fait ", figure, "." + most)
        }
        guard let change = history.change(metric) else { return ("Pas encore assez de semaines pour comparer.", "", "") }
        guard abs(change.value) >= (metric == .time ? 60 : 1) else { return ("Aucun vrai changement en \(change.weeksAgo) semaines.", "", "") }
        let figure = number(metric, abs(change.value)), way = change.value > 0 ? "plus" : "moins"
        if metric == .time { return ("Tu t’entraînes ", figure, " de \(way) par semaine qu’il y a \(change.weeksAgo) semaines.") }
        return ("Ton effort est ", figure + (abs(change.value.rounded()) == 1 ? " point" : " points"), " plus \(change.value > 0 ? "haut" : "bas") par semaine qu’il y a \(change.weeksAgo) semaines.")
    }

    static func steps(_ run: TrainingRun) -> String { FrenchCount.count(run.stepsDone, "étape", "étapes") + " sur \(run.stepsTotal)" }
    static func result(_ entry: TrainingHistory.Entry) -> String {
        guard let run = entry.run else { return "Manqué" }
        guard run.finished else { return "Arrêtée · " + steps(run) }
        return TrainingText.length(run.activeSeconds) + " · " + (run.stepsDone == run.stepsTotal ? "tout fait" : steps(run))
    }
    /// « 3 min de plus ». Nil: the first time, or a run that was not finished.
    static func change(_ entry: TrainingHistory.Entry) -> String? {
        entry.change.map { abs($0) < 60 ? "Comme la dernière fois" : TrainingText.length(abs($0)) + ($0 > 0 ? " de plus" : " de moins") }
    }
    static func step(_ step: TrainingRunStep) -> String {
        if step.setsDone >= step.sets { return "Fait" }
        if step.setsDone == 0 { return "Pas fait" }
        return FrenchCount.count(step.setsDone, "série", "séries") + " sur \(step.sets)"
    }
    static func day(_ date: Date) -> String { HomeDate.text(date, "EEE d MMM", .current) }
    static func spoken(_ week: TrainingHistory.Week?, start: Date, _ metric: TrainingHistory.Metric) -> String {
        guard let week else { return JournalTrendsText.week(start) + " : rien d’enregistré" }
        let figure = metric == .sessions ? value(week, metric) + (week.total == 1 ? " séance" : " séances") : value(week, metric)
        return JournalTrendsText.week(start) + " : " + figure + (metric == .sessions && week.missed > 0 ? ", " + FrenchCount.count(week.missed, "manquée", "manquées") : "")
    }
}

/// What « Séances passées » and « Voir le résultat » ask the Journal to open.
@MainActor final class TrainingPast: ObservableObject {
    static let shared = TrainingPast()
    enum Request: Equatable { case all, day(Date) }
    @Published var request: Request?
    /// The run a day opens: the last finished one, else the last one.
    static func run(on day: Date, in runs: [TrainingRun]) -> UUID? {
        let mine = runs.filter { $0.day == GoalongSystemSourceFiles.dayKey(day) }.sorted { $0.startedAt < $1.startedAt }
        return (mine.last(where: \.finished) ?? mine.last)?.id
    }
}
#endif
