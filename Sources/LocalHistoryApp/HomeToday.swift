#if os(macOS)
import Foundation
import LocalHistoryCore

/// The « Aujourd’hui » card: the slot or the session of now, then the other slots of the day. Pure; nothing is invented.
struct HomeToday: Equatable {
    struct Slot: Identifiable, Equatable {
        let id: UUID
        /// « 10:15 – 11:00 »; nil for a planned action without an hour.
        let time: String?
        let title: String
        let state: FocusAgendaSlot.State
        var canFinish: Bool { time != nil && !state.isFinished }
        /// Shown at the right only when it says something.
        var stateText: String? { state == .planned ? nil : state.title }
    }
    struct Now: Equatable {
        enum Action: Equatable {
            /// Starts the slot's focus session.
            case focus(UUID)
            /// A slot without an action (a routine, a break): it starts, then it is finished.
            case begin(UUID), finish(UUID)
            case stop
        }
        let heading: String
        let time: String
        let title: String
        let project: String?
        let note: String?
        /// Elapsed part, 0…1; nil for a session without an end.
        let fraction: Double?
        let remaining: String
        let action: Action
        /// The slot the circle can close; nil during a session.
        let finishes: UUID?
        /// « Verrouillée jusqu’à 16:10 »: the stop will be refused until then.
        let lock: String?
    }
    let now: Now?
    let slots: [Slot]
    let hasAgenda: Bool
    let sessionRuns: Bool
    /// The slots a replan found no place for: they have no hour, the card names them.
    var unplaced: [String] = []
    var isEmpty: Bool { now == nil && slots.isEmpty }
    var canReplan: Bool { hasAgenda && !sessionRuns }

    static func make(plan: FocusPlan, session: FocusSession? = nil, phase: FocusPhase? = nil, lockedUntil: Date? = nil,
                     now date: Date, calendar: Calendar = .current) -> HomeToday {
        let agenda = DayPlanDigest.slots(plan: plan, now: date)
        let current = FocusDayPlanner.currentSlot(plan: plan, at: date)
        let value: Now?, hidden: UUID?
        if let session {
            value = Self.session(session, phase: phase, project: plan.items.first { $0.id == session.planItemId }?.project,
                                 lockedUntil: lockedUntil, now: date, calendar: calendar)
            hidden = agenda.first { $0.state == .active && $0.itemID == session.planItemId }?.id
                ?? agenda.first { $0.itemID != nil && $0.itemID == session.planItemId }?.id
        } else {
            value = current.flatMap { slot(($0), plan: plan, now: date) }
            hidden = value == nil ? nil : current?.id
        }
        var rows = agenda.filter { $0.id != hidden }.map {
            Slot(id: $0.id, time: range($0.startMinute, $0.endMinute), title: $0.title, state: $0.state)
        }
        if plan.agenda == nil {
            // A plan without hours: its actions, as they are.
            rows = plan.items.filter { ($0.status == .open || $0.status == .done) && $0.id != session?.planItemId }.map {
                Slot(id: $0.id, time: nil, title: $0.title, state: $0.status == .done ? .done : .planned)
            }
        }
        let unplaced = DayPlanDigest.unplaced(plan: plan, now: date).map(\.title)
        return HomeToday(now: value, slots: rows, hasAgenda: !agenda.isEmpty || !unplaced.isEmpty, sessionRuns: session != nil, unplaced: unplaced)
    }

    static func range(_ start: Int, _ end: Int) -> String {
        "\(GoalongUIFormat.time(minuteOfDay: start)) – \(GoalongUIFormat.time(minuteOfDay: end))"
    }
    static func left(_ seconds: TimeInterval) -> String {
        // « Encore moins d’une minute » is cut in its column.
        seconds < 60 ? "Moins d’une minute" : "Encore " + GoalongUIFormat.timerLength(seconds)
    }
    /// Past its end, a slot or a session has no time left: it says when it should have ended.
    private static func remaining(until end: Date, _ hour: String, now: Date) -> String {
        end > now ? left(end.timeIntervalSince(now)) : "Fin prévue à " + hour
    }

    /// A Pomodoro without an end still has one for its part.
    private static func pause(_ phase: FocusPhase?, now: Date) -> String? {
        guard let phase, phase.isWork, let end = phase.endsAt, end > now else { return nil }
        return "Pause dans " + GoalongUIFormat.timerLength(end.timeIntervalSince(now))
    }

    private static func slot(_ slot: FocusAgendaSlot, plan: FocusPlan, now date: Date) -> Now? {
        guard !slot.state.isFinished, let zone = plan.agenda?.timeZoneID,
              let start = FocusDayPlanner.date(day: plan.day, minute: slot.startMinute, timeZoneID: zone),
              let end = FocusDayPlanner.date(day: plan.day, minute: slot.endMinute, timeZoneID: zone), end > start else { return nil }
        let item = FocusDayPlanner.task(for: slot, in: plan)
        let action: Now.Action = slot.itemID != nil ? .focus(slot.id) : slot.state == .active ? .finish(slot.id) : .begin(slot.id)
        return Now(heading: "Maintenant", time: range(slot.startMinute, slot.endMinute), title: slot.title,
                   project: FocusDayUI.clean(item?.project), note: FocusDayUI.instructions(slot.instructions),
                   fraction: min(1, max(0, date.timeIntervalSince(start) / end.timeIntervalSince(start))),
                   remaining: remaining(until: end, GoalongUIFormat.time(minuteOfDay: slot.endMinute), now: date), action: action, finishes: slot.id, lock: nil)
    }

    private static func session(_ session: FocusSession, phase: FocusPhase?, project: String?, lockedUntil: Date?,
                                now date: Date, calendar: Calendar) -> Now {
        let pausing = phase.map { !$0.isWork && $0.kind != .ended } ?? false
        let start = pausing ? phase?.startedAt ?? session.startedAt : session.startedAt
        let end = pausing ? phase?.endsAt : session.plannedEndAt
        // The parts a pause stopped count neither in the bar nor in the time left (T-portage E1).
        let length = end.map { $0.timeIntervalSince(start) - (pausing ? 0 : session.pausedSeconds()) } ?? 0
        let done = date.timeIntervalSince(start) - (pausing ? 0 : session.pausedSeconds(until: date))
        let frozen = phase.flatMap { session.frozenUntil($0, at: date) }
        return Now(heading: pausing ? "Pause" : frozen != nil ? FocusPauseText.paused : "Maintenant",
                   time: end.map { "\(GoalongUIFormat.time(start)) – \(GoalongUIFormat.time($0))" } ?? "Depuis \(GoalongUIFormat.time(start))",
                   title: session.intent, project: FocusDayUI.clean(project), note: nil,
                   fraction: length > 0 ? min(1, max(0, done / length)) : nil,
                   remaining: end.map { remaining(until: $0, GoalongUIFormat.time($0), now: frozen ?? date) } ?? pause(phase, now: frozen ?? date) ?? "Sans fin prévue",
                   action: .stop, finishes: nil,
                   lock: lockedUntil.map { "Verrouillée " + BlockingFormat.until($0, now: date, calendar: calendar) })
    }
}

/// « Demain »: the first thing of tomorrow's plan, read off the main thread. Nil when nothing is planned.
struct HomeTomorrow: Equatable, Sendable {
    let title: String
    let time: String?
    static func make(_ plan: FocusPlan?) -> HomeTomorrow? {
        guard let plan else { return nil }
        let slots = (plan.agenda?.slots ?? []).filter { $0.state != .unscheduled && !$0.state.isFinished }
        if let first = slots.min(by: { ($0.startMinute, $0.endMinute) < ($1.startMinute, $1.endMinute) }) {
            return HomeTomorrow(title: first.title, time: GoalongUIFormat.time(minuteOfDay: first.startMinute))
        }
        return plan.items.first { $0.status == .open }.map { HomeTomorrow(title: $0.title, time: nil) }
    }
}

/// A commitment of today or of this week, with its real measure.
struct HomeCommitment: Identifiable, Equatable {
    let id: UUID
    let title: String
    let period: String
    let progress: String
    let fraction: Double
    var isDone: Bool { fraction >= 1 }

    static func make(_ card: FocusCommitmentCard, now: Date, calendar: Calendar = .current) -> HomeCommitment {
        let value = card.commitment
        return HomeCommitment(id: value.id, title: FocusCommitmentFormat.sentence(value),
                              period: FocusCommitmentFormat.period(value.period, now: now, calendar: calendar),
                              progress: FocusCommitmentFormat.progress(value, card.progress),
                              fraction: value.target > 0 ? min(1, max(0, card.progress.measured / Double(value.target))) : 0)
    }
    /// « 7 jours », « 1 semaine »; nil at zero. The day series wins when there is a day commitment.
    static func series(today: FocusCommitmentCard?, week: FocusCommitmentCard?) -> String? {
        if let today, today.series > 0 { return FrenchCount.count(today.series, "jour", "jours") }
        if let week, week.series > 0 { return FrenchCount.count(week.series, "semaine", "semaines") }
        return nil
    }
}

/// Lists that block something at this moment, together when they end together. A list whose daily time is not used up, or
/// in a pause, is not one of them.
struct HomeBlock: Identifiable, Equatable {
    let lists: [BlockList]
    let text: String
    var id: String { text }
    var names: String { lists.map(\.name).joined(separator: ", ") }

    /// The grace of a used-up daily time opens the whole list, unless it opens some sites only.
    static func graceOpens(_ list: BlockList, usage: BlockDayUsage, at date: Date) -> Bool {
        BlockingRules.effectiveQuotaSeconds(list, usage: usage) != nil && BlockingRules.graceRunning(list, usage: usage, at: date)
            && list.softLimit?.graceSites.isEmpty != false
    }

    static func make(_ blocks: [BlockingActiveBlock], list: (UUID) -> BlockList?, paused: (UUID) -> Bool,
                     wallFrame: (Date) -> Date, now: Date, calendar: Calendar = .current) -> [HomeBlock] {
        var result: [HomeBlock] = [], seen = Set<UUID>()
        // A list held by two blocks opens at the later end.
        for block in blocks.sorted(by: { $0.end > $1.end }) {
            let held = block.listIDs.filter { id in
                !paused(id) && (block.quotaSecondsLeft[id] ?? 0) <= 0 && !seen.contains(id)
            }
            let lists = held.compactMap(list)
            guard !lists.isEmpty else { continue }
            seen.formUnion(held)
            let verb = block.lock == .locked ? "Verrouillé" : BlockingFormat.verb(lists)
            let text = BlockingFormat.isOpenEnded(block.end) ? verb + " pendant ton travail"
                : verb + " " + BlockingFormat.until(wallFrame(block.end), now: now, calendar: calendar)
            if let index = result.firstIndex(where: { $0.text == text }) {
                result[index] = HomeBlock(lists: result[index].lists + lists, text: text)
            } else { result.append(HomeBlock(lists: lists, text: text)) }
        }
        return result.reversed()
    }
}

/// « Réduire »: a list with a daily time, today.
struct HomeLimit: Identifiable, Equatable {
    let list: BlockList
    let used: TimeInterval
    let limit: TimeInterval
    var id: UUID { list.id }
    var fraction: Double { limit > 0 ? min(1, used / limit) : 1 }
    var isOver: Bool { used >= limit }
    var usedText: String { BlockingFormat.duration(minutes: Int((used / 60).rounded(.down))) }
    var limitText: String { BlockingFormat.duration(minutes: Int((limit / 60).rounded(.down))) }

    static func make(_ lists: [BlockList], usage: BlockDayUsage) -> [HomeLimit] {
        lists.compactMap { list in
            BlockingRules.effectiveQuotaSeconds(list, usage: usage).map {
                HomeLimit(list: list, used: BlockingRules.quotaSecondsUsedTotal(list.id, usage: usage), limit: $0)
            }
        }
    }
}
#endif
