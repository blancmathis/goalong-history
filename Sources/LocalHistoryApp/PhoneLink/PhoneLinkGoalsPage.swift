#if os(macOS)
import Foundation

/// T-mobile D1: `GET /v2/goals`, and the actions `goal.value` and `goal.action`. The numbers are those of the Mac's
/// page (`GoalRules`); the phone computes none.
@MainActor final class PhoneLinkGoalsPage: PhoneLinkV2Page {
    let name = "goals"
    let right = PhoneLinkRight.app
    let center: @MainActor () -> GoalsCenter
    private let blocking: @MainActor () -> BlockingController?
    let clock: () -> Date
    let undos: PhoneLinkUndos
    /// The latest photo and what it was made from.
    private var kept: (input: Input, photo: PhoneLinkPhoto)?

    static let points = 60
    static let maximumBytes = 64 * 1024
    /// `goal.value`: how far back a value may be typed.
    static let daysBack = 366

    struct Limit: Equatable, Sendable { let id: UUID, name: String, used: Int, limit: Int }
    struct Input: Equatable, Sendable { let rules: GoalRules, limits: [Limit] }

    init(center: @escaping @MainActor () -> GoalsCenter, blocking: @escaping @MainActor () -> BlockingController?, clock: @escaping () -> Date,
         undos: PhoneLinkUndos = PhoneLinkUndos()) {
        self.center = center; self.blocking = blocking; self.clock = clock; self.undos = undos
    }

    // MARK: Reading

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
        let center = center(), now = clock()
        center.refresh()
        // Unreadable, or written by a later version: an empty page would say « no goal ».
        guard !center.isReadOnly else { return PhoneLinkPhoto(.error, day: center.today.key, asOf: now) }
        let input = Input(rules: center.rules, limits: limits())
        if var old = kept, old.input == input {
            old.photo.asOf = now
            return old.photo
        }
        let photo = await Task.detached(priority: .userInitiated) { Self.make(input, asOf: now) }.value
        kept = (input, photo)
        return photo
    }

    private func limits() -> [Limit] {
        guard let blocking = blocking() else { return [] }
        return HomeLimit.make(blocking.lists, usage: blocking.todayUsage()).map {
            // To the minute, as the Mac writes it: the tag does not move at each second spent.
            Limit(id: $0.list.id, name: $0.list.name, used: Int(($0.used / 60).rounded(.down)) * 60, limit: Int($0.limit))
        }
    }

    nonisolated static func make(_ input: Input, asOf: Date) -> PhoneLinkPhoto {
        let rules = input.rules
        let active = rules.sorted(rules.book.goals.filter { $0.status == .active })
        // The rest as in the Mac's drawers: the latest closed first.
        let rest = [Goal.Status.paused, .finished, .dropped].flatMap { status in
            rules.book.goals.filter { $0.status == status }.sorted { ($0.closed ?? $0.created) > ($1.closed ?? $1.created) }
        }
        let object: [String: Any] = [
            "firstId": PhoneLinkJSON.orNull(rules.first?.id.uuidString),
            "goals": (active + rest).map { row($0, rules) },
            "limits": input.limits.map { ["listId": $0.id.uuidString, "name": $0.name, "used": $0.used, "limit": $0.limit] as [String: Any] },
        ]
        return PhoneLinkPhoto(.ready, day: rules.today.key, asOf: asOf, data: PhoneLinkPhoto.fit(object, list: "goals", maximum: maximumBytes))
    }

    nonisolated static func row(_ goal: Goal, _ rules: GoalRules) -> [String: Any] {
        let values = rules.book.values(goal.id).filter { $0.day <= rules.today }, way = rules.way(goal)
        var row: [String: Any] = [
            "id": goal.id.uuidString, "rev": rev(goal, rules.book), "status": goal.status.rawValue, "kind": goal.kind.rawValue,
            // An active goal under a goal put aside stands by itself, as on the Mac.
            "parentId": PhoneLinkJSON.orNull((goal.status == .active ? rules.parent(goal)?.id : goal.parentID)?.uuidString),
            "side": rules.side(goal).rawValue, "title": goal.title, "doneWhen": goal.doneWhen, "why": goal.why ?? "", "due": PhoneLinkJSON.orNull(goal.due?.key),
            "measure": NSNull(), "value": PhoneLinkJSON.orNull(values.last.map { PhoneLinkJSON.number($0.value) }),
            "percent": PhoneLinkJSON.orNull(way?.percent), "planned": PhoneLinkJSON.orNull(way?.plan.map { PhoneLinkJSON.number(($0 * 100).rounded() / 100) }),
            "gain7": PhoneLinkJSON.orNull(rules.gain(goal)), "state": state(rules.state(goal)), "trend": NSNull(),
            "points": values.suffix(points).map { ["day": $0.day.key, "value": PhoneLinkJSON.number($0.value)] },
            "actions": rules.actions(goal.id).map { ["id": $0.id.uuidString, "title": $0.title, "done": PhoneLinkJSON.orNull($0.done?.key)] },
        ]
        if let measure = goal.measure {
            row["measure"] = ["name": measure.name, "unit": measure.unit, "target": PhoneLinkJSON.orNull(measure.target.map(PhoneLinkJSON.number)),
                              "lowerIsBetter": measure.lowerIsBetter] as [String: Any]
        }
        if let trend = rules.trend(goal) { row["trend"] = ["change": PhoneLinkJSON.number(trend.change), "days": trend.days] }
        return row
    }

    nonisolated static func state(_ state: GoalRules.State) -> [String: Any] {
        switch state {
        case .reached: return ["code": "reached"]
        case .late(let days): return ["code": "late", "days": days]
        case .ahead(let days): return ["code": "ahead", "days": days]
        case .onTime: return ["code": "onTime"]
        case .none: return ["code": "none"]
        }
    }

    /// What was written of this goal: itself, its values and its actions. Not its state, which moves with the days.
    nonisolated static func rev(_ goal: Goal, _ book: GoalBook) -> String {
        struct Written: Encodable { let goal: Goal, points: [GoalPoint], actions: [GoalAction] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let written = Written(goal: goal, points: book.values(goal.id), actions: book.actions.filter { $0.goalID == goal.id })
        return PhoneLinkJSON.print((try? encoder.encode(written)) ?? Data(goal.id.uuidString.utf8))
    }

    // MARK: Actions

    var actions: [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "goal.value", right: .app, keeps: 7 * PhoneLinkActionType.day) { [unowned self] in try value($0) },
         PhoneLinkActionType(name: "goal.action", right: .app, keeps: 7 * PhoneLinkActionType.day) { [unowned self] in try action($0) }] + writings
    }

    /// A day that is over or today, a year back at most.
    func past(_ key: String, _ action: PhoneLinkAction, _ center: GoalsCenter) throws -> HabitDay {
        let day = try action.day(key)
        guard day <= center.today, center.today - day <= Self.daysBack else { throw PhoneLinkRefusal(.badRequest, "\(key) doit être entre il y a un an et aujourd’hui.") }
        return day
    }
    func writable() throws -> GoalsCenter {
        let center = center()
        center.refresh()
        guard !center.isReadOnly else { throw PhoneLinkRefusal(.off, "Les objectifs ne peuvent pas être modifiés sur ce Mac pour le moment.") }
        return center
    }
    /// The goal as it stands, or the refusal.
    func open(_ id: UUID) throws -> (center: GoalsCenter, goal: Goal) {
        let center = try writable()
        guard let goal = center.book.goal(id) else { throw PhoneLinkRefusal(.notFound, "Cet objectif n’existe plus sur le Mac.") }
        return (center, goal)
    }
    func write(_ center: GoalsCenter, _ edit: (inout GoalBook) -> Void) throws {
        guard center.change(edit) else { throw PhoneLinkRefusal(.off, "Le Mac n’a pas pu enregistrer ce changement. Réessayez.") }
    }
    func done(_ center: GoalsCenter, _ id: UUID, applied: Bool, result: [String: Any] = [:]) -> PhoneLinkActionResult {
        PhoneLinkActionResult(applied: applied, rev: center.book.goal(id).map { Self.rev($0, center.book) }, result: result, pages: [name])
    }

    /// `{goalId, day, value, was?}`. `was`: the value of that day the phone showed (null = none). It lets a late gesture
    /// through when something else of the goal moved, such as the value of another day.
    private func value(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let id = try action.uuid("goalId"), day = try action.day("day"), base = try action.requiredBase()
        guard let value = PhoneLinkJSON.double(action.args["value"]), abs(value) <= Goal.largest else { throw PhoneLinkRefusal(.badRequest, "value (nombre) manquant ou invalide.") }
        let (center, goal) = try open(id)
        guard day <= center.today, center.today - day <= Self.daysBack else { throw PhoneLinkRefusal(.badRequest, "day doit être entre il y a un an et aujourd’hui.") }
        let current = center.book.values(id).first { $0.day == day }?.value
        if current == value { return done(center, id, applied: false) }
        let seen = action.args["was"].map { $0 is NSNull ? current == nil : PhoneLinkJSON.double($0) == current && current != nil } ?? false
        guard goal.measure != nil, base == Self.rev(goal, center.book) || seen else {
            throw PhoneLinkRefusal(.conflict, "Cet objectif a changé sur le Mac.", extra: ["current": Self.row(goal, center.rules)])
        }
        try write(center) { $0.set(id, value, on: day) }
        return done(center, id, applied: true)
    }

    /// `{goalId, title}` adds an action, which takes the gesture's id; `{goalId, actionId, done}` ticks or unticks one;
    /// `day`, with `done: true`: when it was done (D7).
    private func action(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let id = try action.uuid("goalId"), args = action.args
        guard (args["title"] == nil) != (args["done"] == nil) else { throw PhoneLinkRefusal(.badRequest, "title (ajouter) ou done (cocher), pas les deux.") }
        guard args["day"] == nil || PhoneLinkJSON.bool(args["done"]) == true else { throw PhoneLinkRefusal(.badRequest, "day va avec done:true.") }
        if let raw = args["title"] {
            guard args["actionId"] == nil || PhoneLinkJSON.uuid(args["actionId"]) == action.id else {
                throw PhoneLinkRefusal(.badRequest, "Une action ajoutée prend l’id du geste.")
            }
            guard let title = PhoneLinkService.cleanText(raw as? String, maximum: Goal.nameLimit + 1), title.count <= Goal.nameLimit else {
                throw PhoneLinkRefusal(.badRequest, "title : 1 à \(Goal.nameLimit) caractères.")
            }
            let (center, _) = try open(id), result = ["actionId": action.id.uuidString]
            if let old = center.book.actions.first(where: { $0.id == action.id }) {
                guard old.goalID == id else { throw PhoneLinkRefusal(.badRequest, "Cet id a déjà servi.") }
                return done(center, id, applied: false, result: result)
            }
            try write(center) { $0.actions.append(GoalAction(id: action.id, goalID: id, title: title)) }
            return done(center, id, applied: true, result: result)
        }
        guard let wanted = PhoneLinkJSON.bool(args["done"]) else { throw PhoneLinkRefusal(.badRequest, "done doit valoir true ou false.") }
        let actionID = try action.uuid("actionId")
        _ = try action.requiredBase()
        let (center, _) = try open(id)
        guard let old = center.book.actions.first(where: { $0.id == actionID && $0.goalID == id }) else {
            throw PhoneLinkRefusal(.notFound, "Cette action n’existe plus sur le Mac.")
        }
        // Two states only: when it is not the one asked, it is the one the phone showed. An old `base` changes nothing.
        guard (old.done != nil) != wanted else { return done(center, id, applied: false, result: ["actionId": actionID.uuidString]) }
        // The day of the gesture, which may have waited for the Mac.
        let day = args["day"] == nil ? min(HabitDay(action.at), center.today) : try past("day", action, center)
        try write(center) { book in
            if let index = book.actions.firstIndex(where: { $0.id == actionID }) { book.actions[index].done = wanted ? day : nil }
        }
        return done(center, id, applied: true, result: ["actionId": actionID.uuidString])
    }
}
#endif
