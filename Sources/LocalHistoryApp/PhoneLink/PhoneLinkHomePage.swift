#if os(macOS)
import Foundation
import LocalHistoryCore

/// T-mobile D3: `GET /v2/home?period=today|week|month`. The figures of the Mac's « Accueil » (`HomeSummary`, `HomeToday`,
/// `HabitsCenter.Digest`, `GoalRules`, `HomeLimit`), read without its window. Read only.
@MainActor final class PhoneLinkHomePage: PhoneLinkV2Page {
    let name = "home"
    let right = PhoneLinkRight.app
    static let maximumBytes = 64 * 1024
    static let habitLimit = 8
    static let periods: [String: HomePeriod] = ["today": .today, "week": .week, "month": .month]

    private let environment: PhoneLinkService.Environment
    private var sources: PhoneLinkMeasureSources { environment.measures }
    private struct Key: Hashable, Sendable { let period: HomePeriod, today: HabitDay }
    private let summaries: PhoneLinkReading<Key, HomeSummary>
    private let tomorrows: PhoneLinkReading<HabitDay, Tomorrow?>
    private var verdicts: GoalongWorkVerdicts?

    /// The first thing of tomorrow, as `HomeTomorrow` names it, with its minutes.
    struct Tomorrow: Equatable, Sendable {
        let title: String
        var start: Int?
        var end: Int?
        init?(_ plan: FocusPlan?) {
            guard let value = HomeTomorrow.make(plan) else { return nil }
            title = value.title
            let slot = plan?.agenda?.slots.filter { $0.title == value.title && GoalongUIFormat.time(minuteOfDay: $0.startMinute) == value.time }.min { $0.endMinute < $1.endMinute }
            start = slot?.startMinute; end = slot?.endMinute
        }
    }

    init(_ environment: PhoneLinkService.Environment) {
        self.environment = environment
        summaries = PhoneLinkReading(clock: environment.wallClock, patience: environment.measures.patience)
        tomorrows = PhoneLinkReading(clock: environment.wallClock, patience: environment.measures.patience, limit: 2, freshness: 0)
    }

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
        guard let period = Self.periods[ask.query["period"] ?? "today"] else { throw PhoneLinkRefusal(.badRequest, "period : today, week ou month.") }
        let now = environment.wallClock(), calendar = sources.calendar(), today = HabitDay(now, calendar: calendar)
        let next = sources.verdicts(), reader = sources.days
        if verdicts != next { verdicts = next; summaries.expire() }
        let habits = environment.habits()
        environment.habitsAsk.ask(habits, now)
        let measured = await summaries.answer(Key(period: period, today: today), waits: ask.waits) { publish in
            var payload = try await reader.read(ending: now, count: period.rawValue, force: false, preview: false, verdicts: next)
            if payload.comparisonPending {
                await publish(HomeSummary.make(payload.current, previous: nil, now: now, calendar: calendar))
                payload = try await reader.comparison(for: payload, verdicts: next)
            }
            return HomeSummary.make(payload.current, previous: payload.previous, now: now, calendar: calendar)
        }
        let controller = environment.now.concentration()
        var tomorrow: Tomorrow?
        if controller != nil {
            let directory = sources.plans(), key = (today + 1).key
            // One small file: a tag waits for it too, or it would miss a change just made.
            tomorrow = await tomorrows.answer(today, waits: true) { _ in Tomorrow((try? FocusStore(directory: directory).plan(key)) ?? nil) }.value ?? nil
        }

        // Copied here, written off the main thread.
        let goals = environment.goals(); goals.refresh()
        let blocking = environment.blocking(), plan = controller?.plan, session = controller?.currentSession, phase = controller?.phase
        let lockedUntil = controller?.lockedPhaseBlockEnd.map { blocking?.wallFrame($0) ?? $0 }
        let limits = blocking.map { HomeLimit.make($0.lists, usage: $0.todayUsage()) } ?? []
        let series = controller.map { HomeSeries(today: $0.todayCommitment?.series, week: $0.weekCommitment?.series) } ?? HomeSeries()
        let goalRules = goals.rules, goalsAreRead = !goals.isReadOnly, habitRules = habits.rules, digest = habits.digest, habitsAreRead = !habits.isReadOnly, programsAreRead = habits.canHaveProgram
        let longer = environment.rounds(), rounds = longer.isReadOnly ? nil : PhoneLinkMeasures.rounds(longer, today)
        let steps = environment.now.routineRules(at: now).count, zone = environment.timeZone(), showsUsage = ask.sharing.journal
        let waitsForHabits = measured.failure == nil && PhoneLinkHabitsAsk.isWaiting(habits)
        return await Task.detached(priority: .userInitiated) {
            var object: [String: Any] = ["period": ask.query["period"] ?? "today", "days": period.rawValue]
            object.merge(Self.time(measured.value, showsUsage: showsUsage, calendar)) { _, new in new }
            let day = plan.map { HomeToday.make(plan: $0, session: session, phase: phase, lockedUntil: lockedUntil, now: now, calendar: calendar) }
            object["now"] = PhoneLinkJSON.orNull(day.flatMap { Self.now($0, plan: plan, session: session, lockedUntil: lockedUntil, zone, calendar) })
            object["slots"] = day.map { day in day.slots.map { Self.slot($0, plan) } } ?? []
            object["tomorrow"] = PhoneLinkJSON.orNull(tomorrow.map { ["title": PhoneLinkMeasures.title($0.title), "start": PhoneLinkJSON.orNull($0.start), "end": PhoneLinkJSON.orNull($0.end)] as [String: Any] })
            object["goals"] = goalsAreRead ? goalRules.acting.prefix(HomeGoalsCard.shown).map { Self.goal($0, goalRules, period) } as Any : NSNull()
            object["limits"] = PhoneLinkMeasures.limits(limits)
            object.merge(Self.habits(habitRules, digest, period, isRead: habitsAreRead, routines: steps, series: series)) { _, new in new }
            object.merge(Self.rounds(rounds)) { _, new in new }
            let isPartial = measured.failure != nil || !goalsAreRead || !habitsAreRead || !programsAreRead || rounds == nil
            let state: PhoneLinkPhoto.State = measured.isReading || waitsForHabits ? .reading : isPartial ? .partial : .ready
            return PhoneLinkPhoto(state, day: today.key, asOf: measured.at ?? now, data: PhoneLinkPhoto.fit(object, list: "slots", maximum: Self.maximumBytes))
        }.value
    }

    // MARK: Parts

    /// The series without a habit: the commitment of the day, else the one of the week (`HomeCommitment.series`).
    struct HomeSeries: Sendable { var today: Int?; var week: Int? }

    nonisolated static func time(_ summary: HomeSummary?, showsUsage: Bool, _ calendar: Calendar) -> [String: Any] {
        guard let summary else { return ["time": NSNull(), "bars": NSNull(), "barsTop": NSNull(), "usage": NSNull()] }
        let isDay = summary.period == .today
        // The Mac shows nothing for a day that was not measured: not a zero.
        let isMeasured = !summary.isEmpty || summary.bars.contains { $0.measure == .complete }
        func parts(_ parts: HomeSummary.Parts) -> [String: Any] {
            ["work": PhoneLinkMeasures.seconds(parts.work), "other": PhoneLinkMeasures.seconds(parts.other), "unclassified": PhoneLinkMeasures.seconds(parts.unclassified)]
        }
        func key(_ date: Date) -> String { isDay ? String(format: "%02d", calendar.component(.hour, from: date)) : FocusCalendar.dayKey(date, calendar: calendar) }
        var time = parts(summary.parts)
        time["total"] = PhoneLinkMeasures.seconds(summary.parts.total)
        time["change"] = PhoneLinkJSON.orNull(summary.change.map(PhoneLinkMeasures.seconds))
        // The Mac names these days in words: the bars hold their dates. For « today » the bars are hours.
        time["incompleteDays"] = isDay ? (summary.incompleteDays.isEmpty ? [] : [FocusCalendar.dayKey(summary.day, calendar: calendar)])
            : summary.bars.filter { $0.measure == .incomplete }.map { key($0.id) }
        return [
            "time": isMeasured ? time as Any : NSNull(),
            "bars": summary.bars.map { bar in parts(bar.parts).merging(["key": key(bar.id), "measure": measure(bar.measure)]) { _, new in new } },
            "barsTop": PhoneLinkMeasures.seconds(summary.top),
            "usage": showsUsage ? summary.usage.map(usage) as Any : NSNull(),
        ]
    }
    nonisolated private static func measure(_ measure: HomeSummary.Measure) -> String {
        switch measure {
        case .complete: return "complete"
        case .incomplete: return "incomplete"
        case .none: return "none"
        case .future: return "future"
        }
    }
    nonisolated private static func usage(_ usage: HomeSummary.Usage) -> [String: Any] {
        let item = usage.item
        var row = PhoneLinkMeasures.place(site: item.isWebsite ? item.name : nil, application: item.name, bundle: item.bundleIdentifier)
        row["seconds"] = PhoneLinkMeasures.seconds(item.seconds); row["share"] = PhoneLinkJSON.number((usage.share * 1_000).rounded() / 1_000)
        return row
    }

    nonisolated private static func slot(_ value: HomeToday.Slot, _ plan: FocusPlan?) -> [String: Any] {
        let slot = plan?.agenda?.slots.first { $0.id == value.id }
        return ["id": value.id.uuidString, "title": PhoneLinkMeasures.title(value.title), "start": PhoneLinkJSON.orNull(slot?.startMinute), "end": PhoneLinkJSON.orNull(slot?.endMinute),
                "state": value.state.rawValue, "canFinish": value.canFinish]
    }

    /// Hours, never « still 48 min ».
    nonisolated private static func now(_ day: HomeToday, plan: FocusPlan?, session: FocusSession?, lockedUntil: Date?, _ zone: TimeZone, _ calendar: Calendar) -> [String: Any]? {
        guard let value = day.now else { return nil }
        let action: String, id: UUID?
        switch value.action {
        case .focus(let slot): action = "focus"; id = slot
        case .begin(let slot): action = "begin"; id = slot
        case .finish(let slot): action = "finish"; id = slot
        case .stop:
            // The slot the session stands for: the only one of its action that is not in the rows.
            let shown = Set(day.slots.map(\.id))
            action = "stop"; id = session?.planItemId.flatMap { item in plan?.agenda?.slots.first { $0.itemID == item && !shown.contains($0.id) }?.id }
        }
        let slot = plan?.agenda?.slots.first { $0.id == id }
        let start = session.map { PhoneLinkMeasures.minute($0.startedAt, calendar) } ?? slot?.startMinute
        let end = session.map { $0.plannedEndAt.map { PhoneLinkMeasures.minute($0, calendar) } } ?? slot?.endMinute
        return ["slotId": PhoneLinkJSON.orNull(id?.uuidString), "itemId": PhoneLinkJSON.orNull((session?.planItemId ?? slot?.itemID)?.uuidString),
                "title": PhoneLinkMeasures.title(value.title), "project": PhoneLinkJSON.orNull(value.project), "start": PhoneLinkJSON.orNull(start), "end": PhoneLinkJSON.orNull(end),
                "action": action, "canFinish": value.finishes != nil, "lockedUntil": PhoneLinkJSON.orNull(session == nil ? nil : lockedUntil.map { PhoneLinkJSON.iso($0, zone) })]
    }

    nonisolated private static func goal(_ goal: Goal, _ rules: GoalRules, _ period: HomePeriod) -> [String: Any] {
        ["id": goal.id.uuidString, "title": goal.title, "kind": goal.kind.rawValue, "percent": PhoneLinkJSON.orNull(rules.way(goal)?.percent),
         "value": PhoneLinkJSON.orNull(rules.book.values(goal.id).last { $0.day <= rules.today }.map { PhoneLinkJSON.number($0.value) }),
         "gain": PhoneLinkJSON.orNull(rules.gain(goal, days: period.rawValue)), "state": PhoneLinkGoalsPage.state(rules.state(goal))]
    }

    /// A programme says what the day asks; null on a day off, and for another habit.
    nonisolated static func session(_ habit: Habit, _ rules: HabitRules, _ day: HabitDay) -> Any {
        let text = rules.session(habit, day)
        return text.isEmpty ? NSNull() : text
    }
    /// The rounds that ask something today, by the name of their step, as the card « Habitudes ».
    nonisolated private static func rounds(_ rules: RoundRules?) -> [String: Any] {
        guard let rules else { return ["rounds": NSNull(), "roundsToday": NSNull()] }
        let count = rules.count
        return ["roundsToday": ["done": count.done, "due": count.due], "rounds": rules.due.map { round -> [String: Any] in
            let state = rules.look(round)
            return ["id": round.id.uuidString, "name": round.name, "step": state.isSimple ? NSNull() : RoundText.today(round, state, rules.today), "every": round.every, "met": state.isMet]
        }]
    }

    nonisolated private static func habits(_ rules: HabitRules, _ digest: HabitsCenter.Digest, _ period: HomePeriod, isRead: Bool,
                                           routines: (done: Int, due: Int), series: HomeSeries) -> [String: Any] {
        guard isRead else { return ["habits": NSNull(), "habitsToday": NSNull(), "score": NSNull(), "streak": NSNull()] }
        let has = rules.book.habits.contains { $0.stopped == nil }
        let day = has ? digest.series : series.today ?? 0, week = has ? 0 : series.week ?? 0
        return [
            "habits": rules.book.habits.filter { $0.stopped == nil }.prefix(habitLimit).map { habit in
                ["id": habit.id.uuidString, "name": habit.name, "kind": habit.kind.rawValue, "session": session(habit, rules, rules.today), "today": PhoneLinkMeasures.mark(rules.mark(habit, rules.today)),
                 "week": rules.today.week.map { PhoneLinkMeasures.mark(rules.mark(habit, $0)) }] as [String: Any]
            },
            "habitsToday": ["done": digest.done, "due": digest.due],
            "routinesToday": ["done": routines.done, "due": routines.due],
            // The lines are those of today, whatever the period: the Mac explains the same ones.
            "score": PhoneLinkJSON.orNull(digest.value(period).map { value in
                ["value": value, "lines": (digest.today?.lines ?? []).map { ["habitId": $0.id.uuidString, "got": $0.got, "of": $0.of] as [String: Any] }] as [String: Any]
            }),
            "streak": day > 0 ? day as Any : week > 0 ? week as Any : NSNull(),
            "streakUnit": day <= 0 && week > 0 ? "week" : "day",
        ]
    }
}
#endif
