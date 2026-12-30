#if os(macOS)
import Foundation

/// T-mobile D4: `goal.add`, `goal.update`, `goal.status`. Their fields are those of the Mac's sheet.
extension PhoneLinkGoalsPage {
    var writings: [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "goal.add", right: .app, keeps: 7 * PhoneLinkActionType.day) { [unowned self] in try add($0) },
         PhoneLinkActionType(name: "goal.update", right: .app, keeps: 7 * PhoneLinkActionType.day) { [unowned self] in try update($0) },
         PhoneLinkActionType(name: "goal.status", right: .app, keeps: nil) { [unowned self] in try status($0) }]
    }

    /// The fields a phone may write. Nil: not sent.
    @MainActor struct Fields {
        var title: String?
        var doneWhen: String?
        var kind: Goal.Kind?
        var due: HabitDay??
        var measure: Goal.Measure??

        init(_ args: [String: Any]) throws {
            title = try PhoneLinkAction.words("title", in: args, maximum: Goal.nameLimit)
            if title?.isEmpty == true { throw PhoneLinkRefusal(.badRequest, "title : 1 à \(Goal.nameLimit) caractères.") }
            doneWhen = try PhoneLinkAction.words("doneWhen", in: args, maximum: Goal.sentenceLimit)
            if let raw = args["kind"] {
                guard let value = (raw as? String).flatMap(Goal.Kind.init(rawValue:)) else { throw PhoneLinkRefusal(.badRequest, "kind : finish ou ongoing.") }
                kind = value
            }
            if let raw = args["due"] {
                if raw is NSNull { due = .some(nil) } else {
                    guard let day = (raw as? String).flatMap(HabitDay.init(key:)) else { throw PhoneLinkRefusal(.badRequest, "due doit être une date AAAA-MM-JJ, ou null.") }
                    due = .some(day)
                }
            }
            if let raw = args["measure"] { measure = .some(raw is NSNull ? nil : try Self.measure(raw)) }
        }
        private static func measure(_ raw: Any) throws -> Goal.Measure {
            let refusal = PhoneLinkRefusal(.badRequest, "measure : {name?, unit?, target?, lowerIsBetter?}, ou null.")
            guard let object = raw as? [String: Any] else { throw refusal }
            var value = Goal.Measure(name: try PhoneLinkAction.words("name", in: object, maximum: Goal.nameLimit) ?? "",
                                     unit: try PhoneLinkAction.words("unit", in: object, maximum: 40) ?? "")
            if let target = object["target"], !(target is NSNull) {
                guard let number = PhoneLinkJSON.double(target) else { throw refusal }
                value.target = number
            }
            if let lower = object["lowerIsBetter"] {
                guard let flag = PhoneLinkJSON.bool(lower) else { throw refusal }
                value.lowerIsBetter = flag
            }
            guard value.isValid else { throw refusal }
            return value
        }

        var isEmpty: Bool { title == nil && doneWhen == nil && kind == nil && due == nil && measure == nil }

        func applied(to goal: Goal) throws -> Goal {
            var next = goal
            if let title { next.title = title }
            if let doneWhen { next.doneWhen = doneWhen }
            if let kind { next.kind = kind }
            if let measure { next.measure = measure }
            if let due { next.due = due }
            guard next.kind == .finish || due.flatMap({ $0 }) == nil else { throw PhoneLinkRefusal(.badRequest, "Un objectif sans fin n’a pas de date.") }
            if next.kind == .ongoing { next.due = nil }
            return next
        }
        /// The phone showed the present value of each field it changes.
        func saw(_ goal: Goal, was: Fields) -> Bool {
            (title == nil || was.title == goal.title) && (doneWhen == nil || was.doneWhen == goal.doneWhen) && (kind == nil || was.kind == goal.kind)
                && (due == nil || was.due == .some(goal.due)) && (measure == nil || was.measure == .some(goal.measure))
        }
    }

    /// The day of a gesture that may have waited for the Mac.
    private func day(of action: PhoneLinkAction, _ center: GoalsCenter) -> HabitDay { min(HabitDay(action.at), center.today) }

    /// `{title, side, parentId?, kind?, due?, doneWhen?, measure?, why?, status?, closed?}`: the goal takes the gesture's id. Under
    /// another goal it follows its side, which is then optional. `finished` with its day (D7): it goes straight among the
    /// finished ones, without the line « Bravo » nor a way back on the Mac's page.
    private func add(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let args = action.args, fields = try Fields(args)
        guard let title = fields.title else { throw PhoneLinkRefusal(.badRequest, "title : 1 à \(Goal.nameLimit) caractères.") }
        let why = try PhoneLinkAction.words("why", in: args, maximum: Goal.sentenceLimit), status = args["status"] as? String
        guard args["status"] == nil || status == "active" || status == "finished", (status == "finished") == (args["closed"] != nil) else {
            throw PhoneLinkRefusal(.badRequest, "status : active, ou finished avec closed (AAAA-MM-JJ).")
        }
        let center = try writable(), result = ["goalId": action.id.uuidString], closed = status == "finished" ? try past("closed", action, center) : nil
        if center.book.goal(action.id) != nil { return done(center, action.id, applied: false, result: result) }
        var parent: Goal?
        if let raw = args["parentId"], !(raw is NSNull) {
            guard let found = center.book.goal(try action.uuid("parentId")) else { throw PhoneLinkRefusal(.notFound, "L’objectif au-dessus n’existe plus sur le Mac.") }
            guard found.status == .active else {
                throw PhoneLinkRefusal(.conflict, "L’objectif au-dessus n’est plus en cours.", extra: ["current": Self.row(found, center.rules)])
            }
            parent = found
        }
        guard let side = args["side"] == nil ? parent.map(center.rules.side) : (args["side"] as? String).flatMap(GoalSide.init(rawValue:)) else {
            throw PhoneLinkRefusal(.badRequest, "side : time ou health.")
        }
        // As the Mac writes it: a capital first.
        let goal = try fields.applied(to: Goal(id: action.id, title: "-", side: side, parentID: parent?.id, created: closed ?? center.today))
        guard closed != nil || goal.due.map({ $0 > day(of: action, center) }) != false else { throw PhoneLinkRefusal(.badRequest, "due doit être après aujourd’hui.") }
        var next = goal
        next.title = title.prefix(1).uppercased() + title.dropFirst()
        next.why = why?.isEmpty == false ? why : nil
        if let closed { next.status = .finished; next.closed = closed }
        guard next.isValid else { throw PhoneLinkRefusal(.badRequest, "Objectif invalide.") }
        try write(center) { $0.goals.append(next) }
        return done(center, action.id, applied: true, result: result)
    }

    /// `{goalId, title?, doneWhen?, kind?, due?, measure?, was}`: the fields that change, and in `was` what the phone showed
    /// of them. Another field changed on the Mac meanwhile is kept; the same one is a conflict.
    private func update(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let id = try action.uuid("goalId"), base = try action.requiredBase(), fields = try Fields(action.args)
        guard !fields.isEmpty else { throw PhoneLinkRefusal(.badRequest, "Aucun champ à changer.") }
        let (center, goal) = try open(id), next = try fields.applied(to: goal)
        if next == goal { return done(center, id, applied: false) }
        guard try base == Self.rev(goal, center.book) || fields.saw(goal, was: Fields(action.args["was"] as? [String: Any] ?? [:])) else {
            throw PhoneLinkRefusal(.conflict, "Cet objectif a changé sur le Mac.", extra: ["current": Self.row(goal, center.rules)])
        }
        guard next.due == goal.due || next.due.map({ $0 > day(of: action, center) }) != false else { throw PhoneLinkRefusal(.badRequest, "due doit être après aujourd’hui.") }
        try write(center) { $0.update(id) { $0 = next } }
        return done(center, id, applied: true)
    }

    /// `{goalId, status}`: the buttons of the Mac. A goal put aside only comes back; it does not go from one drawer to another.
    private func status(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let id = try action.uuid("goalId"), base = try action.requiredBase()
        guard let wanted = (action.args["status"] as? String).flatMap(Goal.Status.init(rawValue:)) else {
            throw PhoneLinkRefusal(.badRequest, "status : active, paused, finished ou dropped.")
        }
        let (center, goal) = try open(id)
        if goal.status == wanted { return done(center, id, applied: false) }
        guard base == Self.rev(goal, center.book), goal.status == .active || wanted == .active else {
            throw PhoneLinkRefusal(.conflict, "Cet objectif a changé sur le Mac.", extra: ["current": Self.row(goal, center.rules)])
        }
        // The way back is the phone's: the bar at the bottom of the Mac's page stays as it was.
        let shown = center.undo
        switch wanted {
        case .active: center.resume(id)
        case .paused: center.pause(id)
        case .finished: center.finish(id)
        case .dropped: center.drop(id)
        }
        guard center.book.goal(id)?.status == wanted else { throw PhoneLinkRefusal(.off, "Le Mac n’a pas pu enregistrer ce changement. Réessayez.") }
        let back = center.undo, after = center.book.goals
        center.undo = shown
        let until = undos.keep(action.id, at: clock(), pages: [name]) {
            // The goals below moved with it: none may have changed since.
            guard center.book.goals == after else { throw PhoneLinkUndos.movedOn }
            back?.restore()
            guard center.book.goal(id)?.status == goal.status else { throw PhoneLinkRefusal(.off, "Le Mac n’a pas pu enregistrer ce changement. Réessayez.") }
        }
        var value = done(center, id, applied: true)
        value.undoUntil = until
        return value
    }
}
#endif
