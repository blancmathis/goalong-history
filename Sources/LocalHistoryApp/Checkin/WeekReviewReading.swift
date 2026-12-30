#if os(macOS)
import Foundation
import LocalHistoryCore

/// Reads the week and the ones before, or a month, through the reader and the caches of the Journal. It writes nothing.
@MainActor final class WeekReviewReading: ObservableObject {
    enum State: Equatable { case reading, ready, suspended, failed }
    @Published private(set) var state = State.reading
    /// Nil: not read yet, or refused (`state`).
    @Published private(set) var work: WeekWork?
    @Published private(set) var month: MonthWork?
    /// The time of the goals: the six weeks ending with this one, or the month.
    @Published private(set) var days: [WeekGoalDay] = []
    /// The days of the week, for « Classer »; empty for a month.
    @Published private(set) var measured: [GoalongTrendDay] = []
    /// The older weeks are not there yet.
    @Published private(set) var isFilling = false
    /// Reads not finished yet (the gallery waits for them).
    private(set) static var inFlight = 0

    private struct Answers: Equatable { let verdicts: GoalongWorkVerdicts; let rules: GoalTimeRules }
    private let trends: GoalongTrendsReader?
    private let goals: GoalTimeReader?
    private var shown: ClosedRange<HabitDay>?
    private var operation = 0
    /// Finished days already read for these answers: ‹ and › read only what is new.
    private var held: [HabitDay: WeekGoalDay] = [:]
    private var heldFor: Answers?

    init(analytics: GoalongAnalyticsReader = .shared) {
        trends = GoalongTrendsReader(analytics: analytics)
        goals = GoalTimeReader(analytics: analytics)
    }
    /// Already read: the gallery and the tests.
    init(work: WeekWork?, days: [WeekGoalDay] = [], month: MonthWork? = nil, state: State = .ready) {
        trends = nil; goals = nil
        self.work = work; self.days = days; self.month = month; self.state = state
    }
    func forget() { held = [:] }

    func load(_ week: HabitDay, now: Date, verdicts: GoalongWorkVerdicts, rules: GoalTimeRules) async {
        await read(week...(week + 6), verdicts, rules) { trends, id in
            let before = try await trends.week(from: (week - 7).start(), now: now, verdicts: verdicts, calendar: .current)
            let days = try await trends.week(from: week.start(), now: now, verdicts: verdicts, calendar: .current)
            let today = HabitDay(now), two = try await self.goalDays((week - 7)...(week + 6), today, verdicts, rules, id)
            guard self.isCurrent(id) else { return }
            self.work = WeekWork(days.map { WeekWork.Day($0) }, before: before.map { WeekWork.Day($0) }, today: today)
            self.measured = days
            // Read again, the weeks before stay on screen.
            self.days = self.days.filter { $0.day < week - 7 } + two
            self.state = .ready; self.isFilling = !rules.goals.isEmpty
            // The figures of the week are on screen: the four weeks before complete the bars.
            let older = try await self.goalDays((week - 7 * (WeekGoalBars.weeks - 1))...(week - 8), today, verdicts, rules, id)
            guard self.isCurrent(id) else { return }
            self.days = older + two; self.isFilling = false
        }
    }

    /// `first`: the first day of the month.
    func load(month first: HabitDay, now: Date, verdicts: GoalongWorkVerdicts, rules: GoalTimeRules) async {
        let last = WeekReviewRules.next(first) - 1, before = WeekReviewRules.first(of: first - 1)
        await read(first...last, verdicts, rules) { trends, id in
            let today = HabitDay(now)
            var all: [WeekWork.Day] = []
            for monday in stride(from: before.monday.number, through: min(last, today).number, by: 7).map(HabitDay.init(number:)) {
                let days = try await trends.week(from: monday.start(), now: now, verdicts: verdicts, calendar: .current)
                all += days.map { WeekWork.Day($0) }
            }
            let days = try await self.goalDays(first...last, today, verdicts, rules, id)
            guard self.isCurrent(id) else { return }
            self.month = MonthWork(all.filter { (first...last).contains($0.day) }, before: all.filter { (before..<first).contains($0.day) }, today: today)
            self.days = days; self.state = .ready
        }
    }

    private func isCurrent(_ id: Int) -> Bool { id == operation && !Task.isCancelled }

    private func goalDays(_ range: ClosedRange<HabitDay>, _ today: HabitDay, _ verdicts: GoalongWorkVerdicts, _ rules: GoalTimeRules, _ id: Int) async throws -> [WeekGoalDay] {
        guard let goals, !rules.goals.isEmpty else { return [] }
        let wanted = (range.lowerBound.number...range.upperBound.number).map(HabitDay.init(number:)).filter { $0 <= today }
        let read = try await goals.days(wanted.filter { held[$0] == nil }, verdicts: verdicts, rules: rules).map { WeekGoalDay($0) }
        // A newer read may have other answers: these days are not for it.
        guard isCurrent(id) else { throw CancellationError() }
        let known = held
        for day in read where day.day < today && day.isMeasured && !day.isPartial { held[day.day] = day }
        let fresh = Dictionary(read.map { ($0.day, $0) }) { _, new in new }
        return wanted.compactMap { fresh[$0] ?? known[$0] }
    }

    private func read(_ range: ClosedRange<HabitDay>, _ verdicts: GoalongWorkVerdicts, _ rules: GoalTimeRules,
                      _ body: @MainActor (GoalongTrendsReader, Int) async throws -> Void) async {
        guard let trends else { return }
        operation += 1
        let id = operation, answers = Answers(verdicts: verdicts, rules: rules)
        Self.inFlight += 1
        defer { Self.inFlight -= 1; if id == operation { isFilling = false } }
        if heldFor != answers { heldFor = answers; held = [:] }
        if shown != range { shown = range; clear() }
        if work == nil, month == nil { state = .reading }
        do { try await body(trends, id) } catch GoalongGlobalPause.PauseError.active, GoalongGlobalPause.PauseError.unreadable {
            if id == operation { clear(); state = .suspended }
        } catch {
            // The page is left, or a newer read took its place.
            if isCurrent(id) { state = work == nil && month == nil ? .failed : .ready }
        }
    }
    private func clear() { work = nil; month = nil; days = []; measured = [] }
}
#endif
