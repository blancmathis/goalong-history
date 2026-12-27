#if os(macOS)
import Foundation
import LocalHistoryCore

/// Where the goals stand on one day. No clock and no file: the same book gives the same answer.
struct GoalRules: Equatable {
    let book: GoalBook
    let today: HabitDay

    // MARK: The tree

    /// A goal under none that is active stands by itself.
    func parent(_ goal: Goal) -> Goal? { book.goal(goal.parentID).flatMap { $0.status == .active ? $0 : nil } }
    var tops: [Goal] { book.goals.filter { $0.status == .active && parent($0) == nil } }
    /// Those under it, the one that asks most first.
    func children(_ id: UUID) -> [Goal] { sorted(book.goals.filter { $0.status == .active && $0.parentID == id }) }
    /// Everything under it, whatever the level, active or in the same state as it.
    func descendants(_ id: UUID, _ status: Goal.Status = .active) -> [Goal] {
        var found: [Goal] = [], next = [id]
        while let parent = next.popLast() {
            let below = book.goals.filter { $0.parentID == parent && $0.status == status }
            found += below
            next += below.map(\.id)
        }
        return found
    }
    /// The goal at the top says it for all of those under it.
    func side(_ goal: Goal) -> GoalSide {
        var goal = goal
        while let next = parent(goal) { goal = next }
        return goal.side
    }
    /// Where a goal can go: neither itself, nor one of its own.
    func places(for id: UUID) -> [Goal] {
        let own = Set(descendants(id).map(\.id))
        return book.goals.filter { $0.status == .active && $0.id != id && !own.contains($0.id) }
    }
    func finished(under id: UUID) -> [Goal] { book.goals.filter { $0.status == .finished && $0.parentID == id } }
    /// The drawers: a goal put aside with its parent is said once, by the parent.
    func drawer(_ status: Goal.Status) -> [Goal] {
        book.goals.filter { $0.status == status && book.goal($0.parentID)?.status != status }
            .sorted { ($0.closed ?? $0.created) > ($1.closed ?? $1.created) }
    }
    func actions(_ id: UUID) -> [GoalAction] { book.actions.filter { $0.goalID == id } }
    func openActions(_ id: UUID) -> Int { book.actions.filter { $0.goalID == id && $0.done == nil }.count }

    // MARK: The way

    /// A goal to finish, with a value and a target.
    struct Way: Equatable {
        let start: Double, value: Double, target: Double
        /// 0 … 100.
        let percent: Int
        /// The plan for today, in the unit and in percent; nil without a date.
        let plan: Double?, planPercent: Int?
        /// Days between the day the plan reached this value and today: under zero, late.
        let gap: Int?
        let reached: Bool
    }

    static func start(first: Double, target: Double) -> Double { first >= 0 && first < target / 2 ? 0 : first }
    static func percent(_ value: Double, start: Double, target: Double) -> Int {
        guard target != start else { return 0 }
        return Int(min(100, max(0, (100 * (value - start) / (target - start)).rounded())))
    }

    func way(_ goal: Goal, on day: HabitDay? = nil) -> Way? {
        let day = day ?? today, points = book.values(goal.id).filter { $0.day <= day }
        guard goal.kind == .finish, let target = goal.measure?.target, let first = points.first, let last = points.last else { return nil }
        let start = Self.start(first: first.value, target: target), value = last.value
        let reached = target == start ? value == target : (value - start) / (target - start) >= 1
        var plan: Double?, gap: Int?
        // A straight line from the first value to the target on its day.
        if let due = goal.due, due > first.day {
            let length = Double(due - first.day), rise = target - first.value
            plan = first.value + rise * min(1, max(0, Double(day - first.day) / length))
            if rise != 0 {
                let share = min(1, max(0, (value - first.value) / rise))
                gap = (first.day + Int((share * length).rounded())) - day
            }
        }
        return Way(start: start, value: value, target: target, percent: Self.percent(value, start: start, target: target),
                   plan: plan, planPercent: plan.map { Self.percent($0, start: start, target: target) }, gap: gap, reached: reached)
    }

    /// « +4 pts en 7 jours »: only when a value was typed in these days, and another before them.
    func gain(_ goal: Goal, days: Int = 7) -> Int? {
        let from = today - days, points = book.values(goal.id)
        guard points.contains(where: { $0.day > from && $0.day <= today }), let now = way(goal), let before = way(goal, on: from) else { return nil }
        return now.percent - before.percent
    }

    enum State: Equatable {
        case reached, late(Int), ahead(Int), onTime
        /// Nothing measured yet, or no date to compare with.
        case none
    }
    func state(_ goal: Goal) -> State {
        guard let way = way(goal) else {
            if goal.kind == .finish, let due = goal.due, due < today { return .late(today - due) }
            return .none
        }
        if way.reached { return .reached }
        guard let gap = way.gap else { return .none }
        return gap <= -7 ? .late(-gap) : gap >= 7 ? .ahead(gap) : .onTime
    }

    // MARK: Effort

    func effort(_ goal: Goal) -> Double {
        guard case .late(let days) = state(goal) else { return 0 }
        return Double(days) / Double(max(1, goal.due.map { $0 - today } ?? 365))
    }
    /// Its own, or the one of the latest goal under it.
    private func weight(_ goal: Goal) -> Double { ([goal] + descendants(goal.id)).map(effort).max() ?? 0 }
    /// The greatest effort first; as written otherwise.
    func sorted(_ goals: [Goal]) -> [Goal] {
        goals.enumerated().map { ($0.offset, weight($0.element), $0.element) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.2)
    }

    /// The one Otto speaks about: late, the side of the time first, one without an open goal under it first, then the effort.
    var first: Goal? {
        guard book.quiet != today else { return nil }
        let late = book.goals.filter { goal in
            guard goal.status == .active, case .late = state(goal), way(goal) != nil else { return false }
            return true
        }
        return late.enumerated().min { a, b in
            func rank(_ goal: Goal) -> (Int, Int) { (side(goal) == .time ? 0 : 1, children(goal.id).isEmpty ? 0 : 1) }
            let (x, y) = (rank(a.element), rank(b.element)), (e, f) = (effort(a.element), effort(b.element))
            return x != y ? x < y : e != f ? e > f : a.offset < b.offset
        }?.element
    }

    // MARK: Without an end

    struct Trend: Equatable {
        /// To one decimal.
        let change: Double
        let days: Int
        var word: String { change > 0 ? "En hausse" : change < 0 ? "En baisse" : "Stable" }
        var sign: String { change > 0 ? "↗" : change < 0 ? "↘" : "→" }
    }
    func trend(_ goal: Goal) -> Trend? {
        let points = book.values(goal.id)
        guard points.count >= 2, let first = points.first, let last = points.last else { return nil }
        return Trend(change: ((last.value - first.value) * 10).rounded() / 10, days: last.day - first.day)
    }

    /// Accueil: the goals where one acts, those with none under them.
    var acting: [Goal] { sorted(book.goals.filter { $0.status == .active && children($0.id).isEmpty }) }
}

/// The words of the goals.
enum GoalText {
    /// « 5 jours », « 2 semaines », « 11 mois ».
    static func span(_ days: Int) -> String {
        let days = abs(days)
        if days < 14 { return FrenchCount.count(days, "jour", "jours") }
        if days < 63 { return FrenchCount.count(Int((Double(days) / 7).rounded()), "semaine", "semaines") }
        return "\(Int((Double(days) / 30.4).rounded())) mois"
    }
    static func state(_ state: GoalRules.State) -> String? {
        switch state {
        case .reached: return "Atteint"
        case .late(let days): return "\(span(days)) de retard"
        case .ahead(let days): return "\(span(days)) d’avance"
        case .onTime: return "Dans les temps"
        case .none: return nil
        }
    }
    static func rest(_ goal: Goal, today: HabitDay) -> String? {
        guard goal.kind == .finish else { return nil }
        guard let due = goal.due else { return "Pas encore de date" }
        if due == today { return "Aujourd’hui" }
        return due > today ? "Encore \(span(due - today))" : "\(FrenchCount.count(today - due, "jour", "jours")) de retard"
    }
    /// « 8 octobre », with its year when it is another one.
    static func day(_ day: HabitDay, today: HabitDay, short: Bool = false) -> String {
        let first = day.text("d") == "1" ? "1er" : day.text("d")
        return "\(first) \(day.text(short ? "MMM" : "MMMM"))" + (day.text("yyyy") == today.text("yyyy") ? "" : " \(day.text("yyyy"))")
    }

    // MARK: Values

    /// « 412 k€ », « 1 h 45 », « 62 % », « 6 »; the thing counted is left out.
    static func value(_ value: Double, _ unit: String) -> String {
        switch unit {
        case "€", "$":
            let size = abs(value)
            if size >= 1_000_000 { return "\(number(value / 1_000_000, 2)) M\(unit)" }
            if size >= 10_000 { return "\(number(value / 1_000, 1)) k\(unit)" }
            return "\(number(value, 2)) \(unit)"
        case "min": return HabitText.minutes(value)
        case "%": return "\(number(value, 1))\u{00A0}%"
        default: return number(value, 2)
        }
    }
    /// The plan of a day, without false precision: « 508 k€ », « 56 % », « 3,4 ».
    static func plan(_ plan: Double, _ unit: String) -> String {
        let size = abs(plan), step: Double = ["€", "$"].contains(unit) && size >= 10_000 ? (size >= 1_000_000 ? 10_000 : 1_000) : unit == "%" || size >= 100 ? 1 : 0.1
        return value((plan / step).rounded() * step, unit)
    }
    /// With the thing counted: « 12 livres ».
    static func quantity(_ value: Double, _ unit: String) -> String {
        ["€", "$", "min", "%", ""].contains(unit) ? self.value(value, unit) : "\(self.value(value, unit)) \(unit)"
    }
    private static func number(_ value: Double, _ digits: Int) -> String {
        let scale = pow(10, Double(digits)), rounded = (value * scale).rounded() / scale
        let whole = rounded.rounded(.towardZero), rest = abs(rounded - whole)
        let sign = rounded < 0 && whole == 0 ? "-" : ""
        guard rest > 0 else { return GoalongUIFormat.number(Int(whole)) }
        var decimals = String(format: "%0\(digits)d", Int((rest * scale).rounded()))
        while decimals.hasSuffix("0") { decimals.removeLast() }
        return "\(sign)\(GoalongUIFormat.number(Int(whole))),\(decimals)"
    }

    /// What Otto answers to « Pourquoi ? ».
    static func why(_ goal: Goal, _ rules: GoalRules) -> String {
        guard let way = rules.way(goal), let plan = way.plan, let unit = goal.measure?.unit else { return "" }
        let counted = !["€", "$", "min", "%"].contains(unit)
        // A thing is counted whole: the plan asked for the next one only once it is there.
        let expected = value(counted ? plan.rounded(.down) : plan, unit), now = value(way.value, unit)
        let rest = rest(goal, today: rules.today).map { " \($0)." } ?? ""
        return counted ? "Aujourd’hui, tu en as \(now). Le plan en prévoyait \(expected).\(rest)"
            : "Aujourd’hui, tu en es à \(now). Le plan prévoyait \(expected).\(rest)"
    }
}
#endif
