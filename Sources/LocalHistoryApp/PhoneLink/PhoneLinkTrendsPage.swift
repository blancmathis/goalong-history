#if os(macOS)
import Foundation
import LocalHistoryCore

/// T-mobile D3: `GET /v2/trends?weeks=4|12|52`. The weeks of the Mac's Journal › Tendances (`GoalongTrendsReader`,
/// `GoalongTrendWeek`, `GoalongTrends.rows`, `TrainingHistory`). A week not read yet is null. Read only.
@MainActor final class PhoneLinkTrendsPage: PhoneLinkMeasuredPage {
    let name = "trends"
    let right = PhoneLinkRight.journal
    static let maximumBytes = 128 * 1024
    static let lengths = [4, 12, 52]
    /// As the Mac's list.
    static let rowLimit = 8

    private let environment: PhoneLinkService.Environment
    private var sources: PhoneLinkMeasureSources { environment.measures }
    private struct Key: Hashable, Sendable { let weeks: Int, today: HabitDay, health: Bool }
    /// Means per day with a figure, one for each week.
    struct Health: Equatable, Sendable { var sleep: [Double?]; var steps: [Double?] }
    private struct Measured: Sendable { var weeks: [GoalongTrendWeek?]; var health: Health? }
    private let weeks: PhoneLinkReading<Key, Measured>
    private var verdicts: GoalongWorkVerdicts?
    private var trainingReadAt: Date?

    init(_ environment: PhoneLinkService.Environment) {
        self.environment = environment
        weeks = PhoneLinkReading(clock: environment.wallClock, patience: environment.measures.patience, limit: 4)
    }

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
        let count = try ask.number("weeks", 4, in: Self.lengths.contains)
        let now = environment.wallClock(), calendar = sources.calendar(), today = HabitDay(now, calendar: calendar)
        let next = sources.verdicts(), reader = sources.trends, root = sources.days.root, wantsHealth = ask.sharing.health
        if verdicts != next { verdicts = next; weeks.expire() }
        let starts = GoalongTrends.weekStarts(count: count, now: now, calendar: calendar)
        let answer = await weeks.answer(Key(weeks: count, today: today, health: wantsHealth), waits: ask.waits) { publish in
            // As `JournalTrendsModel.load`: this week first, then back in time.
            var value = Measured(weeks: Array(repeating: nil, count: starts.count))
            let first = await reader.firstDay(calendar: calendar)
            for (index, monday) in starts.enumerated().reversed() {
                let days = try await reader.week(from: monday, now: now, verdicts: next, calendar: calendar)
                value.weeks[index] = GoalongTrendWeek(start: monday, days: days, isCurrent: index == starts.count - 1, firstDay: first)
                await publish(value)
            }
            if wantsHealth { value.health = Self.health(starts, root: root, now: now, calendar) }
            return value
        }
        guard let measured = answer.value else {
            let state: PhoneLinkPhoto.State = answer.failure == .paused ? .off : answer.failure == .unreadable ? .error : .reading
            return PhoneLinkPhoto(state, day: today.key, asOf: answer.at ?? now)
        }
        let training = sources.training()
        // Only its pages read its two small files: with the window closed since the launch it would be empty.
        if trainingReadAt.map({ now.throttleElapsed(since: $0) >= PhoneLinkMeasureSources.freshness }) ?? true { trainingReadAt = now; training.reload() }
        let book = training.book, runs = training.runs
        return await Task.detached(priority: .userInitiated) {
            let history = TrainingHistory(book: book, runs: runs, starts: starts, now: now, calendar: calendar).weeks
            let days = measured.weeks.compactMap { $0 }.flatMap(\.days)
            let object: [String: Any] = [
                "weeks": measured.weeks.enumerated().map { index, week -> Any in week.map { Self.week($0, history.indices.contains(index) ? history[index] : nil, calendar) } ?? NSNull() },
                "top": Self.uses(days, .application) + Self.uses(days, .website), "tasks": Self.tasks(days),
                "health": PhoneLinkJSON.orNull(measured.health.map { ["sleepPerDay": $0.sleep.map(Self.whole), "steps": $0.steps.map(Self.whole)] }),
            ]
            let state: PhoneLinkPhoto.State = answer.isReading ? .reading : answer.failure != nil ? .partial : .ready
            return PhoneLinkPhoto(state, day: today.key, asOf: answer.at ?? now, data: PhoneLinkPhoto.fit(object, list: "top", maximum: Self.maximumBytes))
        }.value
    }

    nonisolated private static func whole(_ value: Double?) -> Any { value.map { Int($0.rounded()) as Any } ?? NSNull() }

    nonisolated static func week(_ week: GoalongTrendWeek, _ training: TrainingHistory.Week?, _ calendar: Calendar) -> [String: Any] {
        // Nothing measured, or nothing classified: not a week without work.
        func value(_ metric: GoalongTrendMetric) -> Any { week.value(metric).seconds.map { PhoneLinkMeasures.seconds($0) as Any } ?? NSNull() }
        return ["start": FocusCalendar.dayKey(week.start, calendar: calendar), "current": week.isCurrent, "measuredDays": week.measuredDays, "partialDays": week.partialDays,
                "work": value(.work), "longest": value(.longest), "other": value(.other),
                "unclassified": week.measuredDays > 0 ? PhoneLinkMeasures.seconds(week.parts.unclassified) as Any : NSNull(),
                "workouts": PhoneLinkJSON.orNull(training.map { ["done": $0.done, "planned": $0.total] })]
    }
    nonisolated private static func uses(_ days: [GoalongTrendDay], _ grouping: GoalongTrends.Grouping) -> [[String: Any]] {
        GoalongTrends.rows(days, by: grouping).prefix(rowLimit).compactMap { row in
            guard case .use(let use) = row.kind else { return nil }
            var value = PhoneLinkMeasures.place(site: use.isWebsite ? use.name : nil, application: use.name, bundle: use.bundleIdentifier)
            value["seconds"] = PhoneLinkMeasures.seconds(row.parts.total)
            return value
        }
    }
    nonisolated private static func tasks(_ days: [GoalongTrendDay]) -> [[String: Any]] {
        GoalongTrends.rows(days, by: .task).compactMap { row in
            guard case .task(let name) = row.kind else { return nil }
            return ["name": PhoneLinkMeasures.title(name), "seconds": PhoneLinkMeasures.seconds(row.parts.total)] as [String: Any]
        }.prefix(rowLimit).map { $0 }
    }
    nonisolated static func health(_ starts: [Date], root: URL, now: Date, _ calendar: Calendar) -> Health {
        var value = Health(sleep: [], steps: [])
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        for start in starts {
            let days = GoalongTrends.days(from: start, now: now, calendar: calendar).map { GoalongHealthSource.load(root: root, day: $0) }
            value.sleep.append(mean(days.compactMap(\.sleepSeconds).filter { $0 > 0 })); value.steps.append(mean(days.compactMap(\.steps)))
        }
        return value
    }
}
#endif
