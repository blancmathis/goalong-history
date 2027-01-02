#if os(macOS)
import Foundation

/// T-mobile D2: `GET /v2/habits`: the habits with their marks, and the routines. The numbers are those of the
/// Mac’s page (`HabitRules`, `RoutineRules`); the phone computes none.
@MainActor final class PhoneLinkHabitsPage: PhoneLinkV2Page {
    let name = "habits"
    let right = PhoneLinkRight.app
    let environment: PhoneLinkService.Environment
    private var kept: (input: Input, photo: PhoneLinkPhoto)?

    struct Input: Equatable, Sendable {
        /// Nil: the file cannot be read.
        let habits: HabitBook?
        let measures: HabitMeasures
        let today: HabitDay
        let routines: RoutineRules?
        /// False: the file of the programmes cannot be read, they are missing from the list.
        let hasPrograms: Bool
        /// Nil: the file cannot be read.
        let rounds: RoundRules?
        /// The routines that hold lists until they are done.
        let holds: Set<UUID>
        /// The habits a rule « tant que » waits for, with the names of its lists (D7).
        let waits: [UUID: [String]]
        let state: PhoneLinkPhoto.State
        let day: String
    }

    init(_ environment: PhoneLinkService.Environment) { self.environment = environment }

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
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
        environment.habitsAsk.ask(center, now)
        let waits = PhoneLinkHabitsAsk.isWaiting(center)
        let rounds = environment.rounds(), hasPrograms = center.isReadOnly || center.canHaveProgram
        let state: PhoneLinkPhoto.State = center.isReadOnly && routines.isReadOnly && rounds.isReadOnly ? .error
            : center.isReadOnly || routines.isReadOnly || rounds.isReadOnly || !hasPrograms ? .partial
            // While everything is paused the Mac measures nothing: the phone must not wait for it.
            : waits ? (environment.now.paused() == true ? .partial : .reading) : .ready
        return Input(habits: center.isReadOnly ? nil : center.book, measures: center.rules.measures, today: center.rules.today,
                     routines: routines.isReadOnly ? nil : environment.now.routineRules(at: now),
                     hasPrograms: hasPrograms, rounds: rounds.isReadOnly ? nil : PhoneLinkMeasures.rounds(rounds, HabitDay(now)),
                     holds: environment.settings.newInterface() ? Set(routines.blockRules.map(\.id)) : [],
                     waits: environment.blocking()?.phoneWaits ?? [:], state: state, day: environment.day)
    }

    nonisolated static func make(_ input: Input, asOf: Date) -> PhoneLinkPhoto {
        let rules = input.habits.map { HabitRules(book: $0, measures: input.measures, today: input.today) }
        let object: [String: Any] = [
            "needsDefinition": input.measures.needsDefinition,
            "habits": PhoneLinkJSON.orNull(rules.map { rules in rules.book.habits.filter { $0.stopped == nil }.map { row($0, rules, waits: input.waits) } }),
            "programsReadable": input.hasPrograms,
            // One line at a time, as the Mac: the session missed yesterday, else the advice.
            "missedSession": PhoneLinkJSON.orNull(rules?.missedSession.map {
                ["habitId": $0.habit.id.uuidString, "text": $0.text, "from": $0.from.key, "to": $0.to.key, "next": PhoneLinkJSON.orNull($0.next.isEmpty ? nil : $0.next)] as [String: Any]
            }),
            "rounds": PhoneLinkJSON.orNull(input.rounds.map { rules in rules.book.rounds.map { round($0, rules) } }),
            "advice": PhoneLinkJSON.orNull(rules.flatMap { $0.missedSession == nil ? $0.advice : nil }.map { ["habitId": $0.habit.id.uuidString, "kind": "lower", "minutes": $0.minutes] as [String: Any] }),
            "routines": PhoneLinkJSON.orNull(input.routines.map { rules in rules.ordered.map { routine($0, rules, holds: input.holds.contains($0.id)) } }),
        ]
        return PhoneLinkPhoto(input.state, day: input.day, asOf: asOf, data: PhoneLinkPhoto.fit(object, list: "habits", maximum: PhoneLinkGoalsPage.maximumBytes))
    }

    // MARK: Habits

    nonisolated static func row(_ habit: Habit, _ rules: HabitRules, waits: [UUID: [String]]) -> [String: Any] {
        let session = rules.session(habit, rules.today), streak = rules.streak(habit), total = rules.week(habit, of: rules.today), amount = rules.amount(habit, rules.today)
        return [
            "id": habit.id.uuidString, "rev": rev(habit, rules.book), "name": habit.name, "kind": habit.kind.rawValue, "anchor": habit.anchor, "mini": habit.mini,
            "goalIds": habit.goalIDs.map(\.uuidString), "target": target(habit), "today": PhoneLinkMeasures.mark(rules.mark(habit, rules.today)),
            // Who counts a time or a number: « person » (on the Mac for now) or « goalong »; null for a habit that is ticked.
            "by": PhoneLinkJSON.orNull(habit.kind.isTicked ? nil : habit.isByPerson ? "person" : "goalong"),
            // What was measured today, beside what is asked; null for a habit that is ticked.
            "amount": PhoneLinkJSON.orNull(amount.map { pair($0.value, rules.aim(habit, rules.today), habit.kind) }),
            "week": rules.today.week.map { PhoneLinkMeasures.mark(rules.mark(habit, $0)) }, "month": rules.month(habit).map(PhoneLinkMeasures.mark),
            "weekTotal": PhoneLinkJSON.orNull(total.map { pair($0.got, $0.aim, habit.kind) }),
            "streak": PhoneLinkJSON.orNull(streak?.days), "streakIsAtLeast": streak?.isAtLeast ?? false, "canTick": habit.kind.isTicked,
            // A rule « tant que » waits for it: ticked on the Mac only, « Libre » included (contract §6.4).
            "macOnly": waits[habit.id] != nil, "waitedBy": waits[habit.id] ?? [],
            // A programme: what today asks, and the days of this week whose session is done another day.
            "session": PhoneLinkJSON.orNull(session.isEmpty ? nil : session), "movedAway": rules.today.week.filter { rules.isMovedAway(habit, $0) }.map(\.key),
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
        // One text per day, Monday first; empty on a day off.
        case .plan: return ["weekdays": target.weekdays.sorted(), "texts": target.texts ?? HabitProgram.rest]
        }
    }
    /// What was written of this habit: itself and its ticks. Not its measures, which move with the day.
    nonisolated static func rev(_ habit: Habit, _ book: HabitBook) -> String {
        struct Written: Encodable { let habit: Habit, ticks: [HabitDay], amounts: [String: Int]? }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return PhoneLinkJSON.print((try? encoder.encode(Written(habit: habit, ticks: book.ticks(habit.id).sorted(), amounts: book.amounts?[habit.id.uuidString]))) ?? Data(habit.id.uuidString.utf8))
    }

    // MARK: Rounds

    nonisolated static func round(_ round: Round, _ rules: RoundRules) -> [String: Any] {
        let state = rules.look(round)
        return [
            "id": round.id.uuidString, "name": round.name, "every": round.every, "number": round.number, "title": round.title, "goalId": PhoneLinkJSON.orNull(round.goalID?.uuidString),
            "start": round.start.key, "end": state.end.key, "closed": PhoneLinkJSON.orNull(round.closed?.key), "again": state.again.key,
            // 1 on its first day, 0 or less before it; `over` = days past its end.
            "day": state.day, "over": state.over, "simple": state.isSimple, "done": state.count, "total": state.of, "dueToday": state.isDue, "metToday": state.isMet,
            "nextStepId": PhoneLinkJSON.orNull(state.next?.id.uuidString),
            "steps": state.items.map { ["id": $0.id.uuidString, "name": $0.step.name, "day": $0.at, "done": PhoneLinkJSON.orNull($0.done?.day.key), "late": $0.isLate, "skipped": $0.isSkipped] as [String: Any] },
            "days": rules.days(round).map { PhoneLinkMeasures.mark($0.mark) },
        ]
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
            "today": PhoneLinkMeasures.mark(rules.mark(routine, rules.day(routine))), "days14": days.days.map { PhoneLinkMeasures.mark(rules.mark(routine, $0)) },
            "kept": days.kept, "asked": days.asked, "meanSeconds": PhoneLinkJSON.orNull(days.seconds), "blocksUntilDone": holds,
        ]
    }
}
#endif
