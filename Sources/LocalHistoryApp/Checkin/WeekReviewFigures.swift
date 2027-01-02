#if os(macOS)
import Foundation
import LocalHistoryCore

/// The time of the goals on one day, as Goalong measured it.
struct WeekGoalDay: Equatable {
    let day: HabitDay
    var isMeasured = true
    var isPartial = false
    var seconds: [UUID: TimeInterval] = [:]
}

extension WeekGoalDay {
    init(_ value: GoalTimeDay) {
        self.init(day: value.date, isMeasured: value.isMeasured, isPartial: value.isPartial, seconds: value.parts.mapValues(\.seconds))
    }
    /// The time of each goal over these days.
    static func total(_ days: [WeekGoalDay], in range: ClosedRange<HabitDay>) -> [UUID: TimeInterval] {
        days.filter { range.contains($0.day) }.reduce(into: [:]) { sum, day in
            for (goal, seconds) in day.seconds { sum[goal, default: 0] += seconds }
        }
    }
}

/// Six weeks of one goal, the week under review last: its measured time, else the values typed for it.
struct WeekGoalBars: Equatable, Identifiable {
    enum Kind: Equatable {
        case time
        /// The last value typed each week, in its unit, and the target of the goal.
        case values(unit: String, target: Double?)
    }
    struct Bar: Equatable {
        let week: HabitDay
        /// Nil: not known. Never drawn or said as zero.
        let value: Double?
        /// Finished days without a measure (time only).
        var missing = 0
    }
    static let weeks = 6

    let id: UUID
    let title: String
    let side: GoalSide
    let kind: Kind
    let bars: [Bar]

    /// Of the week under review.
    var value: Double? { bars.last?.value }
    var target: Double? { if case .values(_, let target) = kind { return target }; return nil }
    /// The full height of the bars.
    var top: Double { max(target ?? 0, bars.compactMap(\.value).max() ?? 0) }
    /// The bars whose figure is written: the first known, the greatest, the last. All six would be too small to read.
    var labelled: Set<Int> {
        let known = bars.indices.filter { bars[$0].value != nil }
        return Set([known.first, known.max { (bars[$0].value ?? 0) < (bars[$1].value ?? 0) }, bars.indices.last].compactMap { $0 })
    }
    var missing: Int { bars.reduce(0) { $0 + $1.missing } }

    /// Two at most: the goal chosen the week before first, then the greatest time; the second is on the other side when there is one.
    static func pick(_ rules: GoalRules, days: [WeekGoalDay], week: HabitDay, first: UUID?) -> [WeekGoalBars] {
        let all = rules.book.goals.filter { $0.status != .dropped }.compactMap { bars($0, rules, days, week) }
        func rank(_ row: WeekGoalBars) -> (Int, Int, Double) {
            let isTime = row.kind == .time
            return (row.id == first ? 0 : 1, (row.value ?? 0) > 0 ? 0 : 1, isTime ? -(row.value ?? 0) : 0)
        }
        let sorted = all.enumerated().sorted { a, b in
            let left = rank(a.element), right = rank(b.element)
            return left == right ? a.offset < b.offset : left < right
        }.map(\.element)
        guard let top = sorted.first else { return [] }
        let rest = sorted.dropFirst()
        let second = rest.first { $0.side != top.side && ($0.value ?? 0) > 0 } ?? rest.first
        return [top] + (second.map { [$0] } ?? [])
    }

    private static func bars(_ goal: Goal, _ rules: GoalRules, _ days: [WeekGoalDay], _ week: HabitDay) -> WeekGoalBars? {
        let starts = (0..<weeks).reversed().map { week - 7 * $0 }
        func row(_ kind: Kind, _ bars: [Bar]) -> WeekGoalBars? {
            guard bars.contains(where: { ($0.value ?? 0) > 0 }) else { return nil }
            return WeekGoalBars(id: goal.id, title: goal.title, side: rules.side(goal), kind: kind, bars: bars)
        }
        let time = row(.time, starts.map { start in
            let read = days.filter { (start...(start + 6)).contains($0.day) }, known = read.filter(\.isMeasured)
            let sum: TimeInterval = known.reduce(0) { $0 + ($1.seconds[goal.id] ?? 0) }
            return Bar(week: start, value: known.isEmpty ? nil : sum < 60 ? 0 : sum, missing: read.filter { !$0.isMeasured && $0.day < rules.today }.count)
        })
        let points = rules.book.values(goal.id)
        let values = goal.measure.flatMap { measure in
            row(.values(unit: measure.unit, target: measure.target), starts.map { start in
                Bar(week: start, value: points.last { (start...(start + 6)).contains($0.day) }?.value)
            })
        }
        return [time, values].compactMap { $0 }.first { ($0.value ?? 0) > 0 } ?? time ?? values
    }
}

/// The goal whose time changed the most since the week before, over the finished days known in both weeks.
struct WeekGoalChange: Equatable {
    let title: String
    let seconds: TimeInterval
    let days: Int
    /// Under it, it is not worth a sentence.
    static let least: TimeInterval = 900

    static func greatest(_ book: GoalBook, days: [WeekGoalDay], week: HabitDay, today: HabitDay) -> WeekGoalChange? {
        func whole(_ day: HabitDay) -> WeekGoalDay? { days.first { $0.day == day && $0.isMeasured && !$0.isPartial } }
        var gaps: [UUID: TimeInterval] = [:], compared = 0
        for day in week.week where day < today {
            guard let now = whole(day), let was = whole(day - 7) else { continue }
            compared += 1
            for (goal, seconds) in now.seconds { gaps[goal, default: 0] += seconds }
            for (goal, seconds) in was.seconds { gaps[goal, default: 0] -= seconds }
        }
        let changes = book.goals.filter { $0.status != .dropped }.map { WeekGoalChange(title: $0.title, seconds: gaps[$0.id] ?? 0, days: compared) }
        return changes.filter { abs($0.seconds) >= least }.max { abs($0.seconds) < abs($1.seconds) }
    }
}

/// The sentence at the top of the week: one real figure, and what it is compared to.
struct WeekSentence: Equatable {
    let before: String
    let strong: String
    let after: String
    var text: String { before + strong + after }

    init(work: WeekWork, change: WeekGoalChange?, isCurrent: Bool) {
        func compared(_ days: Int) -> String {
            " que la semaine d’avant" + (days == 7 ? "." : ", sur \(FrenchCount.count(days, "jour comparable", "jours comparables")).")
        }
        func gap(_ seconds: TimeInterval) -> String { "\(WeekReviewText.duration(abs(seconds))) de \(seconds > 0 ? "plus" : "moins")" }
        let when = isCurrent ? "cette semaine" : "cette semaine-là"
        if let change {
            (before, strong, after) = ("Tu as passé ", "\(gap(change.seconds)) sur « \(change.title) »", compared(change.days))
        } else if let change = work.change, abs(change.seconds) >= WeekGoalChange.least {
            (before, strong, after) = ("Tu as travaillé ", gap(change.seconds), compared(change.days))
        } else if let seconds = work.seconds {
            (before, strong, after) = ("Tu as travaillé ", WeekReviewText.duration(seconds), " \(when).")
        } else if work.unsorted.isEmpty {
            (before, strong, after) = ("Goalong n’a rien mesuré \(when).", "", "")
        } else {
            (before, strong, after) = ("Ton temps n’est pas encore classé \(when).", "", "")
        }
    }
}

/// The work of a month. The average is over the days known, so two months of unequal length or holes compare.
struct MonthWork: Equatable {
    /// Under it, an average says nothing.
    static let least = 5
    /// Measured, and nobody said whether it was work.
    let toClassify: TimeInterval
    let seconds: TimeInterval?
    /// Days whose work is known, today left out of the average.
    let days: Int
    let missing: Int
    let average: TimeInterval?
    let before: TimeInterval?

    init(_ days: [WeekWork.Day], before: [WeekWork.Day], today: HabitDay) {
        func time(_ day: WeekWork.Day) -> TimeInterval? { if case .time(let value) = day.seen { return value }; return nil }
        func average(_ days: [WeekWork.Day]) -> TimeInterval? {
            let known = days.filter { $0.day < today && !$0.isPartial }.compactMap(time)
            return known.count < Self.least ? nil : known.reduce(0, +) / Double(known.count)
        }
        let past = days.filter { $0.day <= today }, known = past.compactMap(time)
        seconds = known.isEmpty ? nil : known.reduce(0, +)
        self.days = known.count
        toClassify = past.reduce(0) { $0 + $1.toClassify }
        missing = past.filter { $0.day < today && $0.seen == .nothing }.count
        self.average = average(past)
        self.before = average(before)
    }
}

extension WeekReviewText {
    static func value(_ value: Double?, _ kind: WeekGoalBars.Kind, withUnit: Bool = false) -> String {
        guard let value else { return "–" }
        switch kind {
        case .time: return duration(value)
        case .values(let unit, _): return withUnit ? GoalText.quantity(value, unit) : GoalText.value(value, unit)
        }
    }
    static func target(_ goal: WeekGoalBars) -> String? {
        guard case .values(let unit, let target?) = goal.kind else { return nil }
        return "Cible : \(GoalText.quantity(target, unit))"
    }
    static func missing(_ count: Int) -> String { FrenchCount.count(count, "jour sans mesure", "jours sans mesure") }
    /// « 14 juil. : 6 h 30, 2 jours sans mesure ».
    static func bar(_ bar: WeekGoalBars.Bar, _ kind: WeekGoalBars.Kind) -> String {
        let unknown = kind == .time ? "pas mesuré" : "rien de noté"
        let figure = bar.value == nil ? unknown : value(bar.value, kind, withUnit: true)
        return "\(bar.week.text("d MMM")) : \(figure)" + (bar.value != nil && bar.missing > 0 ? ", \(missing(bar.missing))" : "")
    }
    static func spoken(_ goal: WeekGoalBars) -> String {
        ([goal.title, target(goal), "six semaines"].compactMap { $0 } + goal.bars.map { bar($0, goal.kind) }).joined(separator: ". ")
    }
    /// « ↑ 20 min depuis novembre », « Comme en novembre ». Nil: one of the two is not known.
    static func change(_ work: MonthWork, before month: String) -> String? {
        guard let now = work.average, let was = work.before else { return nil }
        return abs(now - was) < 60 ? "Comme en \(month)" : "\(now > was ? "↑" : "↓") \(duration(abs(now - was))) depuis \(month)"
    }
}
#endif
