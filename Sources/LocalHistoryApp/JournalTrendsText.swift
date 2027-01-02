#if os(macOS)
import Foundation
import LocalHistoryCore
import SwiftUI

/// The subjects of the page. Only those this Mac has figures for: sleep, training and health wait for their source.
enum JournalTrendsTopic: String, CaseIterable, Identifiable {
    case summary, training, sleep, work, health
    var id: String { rawValue }
    var title: String {
        switch self {
        case .summary: return "Vue d’ensemble"
        case .training: return "Entraînement"
        case .sleep: return "Sommeil"
        case .work: return "Travail"
        case .health: return "Santé"
        }
    }
}

/// How far back the page looks. The year comes with its own read.
enum JournalTrendsRange: Int, CaseIterable, Identifiable {
    case four = 4, twelve = 12, year = 365
    var id: Int { rawValue }
    var columns: Int { self == .four ? 4 : 12 }
    var period: JournalTrendPeriod { self == .year ? .month : .week }
    var title: String { self == .year ? "Année" : "\(rawValue) semaines" }
    var caption: String { self == .year ? "12 derniers mois" : "\(rawValue) dernières semaines" }
}

/// What one column stands for.
enum JournalTrendPeriod {
    case week, month
    var per: String { self == .week ? "par semaine" : "par mois" }
    var current: String { self == .week ? "cette semaine" : "ce mois-ci" }
    var all: String { self == .week ? "toutes les semaines" : "tous les mois" }
    func count(_ value: Int) -> String { self == .week ? FrenchCount.count(value, "semaine", "semaines") : FrenchCount.count(value, "mois", "mois") }
    /// « Semaine du 26 mai », « Mai 2026 »
    func name(_ start: Date, calendar: Calendar = .current) -> String {
        guard self == .month else { return JournalTrendsText.week(start, calendar: calendar) }
        let text = HomeDate.text(start, "MMMM yyyy", calendar)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
    /// « qu’il y a 12 semaines », « qu’en août 2025 »
    func since(_ ago: Int, start: Date?, calendar: Calendar = .current) -> String {
        guard self == .month, let start else { return "qu’il y a " + count(ago) }
        return "qu’en " + HomeDate.text(start, "MMMM yyyy", calendar)
    }
}

extension GoalongTrendMetric {
    var title: String {
        switch self {
        case .work: return "Temps de travail"
        case .longest: return "Plus longue séance"
        case .other: return "Hors travail"
        }
    }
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
    static func axis(_ start: Date, period: JournalTrendPeriod = .week, calendar: Calendar = .current) -> String {
        HomeDate.text(start, period == .week ? "d MMM" : "MMM", calendar)
    }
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
            // A week or a month hardly measured is not compared, and says why.
            guard week.isWhole else { return week.isThin ? thin : unsorted }
            return usual.map { gap(seconds, usual: $0) }
        }
    }

    /// Under the large figure of a subject: the same words, with the week they speak of.
    static func detail(_ week: GoalongTrendWeek?, _ metric: GoalongTrendMetric, usual: TimeInterval?, period: JournalTrendPeriod = .week,
                       calendar: Calendar = .current) -> String {
        guard let week else { return " " }
        let note = note(week, metric, usual: usual, calendar: calendar)
        if week.isCurrent {
            if case .seconds = week.value(metric) { return soFar(note ?? "", period) }
            return [period == .week ? "Cette semaine" : "Ce mois-ci", note].compactMap { $0 }.joined(separator: " · ")
        }
        return [period.name(week.start, calendar: calendar), note].compactMap { $0 }.joined(separator: " · ")
    }
    /// « cette semaine jusqu’ici · … », « ce mois-ci pour l’instant · … »
    static func soFar(_ note: String, _ period: JournalTrendPeriod) -> String {
        period.current + " " + (period == .week ? note : note.replacingOccurrences(of: "jusqu’ici", with: "pour l’instant"))
    }

    /// « Tu travailles **7 h 08** de plus par semaine qu’il y a 12 semaines. » Nil while weeks are read.
    static func change(_ trends: GoalongTrends, _ metric: GoalongTrendMetric, period: JournalTrendPeriod = .week,
                       calendar: Calendar = .current) -> (before: String, figure: String, after: String)? {
        guard trends.isRead else { return nil }
        guard let change = trends.change(metric) else { return (missing(thin: trends.thinWeeks, unsorted: trends.unsortedWeeks, period) ?? tooFew(period), "", "") }
        guard isReal(change.seconds) else { return (noChange(change.weeksAgo, period), "", "") }
        let index = trends.weeks.count - change.weeksAgo
        let start = trends.weeks.indices.contains(index) ? trends.weeks[index]?.start : nil
        let way = change.seconds > 0 ? "plus" : "moins", since = period.since(change.weeksAgo, start: start, calendar: calendar) + "."
        let figure = duration(abs(change.seconds))
        switch metric {
        case .work: return ("Tu travailles ", figure, " de \(way) \(period.per) \(since)")
        case .longest: return ("Tu te concentres ", figure, " de \(way) sans pause \(since)")
        case .other: return ("Tu passes ", figure, " de \(way) \(period.per) hors travail \(since)")
        }
    }
    static func tooFew(_ period: JournalTrendPeriod) -> String { "Pas encore assez de \(period == .week ? "semaines" : "mois") pour comparer." }
    static let thin = "trop peu de mesures pour comparer"
    static let unsorted = "trop de temps à classer pour comparer"
    /// What keeps the periods from being compared; nil when nothing does but their number.
    static func missing(thin: Int, unsorted: Int, _ period: JournalTrendPeriod) -> String? {
        func has(_ count: Int) -> String { count == 1 ? "a" : "ont" }
        switch (thin > 0, unsorted > 0) {
        case (false, false): return nil
        case (true, false): return "Il manque des mesures pour comparer : \(period.count(thin)) \(has(thin)) trop peu de jours mesurés."
        case (false, true): return "Pas de comparaison pour l’instant : \(period.count(unsorted)) \(has(unsorted)) trop de temps à classer."
        case (true, true):
            return "Pas de comparaison pour l’instant : \(period.count(thin)) \(has(thin)) trop peu de jours mesurés, \(unsorted) \(has(unsorted)) trop de temps à classer."
        }
    }
    static func noChange(_ ago: Int, _ period: JournalTrendPeriod) -> String { "Aucun vrai changement en \(period.count(ago))." }

    /// « 4 jours mesurés sur 7 »; nil when every day of the week was.
    static func measured(_ week: GoalongTrendWeek?) -> String? {
        guard let week, week.measuredDays > 0, week.measuredDays < week.days.count else { return nil }
        return "\(GoalongUIFormat.count(week.measuredDays, "jour mesuré", plural: "jours mesurés")) sur \(week.days.count)"
    }

    static func partial(_ days: Int) -> String {
        "\(GoalongUIFormat.count(days, "jour")) \(days == 1 ? "n’a pas pu être lu" : "n’ont pas pu être lus") entièrement : il peut en manquer."
    }

    static func spoken(_ week: GoalongTrendWeek?, _ metric: GoalongTrendMetric, period: JournalTrendPeriod = .week, calendar: Calendar = .current) -> String {
        guard let week else { return "Lecture en cours" }
        let figure: String
        switch week.value(metric) {
        case .nothing: figure = "rien d’enregistré"
        case .unclassified(let seconds): figure = "\(duration(seconds)) à classer"
        case .seconds(let seconds): figure = duration(seconds)
        }
        return [period.name(week.start, calendar: calendar) + " : " + figure, measured(week)].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Where the time went

    static func name(_ row: GoalongTrends.Row, calendar: Calendar = .current) -> String {
        switch row.kind {
        case .task(let name): return name
        case .untasked: return "Travail sans tâche"
        case .other: return "Hors travail"
        case .unclassified: return "À classer"
        case .use(let use): return use.isWebsite ? JournalText.name(application: nil, host: use.name) : GoalongActivityPresentation.displayName(use.name)
        case .day(let date): return HomeDate.text(date, "EEE d MMM", calendar)
        }
    }

    /// « 98 % de travail », « Hors travail », « À classer »: one rule for applications, sites and days.
    /// More time to sort than work: « 95 % à classer ». « 1 % de travail » alone would read as a day without work.
    static func share(_ parts: GoalongTrendDay.Parts) -> String {
        guard parts.work > 0 else { return parts.other > 0 && parts.other >= parts.unclassified ? "Hors travail" : "À classer" }
        if parts.unclassified > parts.work, parts.unclassified > parts.other {
            return "\(GoalongUIFormat.percent(min(99, max(1, Int((parts.unclassified / parts.total * 100).rounded()))))) à classer"
        }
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
