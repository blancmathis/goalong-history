#if os(macOS)
import Foundation
import LocalHistoryCore
import SwiftUI

/// Everything the page can draw. « Forme », « Repos », « Protéines » and the hour of going to bed have no source in the app.
enum JournalTrendData: String, CaseIterable, Identifiable {
    case work, longest, other, sleep, steps, training, energy, evening, pulse, workouts
    var id: String { rawValue }
    /// Lines of the overview.
    static let limit = 6

    enum Group: String, CaseIterable, Identifiable {
        case work, body, felt
        var id: String { rawValue }
        var title: String { self == .work ? "Travail" : self == .body ? "Corps" : "Ton ressenti" }
    }
    init(_ metric: GoalongTrendMetric) { self = metric == .work ? .work : metric == .longest ? .longest : .other }
    var metric: GoalongTrendMetric? { GoalongTrendMetric(rawValue: rawValue) }
    var group: Group {
        switch self {
        case .work, .longest, .other: return .work
        case .sleep, .steps, .training, .pulse, .workouts: return .body
        case .energy, .evening: return .felt
        }
    }
    var title: String {
        switch self {
        case .work: return GoalongTrendMetric.work.title
        case .longest: return GoalongTrendMetric.longest.title
        case .other: return GoalongTrendMetric.other.title
        case .sleep: return "Sommeil"
        case .steps: return "Pas"
        case .training: return "Entraînement"
        case .energy: return "Énergie"
        case .evening: return "Ta journée"
        case .pulse: return "Pouls au repos"
        case .workouts: return "Séances Apple Santé"
        }
    }
    func caption(_ period: JournalTrendPeriod) -> String {
        switch self {
        case .work, .other: return period.per
        case .longest: return "sans pause"
        case .sleep, .steps: return "par jour"
        case .training, .workouts: return "séances faites"
        case .energy, .evening: return "tes réponses, sur 5"
        case .pulse: return "en moyenne"
        }
    }
    /// A mean is a line and starts anywhere; a quantity is a column and starts at zero.
    var isLine: Bool { self == .sleep || self == .pulse || self == .energy || self == .evening }
    /// It adds up over the period: the current one is « jusqu’ici ».
    var isSum: Bool { metric != nil || self == .training || self == .workouts }
    var color: Color { metric?.color ?? (self == .evening ? HomeTheme.ink : HomeTheme.health) }

    /// Said after the large figure: « 4,5 » alone does not say how high it can go.
    var scale: String? { self == .energy || self == .evening ? "sur 5" : nil }

    func figure(_ value: Double) -> String {
        switch self {
        case .work, .longest, .other, .sleep: return JournalTrendsText.duration(value)
        case .steps, .training, .workouts: return GoalongUIFormat.number(Int(value.rounded()))
        case .energy, .evening: return GoalongUIFormat.number((value * 10).rounded() / 10)
        case .pulse: return GoalongUIFormat.number(Int(value.rounded())) + "\u{00A0}bpm"
        }
    }
    /// The figure of a difference, without its sign. Nil: too small to be one.
    func difference(_ value: Double) -> String? {
        let size = abs(value)
        switch self {
        case .work, .longest, .other: return (size / 60).rounded() >= 1 ? figure(size) : nil
        // A mean of nights moves by a few minutes on its own.
        case .sleep: return (size / 60).rounded() >= 5 ? figure(size) : nil
        case .steps, .training, .workouts, .pulse: return size.rounded() >= 1 ? figure(size) : nil
        case .energy, .evening: return (size * 10).rounded() >= 1 ? figure(size) : nil
        }
    }
}

/// One measure over the columns of the page, with its words. Pure: the chart, the overview and the comparison read the same one.
struct JournalTrendSeries: Identifiable {
    struct Column: Equatable {
        /// Nil: nothing was recorded. Never a zero.
        var value: Double?
        var isRead = true
        /// A finished period, whole: the only kind a habit is made of.
        var isWhole = false
        var figure = JournalTrendsText.absent
        var note: String?
        /// What a narrow page has room for.
        var shortNote: String?
        /// Under the large figure: the same words, with the period they speak of.
        var detail = " "
        var spoken = ""
        /// « 4 jours mesurés sur 7 »
        var measured: String?

        static let reading = Column(isRead: false, figure: " ", spoken: "Lecture en cours")
    }
    typealias Sentence = (before: String, figure: String, after: String)
    let data: JournalTrendData
    let columns: [Column]
    let usual: Double?
    let sentence: Sentence?
    var id: String { data.rawValue }

    /// The finished periods that have a value.
    var finished: Int { columns.filter { $0.isWhole && $0.value != nil }.count }
    /// « Comparer avec » needs eight of them.
    var canCompare: Bool { finished >= JournalTrendLink.minimum }

    /// The time measured by this Mac.
    init(_ trends: GoalongTrends, _ metric: GoalongTrendMetric, period: JournalTrendPeriod = .week, calendar: Calendar = .current) {
        let usual = trends.usual(metric)
        data = JournalTrendData(metric)
        self.usual = usual
        columns = trends.weeks.map { week -> Column in
            guard let week else { return .reading }
            return Column(value: week.value(metric).seconds, isWhole: week.isWhole, figure: JournalTrendsText.value(week, metric),
                          note: JournalTrendsText.note(week, metric, usual: usual, calendar: calendar),
                          shortNote: JournalTrendsText.note(week, metric, usual: usual, short: true, calendar: calendar),
                          detail: JournalTrendsText.detail(week, metric, usual: usual, period: period, calendar: calendar),
                          spoken: JournalTrendsText.spoken(week, metric, period: period, calendar: calendar),
                          measured: JournalTrendsText.measured(week))
        }
        sentence = JournalTrendsText.change(trends, metric, period: period, calendar: calendar)
    }

    /// The sessions followed in « Entraînement », week by week.
    init(_ history: TrainingHistory, starts: [Date?]) {
        let usual = history.usual(.sessions)
        data = .training
        self.usual = usual
        columns = history.weeks.enumerated().map { index, week -> Column in
            let start = week?.start ?? (starts.indices.contains(index) ? starts[index] : nil)
            let note = TrainingHistoryText.note(week, .sessions, usual: usual)
            return Column(value: week?.value(.sessions), isWhole: week.map { !$0.isCurrent } ?? false, figure: TrainingHistoryText.value(week, .sessions),
                          note: note, shortNote: week == nil ? note : week?.isCurrent == true ? "jusqu’ici" : nil,
                          detail: start.map { TrainingHistoryText.detail(week, start: $0, .sessions, usual: usual) } ?? note,
                          spoken: start.map { TrainingHistoryText.spoken(week, start: $0, .sessions) } ?? note)
        }
        sentence = TrainingHistoryText.sentence(history, .sessions)
    }

    /// Values dated by day: their mean over each period, or their sum.
    /// `since`: from that day on, a period without a value is a real zero (sums only).
    init(_ data: JournalTrendData, values: [(date: Date, value: Double)], starts: [Date?], since: Date? = nil, now: Date,
         period: JournalTrendPeriod = .week, calendar: Calendar = .current) {
        struct Part { var value: Double?; var count = 0; var days = 0; var isWhole = false }
        let parts = starts.enumerated().map { index, start -> Part in
            guard let start else { return Part() }
            let next = calendar.date(byAdding: period == .week ? .day : .month, value: period == .week ? 7 : 1, to: start) ?? start
            let mine = values.filter { $0.date >= start && $0.date < next }
            let sum = mine.reduce(0) { $0 + $1.value }
            let days = period == .week ? GoalongTrends.days(from: start, now: now, calendar: calendar) : GoalongTrends.monthDays(from: start, now: now, calendar: calendar)
            var part = Part(count: mine.count, days: days.count, isWhole: index < starts.count - 1)
            if data.isSum {
                let isKnown = since.map { next > $0 } ?? false
                part.value = mine.isEmpty && !isKnown ? nil : sum
                // The first period is only a part of itself.
                if let since, start < since { part.isWhole = false }
            } else if !mine.isEmpty { part.value = sum / Double(mine.count) }
            return part
        }
        let habit = parts.filter(\.isWhole).compactMap(\.value)
        let usual = habit.count >= 2 ? habit.reduce(0, +) / Double(habit.count) : nil
        self.data = data
        self.usual = usual
        columns = parts.enumerated().map { index, part -> Column in
            guard let start = starts[index] else { return .reading }
            let isCurrent = index == starts.count - 1, name = period.name(start, calendar: calendar)
            guard let value = part.value else {
                let nothing = "rien d’enregistré", now = period == .week ? "Cette semaine" : "Ce mois-ci"
                return Column(isWhole: part.isWhole, note: nothing, shortNote: nothing, detail: (isCurrent ? now : name) + " · " + nothing, spoken: name + " : " + nothing)
            }
            let figure = data.figure(value), measured = data.isSum ? nil : JournalTrendsText.measured(part.count, of: part.days)
            let note = isCurrent && data.isSum ? "jusqu’ici" + (usual.map { " · d’habitude " + data.figure($0) } ?? "")
                : usual.map { JournalTrendsText.gap(data, value - $0) }
            let detail = isCurrent && data.isSum ? JournalTrendsText.soFar(note ?? "", period)
                : [isCurrent ? period.current : name, note].compactMap { $0 }.joined(separator: " · ")
            return Column(value: value, isWhole: part.isWhole, figure: figure, note: note, shortNote: isCurrent && data.isSum ? "jusqu’ici" : nil, detail: detail,
                          spoken: [name + " : " + figure, measured].compactMap { $0 }.joined(separator: ", "), measured: measured)
        }

        // The last periods against the first ones. A sum leaves the current one out, a mean keeps it.
        let known = parts.enumerated().compactMap { index, part -> (index: Int, value: Double)? in
            guard part.isWhole || (!data.isSum && index == parts.count - 1), let value = part.value else { return nil }
            return (index: index, value: value)
        }
        if starts.contains(where: { $0 == nil }) { sentence = nil }
        else if known.count < 2 { sentence = (JournalTrendsText.tooFew(period), "", "") }
        else {
            let size = parts.count <= 4 ? 1 : min(3, known.count / 2)
            func mean(_ part: ArraySlice<(index: Int, value: Double)>) -> Double { part.reduce(0) { $0 + $1.value } / Double(part.count) }
            sentence = JournalTrendsText.change(data, mean(known.suffix(size)) - mean(known.prefix(size)), ago: parts.count - known[0].index,
                                                start: starts[known[0].index], period: period, calendar: calendar)
        }
    }
}

/// Do two measures move on the same side of what is usual? A link, never a cause.
struct JournalTrendLink: Equatable {
    static let minimum = 8
    let together: Int
    let total: Int

    init(together: Int, total: Int) { self.together = together; self.total = total }
    /// Only the finished periods where both have a value.
    init(_ a: JournalTrendSeries, _ b: JournalTrendSeries) {
        guard let usualA = a.usual, let usualB = b.usual else { self.init(together: 0, total: 0); return }
        let pairs = zip(a.columns, b.columns).compactMap { one, two -> Bool? in
            guard one.isWhole, two.isWhole, let x = one.value, let y = two.value else { return nil }
            return (x > usualA) == (y > usualB)
        }
        self.init(together: pairs.filter { $0 }.count, total: pairs.count)
    }

    func sentence(_ period: JournalTrendPeriod) -> JournalTrendSeries.Sentence {
        guard total >= Self.minimum else { return ("Trop peu de \(period == .week ? "semaines" : "mois") en commun pour le dire.", "", "") }
        if together * 10 >= total * 8 { return ("Elles bougent ensemble : ", period.count(together) + " sur \(total)", ". Un lien, pas une preuve.") }
        if together * 10 <= total * 2 { return ("L’une monte quand l’autre descend : ", period.count(total - together) + " sur \(total)", ".") }
        // The same bound as above: eight in ten.
        return ("Pas de lien net : du même côté de l’habitude ", period.count(together) + " sur \(total)", ", il en faut \((total * 8 + 9) / 10).")
    }
}

extension JournalTrendsText {
    static func measured(_ count: Int, of total: Int) -> String? {
        count > 0 && count < total ? "\(GoalongUIFormat.count(count, "jour mesuré", plural: "jours mesurés")) sur \(total)" : nil
    }
    static func gap(_ data: JournalTrendData, _ difference: Double) -> String {
        data.difference(difference).map { $0 + " de \(difference > 0 ? "plus" : "moins") que d’habitude" } ?? "comme d’habitude"
    }
    static func change(_ data: JournalTrendData, _ difference: Double, ago: Int, start: Date?, period: JournalTrendPeriod,
                       calendar: Calendar = .current) -> JournalTrendSeries.Sentence {
        guard let figure = data.difference(difference) else { return (noChange(ago, period), "", "") }
        let up = difference > 0, way = up ? "plus" : "moins", since = period.since(ago, start: start, calendar: calendar) + "."
        let points = figure + (abs(difference) >= 2 ? " points" : " point"), sessions = Int(abs(difference).rounded())
        switch data {
        case .work, .longest, .other: return ("", figure, " de \(way) \(since)")
        case .sleep: return ("Tu dors ", figure, " de \(way) par jour \(since)")
        case .steps: return ("Tu fais ", figure + " pas", " de \(way) par jour \(since)")
        case .training, .workouts: return ("Tu fais ", FrenchCount.count(sessions, "séance", "séances"), " de \(way) \(period.per) \(since)")
        case .pulse: return ("Ton pouls au repos est ", figure, " plus \(up ? "haut" : "bas") \(since)")
        case .energy: return ("Ton énergie est ", points, " plus \(up ? "haute" : "basse") \(since)")
        case .evening: return ("Tu notes tes journées ", points, " plus \(up ? "haut" : "bas") \(since)")
        }
    }
}

/// What the page has read, and the measures it can make of it.
struct JournalTrendsMaterial {
    let trends: GoalongTrends
    let starts: [Date?]
    let period: JournalTrendPeriod
    let now: Date
    var health: [JournalHealthDay] = []
    var evenings: [JournalEvening] = []
    /// The weeks of « Entraînement »; nil without one, and over a year.
    var history: TrainingHistory?
    var runs: [TrainingRun] = []
    var calendar = Calendar.current

    /// Known in the last twelve months, whatever the period on screen: a line does not come and go with it.
    var available: [JournalTrendData] {
        JournalTrendData.allCases.filter { data in
            switch data {
            case .work, .longest, .other: return true
            case .training: return period == .week ? history != nil : isPresent(.training)
            default: return !values(data).isEmpty
            }
        }
    }
    /// It has something to show in the period on screen.
    func isPresent(_ data: JournalTrendData) -> Bool {
        if let metric = data.metric { return trends.read.contains { $0.value(metric).seconds != nil } }
        if data == .training, period == .week { return history != nil }
        guard let first = starts.compactMap({ $0 }).first else { return false }
        return values(data).contains { $0.date >= first && $0.date <= now }
    }
    func series(_ data: JournalTrendData) -> JournalTrendSeries {
        if let metric = data.metric { return JournalTrendSeries(trends, metric, period: period, calendar: calendar) }
        if data == .training, let history { return JournalTrendSeries(history, starts: starts) }
        let values = values(data)
        // Sessions are followed in Goalong: after the first one, a month without any is a real zero. An import can leave them out.
        return JournalTrendSeries(data, values: values, starts: starts, since: data == .training ? values.map { $0.date }.min() : nil, now: now,
                                  period: period, calendar: calendar)
    }
    private func values(_ data: JournalTrendData) -> [(date: Date, value: Double)] {
        switch data {
        case .work, .longest, .other: return []
        case .sleep: return health.compactMap { day in day.sleep.flatMap { $0 >= JournalHealthDay.shortestNight ? (date: day.date, value: $0) : nil } }
        case .steps: return health.compactMap { day in day.steps.map { (date: day.date, value: $0) } }
        case .pulse: return health.compactMap { day in day.pulse.map { (date: day.date, value: $0) } }
        case .workouts: return health.compactMap { day in day.workouts > 0 ? (date: day.date, value: Double(day.workouts)) : nil }
        case .energy: return evenings.compactMap { day in day.energy.map { (date: day.date, value: Double($0)) } }
        case .evening: return evenings.compactMap { day in day.day.map { (date: day.date, value: Double($0)) } }
        case .training: return runs.filter(\.finished).map { (date: $0.startedAt, value: 1) }
        }
    }

    /// The days of « Sommeil » or « Santé », the newest first.
    func rows(_ topic: JournalTrendsTopic, column: Int?) -> [JournalTrendsBodyRow] {
        let starts = starts.compactMap { $0 }
        guard let first = column.map({ starts.indices.contains($0) ? starts[$0] : now }) ?? starts.first else { return [] }
        let end = column.flatMap { starts.indices.contains($0 + 1) ? starts[$0 + 1] : nil } ?? .distantFuture
        var rows: [Date: JournalTrendsBodyRow] = [:]
        func isShown(_ date: Date) -> Bool { date >= first && date < end && date <= now }
        for day in health where isShown(day.date) && (topic == .health || day.sleep != nil || day.pulse != nil) {
            rows[day.date] = JournalTrendsBodyRow(date: day.date, sleep: day.sleep, pulse: day.pulse, steps: day.steps)
        }
        if topic == .health {
            for day in evenings where isShown(day.date) {
                rows[day.date, default: JournalTrendsBodyRow(date: day.date)].answer(day)
            }
            for day in trends.read.flatMap(\.days) where day.isMeasured && (day.parts.work > 0 || day.parts.other > 0) {
                rows[day.date]?.work = day.parts.work
            }
        }
        return rows.values.filter { !$0.isEmpty }.sorted { $0.date > $1.date }
    }
}

/// One day of the body: only what was imported or answered.
struct JournalTrendsBodyRow: Identifiable, Equatable {
    let date: Date
    var sleep: Double?
    var pulse: Double?
    var steps: Double?
    var energy: Double?
    var evening: Double?
    var work: Double?
    var moved: String?
    var id: Date { date }
    var isEmpty: Bool { sleep == nil && pulse == nil && steps == nil && energy == nil && evening == nil && moved == nil }

    mutating func answer(_ day: JournalEvening) {
        energy = day.energy.map(Double.init); evening = day.day.map(Double.init); moved = day.moved
    }
}

/// The lines the member chose for the overview, kept as text. Never chosen: the first ones.
struct JournalTrendsShown: Equatable {
    static let key = "goalong.trends.data"
    /// Words this build does not know stay: another build may.
    private var stored: [String]
    init(_ text: String) { stored = text.split(separator: ",").map(String.init) }
    var text: String { stored.joined(separator: ",") }

    func data(_ available: [JournalTrendData]) -> [JournalTrendData] {
        let kept = available.filter { stored.contains($0.rawValue) }
        return Array((kept.isEmpty ? available : kept).prefix(JournalTrendData.limit))
    }
    /// Six at most, one at least.
    func canChange(_ data: JournalTrendData, _ available: [JournalTrendData]) -> Bool {
        let shown = self.data(available)
        return shown.contains(data) ? shown.count > 1 : shown.count < JournalTrendData.limit
    }
    mutating func change(_ data: JournalTrendData, _ available: [JournalTrendData]) {
        guard canChange(data, available) else { return }
        let shown = self.data(available), away = stored.filter { word in !available.contains { $0.rawValue == word } }
        stored = (shown.contains(data) ? shown.filter { $0 != data } : shown + [data]).map(\.rawValue) + away
    }
}
#endif
