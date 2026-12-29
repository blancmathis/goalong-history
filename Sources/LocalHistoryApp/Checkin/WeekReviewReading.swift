#if os(macOS)
import Foundation
import LocalHistoryCore

/// Reads the week and the one before, through the reader and the caches of the Journal. It writes nothing.
@MainActor final class WeekReviewReading: ObservableObject {
    enum State: Equatable { case reading, ready, suspended, failed }
    @Published private(set) var state = State.reading
    /// Nil: not read yet, or refused (`state`).
    @Published private(set) var work: WeekWork?
    /// The work time of each goal that week.
    @Published private(set) var time: [UUID: TimeInterval] = [:]
    /// Reads not finished yet (the gallery waits for them).
    private(set) static var inFlight = 0

    private let trends: GoalongTrendsReader?
    private let goals: GoalTimeReader?
    private var shown: HabitDay?
    private var operation = 0

    init(analytics: GoalongAnalyticsReader = .shared) {
        trends = GoalongTrendsReader(analytics: analytics)
        goals = GoalTimeReader(analytics: analytics)
    }
    /// Already read: the gallery and the tests.
    init(work: WeekWork?, time: [UUID: TimeInterval] = [:], state: State = .ready) {
        trends = nil; goals = nil
        self.work = work; self.time = time; self.state = state
    }

    func load(_ week: HabitDay, now: Date, verdicts: GoalongWorkVerdicts, rules: GoalTimeRules) async {
        guard let trends, let goals else { return }
        operation += 1
        let id = operation, calendar = Calendar.current, today = HabitDay(now)
        Self.inFlight += 1
        defer { Self.inFlight -= 1 }
        if shown != week { shown = week; work = nil; time = [:] }
        if work == nil { state = .reading }
        do {
            let before = try await trends.week(from: (week - 7).start(), now: now, verdicts: verdicts, calendar: calendar)
            let days = try await trends.week(from: week.start(), now: now, verdicts: verdicts, calendar: calendar)
            var counted: [GoalTimeDay] = []
            if !rules.goals.isEmpty { counted = try await goals.days(week.week.filter { $0 <= today }, verdicts: verdicts, rules: rules) }
            guard id == operation, !Task.isCancelled else { return }
            var time: [UUID: TimeInterval] = [:]
            for day in counted { for (goal, part) in day.parts { time[goal, default: 0] += part.seconds } }
            work = WeekWork(days.map { WeekWork.Day($0) }, before: before.map { WeekWork.Day($0) }, today: today)
            self.time = time
            state = .ready
        } catch GoalongGlobalPause.PauseError.active, GoalongGlobalPause.PauseError.unreadable {
            if id == operation { work = nil; time = [:]; state = .suspended }
        } catch {
            // The page is left, or a newer read took its place.
            if id == operation, !Task.isCancelled { state = work == nil ? .failed : .ready }
        }
    }
}
#endif
