#if os(macOS)
import Foundation

/// T-mobile D4: `habit.set`, `habit.save`, `habit.delete`. The routines have no action here: finishing one may open its
/// lists (contract §6.3).
extension PhoneLinkHabitsPage {
    /// `habit.set`: how far back a day may be ticked, from the day of the gesture.
    static let daysBack = 7
    /// A new habit may have begun this long ago (D7), and its days since then may be ticked, not unticked.
    static let longestPast = 366

    var actions: [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "habit.set", right: .app, keeps: 7 * PhoneLinkActionType.day) { [unowned self] in try set($0) },
         PhoneLinkActionType(name: "habit.save", right: .app, keeps: nil) { [unowned self] in try save($0) },
         PhoneLinkActionType(name: "habit.delete", right: .app, keeps: nil) { [unowned self] in try delete($0) }]
    }

    private func writable() throws -> HabitsCenter {
        let center = environment.habits()
        guard !center.isReadOnly else { throw PhoneLinkRefusal(.off, "Les habitudes ne peuvent pas être modifiées sur ce Mac pour le moment.") }
        return center
    }
    private func open(_ id: UUID) throws -> (center: HabitsCenter, habit: Habit) {
        let center = try writable()
        if let habit = center.habits.first(where: { $0.id == id }) { return (center, habit) }
        // The file of the programmes is unreadable: the habit may be in it.
        guard center.canHaveProgram else { throw PhoneLinkRefusal(.off, "Les programmes ne peuvent pas être lus sur ce Mac pour le moment.") }
        throw PhoneLinkRefusal(.notFound, "Cette habitude n’existe plus sur le Mac.")
    }
    private func done(_ center: HabitsCenter, _ id: UUID, applied: Bool, undoUntil: Date? = nil) -> PhoneLinkActionResult {
        PhoneLinkActionResult(applied: applied, rev: center.habits.first { $0.id == id }.map { Self.rev($0, center.book) }, undoUntil: undoUntil,
                              result: ["habitId": id.uuidString], pages: [name, "home"])
    }
    private func check(_ base: String, _ habit: Habit, _ center: HabitsCenter) throws {
        guard base == Self.rev(habit, center.book) else {
            throw PhoneLinkRefusal(.conflict, "Cette habitude a changé sur le Mac.", extra: ["current": Self.row(habit, center.rules, waits: environment.blocking()?.phoneWaits ?? [:])])
        }
    }
    private static let unsaved = PhoneLinkRefusal(.off, "Le Mac n’a pas pu enregistrer ce changement. Réessayez.")

    /// `{habitId, day, done}`: a habit that is ticked by hand, a programme included.
    private func set(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let id = try action.uuid("habitId"), day = try action.day("day")
        guard let wanted = PhoneLinkJSON.bool(action.args["done"]) else { throw PhoneLinkRefusal(.badRequest, "done doit valoir true ou false.") }
        _ = try action.requiredBase()
        let (center, habit) = try open(id), today = HabitDay(environment.wallClock())
        guard habit.kind.isTicked else { throw PhoneLinkRefusal(.badRequest, "Goalong mesure cette habitude : elle ne se coche pas.") }
        guard day <= today, day >= min(HabitDay(action.at), today) - (wanted ? Self.longestPast : Self.daysBack), day >= habit.created else {
            throw PhoneLinkRefusal(.badRequest, "day : jamais demain, jamais avant le début de l’habitude ; un an en arrière au plus, une semaine pour décocher.")
        }
        // Two states only: when it is not the one asked, it is the one the phone showed. An old `base` changes nothing.
        guard center.book.ticks(id).contains(day) != wanted else { return done(center, id, applied: false) }
        // Unticking closes, it is allowed.
        if wanted, let refusal = environment.blocking()?.phoneRefusal(habit: id) { throw refusal }
        guard center.change({ $0.set(id, on: day, done: wanted) }) else { throw Self.unsaved }
        return done(center, id, applied: true)
    }

    /// The whole habit, as the Mac's sheet saves it: `{habitId?, name, kind, target, anchor?, mini?, goalIds?,
    /// created?}`, `target` as in `GET /v2/habits`. Without `habitId`, a new one, which takes the gesture's id and may have begun
    /// before (`created`). A field left out is kept.
    private func save(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let args = action.args, today = HabitDay(environment.wallClock())
        let isNew = args["habitId"] == nil || args["habitId"] is NSNull
        let center: HabitsCenter, existing: Habit?
        if isNew { (center, existing) = (try writable(), nil) } else {
            let found = try open(try action.uuid("habitId"))
            (center, existing) = (found.center, found.habit)
        }
        if isNew, center.book.habits.contains(where: { $0.id == action.id }) { return done(center, action.id, applied: false) }
        var start = today
        if let raw = args["created"], !(raw is NSNull) {
            guard isNew else { throw PhoneLinkRefusal(.badRequest, "created : pour une nouvelle habitude seulement.") }
            start = try action.day("created")
            guard start <= today, start >= today - Self.longestPast else { throw PhoneLinkRefusal(.badRequest, "created : jamais demain, un an en arrière au plus.") }
        }
        guard let kind = (args["kind"] as? String).flatMap(Habit.Kind.init(rawValue:)), existing.map({ $0.kind == kind }) != false else {
            throw PhoneLinkRefusal(.badRequest, "kind : simple, time, count ou plan ; il ne change pas ensuite.")
        }
        guard kind != .plan || center.canHaveProgram else { throw PhoneLinkRefusal(.off, "Les programmes ne peuvent pas être modifiés sur ce Mac pour le moment.") }
        guard let name = try action.words("name", maximum: max(Habit.nameLimit, existing?.name.count ?? 0)), !name.isEmpty else {
            throw PhoneLinkRefusal(.badRequest, "name : 1 à \(Habit.nameLimit) caractères.")
        }
        guard name.count <= Habit.nameLimit || name == existing?.name else { throw PhoneLinkRefusal(.badRequest, "name : 1 à \(Habit.nameLimit) caractères.") }
        var draft = existing.map(HabitDraft.init) ?? HabitDraft(new: name)
        draft.name = name; draft.kind = kind
        // A phone that says nothing of it made a habit Goalong measures: it still does.
        if isNew { draft.isByPerson = args["by"] as? String == "person" }
        if let anchor = try action.words("anchor", maximum: 200) { draft.anchor = anchor }
        if let mini = try action.words("mini", maximum: 60) { draft.mini = mini }
        if let raw = args["goalIds"] {
            guard let list = raw as? [Any], list.count <= 20 else { throw PhoneLinkRefusal(.badRequest, "goalIds : une liste d’uuid.") }
            let ids = list.compactMap(PhoneLinkJSON.uuid)
            guard ids.count == list.count, Set(ids).count == ids.count else { throw PhoneLinkRefusal(.badRequest, "goalIds : une liste d’uuid.") }
            let goals = environment.goals().book
            guard ids.allSatisfy({ goals.goal($0) != nil || existing?.goalIDs.contains($0) == true }) else { throw PhoneLinkRefusal(.notFound, "Un de ces objectifs n’existe plus sur le Mac.") }
            draft.goalIDs = ids
        }
        try Self.read(args["target"], into: &draft)
        guard var next = draft.habit(today: isNew ? start : today) else { throw PhoneLinkRefusal(.badRequest, draft.problem ?? "Habitude invalide.") }
        if isNew { next.id = action.id }
        guard next.isValid else { throw PhoneLinkRefusal(.badRequest, "Habitude invalide.") }
        if let existing {
            let base = try action.requiredBase()
            if next == existing { return done(center, existing.id, applied: false) }
            try check(base, existing, center)
            // One day less: a rule that waits for it has nothing to wait for that day.
            if !Set(existing.target.weekdays).isSubset(of: next.target.weekdays), let refusal = environment.blocking()?.phoneRefusal(habit: existing.id) { throw refusal }
        }
        guard center.save(next) else { throw Self.unsaved }
        return done(center, next.id, applied: true)
    }

    private static func read(_ raw: Any?, into draft: inout HabitDraft) throws {
        let refusal = PhoneLinkRefusal(.badRequest, "target ne va pas avec ce type d’habitude.")
        guard let target = raw as? [String: Any] else { throw refusal }
        func whole(_ value: Any?) -> Int? { PhoneLinkJSON.double(value).flatMap { Int(exactly: $0) } }
        if draft.kind == .simple || draft.kind == .time {
            guard let list = target["weekdays"] as? [Any] else { throw refusal }
            let days = list.compactMap(whole)
            guard days.count == list.count, !days.isEmpty, Set(days).count == days.count, days.allSatisfy({ (1...7).contains($0) }) else { throw refusal }
            draft.weekdays = days.sorted()
        }
        switch draft.kind {
        case .simple: break
        case .time:
            guard let seconds = whole(target["seconds"]), seconds % 60 == 0, (60...86_400).contains(seconds) else { throw refusal }
            draft.hours = "\(seconds / 60) min"
        case .count:
            guard let times = whole(target["times"]), (1...999).contains(times), let per = (target["per"] as? String).flatMap(Habit.Period.init(rawValue:)) else { throw refusal }
            draft.times = String(times); draft.per = per
        case .plan:
            guard let texts = target["texts"] as? [String], texts.count == 7, texts.allSatisfy({ $0.count <= HabitProgram.limit }) else { throw refusal }
            draft.week = texts
        }
    }

    private func delete(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let id = try action.uuid("habitId"), base = try action.requiredBase()
        let (center, habit) = try open(id)
        try check(base, habit, center)
        if let refusal = environment.blocking()?.phoneRefusal(habit: id) { throw refusal }
        // The way back is the phone's: the bar at the bottom of the Mac's page stays as it was.
        let shown = center.undo
        center.delete(id)
        guard !center.habits.contains(where: { $0.id == id }) else { throw Self.unsaved }
        let back = center.undo
        center.undo = shown
        let until = environment.undos.keep(action.id, at: environment.wallClock(), pages: [name, "home"]) {
            guard !center.habits.contains(where: { $0.id == id }) else { return }
            back?.restore()
            guard center.habits.contains(where: { $0.id == id }) else { throw Self.unsaved }
        }
        return done(center, id, applied: true, undoUntil: until)
    }
}
#endif
