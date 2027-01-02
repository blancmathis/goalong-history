#if os(macOS)
import Foundation
import LocalHistoryCore

/// What the routines say of a day: read only, no clock of its own.
struct RoutineRules: Equatable {
    let book: RoutineBook
    let today: HabitDay
    /// The minute of the day.
    let minute: Int

    /// After midnight and before 4 h, an evening goes on: it belongs to the day before.
    static let night = 4 * 60, evening = 17 * 60, noon = 12 * 60

    func routine(_ id: UUID) -> Routine? { book.routines.first { $0.id == id } }
    /// The day a routine is for, now.
    func day(_ routine: Routine) -> HabitDay { minute < Self.night && routine.order >= Self.evening ? today - 1 : today }

    // MARK: Days

    func isAsked(_ routine: Routine, _ day: HabitDay) -> Bool { day >= routine.created && routine.days.contains(day.weekday) }

    func mark(_ routine: Routine, _ day: HabitDay) -> HabitMark {
        if let run = book.run(routine.id, day) { return run.isKept ? .done : .part(run.share) }
        if let place = place(routine), place.day == day, place.results.contains(where: { $0.by != nil }) {
            return .part(Double(place.results.filter { $0.by != nil }.count) / Double(max(1, routine.steps.count)))
        }
        guard isAsked(routine, day) else { return .rest }
        let now = self.day(routine)
        return day > now ? .ahead : day == now ? .open : .missed
    }
    func place(_ routine: Routine) -> RoutinePlace? {
        guard let place = book.place, place.routineID == routine.id, place.day == day(routine) else { return nil }
        return place
    }
    /// Followed today, whatever was passed over: it is not proposed again.
    func isDone(_ routine: Routine) -> Bool { book.run(routine.id, day(routine)) != nil }
    /// Followed today for more than half of its steps: the day counts.
    func isKept(_ routine: Routine) -> Bool { book.run(routine.id, day(routine))?.isKept == true }
    /// « 3 étapes sur 8 »: followed today, and too little to count.
    func partial(_ routine: Routine) -> String? {
        guard let run = book.run(routine.id, day(routine)), !run.isKept else { return nil }
        return "\(FrenchCount.count(run.done, "étape", "étapes")) sur \(run.total)"
    }
    /// The first day it is asked, from today.
    func first(_ routine: Routine) -> HabitDay? { (0...7).map { today + $0 }.first { isAsked(routine, $0) } }

    /// « 4 / 5 »: the days kept of this week, over the days asked since the routine exists.
    func week(_ routine: Routine) -> (kept: Int, asked: Int) {
        let days = today.week, kept = days.filter { book.run(routine.id, $0)?.isKept == true }
        return (kept.count, Set(days.filter { isAsked(routine, $0) }).union(kept).count)
    }

    struct Fortnight: Equatable {
        var days: [HabitDay]
        var kept: Int
        var asked: Int
        /// The mean of the days that were followed.
        var seconds: Int?
    }
    /// The 14 last days. Today counts once it is done.
    func fortnight(_ routine: Routine) -> Fortnight {
        let last = day(routine), days = (0..<14).map { last - (13 - $0) }, runs = days.compactMap { book.run(routine.id, $0) }
        let asked = days.filter { isAsked(routine, $0) && ($0 != last || book.run(routine.id, $0) != nil) }
        return Fortnight(days: days, kept: runs.filter(\.isKept).count, asked: Set(asked).union(runs.map(\.day)).count,
                         seconds: runs.isEmpty ? nil : runs.reduce(0) { $0 + $1.seconds } / runs.count)
    }

    /// The step passed over most, from three times in the 14 last runs.
    func skipped(_ routine: Routine) -> (step: Routine.Step, times: Int)? {
        let runs = book.runs(routine.id).suffix(14)
        return routine.steps.map { step in (step, runs.filter { $0.steps.contains { $0.id == step.id && $0.by == nil } }.count) }
            .filter { $0.1 >= 3 }.max { $0.1 < $1.1 }
    }

    // MARK: Which one

    /// In the order of the day.
    var ordered: [Routine] { book.routines.sorted { ($0.order, $0.name) < ($1.order, $1.name) } }
    var mornings: [Routine] { ordered.filter { $0.order < Self.noon } }
    var others: [Routine] { ordered.filter { $0.order >= Self.noon } }

    struct Next: Equatable {
        let routine: Routine
        /// 0: today.
        let days: Int
        /// From one hour before its time to seven hours after.
        let isDue: Bool
        let isLive: Bool
    }
    /// The one in progress; else the next one of today after the last one done; else the first of the days to come.
    var next: Next? {
        if let place = book.place, let routine = routine(place.routineID), place.day == day(routine) {
            return Next(routine: routine, days: 0, isDue: true, isLive: true)
        }
        let clock = minute < Self.night ? minute + 1_440 : minute, now = minute < Self.night ? today - 1 : today
        let asked = ordered.filter { isAsked($0, now) && !$0.steps.isEmpty }
        let last = asked.lastIndex { book.run($0.id, now) != nil } ?? -1
        if let routine = asked.dropFirst(last + 1).first(where: { clock < $0.order + 420 }) {
            return Next(routine: routine, days: 0, isDue: clock >= routine.order - 60, isLive: false)
        }
        for days in 1...7 {
            guard let routine = ordered.first(where: { isAsked($0, now + days) && !$0.steps.isEmpty }) else { continue }
            return Next(routine: routine, days: (now + days) - today, isDue: false, isLive: false)
        }
        return nil
    }
    var due: Next? { next.flatMap { $0.isDue ? $0 : nil } }

    /// Today’s share in « x sur y ».
    var count: (done: Int, due: Int) {
        let asked = book.routines.filter { !$0.steps.isEmpty && (isAsked($0, day($0)) || isKept($0)) }
        return (asked.filter(isKept).count, asked.count)
    }

    /// Its block in the calendar: in fives of minutes, ten at least.
    static func length(_ routine: Routine) -> Int { max(10, 5 * Int((Double(routine.seconds) / 300).rounded(.up))) }
}

enum RoutineText {
    /// « Routine du matin »; a name of its own stays as it is.
    static func title(_ routine: Routine) -> String { title(routine.name) }
    static func title(_ name: String) -> String {
        switch name.lowercased() {
        case "matin": return "Routine du matin"
        case "soir": return "Routine du soir"
        default: return name
        }
    }
    /// The minutes typed for a step: from 1 to 180. Nil: it is no length.
    static func minutes(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { (1...Routine.longestStep / 60).contains($0) ? $0 : nil }
    }
    /// Nothing is cut behind the back of the person: it is said, and they shorten it.
    static func tooLong(_ text: String, _ limit: Int) -> String? {
        let over = text.trimmingCharacters(in: .whitespacesAndNewlines).count - limit
        return over > 0 ? "Trop long de \(FrenchCount.count(over, "lettre", "lettres")). Raccourcis un peu." : nil
    }
    static func length(_ seconds: Int) -> String {
        seconds == 0 ? "–" : seconds < 60 ? "\(seconds) s" : BlockingFormat.duration(minutes: Int((Double(seconds) / 60).rounded(.up)))
    }
    static func length(_ routine: Routine) -> String {
        let time = routine.seconds == 0 ? "" : length(routine.seconds)
        return [time, routine.hasTraining ? "entraînement" : ""].filter { !$0.isEmpty }.joined(separator: " + ")
    }
    static func size(_ routine: Routine) -> String {
        [FrenchCount.count(routine.steps.count, "étape", "étapes"), length(routine)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    static func start(_ routine: Routine) -> String {
        let hour = GoalongUIFormat.time(minuteOfDay: routine.minute)
        switch routine.start {
        case .time: return "À \(hour)"
        case .wake: return "Au réveil, vers \(hour)"
        case .mac: return "Quand j’ouvre mon Mac"
        }
    }
    static func days(_ days: [Int]) -> String { Set(days) == Set(Habit.everyDay) ? "Tous les jours" : HabitText.days(days) }
    static func detail(_ routine: Routine) -> String { "\(start(routine)) · \(days(routine.days))" }
    static func by(_ step: Routine.Step) -> String {
        step.kind == .own ? (step.check == .timer ? "Minuteur" : "Toi") : step.kind == .breathe ? "Minuteur" : "Goalong"
    }
    static func by(_ by: RoutineRun.By?) -> String {
        switch by {
        case .you: return "Toi"
        case .timer: return "Minuteur"
        case .goalong: return "Goalong"
        case nil: return "Passé"
        }
    }
    static func skipped(_ steps: [RoutineRun.Step]) -> String? {
        let names = steps.filter { $0.by == nil }.map(\.name)
        return names.isEmpty ? nil : "Passé : \(names.joined(separator: ", "))"
    }
    static func went(_ run: RoutineRun) -> String {
        run.done >= run.total ? "fait" : "\(run.done) sur \(run.total) \(FrenchCountWords.done(run.done))"
    }
    /// « Aujourd’hui à 22:00 », « Demain à 07:00 », « Lundi à 07:00 ».
    static func when(_ next: RoutineRules.Next, today: HabitDay) -> String {
        let day = next.days == 0 ? "Aujourd’hui" : next.days == 1 ? "Demain" : (today + next.days).text("EEEE").capitalized
        return next.routine.start == .mac ? "\(day), quand tu ouvres ton Mac" : "\(day) à \(GoalongUIFormat.time(minuteOfDay: next.routine.minute))"
    }
}
#endif
