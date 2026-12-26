#if os(macOS)
import Combine
import Foundation
import LocalHistoryCore

/// Reads one day at a time and keeps only its small total: twelve weeks of windows never sit in memory together.
/// It creates no file of its own. Today comes from the reader the tab « Jour » uses, so both tabs say the same.
actor GoalongTrendsReader {
    /// What decided the class of a segment: while no answer changes for any of them, the total of the day holds.
    private struct Context: Hashable { let key, application, bundleIdentifier, host: String? }
    private struct Held {
        let revision: String
        let contexts: [Context]
        let answers: [GoalongWorkAssignment?]
        let day: GoalongTrendDay
        /// A day read in part is tried again later, not at every refresh.
        let readAt: TimeInterval
    }
    static let retryDelay: TimeInterval = 600
    private let analytics: GoalongAnalyticsReader
    private var held: [Date: Held] = [:]
    /// Days read from the disk, for the tests.
    private(set) var reads = 0

    init(analytics: GoalongAnalyticsReader) { self.analytics = analytics }

    func forget() { held.removeAll() }

    /// The days of one week up to today, oldest first.
    func week(from start: Date, now: Date, verdicts: GoalongWorkVerdicts, calendar: Calendar) async throws -> [GoalongTrendDay] {
        let root = analytics.root
        let pause = try GoalongGlobalPause.admit(in: root)
        let barrier = DerivedHistoryWriteBarrier.shared
        guard let admission = barrier.admission() else { throw CancellationError() }
        var days: [GoalongTrendDay] = []
        for date in GoalongTrends.days(from: start, now: now, calendar: calendar) {
            try Task.checkCancellation()
            if calendar.isDate(date, inSameDayAs: now) {
                days.append(GoalongTrendDay(try await analytics.focusDay(date, verdicts: verdicts)))
            } else {
                days.append(try past(date, root: root, now: now, verdicts: verdicts, calendar: calendar))
            }
        }
        // A pause or an erasure during the read: nothing of it is shown.
        try GoalongGlobalPause.revalidate(pause, in: root)
        guard barrier.isCurrent(admission) else { throw CancellationError() }
        return days
    }

    private func past(_ date: Date, root: URL, now: Date, verdicts: GoalongWorkVerdicts, calendar: Calendar) throws -> GoalongTrendDay {
        let before = GoalongActivityDayReader.sourceRevision(root: root, day: date, calendar: calendar)
        let clock = ProcessInfo.processInfo.systemUptime
        if let value = held[date], value.revision == before,
           !value.day.isPartial || clock - value.readAt < Self.retryDelay,
           value.contexts.map({ Self.answer($0, verdicts) }) == value.answers { return value.day }
        return try autoreleasepool {
            let raw = GoalongActivityDayReader.load(root: root, day: date, now: now, calendar: calendar, shouldContinue: { !Task.isCancelled })
            try Task.checkCancellation()
            // A refused read looks like a day read in part: it is neither kept nor shown.
            _ = try GoalongGlobalPause.admit(in: root)
            reads += 1
            let day = GoalongTrendDay(raw.applying(verdicts))
            let contexts = Array(Set(raw.segments.filter(\.kind.isActive).map {
                Context(key: $0.contextKey, application: $0.application, bundleIdentifier: $0.bundleIdentifier, host: $0.host)
            }))
            // The read may write the summary of the day: that part of the revision is taken after it. The journal's part
            // stays the one taken before, so a line written during the read counts as a change.
            let after = GoalongActivityDayReader.sourceRevision(root: root, day: date, calendar: calendar)
            held[date] = Held(revision: Self.stamp(journal: before, summary: after), contexts: contexts,
                              answers: contexts.map { Self.answer($0, verdicts) }, day: day, readAt: clock)
            return day
        }
    }
    private static func answer(_ context: Context, _ verdicts: GoalongWorkVerdicts) -> GoalongWorkAssignment? {
        verdicts.resolution(key: context.key, application: context.application, bundleIdentifier: context.bundleIdentifier, host: context.host)?.assignment
    }
    private static func stamp(journal: String, summary: String) -> String {
        let mark = "|summary|"
        return (journal.components(separatedBy: mark).first ?? journal) + mark
            + summary.components(separatedBy: mark).dropFirst().joined(separator: mark)
    }

    /// The oldest day this Mac still knows: a journal or a saved summary. Lists two folders, reads no file.
    func firstDay(calendar: Calendar) -> Date? {
        [("events", ".jsonl"), ("activity-days", ".json")].flatMap { folder, suffix in
            ((try? FileManager.default.contentsOfDirectory(atPath: analytics.root.appendingPathComponent(folder).path)) ?? [])
                .compactMap { name -> Date? in
                    guard name.hasSuffix(suffix), name.count == 10 + suffix.count else { return nil }
                    return GoalongDayParser.date(String(name.prefix(10)), timeZone: calendar.timeZone)
                }
        }.min()
    }
}

/// What Journal › Tendances shows. The current week first, then back in time; a week already read stays on screen.
@MainActor final class JournalTrendsModel: ObservableObject {
    static let span = 12
    @Published private(set) var weeks: [GoalongTrendWeek?] = Array(repeating: nil, count: span)
    @Published private(set) var starts: [Date] = []
    @Published private(set) var firstDay: Date?
    /// The folders were listed once: « no day yet » is then a fact.
    @Published private(set) var knowsFirstDay = false
    /// All of the recording is suspended: nothing is read.
    @Published private(set) var suspended = false
    @Published private(set) var failed = false
    @Published private(set) var busy = false
    /// Reads running, all pages together (the gallery waits for 0).
    private(set) static var inFlight = 0

    private let reader: GoalongTrendsReader
    private var operation = 0
    init(reader: GoalongTrendsReader) { self.reader = reader }

    /// The last `count` weeks.
    func trends(_ count: Int) -> GoalongTrends { GoalongTrends(weeks: Array(weeks.suffix(count))) }
    func start(_ index: Int, of count: Int) -> Date? {
        let position = starts.count - count + index
        return starts.indices.contains(position) ? starts[position] : nil
    }
    var hasFigures: Bool { weeks.contains { ($0?.measuredDays ?? 0) > 0 } }

    func load(now: Date, force: Bool = false, verdicts: GoalongWorkVerdicts, calendar: Calendar = .current) async {
        operation += 1
        let id = operation
        Self.inFlight += 1
        busy = true
        defer { Self.inFlight -= 1; if id == operation { busy = false } }
        if force { await reader.forget() }
        let mondays = GoalongTrends.weekStarts(count: Self.span, now: now, calendar: calendar)
        if mondays != starts {
            // A new week began: the weeks already read keep their place in time.
            let known = Dictionary(weeks.compactMap { $0 }.map { ($0.start, $0) }) { _, new in new }
            starts = mondays
            weeks = mondays.map { known[$0] }
        }
        do {
            let first = await reader.firstDay(calendar: calendar)
            guard id == operation, !Task.isCancelled else { return }
            if firstDay != first { firstDay = first }
            if !knowsFirstDay { knowsFirstDay = true }
            for (index, monday) in mondays.enumerated().reversed() {
                let days = try await reader.week(from: monday, now: now, verdicts: verdicts, calendar: calendar)
                guard id == operation, !Task.isCancelled else { return }
                let week = GoalongTrendWeek(start: monday, days: days, isCurrent: index == mondays.count - 1, firstDay: first)
                if weeks[index] != week { weeks[index] = week }
                if suspended { suspended = false }
            }
            if failed { failed = false }
        } catch is CancellationError {
            return
        } catch GoalongGlobalPause.PauseError.active, GoalongGlobalPause.PauseError.unreadable {
            if id == operation { suspended = true; failed = false }
        } catch {
            if id == operation { failed = true }
        }
    }
}
#endif
