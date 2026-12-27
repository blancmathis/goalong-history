#if os(macOS)
import Foundation
import LocalHistoryCore
import SwiftUI

/// The subjects of the page. Only those this Mac has figures for: sleep, training and health wait for their source.
enum JournalTrendsTopic: String, CaseIterable, Identifiable {
    case summary, training, work
    var id: String { rawValue }
    var title: String { self == .summary ? "Vue d’ensemble" : self == .training ? "Entraînement" : "Travail" }
}

/// How far back the page looks. The year comes with its own read.
enum JournalTrendsRange: Int, CaseIterable, Identifiable {
    case four = 4, twelve = 12
    var id: Int { rawValue }
    var title: String { "\(rawValue) semaines" }
    var caption: String { "\(rawValue) dernières semaines" }
}

extension GoalongTrendMetric {
    var title: String {
        switch self {
        case .work: return "Temps de travail"
        case .longest: return "Plus longue séance"
        case .other: return "Hors travail"
        }
    }
    var caption: String { self == .longest ? "sans pause" : "par semaine" }
    var color: Color { self == .other ? HomeTheme.rest : HomeTheme.lime }
}

extension GoalongTrends.Grouping {
    var title: String {
        switch self {
        case .task: return "Tâche"
        case .application: return "App"
        case .website: return "Site web"
        case .day: return "Jour"
        }
    }
}

/// The words of the page. Pure, tested. An absence is « – », never a zero.
enum JournalTrendsText {
    static let absent = "–"
    static func duration(_ seconds: TimeInterval) -> String { DashboardFormatters.duration(seconds: seconds) }

    /// « 1er juin », « 26 mai »
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        calendar.component(.day, from: date) == 1 ? "1er " + HomeDate.text(date, "MMMM", calendar) : HomeDate.text(date, "d MMMM", calendar)
    }
    static func axis(_ start: Date, calendar: Calendar = .current) -> String { HomeDate.text(start, "d MMM", calendar) }
    static func week(_ start: Date, calendar: Calendar = .current) -> String { "Semaine du \(day(start, calendar: calendar))" }

    /// Nil while the week is read.
    static func value(_ week: GoalongTrendWeek?, _ metric: GoalongTrendMetric) -> String {
        guard let week else { return " " }
        return week.value(metric).seconds.map(duration) ?? absent
    }

    /// « 5 h 29 de moins que d’habitude ». Under a minute of difference, it is the same.
    static func gap(_ seconds: TimeInterval, usual: TimeInterval) -> String {
        let difference = seconds - usual
        guard isReal(difference) else { return "comme d’habitude" }
        return "\(duration(abs(difference))) de \(difference > 0 ? "plus" : "moins") que d’habitude"
    }
    private static func isReal(_ difference: TimeInterval) -> Bool { (abs(difference) / 60).rounded() >= 1 }

    /// Under the figure of a week. `short` keeps what a narrow page has room for.
    static func note(_ week: GoalongTrendWeek?, _ metric: GoalongTrendMetric, usual: TimeInterval?, short: Bool = false,
                     calendar: Calendar = .current) -> String? {
        guard let week else { return nil }
        switch week.value(metric) {
        case .nothing: return "rien d’enregistré"
        case .unclassified(let seconds): return "\(duration(seconds)) à classer"
        case .seconds(let seconds):
            if week.isCurrent {
                guard !short, let usual else { return "jusqu’ici" }
                return "jusqu’ici · d’habitude \(duration(usual))"
            }
            if short { return nil }
            if let start = week.journalStart { return "depuis le \(day(start, calendar: calendar))" }
            return usual.map { gap(seconds, usual: $0) }
        }
    }

    /// Under the large figure of a subject: the same words, with the week they speak of.
    static func detail(_ week: GoalongTrendWeek?, _ metric: GoalongTrendMetric, usual: TimeInterval?, calendar: Calendar = .current) -> String {
        guard let week else { return " " }
        let note = note(week, metric, usual: usual, calendar: calendar)
        if week.isCurrent {
            if case .seconds = week.value(metric) { return "cette semaine " + (note ?? "") }
            return ["Cette semaine", note].compactMap { $0 }.joined(separator: " · ")
        }
        return [self.week(week.start, calendar: calendar), note].compactMap { $0 }.joined(separator: " · ")
    }

    /// « Tu travailles **7 h 08** de plus par semaine qu’il y a 12 semaines. » Nil while weeks are read.
    static func change(_ trends: GoalongTrends, _ metric: GoalongTrendMetric) -> (before: String, figure: String, after: String)? {
        guard trends.isRead else { return nil }
        guard let change = trends.change(metric) else { return ("Pas encore assez de semaines pour comparer.", "", "") }
        guard isReal(change.seconds) else { return ("Aucun vrai changement en \(change.weeksAgo) semaines.", "", "") }
        let way = change.seconds > 0 ? "plus" : "moins", since = "qu’il y a \(change.weeksAgo) semaines."
        let figure = duration(abs(change.seconds))
        switch metric {
        case .work: return ("Tu travailles ", figure, " de \(way) par semaine \(since)")
        case .longest: return ("Tu te concentres ", figure, " de \(way) sans pause \(since)")
        case .other: return ("Tu passes ", figure, " de \(way) par semaine hors travail \(since)")
        }
    }

    /// « 4 jours mesurés sur 7 »; nil when every day of the week was.
    static func measured(_ week: GoalongTrendWeek?) -> String? {
        guard let week, week.measuredDays > 0, week.measuredDays < week.days.count else { return nil }
        return "\(GoalongUIFormat.count(week.measuredDays, "jour mesuré", plural: "jours mesurés")) sur \(week.days.count)"
    }

    static func partial(_ days: Int) -> String {
        "\(GoalongUIFormat.count(days, "jour")) \(days == 1 ? "n’a pas pu être lu" : "n’ont pas pu être lus") entièrement : il peut en manquer."
    }

    static func spoken(_ week: GoalongTrendWeek?, _ metric: GoalongTrendMetric, calendar: Calendar = .current) -> String {
        guard let week else { return "Lecture en cours" }
        let figure: String
        switch week.value(metric) {
        case .nothing: figure = "rien d’enregistré"
        case .unclassified(let seconds): figure = "\(duration(seconds)) à classer"
        case .seconds(let seconds): figure = duration(seconds)
        }
        return [self.week(week.start, calendar: calendar) + " : " + figure, measured(week)].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Where the time went

    static func name(_ row: GoalongTrends.Row, calendar: Calendar = .current) -> String {
        switch row.kind {
        case .task(let name): return name
        case .untasked: return "Travail sans tâche"
        case .other: return "Hors travail"
        case .unclassified: return "À classer"
        case .use(let use): return GoalongActivityPresentation.displayName(use.name)
        case .day(let date): return HomeDate.text(date, "EEE d MMM", calendar)
        }
    }

    /// « 98 % de travail », « Hors travail », « À classer »: one rule for applications, sites and days.
    static func share(_ parts: GoalongTrendDay.Parts) -> String {
        guard parts.work > 0 else { return parts.other > 0 && parts.other >= parts.unclassified ? "Hors travail" : "À classer" }
        guard parts.other > 0 || parts.unclassified > 0 else { return "\(GoalongUIFormat.percent(100)) de travail" }
        return "\(GoalongUIFormat.percent(min(99, max(1, Int((parts.work / parts.total * 100).rounded()))))) de travail"
    }
    static func caption(_ row: GoalongTrends.Row, now: Date, calendar: Calendar = .current) -> String? {
        switch row.kind {
        case .task, .untasked, .other, .unclassified: return nil
        case .use: return share(row.parts)
        case .day(let date): return (calendar.isDate(date, inSameDayAs: now) ? "Aujourd’hui · " : "") + share(row.parts)
        }
    }
}
#endif
