#if os(macOS)
import Foundation
import LocalHistoryCore

/// Where each round is, on one day.
struct RoundRules: Equatable {
    let book: RoundBook
    let today: HabitDay

    struct Item: Equatable, Identifiable {
        let step: Round.Step
        /// Its day in the round.
        let at: Int
        let done: Round.Done?
        let isSkipped: Bool
        var id: UUID { step.id }
        var isLate: Bool { done.map { $0.day > $0.due } ?? false }
    }
    struct Look: Equatable {
        /// 1 on the first day, 0 or less before it.
        let day: Int
        let items: [Item]
        /// Without steps: one single thing to do.
        let isSimple: Bool
        /// What waits today, late steps included.
        let todo: [Item]
        let next: Item?
        let count: Int, of: Int
        let end: HabitDay
        /// The first day of the next round.
        let again: HabitDay
        /// Days past its end.
        let over: Int
        /// It counts in « 2 sur 7 aujourd’hui ».
        let isDue: Bool, isMet: Bool
    }

    /// The first step on day 1, the last on the last day, the others between them; a day chosen by hand stays.
    static func spread(_ days: [Int?], every: Int) -> [Int] {
        let at = days.map { $0.map { min(max(1, $0), every) } }
        return at.indices.map { index -> Int in
            if let day = at[index] { return day }
            var before = (place: 0, day: 1), after = (place: at.count - 1, day: every)
            if let place = at[..<index].lastIndex(where: { $0 != nil }), let day = at[place] { before = (place, day) }
            if let place = at[index...].firstIndex(where: { $0 != nil }), let day = at[place] { after = (place, day) }
            guard after.place != before.place else { return before.day }
            let share = Double(index - before.place) / Double(after.place - before.place)
            return Int((Double(before.day) + share * Double(after.day - before.day)).rounded())
        }
    }

    func look(_ round: Round) -> Look {
        let own = round.steps.filter { $0.only == nil || $0.only == round.number }, places = Self.spread(own.map(\.day), every: round.every)
        let day = today - round.start + 1
        let items = zip(own, places).map { step, place -> Item in
            let done = round.done[step.id.uuidString]
            var at = place
            if let done { at = min(max(1, done.due - round.start + 1), round.every) }
            return Item(step: step, at: at, done: done, isSkipped: done == nil && round.skipped.contains(step.id))
        }
        let real: [Item] = items.filter { !$0.isSkipped }
        let left: [Item] = real.filter { $0.done == nil }
        let open: [Item] = round.closed == nil ? left : []
        let todo: [Item] = open.filter { $0.at <= day }
        let now: Bool = real.contains { $0.done?.day == today }
        let isSimple = items.isEmpty
        let isDue: Bool, isMet: Bool
        if isSimple {
            isDue = round.closed.map { $0 == today } ?? (day > 0)
            isMet = round.closed == today
        } else {
            isDue = !todo.isEmpty || now
            isMet = todo.isEmpty && now
        }
        let end = round.start + (round.every - 1)
        // On time, the next round keeps its date. Late, it starts the day after. One single thing counts from the last time.
        let again: HabitDay
        if let closed = round.closed, isSimple { again = closed + round.every } else if let closed = round.closed, closed > end { again = closed + 1 } else { again = end + 1 }
        return Look(day: day, items: items, isSimple: isSimple, todo: todo, next: todo.first ?? open.first, count: real.count - left.count, of: real.count,
                    end: end, again: again, over: round.closed == nil ? max(0, day - round.every) : 0,
                    isDue: isDue, isMet: isMet)
    }

    func round(_ id: UUID) -> Round? { book.rounds.first { $0.id == id } }
    /// The ones that ask something today, or had it done today.
    var due: [Round] { book.rounds.filter { look($0).isDue } }
    var count: (done: Int, due: Int) {
        let looks = book.rounds.map(look).filter(\.isDue)
        return (looks.filter(\.isMet).count, looks.count)
    }

    /// Closed when its last step is done, open again when one is taken back.
    func settled(_ round: Round) -> Round {
        guard !round.steps.isEmpty else { return round }
        var next = round
        next.closed = nil
        let state = look(next)
        if state.of > 0, state.count == state.of { next.closed = round.closed ?? today }
        return next
    }
    /// The next round, from this day. The one it follows goes to « Tours terminés » as it is.
    func begun(_ round: Round, on day: HabitDay) -> Round {
        let state = look(round)
        var next = round
        next.past.append(.init(number: round.number, title: round.title, start: round.start, days: max(1, (round.closed ?? today) - round.start + 1),
                               left: round.closed == nil ? state.of - state.count : 0, late: state.items.filter(\.isLate).map(\.id)))
        next.number += 1; next.title = ""; next.start = day; next.closed = nil; next.done = [:]; next.skipped = []
        next.steps.removeAll { step in step.only.map { $0 < next.number } ?? false }
        return next
    }

    struct Late: Equatable { let item: Item; let times: Int }
    /// The step late in two rounds or more: it could come a day earlier.
    func late(_ round: Round) -> Late? {
        var best: Late?
        for item in look(round).items where item.at > 1 && item.done == nil && !item.isSkipped {
            let times = round.past.filter { $0.late.contains(item.id) }.count
            guard times > 1, times > round.quiet[item.id.uuidString] ?? 0, times > best?.times ?? 0 else { continue }
            best = Late(item: item, times: times)
        }
        return best
    }

    /// One mark per day of the round, and the names of its steps.
    func days(_ round: Round) -> [(mark: HabitMark, names: [String])] {
        let state = look(round)
        var spots: [(at: Int, name: String, done: Bool)] = []
        if state.isSimple {
            let at = round.closed.map { min(round.every, max(1, $0 - round.start + 1)) } ?? 1
            spots = [(at, round.name, round.closed != nil)]
        } else {
            for item in state.items where !item.isSkipped { spots.append((item.at, item.step.name, item.done != nil)) }
        }
        return (1...round.every).map { day -> (mark: HabitMark, names: [String]) in
            let here = spots.filter { $0.at == day }
            let mark: HabitMark
            if here.isEmpty { mark = .rest } else if here.allSatisfy(\.done) { mark = .done } else if day < state.day { mark = .missed } else { mark = day == state.day ? .open : .ahead }
            return (mark, here.map(\.name))
        }
    }
    func circle(_ round: Round) -> (fraction: Double, done: Bool, quiet: Bool) {
        let state = look(round)
        return (state.of == 0 ? 0 : Double(state.count) / Double(state.of), round.closed != nil, !state.isDue)
    }
}

enum RoundText {
    static func every(_ days: Int) -> String {
        let weeks = days / 7
        return weeks > 1 && days == weeks * 7 ? "Toutes les \(weeks) semaines" : "Tous les \(Self.days(days))"
    }
    static func days(_ count: Int) -> String { FrenchCount.count(count, "jour", "jours") }
    private static func near(_ day: HabitDay, _ today: HabitDay) -> String? {
        switch day - today {
        case 0: return "aujourd’hui"
        case 1: return "demain"
        case -1: return "hier"
        case 2...6: return day.text("EEEE")
        default: return nil
        }
    }
    /// « Aujourd’hui », « dimanche », « 25 juil. ».
    static func date(_ day: HabitDay, _ today: HabitDay) -> String {
        guard let near = near(day, today) else { return day.text("d MMM") }
        return abs(day - today) < 2 ? near.prefix(1).uppercased() + near.dropFirst() : near
    }
    /// « demain », « le 25 juil. ».
    static func soon(_ day: HabitDay, _ today: HabitDay) -> String { near(day, today) ?? "le \(day.text("d MMM"))" }
    /// « le 31 oct. » already ends with its point.
    static func sentence(_ text: String) -> String { text.hasSuffix(".") ? text : text + "." }
    static func since(_ day: HabitDay, _ today: HabitDay) -> String { "Depuis \(soon(day, today))" }

    /// The second line of its row: the rhythm, the day, what waits.
    static func line(_ round: Round, _ rules: RoundRules) -> String {
        let state = rules.look(round), today = rules.today
        var parts = [every(round.every)]
        if round.closed != nil { parts.append("Fait, prochain \(soon(state.again, today))") } else if state.day < 1 { parts.append("Commence \(soon(round.start, today))") } else if state.isSimple { parts.append(state.day == 1 ? "Aujourd’hui" : since(round.start, today)) } else {
            parts.append(state.over > 0 ? "\(days(state.over)) de retard" : "Jour \(state.day)")
            if let next = state.next { parts.append("\(state.todo.isEmpty ? "Ensuite" : "Aujourd’hui") : \(next.step.name)") }
        }
        return parts.joined(separator: " · ")
    }
    /// On Accueil: the step of today, or the last one done today.
    static func today(_ round: Round, _ state: RoundRules.Look, _ today: HabitDay) -> String {
        state.isSimple ? round.name : (state.todo.first ?? state.items.last { $0.done?.day == today })?.step.name ?? round.name
    }
    /// « 1re fois », « 4e fois ».
    static func time(_ number: Int) -> String { number == 1 ? "1re fois" : "\(number)e fois" }
    /// Under the name of the round: « 4e fois · jour 5 sur 12 · finit le vendredi 25 juillet ».
    static func status(_ round: Round, _ rules: RoundRules) -> String {
        let state = rules.look(round), name = time(round.number)
        if state.day < 1 { return "\(name) · commence \(soon(round.start, rules.today))" }
        if state.over > 0 {
            let left = state.of - state.count
            return "\(name) · \(days(state.over)) de retard" + (left > 0 ? ", \(FrenchCount.count(left, "étape restante", "étapes restantes"))" : "")
        }
        return "\(name) · jour \(state.day) sur \(round.every) · finit le \(state.end.text("EEEE d MMMM"))"
    }
    static func finished(_ round: Round, _ closed: HabitDay) -> String { "C’est fini, en \(days(max(1, closed - round.start + 1)))." }
    static func when(_ item: RoundRules.Item, _ round: Round, _ rules: RoundRules) -> String {
        if item.isSkipped { return "Pas cette fois" }
        if let done = item.done { return date(done.day, rules.today) }
        let day = round.start + (item.at - 1)
        return day < rules.today ? since(day, rules.today) : date(day, rules.today)
    }
}
#endif
