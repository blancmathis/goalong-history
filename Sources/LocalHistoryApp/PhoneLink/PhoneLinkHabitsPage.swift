#if os(macOS)
import Foundation

/// T-mobile D2: `GET /v2/habits`, read only: the habits with their marks, and the routines. The numbers are those of the
/// Mac’s page (`HabitRules`, `RoutineRules`); the phone computes none.
@MainActor final class PhoneLinkHabitsPage: PhoneLinkV2Page {
    let name = "habits"
    let right = PhoneLinkRight.app
    private let environment: PhoneLinkService.Environment
    private var kept: (input: Input, photo: PhoneLinkPhoto)?
    private var measuredAt: Date?
    /// Reading today again costs a pass over the day: at most once a minute, and only when a phone asks.
    static let measuresEvery: TimeInterval = 60

    struct Input: Equatable, Sendable {
        /// Nil: the file cannot be read.
        let habits: HabitBook?
        let measures: HabitMeasures
        let today: HabitDay
        let routines: RoutineRules?
        /// The routines that hold lists until they are done.
        let holds: Set<UUID>
        let state: PhoneLinkPhoto.State
        let day: String
    }

    init(_ environment: PhoneLinkService.Environment) { self.environment = environment }

    func photo(_ query: [String: String]) async throws -> PhoneLinkPhoto {
        let now = environment.wallClock(), input = input(now)
        guard input.state != .error else { return PhoneLinkPhoto(.error, day: input.day, asOf: now) }
        if var old = kept, old.input == input {
            old.photo.asOf = now
            return old.photo
        }
        let photo = await Task.detached(priority: .userInitiated) { Self.make(input, asOf: now) }.value
        kept = (input, photo)
        return photo
    }

    private func input(_ now: Date) -> Input {
        let center = environment.habits(), routines = environment.now.routines()
        if center.rules.today != HabitDay(now) || measuredAt.map({ now.throttleElapsed(since: $0) >= Self.measuresEvery }) ?? true {
            center.refresh()
            measuredAt = now
        }
        let waits = !center.isReadOnly && !center.rules.measures.isLoaded && center.habits.contains { $0.kind != .simple }
        let state: PhoneLinkPhoto.State = center.isReadOnly && routines.isReadOnly ? .error : center.isReadOnly || routines.isReadOnly ? .partial
            // While everything is paused the Mac measures nothing: the phone must not wait for it.
            : waits ? (environment.now.paused() == true ? .partial : .reading) : .ready
        return Input(habits: center.isReadOnly ? nil : center.book, measures: center.rules.measures, today: center.rules.today,
                     routines: routines.isReadOnly ? nil : environment.now.routineRules(at: now),
                     holds: environment.settings.newInterface() ? Set(routines.blockRules.map(\.id)) : [], state: state, day: environment.day)
    }

    nonisolated static func make(_ input: Input, asOf: Date) -> PhoneLinkPhoto {
        let rules = input.habits.map { HabitRules(book: $0, measures: input.measures, today: input.today) }
        let object: [String: Any] = [
            "needsDefinition": input.measures.needsDefinition,
            "habits": PhoneLinkJSON.orNull(rules.map { rules in rules.book.habits.map { row($0, rules) } }),
            "advice": PhoneLinkJSON.orNull(rules?.advice.map { ["habitId": $0.habit.id.uuidString, "kind": "lower", "minutes": $0.minutes] as [String: Any] }),
            "routines": PhoneLinkJSON.orNull(input.routines.map { rules in rules.ordered.map { routine($0, rules, holds: input.holds.contains($0.id)) } }),
        ]
        return PhoneLinkPhoto(input.state, day: input.day, asOf: asOf, data: PhoneLinkPhoto.fit(object, list: "habits", maximum: PhoneLinkGoalsPage.maximumBytes))
    }

    // MARK: Habits

    nonisolated static func row(_ habit: Habit, _ rules: HabitRules) -> [String: Any] {
        let streak = rules.streak(habit), total = rules.week(habit, of: rules.today), amount = rules.measures.amount(habit.kind, rules.today)
        return [
            "id": habit.id.uuidString, "rev": rev(habit, rules.book), "name": habit.name, "kind": habit.kind.rawValue, "anchor": habit.anchor, "mini": habit.mini,
            "target": target(habit), "today": mark(rules.mark(habit, rules.today)),
            // What was measured today, beside what is asked; null for a habit that is ticked.
            "amount": PhoneLinkJSON.orNull(amount.map { pair($0.value, rules.aim(habit, rules.today), habit.kind) }),
            "week": rules.today.week.map { mark(rules.mark(habit, $0)) }, "month": rules.month(habit).map(mark),
            "weekTotal": PhoneLinkJSON.orNull(total.map { pair($0.got, $0.aim, habit.kind) }),
            "streak": PhoneLinkJSON.orNull(streak?.days), "streakIsAtLeast": streak?.isAtLeast ?? false, "canTick": habit.kind == .simple,
        ]
    }
    /// Seconds for a time, a number for the rest.
    private nonisolated static func pair(_ got: Double, _ aim: Double, _ kind: Habit.Kind) -> [String: Any] {
        let unit = kind == .time ? 60.0 : 1
        return ["got": Int((got * unit).rounded(.down)), "aim": Int((aim * unit).rounded())]
    }
    private nonisolated static func target(_ habit: Habit) -> [String: Any] {
        let target = habit.target
        switch habit.kind {
        case .simple: return ["weekdays": target.weekdays.sorted()]
        case .time: return ["weekdays": target.weekdays.sorted(), "seconds": (target.minutes ?? 0) * 60]
        case .count: return ["times": target.times ?? 0, "per": (target.per ?? .day).rawValue]
        }
    }
    nonisolated static func mark(_ mark: HabitMark) -> Any {
        switch mark {
        case .rest: return "rest"
        case .ahead: return "ahead"
        case .done: return "done"
        // Rounded down: a part is never shown as the whole.
        case .part(let share): return ["m": "part", "share": PhoneLinkJSON.number((min(0.99, share) * 100).rounded(.down) / 100)] as [String: Any]
        case .missed: return "missed"
        case .open: return "open"
        case .unmeasured: return "unmeasured"
        }
    }
    /// What was written of this habit: itself and its ticks. Not its measures, which move with the day.
    nonisolated static func rev(_ habit: Habit, _ book: HabitBook) -> String {
        struct Written: Encodable { let habit: Habit, ticks: [HabitDay] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return PhoneLinkJSON.print((try? encoder.encode(Written(habit: habit, ticks: book.ticks(habit.id).sorted()))) ?? Data(habit.id.uuidString.utf8))
    }

    // MARK: Routines

    nonisolated static func routine(_ routine: Routine, _ rules: RoutineRules, holds: Bool) -> [String: Any] {
        let days = rules.fortnight(routine)
        return [
            "id": routine.id.uuidString, "name": routine.name, "minute": routine.minute, "start": routine.start.rawValue, "weekdays": routine.days.sorted(),
            "steps": routine.steps.map { ["id": $0.id.uuidString, "name": $0.name, "seconds": $0.seconds, "kind": $0.kind.rawValue] as [String: Any] },
            "last": PhoneLinkJSON.orNull(rules.book.runs(routine.id).last.map {
                ["day": $0.day.key, "minute": $0.minute, "seconds": $0.seconds, "done": $0.done, "total": $0.total] as [String: Any]
            }),
            "today": mark(rules.mark(routine, rules.day(routine))), "days14": days.days.map { mark(rules.mark(routine, $0)) },
            "kept": days.kept, "asked": days.asked, "meanSeconds": PhoneLinkJSON.orNull(days.seconds), "blocksUntilDone": holds,
        ]
    }
}
#endif
