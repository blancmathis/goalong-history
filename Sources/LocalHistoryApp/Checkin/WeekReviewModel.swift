#if os(macOS)
import Foundation
import LocalHistoryCore

/// What the person wrote on their weeks: `Checkin/weeks.json`, beside the daily questions. A Goalong that does not know it
/// never touches it.
struct WeekReviewBook: Codable, Equatable, PageBook {
    /// Both answers are optional: without any, there is no entry.
    struct Entry: Codable, Equatable {
        /// Its Monday.
        var week: HabitDay
        var answer: String?
        /// The goal to put first the week after.
        var goal: UUID?
        var isEmpty: Bool { answer == nil && goal == nil }
    }
    static let current = 1
    var version = Self.current
    /// The oldest first, one per week.
    var entries: [Entry] = []

    var isValid: Bool { entries.allSatisfy { $0.week == $0.week.monday } && Set(entries.map(\.week)).count == entries.count }
    func entry(_ week: HabitDay) -> Entry? { entries.first { $0.week == week } }
    mutating func keep(_ entry: Entry) {
        entries.removeAll { $0.week == entry.week }
        if !entry.isEmpty { entries.append(entry) }
        entries.sort { $0.week < $1.week }
    }
}

/// The reviews of the weeks. One for the whole app.
@MainActor final class WeekReviewCenter: ObservableObject {
    static let shared = WeekReviewCenter(store: .standard(folder: "Checkin", name: "weeks"))
    /// Read by every view: the gallery puts its own here.
    static var current: WeekReviewCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: WeekReviewCenter?
    #endif

    @Published private(set) var book = WeekReviewBook()
    /// The file was damaged, or belongs to a later version.
    @Published private(set) var notice: String?
    private(set) var isReadOnly = false
    private let store: PageFileStore<WeekReviewBook>
    private let clock: () -> Date

    init(store: PageFileStore<WeekReviewBook>, clock: @escaping () -> Date = { GoalongToday.now }) {
        self.store = store; self.clock = clock
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de tes bilans était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de tes bilans était abîmé. Il est gardé à côté, et tes bilans repartent de zéro."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<WeekReviewBook>.Failure == .newer
                ? "Tes bilans ont été écrits par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes bilans. Le fichier n’a pas été touché."
        }
    }

    var now: Date { clock() }
    var today: HabitDay { HabitDay(clock()) }

    /// False: nothing was saved. Nothing changed is not a refusal.
    @discardableResult func keep(_ answer: String, goal: UUID?, week: HabitDay) -> Bool {
        let entry = WeekReviewBook.Entry(week: week.monday, answer: CheckinAnswer.text(answer).clean?.words, goal: goal)
        var next = book
        next.keep(entry)
        guard next != book else { return true }
        guard !isReadOnly else { return false }
        do { try store.save(next) } catch { return false }
        book = next
        return true
    }
}

/// The work of a week, and what is not known of it. A day without a measure is said, never counted as zero.
struct WeekWork: Equatable {
    enum Seen: Equatable {
        /// Goalong saw nothing that day.
        case nothing
        /// Time was measured, and none of it is said to be work or not.
        case unsorted
        case time(TimeInterval)
    }
    struct Day: Equatable {
        let day: HabitDay
        let seen: Seen
        var isPartial = false
        /// Measured, and nobody said whether it was work.
        var toClassify: TimeInterval = 0
    }
    /// Only finished days known in both weeks are compared.
    struct Change: Equatable { let seconds: TimeInterval; let days: Int }

    /// Nil: not known.
    let seconds: TimeInterval?
    let missing: [HabitDay]
    let unsorted: [HabitDay]
    let partial: [HabitDay]
    let change: Change?
    /// What the figure of the week does not know yet.
    let toClassify: TimeInterval
    /// « Goalong n’a rien mesuré cette semaine. » says it all: the days without a measure are not counted under it.
    var isUnseen: Bool { seconds == nil && unsorted.isEmpty && partial.isEmpty }

    init(_ week: [Day], before: [Day], today: HabitDay) {
        func time(_ day: Day) -> TimeInterval? { if case .time(let value) = day.seen { return value }; return nil }
        let past = week.filter { $0.day <= today }, known = past.compactMap(time)
        seconds = known.isEmpty ? nil : known.reduce(0, +)
        missing = past.filter { $0.seen == .nothing && $0.day < today }.map(\.day)
        unsorted = past.filter { $0.seen == .unsorted }.map(\.day)
        partial = past.filter { $0.isPartial && $0.seen != .nothing }.map(\.day)
        toClassify = past.reduce(0) { $0 + $1.toClassify }
        var gap: TimeInterval = 0, days = 0
        for day in past where day.day < today && !day.isPartial {
            guard let now = time(day), let old = before.first(where: { $0.day == day.day - 7 }), !old.isPartial, let was = time(old) else { continue }
            gap += now - was; days += 1
        }
        change = days == 0 ? nil : Change(seconds: gap, days: days)
    }
}

extension WeekWork.Day {
    init(_ value: GoalongTrendDay) {
        let seen: WeekWork.Seen
        if !value.isMeasured { seen = .nothing }
        else if value.parts.work <= 0, value.parts.other <= 0 { seen = .unsorted }
        else { seen = .time(value.parts.work) }
        self.init(day: HabitDay(value.date), seen: seen, isPartial: value.isPartial, toClassify: value.isMeasured ? value.parts.unclassified : 0)
    }
}

/// The week after the one looked back on: still to come, under way, or over. Over, there is nothing left to choose for it.
enum WeekAfter: Equatable {
    case coming, current, over
    init(_ week: HabitDay, today: HabitDay) {
        let after = week.monday + 7
        self = after > today ? .coming : after == today.monday ? .current : .over
    }
    var title: String {
        switch self {
        case .coming: return "Semaine prochaine"
        case .current: return "Cette semaine"
        case .over: return "Ce que tu avais prévu"
        }
    }
    private var when: String { self == .current ? "cette semaine" : "la semaine prochaine" }
    var question: String { "Quel objectif d’abord \(when) ?" }
    var note: String { "Note pour \(when)" }
    var ready: String { "Prêt pour \(when)." }
}

/// A goal something moved for that week: a value, work time, actions, steps. One without any is not « at zero »: nothing was noted.
struct WeekGoal: Equatable, Identifiable {
    let id: UUID
    let title: String
    /// What moved, the most telling first; never empty.
    let facts: [String]

    static func all(_ book: GoalBook, rounds: [Round], time: [UUID: TimeInterval], week: HabitDay) -> [WeekGoal] {
        all(book, rounds: rounds, time: time, days: week...(week + 6))
    }
    static func all(_ book: GoalBook, rounds: [Round], time: [UUID: TimeInterval], days: ClosedRange<HabitDay>) -> [WeekGoal] {
        book.goals.filter { $0.status != .dropped }.compactMap { goal in
            var facts: [String] = []
            if goal.status == .finished, let closed = goal.closed, days.contains(closed) { facts.append("terminé") }
            if let value = progress(goal, book.values(goal.id), days) { facts.append(value) }
            if let seconds = time[goal.id], seconds >= 60 { facts.append(DashboardFormatters.duration(seconds: seconds)) }
            let actions = book.actions.filter { $0.goalID == goal.id && ($0.done.map { days.contains($0) } ?? false) }.count
            if actions > 0 { facts.append(FrenchCount.count(actions, "action faite", "actions faites")) }
            let steps = rounds.filter { $0.goalID == goal.id }.reduce(0) { $0 + $1.done.values.filter { days.contains($0.day) }.count }
            if steps > 0 { facts.append(FrenchCount.count(steps, "étape faite", "étapes faites")) }
            return facts.isEmpty ? nil : WeekGoal(id: goal.id, title: goal.title, facts: facts)
        }
    }
    /// « 12 → 15 livres »: only a value typed that week that went the right way.
    private static func progress(_ goal: Goal, _ points: [GoalPoint], _ days: ClosedRange<HabitDay>) -> String? {
        guard let measure = goal.measure, let last = points.last(where: { days.contains($0.day) }),
              let was = points.last(where: { $0.day < days.lowerBound }) ?? points.first(where: { days.contains($0.day) }),
              measure.lowerIsBetter ? last.value < was.value : last.value > was.value else { return nil }
        return "\(GoalText.value(was.value, measure.unit)) → \(GoalText.quantity(last.value, measure.unit))"
    }
}

/// A habit over that week: the days it was asked and Goalong knows of.
struct WeekHabit: Equatable, Identifiable {
    let id: UUID
    let name: String
    let done: Int
    let asked: Int
    /// Finished days Goalong did not see.
    let unseen: Int
    /// A count per week, not days.
    let isCount: Bool
    /// Nothing to count yet, but asked: today, or later this week.
    enum Due: Equatable { case today, later }
    var due: Due?

    /// The habits and the routines, the best kept first. What is asked today or later this week is there too.
    static func all(_ rules: HabitRules, _ routines: RoutineRules, week: HabitDay) -> [WeekHabit] {
        sorted(all(rules, week: week) + all(routines, week: week))
    }
    private static func due(_ marks: [HabitMark], today: HabitMark?) -> Due? {
        switch today {
        case .open?, .part?: return .today
        default: return marks.contains(.ahead) ? .later : nil
        }
    }
    private static func sorted(_ rows: [WeekHabit]) -> [WeekHabit] {
        func share(_ row: WeekHabit) -> Double { row.asked == 0 ? -1 : Double(row.done) / Double(row.asked) }
        return rows.enumerated().sorted { (share($0.element), -$0.offset) > (share($1.element), -$1.offset) }.map(\.element)
    }
    /// A routine begun and not finished is not kept; the one of today can still be.
    static func all(_ rules: RoutineRules, week: HabitDay) -> [WeekHabit] {
        sorted(rules.ordered.compactMap { routine in
            let now = rules.day(routine), marks = week.week.map { ($0, rules.mark(routine, $0)) }
            let done = marks.filter { $0.1 == .done }.count
            let left = marks.filter { day, mark in
                switch mark {
                case .missed: return true
                case .part: return day < now
                default: return false
                }
            }.count
            let due = due(marks.map(\.1), today: marks.first { $0.0 == now }?.1)
            guard done + left > 0 || due != nil else { return nil }
            return WeekHabit(id: routine.id, name: RoutineText.title(routine), done: done, asked: done + left, unseen: 0, isCount: false, due: due)
        })
    }
    static func all(_ rules: HabitRules, week: HabitDay) -> [WeekHabit] {
        let rows = rules.book.habits.compactMap { habit -> WeekHabit? in
            guard habit.created <= week + 6 else { return nil }
            let marks = week.week.filter { $0 <= rules.today && $0 >= habit.created }.map { ($0, rules.mark(habit, $0)) }
            let unseen = marks.filter { $0.1 == .unmeasured && $0.0 < rules.today }.count
            if habit.kind == .count, habit.target(on: min(max(rules.today, habit.created), week + 6)).per == .week {
                guard let total = rules.week(habit, of: week) else { return unseen == 0 ? nil : WeekHabit(id: habit.id, name: habit.name, done: 0, asked: 0, unseen: unseen, isCount: true) }
                return WeekHabit(id: habit.id, name: habit.name, done: Int(total.got), asked: Int(total.aim), unseen: unseen, isCount: true)
            }
            let done = marks.filter { $0.1 == .done }.count
            let left = marks.filter { day, mark in
                switch mark {
                case .missed: return !rules.isMovedAway(habit, day)
                case .part: return day < rules.today
                default: return false
                }
            }.count
            let due = due(week.week.filter { $0 >= habit.created }.map { rules.mark(habit, $0) }, today: marks.first { $0.0 == rules.today }?.1)
            guard done + left + unseen > 0 || due != nil else { return nil }
            return WeekHabit(id: habit.id, name: habit.name, done: done, asked: done + left, unseen: unseen, isCount: false, due: due)
        }
        return sorted(rows)
    }
}

/// What the evening questions of one day kept: what moved, and how the day was.
struct WeekEvening: Equatable, Identifiable {
    let day: HabitDay
    let text: String?
    let score: Int?
    var id: Int { day.number }

    static func all(_ records: [CheckinRecord], week: HabitDay) -> [WeekEvening] { all(records, days: week...(week + 6)) }
    static func all(_ records: [CheckinRecord], days: ClosedRange<HabitDay>) -> [WeekEvening] {
        records.filter { $0.kind == .evening && days.contains($0.day) }.sorted { $0.day < $1.day }.compactMap { record in
            var text: String?, score: Int?
            if case .text(let value)? = record.full("moved") { text = value }
            if case .scale(let value)? = record.answers["day"] { score = value }
            return text == nil && score == nil ? nil : WeekEvening(day: record.day, text: text, score: score)
        }
    }
}

enum WeekReviewRules {
    /// From Friday on, the week that ends; before, the one that ended.
    static func week(_ today: HabitDay) -> HabitDay { today.weekday >= 5 ? today.monday : today.monday - 7 }
    /// In its last five days, the month that ends; before, the one that ended.
    static func month(_ today: HabitDay) -> HabitDay {
        let first = first(of: today)
        return next(first) - today <= 5 ? first : self.first(of: first - 1)
    }
    /// The first day of the month of this day.
    static func first(of day: HabitDay) -> HabitDay { HabitDay(key: String(day.key.prefix(8)) + "01") ?? day }
    /// The first day of the month after this first day.
    static func next(_ first: HabitDay) -> HabitDay { self.first(of: first + 31) }
}

/// The words of the review.
enum WeekReviewText {
    static let title = "Bilan de la semaine"
    static let monthTitle = "Bilan du mois"
    /// « 3 h 20 à classer ». Nil under five minutes: it changes nothing.
    static let leastToClassify: TimeInterval = 300
    static func toClassify(_ work: WeekWork) -> String? { work.toClassify >= leastToClassify ? "\(duration(work.toClassify)) à classer" : nil }

    /// « Du 21 au 27 décembre », « Du 28 décembre au 3 janvier ».
    static func dates(_ week: HabitDay) -> String {
        let end = week + 6, sameMonth = week.text("MMMM") == end.text("MMMM")
        func number(_ day: HabitDay) -> String { let value = day.text("d"); return value == "1" ? "1er" : value }
        return "Du \(number(week))\(sameMonth ? "" : " " + week.text("MMMM")) au \(number(end)) \(end.text("MMMM"))"
    }
    /// Beside the title: « 14 – 20 juil. », « 28 déc. – 3 janv. ».
    static func shortDates(_ week: HabitDay) -> String {
        let end = week + 6, sameMonth = week.text("MMMM") == end.text("MMMM")
        return "\(sameMonth ? week.text("d") : week.text("d MMM")) – \(end.text("d MMM"))"
    }
    /// « juillet », « décembre 2025 » from another year.
    static func month(_ first: HabitDay, today: HabitDay) -> String { first.text(first.text("yyyy") == today.text("yyyy") ? "MMMM" : "MMMM yyyy") }
    static func names(_ days: [HabitDay]) -> String {
        let names = days.map { $0.text("EEEE") }
        return names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " et " + names[names.count - 1]
    }
    /// What the total leaves out. Nil: every day is in it.
    static func gaps(_ work: WeekWork) -> String? {
        func said(_ days: [HabitDay], _ what: String) -> String? {
            if days.isEmpty { return nil }
            return days.count <= 3 ? "\(what) : \(names(days))" : "\(what) : \(FrenchCount.count(days.count, "jour", "jours"))"
        }
        let parts = [said(work.missing, "Sans mesure"), said(work.unsorted, "Pas classé"), said(work.partial, "Lu en partie")].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    static func habit(_ row: WeekHabit) -> String {
        let unseen = row.unseen == 0 ? nil : FrenchCount.count(row.unseen, "jour sans mesure", "jours sans mesure")
        guard row.asked > 0 else {
            let due = row.due.map { $0 == .today ? "à faire aujourd’hui" : "prévu cette semaine" }
            return [due, unseen].compactMap { $0 }.first ?? "Rien de demandé"
        }
        let words = "\(row.done) sur \(row.asked)" + (row.isCount ? "" : FrenchCount.word(row.asked, " jour", " jours"))
        return [words, unseen].compactMap { $0 }.joined(separator: " · ")
    }
    /// The month without a goal to show: none written at all, none going now, or none then.
    static func noGoal(isBlank: Bool, isCurrent: Bool) -> String {
        isBlank ? "Aucun objectif pour l’instant" : isCurrent ? "Aucun objectif en cours ce mois-ci" : "Aucun objectif ce mois-là"
    }
    /// A time measured, even of nothing.
    static func duration(_ seconds: TimeInterval) -> String { seconds < 60 ? "0 min" : DashboardFormatters.duration(seconds: seconds) }
}
#endif
