#if os(macOS)
import Foundation
import LocalHistoryCore

/// One day of one habit.
enum HabitMark: Equatable {
    /// Before the habit existed, or not asked this day.
    case rest
    /// Asked, later this week.
    case ahead
    case done
    /// Measured, under the target: how much of it (0…1).
    case part(Double)
    case missed
    /// Today, nothing yet.
    case open
    /// Goalong did not see this day: neither done nor missed.
    case unmeasured
}

/// The rules of the habits (objectifs-habitudes-spec.md §7.4 to 7.6). Pure: everything they need is given.
struct HabitRules {
    let book: HabitBook
    let measures: HabitMeasures
    let today: HabitDay
    private let ticks: [UUID: Set<HabitDay>]
    /// What the person counted.
    private let said: [UUID: [HabitDay: Int]]

    init(book: HabitBook, measures: HabitMeasures = HabitMeasures(), today: HabitDay) {
        self.book = book; self.measures = measures; self.today = today
        ticks = Dictionary(book.habits.map { ($0.id, book.ticks($0.id)) }) { first, _ in first }
        said = Dictionary(book.habits.filter { !$0.kind.isTicked }.compactMap { habit in
            book.amounts?[habit.id.uuidString].map { days in
                (habit.id, Dictionary(days.compactMap { key, value in HabitDay(key: key).map { ($0, value) } }) { first, _ in first })
            }
        }) { first, _ in first }
    }

    // MARK: One day

    /// Minutes or times of this day: counted by the person, where nothing said is zero, or by Goalong, where it is unknown.
    func amount(_ habit: Habit, _ day: HabitDay) -> HabitMeasures.Amount? {
        guard !habit.kind.isTicked else { return nil }
        guard habit.target(on: day).by == .person else { return measures.amount(habit.kind, day) }
        return .init(value: Double(said[habit.id]?[day] ?? 0))
    }

    /// Asked on this very day: a count per week never is.
    func isDue(_ habit: Habit, _ day: HabitDay) -> Bool {
        guard day >= habit.created, !habit.isStopped(on: day) else { return false }
        let target = habit.target(on: day)
        switch habit.kind {
        case .count: return target.per == .day
        case .plan: return !session(habit, day).isEmpty
        case .simple, .time: return target.weekdays.contains(day.weekday)
        }
    }

    /// What one day asks of a measured habit. A count per week is spread over five days.
    func aim(_ habit: Habit, _ day: HabitDay) -> Double {
        let target = habit.target(on: day)
        switch habit.kind {
        case .simple, .plan: return 1
        case .time: return Double(target.minutes ?? 1)
        case .count:
            let times = Double(target.times ?? 1)
            return target.per == .week ? (times / 5).rounded(.up) : times
        }
    }

    func mark(_ habit: Habit, _ day: HabitDay) -> HabitMark {
        let due = isDue(habit, day)
        if habit.kind.isTicked {
            // Ticked on a day off: done all the same.
            if day >= habit.created, ticks[habit.id]?.contains(day) == true { return .done }
            guard due else { return .rest }
            return day > today ? .ahead : day == today ? .open : .missed
        }
        let weekly = habit.kind == .count && habit.target(on: day).per == .week
        // Counted by the person on a day off: it counts all the same.
        let extra = habit.target(on: day).by == .person && (said[habit.id]?[day] ?? 0) > 0
        guard day >= habit.created, due || weekly || extra else { return .rest }
        if day > today { return due ? .ahead : .rest }
        let aim = aim(habit, day)
        guard let amount = amount(habit, day) else { return .unmeasured }
        if amount.value >= aim { return .done }
        if day < today, due, amount.value + amount.unseen >= aim { return .unmeasured }
        if amount.value > 0 { return .part(amount.value / aim) }
        return weekly ? .rest : day == today ? .open : .missed
    }

    /// Asked, over, not done, and Goalong was there to see it.
    func isMiss(_ habit: Habit, _ day: HabitDay) -> Bool {
        guard day < today, isDue(habit, day) else { return false }
        switch mark(habit, day) {
        case .missed, .part: return true
        default: return false
        }
    }

    // MARK: Today and the week

    /// « 2 sur 7 ». A habit Goalong cannot measure today is in neither figure.
    var day: (done: Int, due: Int) {
        var done = 0, due = 0
        for habit in book.habits where isDue(habit, today) {
            switch mark(habit, today) {
            case .unmeasured: break
            case .done: done += 1; due += 1
            default: due += 1
            }
        }
        return (done, due)
    }

    struct Total: Equatable { var got: Double; var aim: Double }

    /// The week of a day, Monday to Sunday. Nil: a measured habit with no measured day.
    func week(_ habit: Habit, of day: HabitDay) -> Total? {
        let days = day.week.filter { $0 >= habit.created }
        switch habit.kind {
        case .simple, .plan:
            let due = days.filter { isDue(habit, $0) && !isMovedAway(habit, $0) }.count, done = days.filter { ticks[habit.id]?.contains($0) == true }.count
            return Total(got: Double(due == 0 ? done : min(done, due)), aim: Double(due))
        case .time:
            let due = days.filter { isDue(habit, $0) }, read = (habit.isByPerson ? days : due).compactMap { amount(habit, $0)?.value }
            guard !read.isEmpty else { return nil }
            return Total(got: read.reduce(0, +), aim: due.reduce(0) { $0 + aim(habit, $1) })
        case .count:
            let read = days.compactMap { amount(habit, $0)?.value }
            guard !read.isEmpty else { return nil }
            let target = habit.target(on: min(max(today, habit.created), day.monday + 6)), times = Double(target.times ?? 1)
            return Total(got: read.reduce(0, +), aim: target.per == .day ? times * 7 : times)
        }
    }

    /// Before it, nothing is known of this habit.
    private func firstRead(_ habit: Habit) -> HabitDay { habit.isMeasured ? max(habit.created, measures.first ?? today) : habit.created }

    struct Streak: Equatable {
        var days: Int
        /// Goalong read nothing before: there may be more.
        var isAtLeast = false
    }

    /// « 5 d’affilée »: the done days since the last reset. One miss keeps it, two asked misses in a row put it back to
    /// zero. A day off, a day not measured and today not done yet count for nothing. Nil for a count per week.
    func streak(_ habit: Habit) -> Streak? {
        if habit.kind == .count, habit.target.per == .week { return nil }
        let first = firstRead(habit)
        var run = 0, misses = 0, reset = false
        for number in first.number...max(first.number, today.number) {
            let day = HabitDay(number: number)
            guard isDue(habit, day) else { continue }
            if mark(habit, day) == .done { run += 1; misses = 0 } else if isMiss(habit, day) {
                misses += 1
                if misses == 2 { run = 0; reset = true }
            }
        }
        return Streak(days: run, isAtLeast: !reset && run > 0 && first > habit.created)
    }

    /// The last 30 days, today last.
    func month(_ habit: Habit) -> [HabitMark] { (0..<30).map { mark(habit, today - 29 + $0) } }

    // MARK: Advice

    /// « Tu atteins 3 h la plupart des jours. On part de là ? »: two misses in a row and a usual time under the target.
    func easier(_ habit: Habit) -> Int? {
        guard habit.kind == .time, let aim = habit.target.minutes, missedTwice(habit) else { return nil }
        let first = firstRead(habit)
        guard first < today else { return nil }
        let days = (first.number..<today.number).map(HabitDay.init(number:)).filter { isDue(habit, $0) && mark(habit, $0) != .unmeasured }
        let minutes = days.compactMap { amount(habit, $0)?.value }.sorted(by: >)
        guard !minutes.isEmpty else { return nil }
        let usual = minutes[min(minutes.count - 1, max(0, Int((0.62 * Double(minutes.count)).rounded(.up)) - 1))]
        let rounded = Int(usual / 30) * 30
        return rounded >= 30 && rounded < aim ? rounded : nil
    }

    func missedTwice(_ habit: Habit) -> Bool {
        var misses = 0, day = today - 1
        let first = firstRead(habit)
        while day >= first, misses < 2 {
            if isDue(habit, day) {
                if mark(habit, day) == .done { return false }
                if isMiss(habit, day) { misses += 1 }
            }
            day = day - 1
        }
        return misses >= 2
    }

    /// One at a time, on the page: the first habit in trouble whose advice was not refused in the last seven days.
    var advice: (habit: Habit, minutes: Int)? {
        for habit in book.habits {
            if let refused = book.refused[habit.id.uuidString], today - refused < 7 { continue }
            if let minutes = easier(habit) { return (habit, minutes) }
        }
        return nil
    }
}

// MARK: - Score

/// « Ta journée »: the habits asked that day, weighed by kind, out of 100 (home-spec.md §3.3).
struct HabitScore: Equatable {
    struct Line: Identifiable, Equatable {
        let id: UUID
        let name: String
        /// « 5 h 25 sur 6 h »; nil for a habit that is ticked.
        let measure: String?
        let got: Int
        let of: Int
    }
    let day: HabitDay
    let lines: [Line]
    var total: Int { lines.reduce(0) { $0 + $1.got } }

    static func weight(_ kind: Habit.Kind) -> Double { kind == .time ? 50 : kind == .plan ? 30 : 20 }

    /// Whole points that make exactly 100: a kind keeps its weight, shared between its habits.
    static func points(_ kinds: [Habit.Kind]) -> [Int] {
        guard !kinds.isEmpty else { return [] }
        // Counts and ticks are one kind here: « les autres ».
        let weights = kinds.map(weight), sum = Set(weights).reduce(0, +)
        let exact = weights.map { weight in 100 * weight / sum / Double(weights.filter { $0 == weight }.count) }
        var whole = exact.map { Int($0) }
        let order = exact.indices.sorted { (exact[$0] - Double(whole[$0]), -$0) > (exact[$1] - Double(whole[$1]), -$1) }
        for index in order.prefix(100 - whole.reduce(0, +)) { whole[index] += 1 }
        return whole
    }
    /// All the points when it is done, else at least one is missing.
    static func got(_ points: Int, fraction: Double) -> Int {
        fraction >= 1 ? points : min(max(0, points - 1), max(0, Int((Double(points) * fraction).rounded())))
    }
}

extension HabitRules {
    /// Nil: nothing was asked, or nothing of it could be measured. Never a zero in that case.
    /// Health is a bonus: out of the score, unless there is nothing else.
    func score(_ day: HabitDay, isHealth: (Habit) -> Bool = { _ in false }) -> HabitScore? {
        guard day <= today else { return nil }
        let asked = book.habits.filter { isDue($0, day) && mark($0, day) != .unmeasured }
        // « Only health » is about the person's habits, not about this one day.
        let onlyHealth = book.habits.filter { !$0.isStopped(on: day) }.allSatisfy(isHealth), habits = onlyHealth ? asked : asked.filter { !isHealth($0) }
        guard !habits.isEmpty else { return nil }
        // Twenty minutes of reading do not weigh as a day of work: what the person counts weighs as a tick.
        let points = HabitScore.points(habits.map { $0.isByPerson ? .simple : $0.kind })
        return HabitScore(day: day, lines: zip(habits, points).map { habit, points in
            let value = amount(habit, day)?.value ?? 0, aim = aim(habit, day)
            let fraction = mark(habit, day) == .done ? 1 : habit.kind.isTicked ? 0 : value / aim
            return .init(id: habit.id, name: habit.name, measure: HabitText.measure(habit, value: value, aim: aim),
                         got: HabitScore.got(points, fraction: fraction), of: points)
        })
    }

    /// The mean of the finished days of a period that ends today; today counts once it is over.
    func mean(days: Int, isHealth: (Habit) -> Bool = { _ in false }) -> Int? {
        let values = (1..<max(2, days)).compactMap { score(today - $0, isHealth: isHealth)?.total }
        return Self.mean(values)
    }
    static func mean(_ values: [Int]) -> Int? {
        values.isEmpty ? nil : Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    /// « Une journée compte quand tu atteins au moins un objectif du jour. » A day that asked nothing, or that Goalong did
    /// not see, neither adds nor breaks.
    var series: Int {
        guard let first = book.habits.map(\.created).min(), first <= today else { return 0 }
        var run = 0, day = today
        while day >= first {
            let marks = book.habits.filter { isDue($0, day) }.map { mark($0, day) }
            if marks.contains(.done) { run += 1 } else if day < today, !marks.isEmpty, !marks.contains(.unmeasured) { return run }
            day = day - 1
        }
        return run
    }
}

/// The words of the figures.
enum HabitText {
    static func minutes(_ value: Double) -> String { DashboardFormatters.duration(minutes: Int(value.rounded(.down))) }
    static func number(_ value: Double) -> String { GoalongUIFormat.number(Int(value)) }
    /// The times of the person stay in minutes under two hours: « 90 min ».
    static func amount(_ habit: Habit, _ value: Double) -> String {
        guard habit.kind == .time else { return number(value) }
        return habit.isByPerson && (60..<120).contains(value) ? "\(Int(value)) min" : minutes(value)
    }

    static func measure(_ habit: Habit, value: Double, aim: Double) -> String? {
        switch habit.kind {
        case .simple, .plan: return nil
        case .time, .count: return "\(amount(habit, value)) sur \(amount(habit, aim))"
        }
    }
    static func days(_ weekdays: [Int]) -> String {
        let days = Set(weekdays)
        if days == Set(Habit.everyDay) { return "Chaque jour" }
        if days == Set(Habit.workDays) { return "En semaine" }
        let names = days.sorted().map { HabitDay.short[$0 - 1] }.joined(separator: ", ")
        return days.count == 1 ? names : "\(days.count)× par semaine · \(names)"
    }
    /// The grey line under the name.
    static func detail(_ habit: Habit) -> String {
        let target = habit.target
        switch habit.kind {
        case .simple:
            let parts = [habit.anchor.isEmpty ? days(target.weekdays) : habit.anchor, habit.mini.isEmpty ? "" : "au minimum \(habit.mini)"]
            return parts.filter { !$0.isEmpty }.joined(separator: " · ")
        case .time:
            let time = "\(amount(habit, Double(target.minutes ?? 0))) par jour"
            guard habit.isByPerson, !habit.anchor.isEmpty else { return "\(time) · \(days(target.weekdays))" }
            return [time, Set(target.weekdays) == Set(Habit.everyDay) ? "" : days(target.weekdays), habit.anchor].filter { !$0.isEmpty }.joined(separator: " · ")
        case .count: return "\(target.times ?? 0) \(target.per == .day ? "par jour" : "par semaine")"
        case .plan: return days(target.weekdays)
        }
    }
    static func streak(_ value: HabitRules.Streak) -> String? {
        value.days == 0 ? nil : (value.isAtLeast ? "au moins " : "") + "\(value.days) d’affilée"
    }
    /// What VoiceOver says of one day.
    static func spoken(_ mark: HabitMark) -> String {
        switch mark {
        case .rest: return "rien de prévu"
        case .ahead: return "prévu"
        case .done: return "fait"
        case .part(let share): return GoalongUIFormat.percent(Int(share * 100))
        case .missed: return "pas fait"
        case .open: return "à faire"
        case .unmeasured: return "non mesuré"
        }
    }
}
#endif
