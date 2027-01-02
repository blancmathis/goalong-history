#if os(macOS)
import Foundation

/// T-portage C4: what « Calendrier » writes, in the day plans of Concentration and nowhere else. Each write carries the
/// revision that was read: a plan changed meanwhile by an agent is never written over (`FocusFailure.conflict`).
@MainActor struct CalendarPlanWriter {
    /// Enough to take one gesture back.
    struct Change: Equatable {
        let before: [FocusPlan]
        let revisions: [String: Int]
        /// The repeated day made room, on these days only.
        var madeRoom = false
    }
    enum Failure: Error, Equatable {
        /// The block, or the action it is about, is running now.
        case running
        /// The plan moved on after the gesture: taking it back would erase that.
        case movedOn
    }
    /// The fields of the editor.
    struct Fields: Equatable {
        var title: String
        var start: Int
        var end: Int
        var instructions: String?
        var reminder: FocusAgendaSlot.Reminder = .inherit
        var reminderLead: Int?
    }

    let controller: ConcentrationController
    var timeZoneID = TimeZone.current.identifier

    /// `id`: a block added from a phone keeps the one of its gesture.
    func add(_ fields: Fields, day: String, id: UUID = UUID()) throws -> Change {
        let old = try controller.plan(on: day)
        var next = old
        // A block with a time is « fixe »: the automatic adjustment of the day moves flexible slots only.
        try append(FocusAgendaSlot(id: id, title: fields.title, startMinute: fields.start, endMinute: fields.end, fixed: true,
                               instructions: fields.instructions, reminder: fields.reminder, reminderLead: fields.reminderLead), to: &next)
        return try save([(old, next)], reason: "Bloc ajouté dans Calendrier")
    }

    /// Changes a block, and its day when `target` is another one.
    func update(_ id: UUID, on day: String, to target: String, fields: Fields) throws -> Change {
        let old = try controller.plan(on: day)
        guard var slot = old.agenda?.slots.first(where: { $0.id == id }) else { throw FocusFailure.notFound }
        guard slot.state != .active else { throw Failure.running }
        let gone = slot, moves = target != day || slot.startMinute != fields.start || slot.endMinute != fields.end
        slot.title = fields.title; slot.startMinute = fields.start; slot.endMinute = fields.end
        slot.instructions = fields.instructions; slot.reminder = fields.reminder; slot.reminderLead = fields.reminderLead
        slot.fixed = true
        if slot.state == .unscheduled { slot.state = .planned }
        // The bounds of a flexible slot do not hold the hour a person chose.
        if let earliest = slot.earliestMinute, slot.startMinute < earliest { slot.earliestMinute = nil }
        if let latest = slot.latestEndMinute, slot.endMinute > latest { slot.latestEndMinute = nil }
        guard target != day else {
            var next = old
            next.agenda?.slots.removeAll { $0.id == id }
            if moves { takeBack(from: gone, in: &next) }
            try append(slot, to: &next, makingRoom: moves)
            return try save([(old, next)], reason: "Bloc modifié dans Calendrier")
        }
        var source = old
        source.agenda?.slots.removeAll { $0.id == id }
        takeOut(id, of: &source)
        takeBack(from: gone, in: &source)
        return try move(slot, from: (old, source), to: target, reason: "Bloc déplacé dans Calendrier")
    }

    func remove(_ id: UUID, on day: String) throws -> Change {
        let old = try controller.plan(on: day)
        guard let slot = old.agenda?.slots.first(where: { $0.id == id }) else { throw FocusFailure.notFound }
        guard slot.state != .active else { throw Failure.running }
        var next = old
        next.agenda?.slots.removeAll { $0.id == id }
        takeOut(id, of: &next)
        takeBack(from: slot, in: &next)
        return try save([(old, next)], reason: "Bloc retiré dans Calendrier")
    }

    /// Gives its time to an action of `day` (« Pas encore prévu ») or to a slot to place again.
    func place(_ waiting: CalendarWaiting, from day: String, to target: String, start: Int, length: Int, id: UUID = UUID()) throws -> Change {
        if waiting.isSlot {
            guard let slot = try controller.plan(on: day).agenda?.slots.first(where: { $0.id == waiting.id }) else { throw FocusFailure.notFound }
            return try update(waiting.id, on: day, to: target, fields: Fields(title: slot.title, start: start, end: start + length,
                                                                             instructions: slot.instructions, reminder: slot.reminder, reminderLead: slot.reminderLead))
        }
        let old = try controller.plan(on: day)
        guard let item = old.items.first(where: { $0.id == waiting.id }), item.status == .open else { throw FocusFailure.notFound }
        let slot = FocusAgendaSlot(id: id, itemID: item.id, title: item.title, startMinute: start, endMinute: start + length, fixed: true)
        guard target != day else {
            var next = old
            try append(slot, to: &next)
            return try save([(old, next)], reason: "Créneau trouvé dans Calendrier")
        }
        return try move(slot, from: (old, old), to: target, reason: "Créneau trouvé dans Calendrier")
    }

    /// An action taken out of its day, with the time it had there.
    func removeItem(_ id: UUID, on day: String) throws -> Change {
        let old = try controller.plan(on: day)
        guard old.items.contains(where: { $0.id == id }) else { throw FocusFailure.notFound }
        guard controller.currentSession?.planItemId != id else { throw Failure.running }
        var next = old
        next.items.removeAll { $0.id == id }
        next.agenda?.slots.removeAll { $0.itemID == id }
        return try save([(old, next)], reason: "Action retirée dans Ta journée")
    }

    /// Takes one gesture back, only while nothing else changed those days.
    func undo(_ change: Change) throws {
        for old in change.before {
            guard try controller.plan(on: old.day).effectiveRevision == change.revisions[old.day] else { throw Failure.movedOn }
        }
        // The day a block came from first: it is never lost on the way back.
        for old in change.before.reversed() { try restore(old) }
    }

    // MARK: Steps

    private var template: [FocusAgendaSlot] { controller.settings.agendaTemplate?.slots ?? [] }
    private func hasBegun(_ plan: FocusPlan) -> Bool { plan.day <= controller.plan.day }

    /// The slots of the repeated day make room for the new one, in this plan and never in the repeated day itself.
    private func append(_ slot: FocusAgendaSlot, to plan: inout FocusPlan, makingRoom: Bool = true) throws {
        var agenda = plan.agenda ?? FocusAgenda(timeZoneID: timeZoneID)
        agenda.slots.append(slot)
        if let removed = agenda.removed?.filter({ $0 != slot.id }) { agenda.removed = removed.isEmpty ? nil : removed }
        if makingRoom { try CalendarTypicalDay.makeRoom(in: &agenda, for: slot.id, template: template, hasBegun: hasBegun(plan)) }
        plan.agenda = sorted(agenda)
    }
    /// A slot of the repeated day taken out by hand: this day remembers it, so that no block gives it back.
    private func takeOut(_ id: UUID, of plan: inout FocusPlan) {
        let repeated = Set(template.map(\.id))
        guard repeated.contains(id), var agenda = plan.agenda else { return }
        let before = agenda.removed ?? []
        agenda.removed = before.filter { $0 != id && repeated.contains($0) } + [id]
        plan.agenda = agenda
    }
    private func takeBack(from gone: FocusAgendaSlot, in plan: inout FocusPlan) {
        guard var agenda = plan.agenda else { return }
        CalendarTypicalDay.takeBack(in: &agenda, from: gone, template: template, hasBegun: hasBegun(plan))
        plan.agenda = sorted(agenda)
    }
    private func sorted(_ agenda: FocusAgenda) -> FocusAgenda {
        var agenda = agenda
        agenda.slots.sort { ($0.startMinute, $0.endMinute) < ($1.startMinute, $1.endMinute) }
        return agenda
    }

    /// The day of arrival first, then the day of departure: a failure in between leaves two copies, never none, and the
    /// first write is then taken back.
    private func move(_ moved: FocusAgendaSlot, from source: (old: FocusPlan, next: FocusPlan), to target: String, reason: String) throws -> Change {
        let old = try controller.plan(on: target)
        var arrival = old, departure = source.next, slot = moved
        if let id = slot.itemID {
            guard controller.currentSession?.planItemId != id else { throw Failure.running }
            // The action follows its block, as « Reporter » does.
            if let i = departure.items.firstIndex(where: { $0.id == id }) {
                var item = departure.items[i]
                item.status = .open; item.toDay = nil
                if departure.agenda?.slots.contains(where: { $0.itemID == id && !$0.state.isFinished }) == true {
                    // The rest of the action keeps its time on that day: only this part goes, under its own name.
                    item.id = UUID(); item.processIDs = nil
                    item.estimateMinutes = min(600, max(5, slot.durationMinutes))
                    departure.items[i].estimateMinutes = departure.items[i].estimateMinutes.map { max(5, $0 - slot.durationMinutes) }
                    slot.itemID = item.id
                    arrival.items.append(item)
                } else if let there = arrival.items.firstIndex(where: { $0.id == id }) {
                    if arrival.items[there].status == .moved { arrival.items[there].status = .open; arrival.items[there].toDay = nil }
                    departure.items[i].status = .moved; departure.items[i].toDay = target
                } else {
                    arrival.items.append(item)
                    departure.items[i].status = .moved; departure.items[i].toDay = target
                }
            } else { slot.itemID = nil }
        }
        if arrival.agenda?.slots.contains(where: { $0.id == slot.id }) == true { slot.id = UUID() }
        try append(slot, to: &arrival)
        return try save([(old, arrival), (source.old, departure)], reason: reason)
    }

    private func save(_ values: [(old: FocusPlan, next: FocusPlan)], reason: String) throws -> Change {
        var written: [FocusPlan] = []
        do {
            for value in values {
                try controller.applyDayPlan(value.next, expectedRevision: value.old.effectiveRevision, reason: reason)
                written.append(value.old)
            }
        } catch {
            for old in written.reversed() { try? restore(old) }
            throw error
        }
        var revisions: [String: Int] = [:]
        for value in values { revisions[value.old.day] = try controller.plan(on: value.old.day).effectiveRevision }
        let madeRoom = values.contains { CalendarTypicalDay.madeRoom($0.old.agenda, $0.next.agenda, template: template, hasBegun: hasBegun($0.old)) }
        return Change(before: values.map(\.old), revisions: revisions, madeRoom: madeRoom)
    }

    private func restore(_ old: FocusPlan) throws {
        let current = try controller.plan(on: old.day)
        var value = old
        value.revision = current.revision; value.receipts = current.receipts; value.changes = current.changes
        try controller.applyDayPlan(value, expectedRevision: current.effectiveRevision, reason: "Changement annulé dans Calendrier")
    }
}
#endif
