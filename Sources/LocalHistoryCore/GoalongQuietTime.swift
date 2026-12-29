import Foundation

/// « Temps sans geste » of one day: counted time, more than a minute after the last gesture. Read on demand from the
/// recorded events; nothing new is captured or written, and no total is changed.
public struct GoalongQuietTime: Equatable, Sendable {
    /// Always a part of `measuredSeconds`.
    public let seconds: TimeInterval
    /// Counted time whose rows say how long ago the last gesture was.
    public let measuredSeconds: TimeInterval
    /// Counted time from before this measure: nothing is known of its gestures.
    public let unmeasuredSeconds: TimeInterval
    /// `seconds` by application, longest first.
    public let applications: [GoalongLocalAnalytics.Usage]

    public static func build(events: [HistoryEvent], day: Date, now: Date, calendar: Calendar = .current) -> GoalongQuietTime {
        let start = calendar.startOfDay(for: day)
        let end = max(start, min(calendar.date(byAdding: .day, value: 1, to: start) ?? start, now))
        let rows = GoalongLocalAnalytics.evidenceRows(events, start: start, end: end)
        var seconds: TimeInterval = 0, measured: TimeInterval = 0, unmeasured: TimeInterval = 0
        var usages: [String: GoalongLocalAnalytics.Usage] = [:]
        for (row, next) in zip(rows, rows.dropFirst()) {
            // The same intervals as the totals of the day (GoalongLocalAnalytics.DayFold).
            let gap = next.timestamp.timeIntervalSince(row.timestamp)
            guard gap > 0, gap <= GoalongLocalAnalytics.maximumGap, next.metadata?["observation_gap"] != "true",
                  row.suppressionReason == nil, !row.isObservationContinuityBoundary,
                  let app = row.app, !app.name.isEmpty else { continue }
            guard ForegroundUsageObservation.usesPresencePolicy(row) else {
                let idle = ForegroundActivityEvidence.isInputIdle(row)
                    || (ForegroundActivityEvidence.isInputIdle(next) && ForegroundActivityEvidence.evidence(in: row) == nil)
                if !idle { unmeasured += gap }
                continue
            }
            measured += ForegroundUsageObservation.activeDuration(after: row, until: next.timestamp, nextEvent: next)
            guard let quiet = ForegroundUsageObservation.quietInterval(after: row, until: next.timestamp, nextEvent: next) else { continue }
            seconds += quiet.duration
            let id = app.bundleIdentifier ?? app.name
            var usage = usages[id] ?? GoalongLocalAnalytics.Usage(id: id, name: app.name, bundleIdentifier: app.bundleIdentifier, seconds: 0)
            usage.seconds += quiet.duration
            usages[id] = usage
        }
        return GoalongQuietTime(seconds: seconds, measuredSeconds: measured, unmeasuredSeconds: unmeasured,
            applications: usages.values.sorted { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds })
    }

    /// One day from the Mac's journal, like the window titles of Journal. nil: it could not be read whole.
    public static func read(root: URL, day: Date, now: Date, calendar: Calendar = .current,
                            shouldContinue: () -> Bool = { true }) -> GoalongQuietTime? {
        let start = calendar.startOfDay(for: day)
        let end = min(calendar.date(byAdding: .day, value: 1, to: start) ?? start, now)
        guard end > start, shouldContinue() else { return nil }
        let loaded = HistoryLocalStoreReader(rootDirectory: root).loadWorkContextEvidence(
            start: start, endExclusive: end, shouldContinue: shouldContinue)
        let metrics = loaded.metrics
        guard !metrics.wasCancelled, !metrics.sourceChangedDuringRead, !metrics.sourceAccessWasIncomplete,
              !metrics.evidenceBudgetExceeded, loaded.issues.isEmpty else { return nil }
        return build(events: loaded.events, day: day, now: now, calendar: calendar)
    }
}
