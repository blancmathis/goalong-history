#if os(macOS)
import Foundation
import LocalHistoryCore

/// The three periods of Accueil. The app reads at most 28 days: « Mois » says so under its total.
enum HomePeriod: Int, CaseIterable, Identifiable, Sendable {
    case today = 1, week = 7, month = 28
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .today: return "Aujourd’hui"
        case .week: return "Semaine"
        case .month: return "Mois"
        }
    }
    /// Under the total.
    var caption: String {
        switch self {
        case .today: return "Aujourd’hui"
        case .week: return "7 derniers jours"
        case .month: return "28 derniers jours"
        }
    }
    var activityTitle: String {
        switch self {
        case .today: return "Activité du jour"
        case .week, .month: return "Activité · " + caption
        }
    }
    /// « Il reste 2 h à classer … »
    var phrase: String {
        switch self {
        case .today: return "aujourd’hui"
        case .week, .month: return "sur les " + caption
        }
    }
    var previousPhrase: String {
        switch self {
        case .today: return "qu’hier à la même heure"
        case .week: return "que les 7 jours d’avant"
        case .month: return "que les 28 jours d’avant"
        }
    }
}

/// Everything the measured blocks of Accueil show for a period. Pure and built off the main thread: each « do not show »
/// rule is a nil or an empty list here, never a zero drawn by a view.
struct HomeSummary: Equatable, Sendable {
    struct Parts: Equatable, Sendable {
        var work: TimeInterval = 0
        var other: TimeInterval = 0
        var unclassified: TimeInterval = 0
        /// Workouts. Beside the time of the Mac: never in the work, never in the total.
        var health: TimeInterval = 0
        var total: TimeInterval { work + other + unclassified }
    }
    /// A workout done with its timer, and the time it really took.
    struct Workout: Equatable, Sendable { let start: Date; let seconds: TimeInterval }
    enum Measure: Equatable, Sendable { case complete, incomplete, none, future }
    /// One tube: a day, or an hour of today.
    struct Bar: Identifiable, Equatable, Sendable {
        let id: Date
        let label: String
        let fullLabel: String
        let parts: Parts
        let measure: Measure
        /// Today, or the hour of now.
        let isCurrent: Bool
    }
    struct Usage: Identifiable, Equatable, Sendable {
        let item: GoalongActivityUsageItem
        /// Of the longest one.
        let share: Double
        var id: String { item.id }
    }

    /// The same chart with nothing in it: each day keeps its place and says that it was not measured.
    static func unmeasured(_ period: HomePeriod, now: Date, calendar: Calendar = .current) -> HomeSummary {
        let today = calendar.startOfDay(for: now)
        let days = (0..<period.rawValue).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.map {
            GoalongLocalAnalytics.Day(date: $0, end: calendar.date(byAdding: .day, value: 1, to: $0) ?? $0, state: .noSource, segments: [],
                                      eventCount: 0, classifierVersions: [], hasDetailedSource: false)
        }
        return make(.init(days: days), previous: nil, now: now, calendar: calendar)
    }
    /// A day whose journal only says that Goalong was opened, or paused, was not measured: it is not a zero.
    static func isMeasured(_ day: GoalongLocalAnalytics.Day) -> Bool {
        day.state == .ready && (day.activeSeconds > 0 || day.seconds(.idle) > 0)
    }

    let period: HomePeriod
    /// The last day read.
    let day: Date
    let parts: Parts
    let bars: [Bar]
    /// Seconds at the top of the chart.
    let top: TimeInterval
    let topLabel: String
    let halfLabel: String
    /// Seconds more (or less) than the period before; nil when one of the two is not complete.
    let change: TimeInterval?
    /// « mer. », « jeu. »: the days whose measure has a hole.
    let incompleteDays: [String]
    /// Only when there is really something to decide (`needsClassifying`).
    let toClassify: TimeInterval?
    let usage: [Usage]

    var isEmpty: Bool { parts.total <= 0 }
    /// False once the day has changed: these figures are yesterday’s.
    func isAbout(_ now: Date, calendar: Calendar = .current) -> Bool { calendar.isDate(day, inSameDayAs: now) }
    var incompleteText: String? {
        guard !incompleteDays.isEmpty else { return nil }
        if period == .today { return "Mesure incomplète" }
        if incompleteDays.count <= 2 { return "Mesure incomplète : " + incompleteDays.joined(separator: ", ") }
        return "Mesure incomplète sur " + FrenchCount.count(incompleteDays.count, "jour", "jours")
    }
    var changeText: String? {
        guard let change else { return nil }
        guard abs(change) >= 60 else { return "Autant " + period.previousPhrase }
        return "\(GoalongAnalyticsFormatting.duration(abs(change))) de \(change > 0 ? "plus" : "moins") " + period.previousPhrase
    }

    static let usageLimit = 7
    static let firstHour = 6
    static let lastHour = 23

    /// Otto speaks only for 30 minutes and 15 % of the period, or more.
    static func needsClassifying(_ parts: Parts) -> Bool {
        parts.unclassified >= 30 * 60 && parts.unclassified >= parts.total * 0.15
    }

    /// Whole even hours: 8 h, or more when a day is longer.
    static func dayScale(maximum: TimeInterval) -> (top: TimeInterval, topLabel: String, halfLabel: String) {
        var hours = 8
        while Double(hours) * 3_600 < maximum, hours < 24 { hours += 2 }
        return (Double(hours) * 3_600, "\(hours) h", "\(hours / 2) h")
    }

    /// `previous` is nil while the comparison is still being read.
    static func make(_ current: GoalongLocalAnalytics.Period, previous: GoalongLocalAnalytics.Period?, workouts: [Workout] = [], now: Date,
                     calendar: Calendar = .current) -> HomeSummary {
        let days = current.days
        let period: HomePeriod = days.count <= 1 ? .today : (days.count <= 7 ? .week : .month)
        var parts = days.reduce(into: Parts()) { $0.add($1) }
        parts.health = days.reduce(0) { $0 + health(workouts, on: $1.date, calendar) }
        let hourly = period == .today
        let bars = hourly ? hourBars(days.first, workouts: workouts, now: now, calendar: calendar)
            : days.map { dayBar($0, workouts: workouts, period: period, now: now, calendar: calendar) }
        let scale = hourly ? (top: 3_600.0, topLabel: "1 h", halfLabel: "30 min")
            : dayScale(maximum: bars.map { $0.parts.total + $0.parts.health }.max() ?? 0)
        let items = GoalongActivityProjection.usage(current, grouping: .sites)
            .filter { $0.seconds >= 60 }
            .sorted { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds }
        let longest = items.first?.seconds ?? 0
        return HomeSummary(
            period: period, day: days.last?.date ?? now, parts: parts, bars: bars, top: scale.top, topLabel: scale.topLabel, halfLabel: scale.halfLabel,
            change: previous.flatMap { change(current, $0, now: now, calendar: calendar) },
            incompleteDays: days.filter { $0.state == .incomplete }.map { shortDay($0.date, now: now, calendar: calendar) },
            toClassify: needsClassifying(parts) ? parts.unclassified : nil,
            usage: items.prefix(usageLimit).map { Usage(item: $0, share: longest > 0 ? $0.seconds / longest : 0) })
    }

    /// The difference with the period before, counted up to the same time of day when the period ends today: a morning
    /// against a whole day would always read « moins ». Every day of the two periods must be complete.
    static func change(_ current: GoalongLocalAnalytics.Period, _ previous: GoalongLocalAnalytics.Period,
                       now: Date, calendar: Calendar) -> TimeInterval? {
        guard !current.days.isEmpty, current.days.count == previous.days.count,
              (current.days + previous.days).allSatisfy(isMeasured),
              let last = current.days.last, let previousLast = previous.days.last else { return nil }
        var before = previous.activeSeconds
        if calendar.isDate(last.date, inSameDayAs: now) {
            guard previousLast.hasDetailedSource, last.hasDetailedSource else { return nil }
            let time = calendar.dateComponents([.hour, .minute, .second], from: now)
            guard let cut = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0,
                                          of: previousLast.date) else { return nil }
            before -= previousLast.segments.filter(\.kind.isActive).reduce(0) {
                $0 + max(0, $1.end.timeIntervalSince(max($1.start, cut)))
            }
        }
        return before > 0 ? current.activeSeconds - before : nil
    }

    private static func health(_ workouts: [Workout], on day: Date, _ calendar: Calendar) -> TimeInterval {
        workouts.filter { calendar.isDate($0.start, inSameDayAs: day) }.reduce(0) { $0 + $1.seconds }
    }

    private static func dayBar(_ day: GoalongLocalAnalytics.Day, workouts: [Workout], period: HomePeriod, now: Date, calendar: Calendar) -> Bar {
        let today = calendar.isDate(day.date, inSameDayAs: now)
        var parts = Parts()
        parts.add(day)
        parts.health = health(workouts, on: day.date, calendar)
        let measure: Measure
        switch day.state {
        case .ready: measure = isMeasured(day) ? .complete : .none
        case .incomplete: measure = .incomplete
        default: measure = .none
        }
        let label = period == .month ? "\(calendar.component(.day, from: day.date))" : today ? "Auj."
            : HomeDate.text(day.date, "EEE", calendar)
        return Bar(id: day.date, label: label, fullLabel: HomeDate.text(day.date, "EEEE d MMMM", calendar), parts: parts,
                   measure: measure, isCurrent: today)
    }

    /// From 6 h to 23 h, earlier when the day began earlier.
    private static func hourBars(_ day: GoalongLocalAnalytics.Day?, workouts: [Workout], now: Date, calendar: Calendar) -> [Bar] {
        // Totals without their hours: no tube can be right.
        guard let day, day.hasDetailedSource || day.activeSeconds <= 0 else { return [] }
        let measured = isMeasured(day) || day.state == .incomplete
        let hours = day.hours(minimumMinutes: 1, calendar: calendar)
        let first = min(firstHour, hours.first { $0.seconds > 0 }.map { calendar.component(.hour, from: $0.start) } ?? firstHour)
        let current = calendar.component(.hour, from: now)
        return (first...lastHour).compactMap { hour in
            guard let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day.date) else { return nil }
            let found = hours.first { calendar.component(.hour, from: $0.start) == hour }
            // A workout fills the hours it went through, from its start.
            let health = workouts.reduce(TimeInterval(0)) { sum, workout in
                let from = max(workout.start, start), to = min(workout.start + workout.seconds, start + 3_600)
                return sum + max(0, to.timeIntervalSince(from))
            }
            let parts = Parts(work: found?.workSeconds ?? 0, other: found?.otherSeconds ?? 0, unclassified: found?.unclassifiedSeconds ?? 0,
                              health: health)
            // « Maintenant » is wider than its column: the hour just beside it says nothing.
            let label = hour == current ? "Maintenant" : hour % 3 == 0 && abs(hour - current) > 1 ? GoalongUIFormat.time(minuteOfDay: hour * 60) : ""
            return Bar(id: start, label: label,
                       fullLabel: "\(GoalongUIFormat.time(minuteOfDay: hour * 60)) – \(GoalongUIFormat.time(minuteOfDay: (hour + 1) * 60))",
                       parts: parts, measure: hour > current ? .future : measured ? .complete : .none, isCurrent: hour == current)
        }
    }

    private static func shortDay(_ date: Date, now: Date, calendar: Calendar) -> String {
        calendar.isDate(date, inSameDayAs: now) ? "aujourd’hui" : HomeDate.text(date, "EEE d", calendar)
    }
}

private extension HomeSummary.Parts {
    mutating func add(_ day: GoalongLocalAnalytics.Day) {
        work += day.seconds(.work); other += day.seconds(.other); unclassified += day.seconds(.unclassified)
    }
}

enum HomeDate {
    /// French dates of the page: « ven. 23 oct. », « mar. », « mardi 20 octobre ».
    static func text(_ date: Date, _ format: String, _ calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = GoalongUIFormat.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
#endif
