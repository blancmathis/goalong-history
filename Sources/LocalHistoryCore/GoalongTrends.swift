import Foundation

/// One day, reduced to what a trend needs: its totals, never its windows. The totals come from the same `Day` as every
/// other figure, so a day reads the same here and in the journal of that day.
public struct GoalongTrendDay: Equatable, Sendable {
    /// One application or one site: how its time was classified.
    public struct Use: Equatable, Sendable {
        public let id: String
        public let name: String
        public let bundleIdentifier: String?
        public let isWebsite: Bool
        public var parts: Parts
    }
    public struct Parts: Equatable, Sendable {
        public var work: TimeInterval
        public var other: TimeInterval
        public var unclassified: TimeInterval
        public var total: TimeInterval { work + other + unclassified }

        public init(work: TimeInterval = 0, other: TimeInterval = 0, unclassified: TimeInterval = 0) {
            self.work = work; self.other = other; self.unclassified = unclassified
        }
        mutating func add(_ seconds: TimeInterval, _ kind: GoalongLocalAnalytics.Kind) {
            switch kind {
            case .work: work += seconds
            case .other: other += seconds
            case .unclassified: unclassified += seconds
            case .idle, .concealed, .unobserved: break
            }
        }
        static func + (a: Parts, b: Parts) -> Parts {
            Parts(work: a.work + b.work, other: a.other + b.other, unclassified: a.unclassified + b.unclassified)
        }
    }

    public let date: Date
    public let state: GoalongLocalAnalytics.State
    public let parts: Parts
    /// The longest work session (same tolerance as the sessions of a day).
    public let longest: TimeInterval
    public let applications: [Use]
    public let websites: [Use]
    /// Work time by task name; work without a task is not in it.
    public let tasks: [String: TimeInterval]
    /// Where the time nobody classified went: the site when there is one, else the application.
    public let toClassify: [Use]
    /// The applications that showed a site that day: an answer for the whole application would decide for every site.
    public let browsers: Set<String>

    /// Something was seen that day; a day read only in part counts for that part, like in its own journal.
    /// Anything else is an absence, not a zero.
    public var isMeasured: Bool { state != .noSource && parts.total > 0 }
    /// Not all of the day could be read: some of its time may be missing.
    public var isPartial: Bool { state == .incomplete }

    public init(_ day: GoalongLocalAnalytics.Day) {
        date = day.date; state = day.state
        parts = Parts(work: day.seconds(.work), other: day.seconds(.other), unclassified: day.seconds(.unclassified))
        longest = day.workBlocks(minimumMinutes: 1).map(\.workSeconds).max() ?? 0
        var applications: [String: Use] = [:], websites: [String: Use] = [:], tasks: [String: TimeInterval] = [:]
        var pending: [String: Use] = [:], browsers: Set<String> = []
        for segment in day.segments where segment.kind.isActive && segment.seconds > 0 {
            let id = "app:" + (segment.bundleIdentifier ?? segment.application ?? "unattributed")
            applications[id, default: Use(id: id, name: segment.application ?? "", bundleIdentifier: segment.bundleIdentifier,
                                          isWebsite: false, parts: Parts())].parts.add(segment.seconds, segment.kind)
            if segment.kind == .unclassified {
                let site = segment.host.flatMap { $0.isEmpty ? nil : $0 }, place = site.map { "site:" + $0 } ?? id
                pending[place, default: Use(id: place, name: site ?? segment.application ?? "", bundleIdentifier: site == nil ? segment.bundleIdentifier : nil,
                                            isWebsite: site != nil, parts: Parts())].parts.add(segment.seconds, .unclassified)
            }
            if let host = segment.host, !host.isEmpty {
                browsers.insert(id)
                let id = "site:" + host
                websites[id, default: Use(id: id, name: host, bundleIdentifier: nil, isWebsite: true, parts: Parts())]
                    .parts.add(segment.seconds, segment.kind)
            }
            if segment.kind == .work, let task = segment.task { tasks[task, default: 0] += segment.seconds }
        }
        self.applications = applications.values.sorted { $0.id < $1.id }
        self.websites = websites.values.sorted { $0.id < $1.id }
        self.tasks = tasks
        toClassify = pending.values.sorted { $0.id < $1.id }
        self.browsers = browsers
    }
}

public enum GoalongTrendMetric: String, CaseIterable, Identifiable, Sendable {
    case work, longest, other
    public var id: String { rawValue }
}

/// What a week says about one metric.
public enum GoalongTrendValue: Equatable, Sendable {
    /// No day of the week was measured.
    case nothing
    /// Time was measured, but none of it is classified yet: its work time is unknown, not zero.
    case unclassified(TimeInterval)
    case seconds(TimeInterval)

    public var seconds: TimeInterval? { if case .seconds(let value) = self { return value }; return nil }
}

/// One column of the page: a week from Monday to Sunday, or a calendar month when the page shows a year.
public struct GoalongTrendWeek: Identifiable, Equatable, Sendable {
    /// Monday, or the first of the month.
    public let start: Date
    /// The days up to today, oldest first.
    public let days: [GoalongTrendDay]
    public let isCurrent: Bool
    /// The journal began after this Monday: the week cannot be compared with a whole one.
    public let journalStart: Date?
    public let measuredDays: Int
    public let partialDays: Int
    public let parts: GoalongTrendDay.Parts
    public let longest: TimeInterval
    public var id: Date { start }

    public init(start: Date, days: [GoalongTrendDay], isCurrent: Bool, firstDay: Date?) {
        self.start = start; self.days = days; self.isCurrent = isCurrent
        journalStart = firstDay.flatMap { first in
            first > start && days.contains { $0.date >= first } ? first : nil
        }
        let measured = days.filter(\.isMeasured)
        measuredDays = measured.count
        partialDays = days.filter(\.isPartial).count
        parts = measured.reduce(GoalongTrendDay.Parts()) { $0 + $1.parts }
        longest = measured.map(\.longest).max() ?? 0
    }

    public func value(_ metric: GoalongTrendMetric) -> GoalongTrendValue {
        guard measuredDays > 0 else { return .nothing }
        guard parts.work > 0 || parts.other > 0 else { return .unclassified(parts.unclassified) }
        switch metric {
        case .work: return .seconds(parts.work)
        case .longest: return .seconds(longest)
        case .other: return .seconds(parts.other)
        }
    }
    /// A month measured on fewer days says nothing against another: 5 days are not « 54 h de moins ».
    public static let fewestDaysOfAMonth = 10
    /// Under this, a day was hardly seen: it says nothing of the week it is in.
    public static let shortestDay: TimeInterval = 30 * 60
    /// Too few days really seen to be compared: under five days of a week, under ten days of a month.
    public var isThin: Bool {
        let seen = days.filter { $0.isMeasured && $0.parts.total >= Self.shortestDay }.count
        return days.count <= 7 ? seen * 7 < days.count * 5 : seen < Self.fewestDaysOfAMonth
    }
    /// Over a quarter of the time was never said to be work or not: its hours of work are not known, they are not few.
    public var isUnsorted: Bool { parts.total > 0 && parts.unclassified * 4 > parts.total }
    /// A finished week or month, really seen and sorted: the only kinds a habit is made of.
    public var isWhole: Bool { !isCurrent && journalStart == nil && !isThin && !isUnsorted }
}

/// Some weeks in a row, the last one being the current one.
public struct GoalongTrends: Equatable, Sendable {
    /// Oldest first; nil while a week is being read.
    public let weeks: [GoalongTrendWeek?]

    public init(weeks: [GoalongTrendWeek?]) { self.weeks = weeks }

    public var isRead: Bool { !weeks.contains { $0 == nil } }
    public var read: [GoalongTrendWeek] { weeks.compactMap { $0 } }
    public var partialDays: Int { read.reduce(0) { $0 + $1.partialDays } }

    /// The finished weeks left out of a comparison because they were hardly measured.
    public var thinWeeks: Int { read.filter { !$0.isCurrent && $0.measuredDays > 0 && $0.isThin }.count }

    /// Those measured well enough, whose time is for too large a part still to be sorted.
    public var unsortedWeeks: Int { read.filter { !$0.isCurrent && $0.measuredDays > 0 && !$0.isThin && $0.isUnsorted }.count }

    private func whole(_ metric: GoalongTrendMetric) -> [(index: Int, seconds: TimeInterval)] {
        guard isRead else { return [] }
        return read.enumerated().compactMap { index, week in
            week.isWhole ? week.value(metric).seconds.map { (index: index, seconds: $0) } : nil
        }
    }

    /// The mean of the finished weeks that were measured. Nil under two of them.
    public func usual(_ metric: GoalongTrendMetric) -> TimeInterval? {
        let values = whole(metric).map(\.seconds)
        return values.count >= 2 ? Self.mean(values) : nil
    }

    public struct Change: Equatable, Sendable {
        public let seconds: TimeInterval
        /// How far back the first week compared is.
        public let weeksAgo: Int
    }
    /// The last finished weeks against the first ones: three and three, fewer when there are fewer.
    public func change(_ metric: GoalongTrendMetric) -> Change? {
        let values = whole(metric)
        guard values.count >= 2, let first = values.first else { return nil }
        let size = weeks.count <= 4 ? 1 : min(3, values.count / 2)
        return Change(seconds: Self.mean(values.suffix(size).map(\.seconds)) - Self.mean(values.prefix(size).map(\.seconds)),
                      weeksAgo: weeks.count - first.index)
    }
    private static func mean(_ values: [TimeInterval]) -> TimeInterval { values.reduce(0, +) / Double(max(1, values.count)) }

    // MARK: Where the time went

    public enum Grouping: String, CaseIterable, Identifiable, Sendable {
        case task, application, website, day
        public var id: String { rawValue }
    }
    public struct Row: Identifiable, Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case task(String), untasked, other, unclassified
            case use(GoalongTrendDay.Use)
            case day(Date)
        }
        public let kind: Kind
        public let parts: GoalongTrendDay.Parts
        public var id: String {
            switch kind {
            case .task(let name): return "task:" + name
            case .untasked: return "untasked"
            case .other: return "other"
            case .unclassified: return "unclassified"
            case .use(let use): return use.id
            case .day(let date): return "day:\(date.timeIntervalSinceReferenceDate)"
            }
        }
        /// Shown whatever the length of the list.
        public var isRemainder: Bool { kind == .untasked || kind == .other || kind == .unclassified }
    }

    /// By task, by application and by day, the rows add up to the measured time. By site, to the time spent on sites.
    public static func rows(_ days: [GoalongTrendDay], by grouping: Grouping) -> [Row] {
        let days = days.filter(\.isMeasured)
        let total = days.reduce(GoalongTrendDay.Parts()) { $0 + $1.parts }
        switch grouping {
        case .task:
            let tasks = days.reduce(into: [String: TimeInterval]()) { $0.merge($1.tasks, uniquingKeysWith: +) }
            var rows = tasks.map { Row(kind: .task($0.key), parts: .init(work: $0.value)) }.sorted(by: longer)
            // Rounding of the sums aside, what no task claims.
            let untasked = total.work - tasks.values.reduce(0, +)
            if untasked >= 1 { rows.append(Row(kind: .untasked, parts: .init(work: untasked))) }
            if total.other > 0 { rows.append(Row(kind: .other, parts: .init(other: total.other))) }
            if total.unclassified > 0 { rows.append(Row(kind: .unclassified, parts: .init(unclassified: total.unclassified))) }
            return rows
        case .application, .website:
            var uses: [String: GoalongTrendDay.Use] = [:]
            for use in days.flatMap({ grouping == .website ? $0.websites : $0.applications }) {
                if let held = uses[use.id] { uses[use.id]?.parts = held.parts + use.parts } else { uses[use.id] = use }
            }
            return uses.values.map { Row(kind: .use($0), parts: $0.parts) }.sorted(by: longer)
        case .day:
            return days.sorted { $0.date > $1.date }.map { Row(kind: .day($0.date), parts: $0.parts) }
        }
    }
    private static func longer(_ a: Row, _ b: Row) -> Bool {
        a.parts.total == b.parts.total ? a.id < b.id : a.parts.total > b.parts.total
    }

    // MARK: Dates

    /// The Mondays of the last `count` weeks, oldest first. By calendar days: a week with a clock change stays a week.
    public static func weekStarts(count: Int, now: Date, calendar: Calendar) -> [Date] {
        let today = calendar.startOfDay(for: now)
        let sinceMonday = (calendar.component(.weekday, from: today) + 5) % 7
        return (0..<count).reversed().compactMap { index in
            calendar.date(byAdding: .day, value: -sinceMonday - 7 * index, to: today).map(calendar.startOfDay)
        }
    }
    /// The first days of the last `count` months, oldest first, the current month included.
    public static func monthStarts(count: Int, now: Date, calendar: Calendar) -> [Date] {
        guard let current = calendar.dateInterval(of: .month, for: now)?.start else { return [] }
        return (0..<count).reversed().compactMap { calendar.date(byAdding: .month, value: -$0, to: current).map(calendar.startOfDay) }
    }
    /// The days of a month, without the days to come.
    public static func monthDays(from start: Date, now: Date, calendar: Calendar) -> [Date] {
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start).map(calendar.startOfDay) }.filter { $0 <= now }
    }
    /// The seven days of a week, without the days to come.
    public static func days(from start: Date, now: Date, calendar: Calendar) -> [Date] {
        (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start).map(calendar.startOfDay) }.filter { $0 <= now }
    }
}
