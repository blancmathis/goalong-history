#if os(macOS)
import Combine
import EventKit
import Foundation
import LocalHistoryCore

/// T-mobile D3: `GET /v2/calendar?from=&days=`. The days of the Mac's « Calendrier » with « Journée type » off, built by the
/// same functions (`CalendarLayout.build`, `RoutineCalendar`, `CalendarTypicalDay`). Read only.
@MainActor final class PhoneLinkCalendarPage: PhoneLinkMeasuredPage {
    let name = "calendar"
    let right = PhoneLinkRight.app
    static let maximumBytes = 256 * 1024
    static let standardDays = 7
    static let longest = 42
    static let window = -62...366

    private let sources: PhoneLinkMeasureSources
    private let concentration: @MainActor () -> ConcentrationController?
    private let goals: @MainActor () -> GoalsCenter
    private let clock: () -> Date
    private struct Key: Hashable, Sendable { let from: HabitDay, days: Int, today: HabitDay, other: Bool }
    private struct Files: Sendable {
        var plans: [String: FocusPlan] = [:]
        var unreadable: Set<String> = []
    }
    /// The plans of the days are small files, read at each question; the events of macOS once a minute.
    private let files: PhoneLinkReading<Key, Files>
    private let events: PhoneLinkReading<Key, GoalongCalendarSpanEvents>
    private var changes: AnyCancellable?

    init(_ environment: PhoneLinkService.Environment) {
        sources = environment.measures; concentration = environment.now.concentration; goals = environment.goals; clock = environment.wallClock
        files = PhoneLinkReading(clock: environment.wallClock, patience: environment.measures.patience, freshness: 0)
        events = PhoneLinkReading(clock: environment.wallClock, patience: environment.measures.patience)
        changes = NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.events.expire() }
    }

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
        let calendar = sources.calendar(), date = clock(), now = CalendarNow(date, calendar: calendar), today = HabitDay(date, calendar: calendar)
        let from = try ask.day("from", today, in: Self.window), count = try ask.number("days", Self.standardDays) { (1...Self.longest).contains($0) }
        let controller = concentration()
        let dates = (0..<count).map { (from + $0).start(calendar: calendar) }
        let source = sources.agenda, enabled = sources.readsAgenda(), directory = sources.plans(), last = from + (count - 1)
        async let seen = events.answer(Key(from: from, days: count, today: today, other: enabled), waits: ask.waits) { _ in
            // As `CalendarModel.read`: six days more on both sides, for the events of every day.
            await source.read(from: (from - 6).start(calendar: calendar), to: (last + 7).start(calendar: calendar), enabled: enabled, calendar: calendar)
        }
        async let written = files.answer(Key(from: from, days: count, today: today, other: controller != nil), waits: true) { _ in
            // A tag waits for these small files too, or it would miss a change just made.
            await Self.read(dates.contains(now.date) ? dates : dates + [now.date], calendar, controller: controller, directory: directory)
        }
        let answer = await seen, plans = await written
        guard let span = answer.value, let files = plans.value else {
            return PhoneLinkPhoto(.reading, day: today.key, asOf: answer.at ?? date)
        }
        let template = controller?.settings.agendaTemplate?.slots ?? [], session = controller?.currentSession?.planItemId, hasSession = controller?.currentSession != nil
        let rules = PhoneLinkMeasures.routines(sources.routines(), date), goals = goals().book.goals.filter { $0.status == .active && $0.due != nil }
        let access = CalendarModel.state(of: span.status), canPlan = controller != nil
        let isPartial = access == .failed || !files.unreadable.isEmpty
        return await Task.detached(priority: .userInitiated) {
            let days = Self.build(dates, plans: files.plans, unreadable: files.unreadable, events: span.events, template: template, routines: rules, now: now, calendar: calendar)
            let waiting = CalendarLayout.waiting(files.plans[now.key], running: session, hidden: Set(template.map(\.id)))
            let object: [String: Any] = [
                "access": Self.code(access), "canPlan": canPlan,
                "days": days.map { Self.row($0, plan: files.plans[$0.key], goals: goals, now: now, hasSession: hasSession) },
                "waiting": waiting.map { ["id": $0.id.uuidString, "title": PhoneLinkMeasures.title($0.title), "minutes": PhoneLinkJSON.orNull($0.minutes), "isSlot": $0.isSlot] as [String: Any] },
            ]
            return PhoneLinkPhoto(answer.isReading || plans.isReading ? .reading : isPartial ? .partial : .ready, day: today.key, asOf: answer.at ?? date,
                                  data: PhoneLinkPhoto.fit(object, list: "days", maximum: Self.maximumBytes))
        }.value
    }

    nonisolated private static func read(_ dates: [Date], _ calendar: Calendar, controller: ConcentrationController?, directory: URL) async -> Files {
        var files = Files()
        guard let controller else { return files }
        let store = FocusStore(directory: directory)
        var missing: [String] = []
        for key in dates.map({ FocusCalendar.dayKey($0, calendar: calendar) }) {
            do { if let plan = try store.plan(key) { files.plans[key] = plan } else { missing.append(key) } } catch { files.unreadable.insert(key) }
        }
        // A day without a file shows the repeated day.
        let repeated = await MainActor.run { [missing] in missing.reduce(into: [String: FocusPlan]()) { $0[$1] = try? controller.plan(on: $1) } }
        files.plans.merge(repeated) { file, _ in file }
        return files
    }

    /// The days as the Mac shows them, without what comes back every day.
    nonisolated static func build(_ dates: [Date], plans: [String: FocusPlan], unreadable: Set<String>, events: [GoalongCalendarEvent], template: [FocusAgendaSlot],
                                  routines: RoutineRules, now: CalendarNow, calendar: Calendar) -> [CalendarDay] {
        CalendarLayout.build(dates, plans: plans, unreadable: unreadable, events: events, template: template, today: now.key, calendar: calendar)
            .map { CalendarTypicalDay.hiding(RoutineCalendar.adding(routines, to: $0, now: now)) }
    }

    nonisolated private static func code(_ access: CalendarModel.Agenda) -> String {
        switch access {
        case .notLinked: return "notLinked"
        case .denied: return "denied"
        case .ready: return "ready"
        case .failed: return "failed"
        }
    }

    nonisolated private static func row(_ day: CalendarDay, plan: FocusPlan?, goals: [Goal], now: CalendarNow, hasSession: Bool) -> [String: Any] {
        ["day": day.key, "planRev": PhoneLinkJSON.orNull(plan?.effectiveRevision), "readable": !day.isUnreadable, "hidden": day.hidden,
         "blocks": day.blocks.map { row($0, now: now, hasSession: hasSession) },
         // The Mac's event ids stay on the Mac: a print names the line.
         "anytime": day.anytime.map { ["id": PhoneLinkJSON.print(Data($0.id.utf8)), "title": PhoneLinkMeasures.title($0.title), "done": false] as [String: Any] },
         "goalDates": goals.filter { $0.due?.key == day.key }.map { ["goalId": $0.id.uuidString, "title": PhoneLinkMeasures.title($0.title)] }]
    }
    nonisolated private static func row(_ block: CalendarBlock, now: CalendarNow, hasSession: Bool) -> [String: Any] {
        let kind = block.kind == .agenda ? "agenda" : block.kind == .routine ? "routine" : "own"
        return ["id": block.slot?.id.uuidString ?? PhoneLinkJSON.print(Data(block.id.utf8)), "kind": kind, "title": PhoneLinkMeasures.title(block.title), "start": block.start, "end": block.end,
                "state": PhoneLinkJSON.orNull(block.slot?.state.rawValue), "running": block.isRunning, "free": block.isFree,
                "itemId": PhoneLinkJSON.orNull(block.slot?.itemID?.uuidString), "project": PhoneLinkJSON.orNull(block.project), "can": can(block, now: now, hasSession: hasSession)]
    }

    /// The buttons the Mac's page shows for a block: `CalendarPopover.changes`, `CalendarModel.canMove`, `canFinish` and `canBegin`.
    nonisolated static func can(_ block: CalendarBlock, now: CalendarNow, hasSession: Bool) -> [String] {
        var result: [String] = []
        let isToday = block.day == now.key
        if block.kind == .own, block.slot != nil, block.day >= now.key, !block.isDone, !block.isRunning {
            result.append("edit")
            if !block.isOver(now), block.day > now.key || block.start >= now.minute { result.append("move") }
            result.append("remove")
        }
        if isToday, !block.isDone, block.slot != nil, block.isRunning || block.start <= now.minute { result.append("finish") }
        if isToday, block.slot?.state == .planned, block.start <= now.minute, now.minute < block.end, !hasSession { result.append("begin") }
        return result
    }
}
#endif
