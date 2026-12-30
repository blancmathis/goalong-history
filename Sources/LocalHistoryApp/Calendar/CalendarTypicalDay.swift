#if os(macOS)
import Foundation

/// T-portage F1: « Calendrier » shows what happens once. What comes back every day (the slots of the repeated day, the
/// routines of « Habitudes », the events of macOS repeated five days a week or more) is hidden until the switch
/// « Journée type » shows it. Pure rules: nothing here writes, and the repeated day itself is never changed.
enum CalendarTypicalDay {
    /// The switch of the page, off at first.
    static let key = "goalong.calendar.typicalDay"
    /// Under this length, what is left of a repeated slot leaves the day.
    static let shortest = 15

    // MARK: Show or hide

    /// The day without what comes back every day.
    static func hiding(_ day: CalendarDay) -> CalendarDay {
        var next = day
        next.blocks.removeAll(where: \.isTypical)
        next.anytime.removeAll(where: \.isDaily)
        next.hidden = day.blocks.count - next.blocks.count + day.anytime.count - next.anytime.count
        return next
    }

    // MARK: Events of macOS

    struct Occurrence: Hashable { let id: String; let start: Date }

    /// Same title and same hours on five days out of seven in a row. Seen from the events and not from their repeat rule: a
    /// workshop of three days is not a habit, and five weekly events are.
    static func daily(_ events: [GoalongCalendarEvent], calendar: Calendar) -> Set<Occurrence> {
        guard let first = events.map(\.start).min() else { return [] }
        let origin = calendar.startOfDay(for: first)
        var series: [String: [Int: [Occurrence]]] = [:]
        for event in events {
            let day = calendar.dateComponents([.day], from: origin, to: calendar.startOfDay(for: event.start)).day ?? 0
            func minute(_ date: Date) -> String {
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                return "\(parts.hour ?? 0):\(parts.minute ?? 0)"
            }
            let hours = event.allDay ? "" : "\(minute(event.start))-\(minute(event.end))"
            series["\(hours)|\(name(event.title))", default: [:]][day, default: []].append(Occurrence(id: event.id, start: event.start))
        }
        var result = Set<Occurrence>()
        for days in series.values where days.count >= 5 {
            let order = days.keys.sorted()
            for i in 0...(order.count - 5) where order[i + 4] - order[i] < 7 {
                for day in order where day > order[i + 4] - 7 && day < order[i] + 7 { result.formUnion(days[day] ?? []) }
            }
        }
        return result
    }
    /// A title as a person reads it: « Jour de l'An » and « jour de l’an » are the same.
    static func name(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "’", with: "'")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "fr_FR"))
    }

    // MARK: Slots of the repeated day

    private static func takesTime(_ slot: FocusAgendaSlot) -> Bool { slot.state != .skipped && slot.state != .unscheduled }
    private static func sameHours(_ slot: FocusAgendaSlot, _ model: FocusAgendaSlot) -> Bool {
        slot.startMinute == model.startMinute && slot.endMinute == model.endMinute
    }

    /// A slot of the repeated day left as it is, or that only made room for something else. Moved or renamed for this day, it
    /// happens once; under way, it is shown, since it holds its time. `hasBegun`: today or a day before, the only ones where
    /// the automatic adjustment pushes the flexible slots by itself: nobody chose that hour.
    static func isTypical(_ slot: FocusAgendaSlot, in agenda: FocusAgenda, template: [FocusAgendaSlot], hasBegun: Bool) -> Bool {
        guard slot.state != .active, slot.itemID == nil, let model = template.first(where: { $0.id == slot.id }), model.title == slot.title else { return false }
        if sameHours(slot, model) { return true }
        if hasBegun, agenda.autoAdjust, !slot.fixed, slot.durationMinutes == model.durationMinutes,
           slot.startMinute > model.startMinute || slot.state == .done { return true }
        guard model.startMinute <= slot.startMinute, slot.endMinute <= model.endMinute else { return false }
        let others = agenda.slots.filter { other in
            other.id != slot.id && takesTime(other) && !(template.first { $0.id == other.id }.map { sameHours(other, $0) } ?? false)
        }
        return (slot.startMinute == model.startMinute || others.contains { $0.endMinute == slot.startMinute })
            && (slot.endMinute == model.endMinute || others.contains { $0.startMinute == slot.endMinute })
    }

    /// What is left of `slot` beside `other`: its longer side. Nil: too little.
    private static func left(of slot: FocusAgendaSlot, beside other: FocusAgendaSlot) -> FocusAgendaSlot? {
        guard slot.startMinute < other.endMinute, other.startMinute < slot.endMinute else { return slot }
        let before = other.startMinute - slot.startMinute, after = slot.endMinute - other.endMinute
        guard max(before, after) >= shortest else { return nil }
        var rest = slot
        if before >= after { rest.endMinute = other.startMinute } else { rest.startMinute = other.endMinute }
        return rest
    }

    /// The repeated slots make room for the block `id`, on this day only: shortened, or gone. One under way does not move.
    static func makeRoom(in agenda: inout FocusAgenda, for id: UUID, template: [FocusAgendaSlot], hasBegun: Bool) throws {
        guard !template.isEmpty, let block = agenda.slots.first(where: { $0.id == id }) else { return }
        let before = agenda
        agenda.slots = try before.slots.compactMap { slot in
            guard slot.id != id, slot.startMinute < block.endMinute, block.startMinute < slot.endMinute else { return slot }
            if slot.state == .active { throw CalendarPlanWriter.Failure.running }
            guard slot.state == .planned, isTypical(slot, in: before, template: template, hasBegun: hasBegun) else { return slot }
            return left(of: slot, beside: block)
        }
    }

    /// The block `gone` left this day: the repeated slots that made room for it take their time back, as far as the other
    /// blocks allow. Without this, a block dragged across the day would wipe out the repeated day on its way.
    static func takeBack(in agenda: inout FocusAgenda, from gone: FocusAgendaSlot, template: [FocusAgendaSlot], hasBegun: Bool) {
        for model in template where model.id != gone.id && model.startMinute < gone.endMinute && gone.startMinute < model.endMinute {
            let index = agenda.slots.firstIndex { $0.id == model.id }
            var slot = model
            if let index {
                slot = agenda.slots[index]
                guard slot.state == .planned, slot.itemID == nil, slot.title == model.title,
                      model.startMinute <= slot.startMinute, slot.endMinute <= model.endMinute else { continue }
                if slot.startMinute == gone.endMinute { slot.startMinute = model.startMinute }
                if slot.endMinute == gone.startMinute { slot.endMinute = model.endMinute }
            } else if agenda.removed?.contains(model.id) == true || left(of: model, beside: gone) != nil { continue } // taken out on purpose, or not by this block
            let now = agenda
            let blocks = now.slots.filter { $0.id != model.id && takesTime($0) && !isTypical($0, in: now, template: template, hasBegun: hasBegun) }
            guard let rest = blocks.reduce(Optional(slot), { rest, block in rest.flatMap { left(of: $0, beside: block) } }) else { continue }
            if let index { agenda.slots[index] = rest } else { agenda.slots.append(rest) }
        }
    }

    /// A slot of the repeated day is shorter or gone after this change.
    static func madeRoom(_ old: FocusAgenda?, _ next: FocusAgenda?, template: [FocusAgendaSlot], hasBegun: Bool) -> Bool {
        guard let old else { return false }
        return old.slots.contains { slot in
            guard slot.state == .planned, isTypical(slot, in: old, template: template, hasBegun: hasBegun) else { return false }
            return (next?.slots.first { $0.id == slot.id }?.durationMinutes ?? 0) < slot.durationMinutes
        }
    }

    // MARK: The repeated day itself

    /// What « Tout le plan du jour » repeats when it is saved: only what was changed there. A block of that day alone, or a
    /// repeated slot that made room for it, was there before the sheet opened: the repeated day keeps its own.
    static func repeated(_ edited: FocusAgenda, opened: FocusAgenda?, template: FocusAgenda?) -> FocusAgenda {
        guard let opened, let template else { return edited.repeatableTemplate }
        let before = Dictionary(uniqueKeysWithValues: opened.slots.map { ($0.id, $0) })
        let kept = Dictionary(uniqueKeysWithValues: template.slots.map { ($0.id, $0) })
        var result = edited
        result.removed = nil
        result.slots = edited.slots.compactMap { slot in
            if before[slot.id] == slot { return kept[slot.id] }
            guard slot.itemID == nil else { return nil }
            var anchor = slot; anchor.state = .planned
            return anchor
        }
        let present = Set(edited.slots.map(\.id))
        result.slots += template.slots.filter { before[$0.id] == nil && !present.contains($0.id) }
        result.slots.sort { ($0.startMinute, $0.endMinute) < ($1.startMinute, $1.endMinute) }
        return result
    }
}
#endif
