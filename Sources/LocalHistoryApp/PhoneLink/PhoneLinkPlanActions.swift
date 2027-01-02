#if os(macOS)
import Foundation
import LocalHistoryCore

/// T-mobile D4: `plan.add`, `plan.update`, `plan.remove`, `plan.place`, `plan.finish`. Only what the Mac's « Calendrier » lets
/// one do with the same block, written by its own `CalendarPlanWriter`; hours are minutes of the day, as in the page.
extension PhoneLinkCalendarPage {
    static let longestTitle = 140

    var actions: [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "plan.add", right: .app, keeps: nil) { [unowned self] in try await add($0) },
         PhoneLinkActionType(name: "plan.update", right: .app, keeps: nil) { [unowned self] in try await update($0) },
         PhoneLinkActionType(name: "plan.remove", right: .app, keeps: nil) { [unowned self] in try await remove($0) },
         PhoneLinkActionType(name: "plan.place", right: .app, keeps: nil) { [unowned self] in try await place($0) },
         PhoneLinkActionType(name: "plan.finish", right: .app, keeps: nil) { [unowned self] in try await finish($0) }]
    }

    /// One day as it stands now, with what writes it.
    @MainActor private struct Open {
        let controller: ConcentrationController
        let writer: CalendarPlanWriter
        let calendar: Calendar
        let now: CalendarNow
        let plan: FocusPlan
        let day: CalendarDay
        let row: [String: Any]

        func slot(_ id: UUID) -> FocusAgendaSlot? { plan.agenda?.slots.first { $0.id == id } }
        func block(_ id: UUID) -> CalendarBlock? { day.blocks.first { $0.kind == .own && $0.slot?.id == id } }
        func can(_ block: CalendarBlock, _ gesture: String) -> Bool {
            PhoneLinkCalendarPage.can(block, now: now, hasSession: controller.currentSession != nil).contains(gesture)
        }
        /// The plan the phone showed is still this one.
        func check(_ action: PhoneLinkAction) throws {
            guard try action.requiredBase() == String(plan.effectiveRevision) else { throw changed() }
        }
        func changed(_ message: String = "Le plan de ce jour a changé sur le Mac.") -> PhoneLinkRefusal { PhoneLinkRefusal(.conflict, message, extra: ["current": row]) }
        func check(_ draft: CalendarDraft) throws {
            switch CalendarRefusal.check(draft, in: day, now: now) {
            case nil: break
            case .taken(let name, let start, let end, let instead)?:
                throw PhoneLinkRefusal(.taken, CalendarRefusal.taken(name: PhoneLinkMeasures.title(name), start: start, end: end, instead: instead).text,
                                       extra: ["insteadStart": PhoneLinkJSON.orNull(instead), "current": row])
            case let refusal?: throw PhoneLinkRefusal(.badRequest, refusal.text)
            }
        }
    }

    /// The events of macOS are read first: from here to the write nothing waits.
    private func agendaEvents(_ day: HabitDay) async throws -> [GoalongCalendarEvent] {
        let calendar = sources.calendar(), today = HabitDay(clock(), calendar: calendar), source = sources.agenda, enabled = sources.readsAgenda()
        guard Self.window.contains(day - today) else { throw PhoneLinkRefusal(.badRequest, "day est trop loin.") }
        let seen = await events.answer(Key(from: day, days: 1, today: today, other: enabled), waits: true) { _ in
            await source.read(from: (day - 6).start(calendar: calendar), to: (day + 7).start(calendar: calendar), enabled: enabled, calendar: calendar)
        }
        guard let span = seen.value else { throw PhoneLinkRefusal(.off, "Le Mac lit encore son agenda. Réessayez dans un instant.") }
        return span.events
    }
    private func open(_ day: HabitDay, _ events: [GoalongCalendarEvent]) throws -> Open {
        guard let controller = centers.concentration() else { throw PhoneLinkRefusal(.off, "Concentration est éteint sur ce Mac.") }
        let calendar = sources.calendar(), date = clock(), now = CalendarNow(date, calendar: calendar), plan: FocusPlan
        do { plan = try controller.plan(on: day.key) } catch { throw PhoneLinkRefusal(.off, "Le plan de ce jour ne se lit pas : rien n’y est écrit.") }
        let template = controller.settings.agendaTemplate?.slots ?? [], goals = goals().book.goals.filter { $0.status == .active && $0.due != nil }
        guard let built = Self.build([day.start(calendar: calendar)], plans: [plan.day: plan], unreadable: [], events: events, template: template,
                                     routines: centers.routineRules(at: date), now: now, calendar: calendar).first else { throw PhoneLinkRefusal(.badRequest, "day invalide.") }
        return Open(controller: controller, writer: CalendarPlanWriter(controller: controller, timeZoneID: calendar.timeZone.identifier), calendar: calendar,
                    now: now, plan: plan, day: built, row: Self.row(built, plan: plan, goals: goals, now: now, hasSession: controller.currentSession != nil))
    }
    private func done(_ open: Open, _ day: HabitDay, slot: UUID?, applied: Bool, undoUntil: Date? = nil) -> PhoneLinkActionResult {
        PhoneLinkActionResult(applied: applied, rev: (try? open.controller.plan(on: day.key)).map { String($0.effectiveRevision) }, undoUntil: undoUntil,
                              result: slot.map { ["slotId": $0.uuidString] } ?? [:], pages: [name, "home"])
    }
    private func write(_ open: Open, _ action: PhoneLinkAction, _ change: () throws -> CalendarPlanWriter.Change) throws -> Date {
        let value: CalendarPlanWriter.Change
        do { value = try change() } catch { throw PhoneLinkRefusal.of(error) }
        return undos.keep(action.id, at: clock(), pages: [name, "home"]) {
            do { try open.writer.undo(value) } catch CalendarPlanWriter.Failure.movedOn { throw PhoneLinkUndos.movedOn } catch { throw PhoneLinkRefusal.of(error) }
        }
    }
    private static func minute(_ key: String, _ action: PhoneLinkAction) throws -> Int? {
        guard let raw = action.args[key], !(raw is NSNull) else { return nil }
        guard let value = PhoneLinkJSON.double(raw).flatMap({ Int(exactly: $0) }), (0...CalendarLayout.dayMinutes).contains(value) else {
            throw PhoneLinkRefusal(.badRequest, "\(key) : minutes depuis minuit, de 0 à 1440.")
        }
        return value
    }
    /// A block that is running, over or of the repeated day is not changed from here.
    private static func closed(_ open: Open, _ id: UUID) -> PhoneLinkRefusal {
        guard let slot = open.slot(id) else { return PhoneLinkRefusal(.notFound, "Ce créneau n’existe plus sur le Mac.") }
        guard let block = open.block(id) else { return PhoneLinkRefusal(.needsMac, "Ce créneau se change sur le Mac.") }
        return open.changed(slot.state == .active || block.isRunning ? "Ce créneau est en cours. Terminez-le d’abord." : "Ce créneau est fini ou passé.")
    }

    /// `{day, title, start, end}`: the block takes the gesture's id.
    private func add(_ action: PhoneLinkAction) async throws -> PhoneLinkActionResult {
        let day = try action.day("day")
        guard let title = try action.words("title", maximum: Self.longestTitle), let start = try Self.minute("start", action), let end = try Self.minute("end", action) else {
            throw PhoneLinkRefusal(.badRequest, "title, start et end sont attendus.")
        }
        let seen = try await agendaEvents(day), open = try open(day, seen)
        if open.slot(action.id) != nil { return done(open, day, slot: action.id, applied: false) }
        try open.check(CalendarDraft(title: title, date: open.day.date, start: start, end: end))
        let until = try write(open, action) { try open.writer.add(.init(title: title, start: start, end: end), day: day.key, id: action.id) }
        return done(open, day, slot: action.id, applied: true, undoUntil: until)
    }

    /// `{slotId, day, toDay?, title?, start?, end?}`: a field left out is kept, and so are its note and its reminder.
    private func update(_ action: PhoneLinkAction) async throws -> PhoneLinkActionResult {
        let id = try action.uuid("slotId"), day = try action.day("day"), title = try action.words("title", maximum: Self.longestTitle)
        let target = action.args["toDay"] == nil || action.args["toDay"] is NSNull ? day : try action.day("toDay")
        let start = try Self.minute("start", action), end = try Self.minute("end", action), moves = target != day
        let seen = try await agendaEvents(day), there = moves ? try await agendaEvents(target) : seen
        let source = try open(day, seen), arrival = moves ? try open(target, there) : source
        func isThere(_ slot: FocusAgendaSlot) -> Bool { (title ?? slot.title) == slot.title && (start ?? slot.startMinute) == slot.startMinute && (end ?? slot.endMinute) == slot.endMinute }
        if let slot = arrival.slot(id), isThere(slot), !moves || source.slot(id) == nil { return done(arrival, target, slot: id, applied: false) }
        guard let slot = source.slot(id) else { throw Self.closed(source, id) }
        try source.check(action)
        guard let block = source.block(id), source.can(block, "edit") else { throw Self.closed(source, id) }
        let fields = CalendarPlanWriter.Fields(title: title ?? slot.title, start: start ?? slot.startMinute, end: end ?? slot.endMinute, instructions: slot.instructions, reminder: slot.reminder, reminderLead: slot.reminderLead)
        try arrival.check(CalendarDraft(editing: block, title: fields.title, date: arrival.day.date, start: fields.start, end: fields.end))
        let until = try write(source, action) { try source.writer.update(id, on: day.key, to: target.key, fields: fields) }
        return done(source, day, slot: id, applied: true, undoUntil: until)
    }

    private func remove(_ action: PhoneLinkAction) async throws -> PhoneLinkActionResult {
        let id = try action.uuid("slotId"), day = try action.day("day"), seen = try await agendaEvents(day), open = try open(day, seen)
        guard open.slot(id) != nil else { throw Self.closed(open, id) }
        try open.check(action)
        guard let block = open.block(id), open.can(block, "remove") else { throw Self.closed(open, id) }
        let until = try write(open, action) { try open.writer.remove(id, on: day.key) }
        return done(open, day, slot: nil, applied: true, undoUntil: until)
    }

    /// `{waitingId, day, start, minutes?}`: an hour for a line of `waiting`. `base` is the plan of the day it goes to.
    private func place(_ action: PhoneLinkAction) async throws -> PhoneLinkActionResult {
        let id = try action.uuid("waitingId"), day = try action.day("day")
        guard let start = try Self.minute("start", action) else { throw PhoneLinkRefusal(.badRequest, "start manquant.") }
        let length = try Self.minute("minutes", action), seen = try await agendaEvents(day), today = HabitDay(clock(), calendar: sources.calendar())
        let arrival = try open(day, seen), source = day == today ? arrival : try open(today, [])
        if arrival.slot(action.id) != nil { return done(arrival, day, slot: action.id, applied: false) }
        if let slot = arrival.slot(id), slot.state != .unscheduled, slot.startMinute == start { return done(arrival, day, slot: id, applied: false) }
        let hidden = Set(source.controller.settings.agendaTemplate?.slots.map(\.id) ?? [])
        guard let waiting = CalendarLayout.waiting(source.plan, running: source.controller.currentSession?.planItemId, hidden: hidden).first(where: { $0.id == id }) else {
            throw PhoneLinkRefusal(.notFound, "Cette action n’attend plus d’heure sur le Mac.")
        }
        try arrival.check(action)
        let minutes = length ?? waiting.length
        guard start + minutes <= CalendarLayout.dayMinutes else { throw PhoneLinkRefusal(.badRequest, "Le créneau dépasse minuit.") }
        try arrival.check(CalendarDraft(title: waiting.title, date: arrival.day.date, start: start, end: start + minutes))
        let until = try write(arrival, action) { try arrival.writer.place(waiting, from: today.key, to: day.key, start: start, length: minutes, id: action.id) }
        return done(arrival, day, slot: waiting.isSlot ? id : action.id, applied: true, undoUntil: until)
    }

    /// `{slotId}`, today: the block, and its action, are done. A session that runs on it is stopped by `focus.stop`, never here.
    private func finish(_ action: PhoneLinkAction) async throws -> PhoneLinkActionResult {
        let id = try action.uuid("slotId"), today = HabitDay(clock(), calendar: sources.calendar()), seen = try await agendaEvents(today), open = try open(today, seen)
        guard let slot = open.slot(id) else { throw Self.closed(open, id) }
        if slot.state == .done { return done(open, today, slot: id, applied: false) }
        try open.check(action)
        guard let block = open.block(id), open.can(block, "finish") else {
            throw open.block(id) == nil ? Self.closed(open, id) : open.changed("Ce créneau n’a pas commencé, ou il est déjà fini.")
        }
        if let item = slot.itemID, open.controller.currentSession?.planItemId == item { throw open.changed("Une séance tourne sur ce créneau. Terminez-la d’abord.") }
        try open.controller.phoneMayFinish(at: clock())
        let until = try write(open, action) {
            try open.controller.finishAgendaSlot(id)
            return .init(before: [open.plan], revisions: [open.plan.day: try open.controller.plan(on: open.plan.day).effectiveRevision])
        }
        return done(open, today, slot: id, applied: true, undoUntil: until)
    }
}

extension ConcentrationController {
    /// A promise about the plan of the day whose stake blocks lists when it is missed: saying « fait » from a phone could keep
    /// them open (contract §6.4). Said on the Mac only.
    func phoneMayFinish(at now: Date) throws {
        let isHeld = commitments.contains { $0.result == nil && $0.kind == .plan && $0.stake != nil && ($0.period.interval(calendar: .current).map { $0.start <= now } ?? true) }
        guard !isHeld else { throw PhoneLinkRefusal(.needsMac, "Un engagement avec un enjeu compte les actions finies : dites « fait » sur le Mac.") }
    }
}

extension PhoneLinkRefusal {
    /// What the plan or the session answers, in the page's words.
    static func of(_ error: Error) -> PhoneLinkRefusal {
        if let refusal = error as? PhoneLinkRefusal { return refusal }
        if error is CalendarPlanWriter.Failure { return PhoneLinkRefusal(.conflict, CalendarRefusal.of(error).text) }
        let said = CalendarRefusal.of(error).text
        switch error as? FocusFailure {
        case .conflict, .requestConflict, .planFull, .itemFinished: return PhoneLinkRefusal(.conflict, said)
        case .notFound: return PhoneLinkRefusal(.notFound, said)
        case .locked: return PhoneLinkRefusal(.locked, said)
        case .invalidArgument: return PhoneLinkRefusal(.badRequest, said)
        default: return PhoneLinkRefusal(.off, said)
        }
    }
}
#endif
