#if os(macOS)
import Foundation
import LocalHistoryCore

/// Window-local navigation. Preview uses a separate value; nothing is persisted.
struct GoalongActivityNavigation: Equatable {
    struct Context: Equatable {
        let day: Date
        let period: Int
        /// The date of `day`: after a time zone change the context moves to that date's new midnight.
        fileprivate let dayKey: GoalongCalendarDay

        fileprivate init(day: Date, period: Int, calendar: Calendar) {
            self.day = day
            self.period = period
            dayKey = GoalongCalendarDay(day, calendar: calendar)
        }
    }

    private(set) var day: Date
    private(set) var period: Int
    private(set) var returnContext: Context?
    /// The calendar day this navigation last saw as today. It lives with the navigation, not the
    /// page, so a page rebuilt after midnight still knows that « aujourd’hui » was yesterday.
    private(set) var seenToday: Date
    /// The dates of `day` and `seenToday`, not instants: a time zone change keeps them.
    private var dayKey: GoalongCalendarDay
    private var seenTodayKey: GoalongCalendarDay

    init(day: Date = GoalongToday.now, period: Int = 1, now: Date = GoalongToday.now, calendar: Calendar = .current) {
        self.day = calendar.startOfDay(for: day)
        self.period = [1, 7, 28].contains(period) ? period : 1
        seenToday = calendar.startOfDay(for: now)
        dayKey = GoalongCalendarDay(self.day, calendar: calendar)
        seenTodayKey = GoalongCalendarDay(seenToday, calendar: calendar)
    }

    /// A navigation built when the window opens starts on the day the app already shares (Historique's choice),
    /// never after today; `now` is the reference for today.
    init(sharedDay: Date, period: Int = 1, now: Date = GoalongToday.now, calendar: Calendar = .current) {
        self.init(day: min(calendar.startOfDay(for: sharedDay), calendar.startOfDay(for: now)), period: period, now: now, calendar: calendar)
    }

    func interval(calendar: Calendar = .current) -> DateInterval {
        let start = calendar.date(byAdding: .day, value: 1 - period, to: day) ?? day
        let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        return DateInterval(start: start, end: end)
    }

    mutating func selectDay(_ value: Date, now: Date = GoalongToday.now, calendar: Calendar = .current) {
        setDay(min(calendar.startOfDay(for: value), calendar.startOfDay(for: now)), calendar: calendar)
        returnContext = nil
        setSeenToday(now, calendar: calendar)
    }

    mutating func selectPeriod(_ value: Int) {
        guard [1, 7, 28].contains(value) else { return }
        period = value
        returnContext = nil
    }

    /// R-265: with `earliest`, « précédent » never shows a period mostly before the first day: the step stops
    /// once the period starts on that day, and the last step back ends `period` days after it.
    mutating func step(_ direction: Int, earliest: Date?, now: Date = GoalongToday.now, calendar: Calendar = .current) {
        guard direction == -1 || direction == 1,
              var next = calendar.date(byAdding: .day, value: direction * period, to: day) else { return }
        if direction == -1, let earliest {
            let first = calendar.startOfDay(for: earliest)
            guard let start = calendar.date(byAdding: .day, value: 1 - period, to: day), start > first,
                  let lowest = calendar.date(byAdding: .day, value: period - 1, to: first) else { return }
            next = max(next, lowest)
        }
        selectDay(next, now: now, calendar: calendar)
    }

    /// T-052 (1): the day another page chose (Historique, Vérifier et corriger) becomes this one; the period stays.
    /// False, and nothing changes, when it already is this day.
    @discardableResult
    mutating func followShared(day shared: Date, now: Date = GoalongToday.now, calendar: Calendar = .current) -> Bool {
        let start = min(calendar.startOfDay(for: shared), calendar.startOfDay(for: now))
        guard start != day else { return false }
        selectDay(start, now: now, calendar: calendar)
        return true
    }

    mutating func today(now: Date = GoalongToday.now, calendar: Calendar = .current) {
        setDay(calendar.startOfDay(for: now), calendar: calendar)
        period = 1
        returnContext = nil
        setSeenToday(now, calendar: calendar)
    }

    mutating func openDay(_ value: Date, now: Date = GoalongToday.now, calendar: Calendar = .current) {
        if period > 1 { returnContext = Context(day: day, period: period, calendar: calendar) }
        setDay(min(calendar.startOfDay(for: value), calendar.startOfDay(for: now)), calendar: calendar)
        period = 1
        setSeenToday(now, calendar: calendar)
    }

    /// After midnight, a navigation left on the old today moves to the new today (same period,
    /// return context kept and moved too). A past day chosen by the user keeps its date; after a time
    /// zone change it moves to that date's new midnight. Returns true when the calendar day or the
    /// zone changed since this navigation last saw it (a zone moved west gives an earlier day).
    @discardableResult
    mutating func followToday(now: Date = GoalongToday.now, calendar: Calendar = .current) -> Bool {
        let today = calendar.startOfDay(for: now)
        guard today != seenToday else { return false }
        let todayKey = GoalongCalendarDay(today, calendar: calendar)
        setDay(dayKey == seenTodayKey ? today : dayKey.start(calendar: calendar), calendar: calendar)
        if let context = returnContext {
            let moved = context.dayKey == seenTodayKey ? today : context.dayKey.start(calendar: calendar)
            returnContext = Context(day: moved, period: context.period, calendar: calendar)
        }
        seenToday = today
        seenTodayKey = todayKey
        return true
    }

    mutating func restorePeriod() {
        guard let previous = returnContext else { return }
        day = previous.day
        dayKey = previous.dayKey
        period = previous.period
        returnContext = nil
    }

    private mutating func setDay(_ value: Date, calendar: Calendar) {
        day = value
        dayKey = GoalongCalendarDay(value, calendar: calendar)
    }

    private mutating func setSeenToday(_ now: Date, calendar: Calendar) {
        seenToday = calendar.startOfDay(for: now)
        seenTodayKey = GoalongCalendarDay(seenToday, calendar: calendar)
    }

    /// Also guards the frame before the asynchronous task has cleared its old payload.
    func matches(_ payload: GoalongAnalyticsPayload, preview: Bool, calendar: Calendar = .current) -> Bool {
        payload.isPreview == preview && payload.current.days.count == period
            && payload.current.days.last.map { calendar.isDate($0.date, inSameDayAs: day) } == true
    }

    /// The day selector changes before its read completes. Never offer the previous selection for sharing.
    func shareBlockedReason(payload: GoalongAnalyticsPayload?, paused: Bool, readFailed: Bool,
                            calendar: Calendar = .current) -> String? {
        if paused { return "Le partage est suspendu pendant la pause" }
        guard let payload, matches(payload, preview: false, calendar: calendar) else {
            return readFailed ? "Impossible de lire cette journée" : "Lecture de la journée en attente"
        }
        return payload.current.observedSeconds > 0 ? nil : "Rien à partager ce jour-là"
    }
}

/// R-265: the first day Activité can show, all sources together: this Mac's history (events, seals) and the
/// days imported from Temps d’écran and Santé, which can be older. Nil when no source holds a day.
enum GoalongActivityFirstDay {
    static func earliest(macDays: [Date], imported: Date?, calendar: Calendar = .current) -> Date? {
        (macDays + [imported].compactMap { $0 }).map { calendar.startOfDay(for: $0) }.min()
    }

    /// The oldest day file (`yyyy-MM-dd.json`) of the Temps d’écran archive and of the Santé imports.
    /// Lists two folders, reads no file: call it off the main thread.
    static func importedEarliest(root: URL, calendar: Calendar = .current) -> Date? {
        let folders = [root.appendingPathComponent("apple-screen-time/days", isDirectory: true),
                       root.appendingPathComponent("health", isDirectory: true)]
        return folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? [] }
            .compactMap { name -> Date? in
                guard name.count == 15, name.hasSuffix(".json") else { return nil }
                // GoalongDayParser: a day without midnight (America/Santiago) still parses (C044R2).
                return GoalongDayParser.date(String(name.dropLast(5)), timeZone: calendar.timeZone)
            }
            .min()
    }
}

enum GoalongActivityUsageGrouping: String, CaseIterable, Identifiable {
    case sites, applications
    var id: String { rawValue }
    var title: String { self == .sites ? "Apps et sites" : "Par application" }
}

struct GoalongActivityUsageItem: Identifiable, Equatable {
    let id: String
    let name: String
    let bundleIdentifier: String?
    let isWebsite: Bool
    var seconds: TimeInterval
    /// Parts of `seconds` classified as work / other by the user's work definition.
    var workSeconds: TimeInterval = 0
    var otherSeconds: TimeInterval = 0
    /// Work seconds per task: one application can serve several tasks, or none.
    var tasks: [String: TimeInterval] = [:]
    /// Same usage over the previous period of equal length; nil when not computed.
    var previousSeconds: TimeInterval? = nil

    var unclassifiedSeconds: TimeInterval { max(0, seconds - workSeconds - otherSeconds) }
    /// The class that covers most of this usage, if any.
    var dominantClass: GoalongUsageClass? {
        guard seconds > 0 else { return nil }
        if workSeconds >= seconds * 0.5 { return .work }
        if otherSeconds >= seconds * 0.5 { return .other }
        return nil
    }
    /// How this usage was classified: an application often serves work and other things.
    var classLabel: String {
        guard seconds > 0 else { return "À classer" }
        if workSeconds >= seconds * 0.8 { return "Travail" }
        if otherSeconds >= seconds * 0.8 { return "Hors travail" }
        if workSeconds > 0 && otherSeconds > 0 { return "Mixte" }
        if workSeconds >= seconds * 0.5 { return "Surtout travail" }
        if otherSeconds >= seconds * 0.5 { return "Surtout hors travail" }
        return "À classer"
    }
    var mainTasks: [(name: String, seconds: TimeInterval)] {
        tasks.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map { ($0.key, $0.value) }
    }
}

/// Both groupings partition the very same foreground intervals. A website replaces
/// its browser interval; it never adds another copy of those seconds.
enum GoalongActivityProjection {
    static func usageID(_ segment: GoalongLocalAnalytics.Segment,
                        grouping: GoalongActivityUsageGrouping) -> String? {
        guard segment.kind.isActive else { return nil }
        if grouping == .sites, let host = segment.host, !host.isEmpty { return "site:" + host }
        return "app:" + (segment.bundleIdentifier ?? segment.application ?? "unattributed")
    }

    static func usage(_ period: GoalongLocalAnalytics.Period,
                      grouping: GoalongActivityUsageGrouping,
                      previous: GoalongLocalAnalytics.Period? = nil) -> [GoalongActivityUsageItem] {
        var result: [String: GoalongActivityUsageItem] = [:]
        for day in period.days {
            for segment in day.segments {
                guard let id = usageID(segment, grouping: grouping) else { continue }
                let website = id.hasPrefix("site:")
                var item = result[id] ?? GoalongActivityUsageItem(
                    id: id,
                    name: website ? (segment.host ?? "Site") : (segment.application ?? "Activité non attribuée"),
                    bundleIdentifier: website ? nil : segment.bundleIdentifier,
                    isWebsite: website,
                    seconds: 0
                )
                item.seconds += segment.seconds
                if segment.kind == .work {
                    item.workSeconds += segment.seconds
                    if let task = segment.task { item.tasks[task, default: 0] += segment.seconds }
                } else if segment.kind == .other { item.otherSeconds += segment.seconds }
                result[id] = item
            }
        }
        if let previous, previous.observedSeconds > 0 {
            var before: [String: TimeInterval] = [:]
            for day in previous.days {
                for segment in day.segments {
                    guard let id = usageID(segment, grouping: grouping) else { continue }
                    before[id, default: 0] += segment.seconds
                }
            }
            for key in result.keys { result[key]?.previousSeconds = before[key] ?? 0 }
        }
        return result.values.sorted { a, b in
            a.seconds == b.seconds ? a.id < b.id : a.seconds > b.seconds
        }
    }

    static func seconds(for item: GoalongActivityUsageItem, in day: GoalongLocalAnalytics.Day,
                        grouping: GoalongActivityUsageGrouping) -> TimeInterval {
        day.segments.filter { usageID($0, grouping: grouping) == item.id }
            .reduce(0) { $0 + $1.seconds }
    }

    static func hasClassification(_ period: GoalongLocalAnalytics.Period) -> Bool {
        period.days.contains { $0.seconds(.work) + $0.seconds(.other) > 0 }
    }

    static func canCompare(_ current: GoalongLocalAnalytics.Period,
                           to previous: GoalongLocalAnalytics.Period,
                           calendar: Calendar = .current) -> Bool {
        guard !current.days.isEmpty, current.days.count == previous.days.count,
              current.classifierVersions == previous.classifierVersions else { return false }
        return (current.days + previous.days).allSatisfy { day in
            guard day.state == .ready, day.activeSeconds > 0,
                  let end = calendar.date(byAdding: .day, value: 1, to: day.date) else { return false }
            return day.end >= end
        }
    }

    static func dayLabel(_ day: GoalongLocalAnalytics.Day) -> String {
        if day.state == .incomplete { return "Lecture incomplète" }
        if day.activeSeconds > 0 { return GoalongAnalyticsFormatting.duration(day.activeSeconds) + " actives" }
        if day.observedSeconds > 0 { return "0 min actives observées" }
        return day.eventCount > 0 ? "Premières traces, durée non mesurable" : "Sans enregistrement"
    }
}
#endif
