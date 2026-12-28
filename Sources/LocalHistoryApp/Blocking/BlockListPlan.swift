#if os(macOS)
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI

/// T-portage G1: `block-list apply`. Several lists in one request, one window, one password, one write: all or none.
/// No new power: each change must pass alone, on the lists as they are now, through the very checks of
/// `block-list put|delete --ask` (`putNeed`, `deleteNeed`); the whole plan is then checked again as it would be
/// written. One change refused, or two different passwords = the whole plan refused, without a window.
@MainActor enum BlockListPlan {
    enum Change: Equatable {
        case put(BlockList, ifMatch: String), delete(UUID, ifMatch: String)
        var id: UUID { switch self { case .put(let list, _): return list.id; case .delete(let id, _): return id } }
    }
    /// What the plan does, computed without trying a password nor writing. The window shows it; « Accepter » applies it
    /// only while a second reading gives the same one.
    struct Review: Equatable {
        /// The lists given to the write: the plan's, then the other lists of the same rules they change too.
        var values: [BlockList]
        /// The same, exactly as they will be written.
        var written: [BlockList]
        var deleted: [UUID]
        /// Every touched list that exists now.
        var before: [BlockList]
        /// The one password it needs (nil key = the blocking password); nil = nothing protected becomes weaker.
        var keys: Set<UUID?>?
        /// The lists that lose protection.
        var weakened: Set<UUID>
        /// The plan's order, then the lists it carries.
        var order: [UUID]
    }

    static func handle(_ request: GoalongFocusRequest, controller: BlockingController, probe: Bool) throws -> Data {
        // Its password only comes from the window (`BlockListAsk`), never from the request.
        guard !probe, request.secret == nil, !request.flags.contains("--password-stdin") else { throw GoalongFocusError.invalidArgument }
        let review = try review(changes(request.body), controller: controller)
        guard review.keys == nil else {
            let name = review.before.first { review.weakened.contains($0.id) }
            throw GoalongPlanRefusal(.locked, list: name?.id.uuidString, name: name.map { shown($0.name) },
                                     reason: "Cette liste ne s’affaiblit qu’avec le mot de passe de blocage : relancez avec --ask.")
        }
        return try apply(review, password: nil, controller: controller)
    }

    static func changes(_ body: Data?) throws -> [Change] {
        guard let body else { throw GoalongFocusError.invalidArgument }
        try GoalongFocusCLI.validateBlockListPlanInput(body)
        struct Plan: Decodable {
            struct Row: Decodable { var put: BlockList?; var delete: UUID?; var ifMatch: String }
            var changes: [Row]
        }
        guard let plan = try? FocusJSON.decode(Plan.self, from: body) else { throw GoalongFocusError.invalidArgument }
        return try plan.changes.map { row in
            if let list = row.put, row.delete == nil { return .put(list, ifMatch: row.ifMatch) }
            if let id = row.delete, row.put == nil { return .delete(id, ifMatch: row.ifMatch) }
            throw GoalongFocusError.invalidArgument
        }
    }

    static func review(_ changes: [Change], controller: BlockingController) throws -> Review {
        controller.refresh(enforceLast: false)
        // A range given without its passes keeps them (T-deblocage D1b): each check reads what would be written.
        let changes = changes.map { change -> Change in
            guard case .put(let value, let match) = change else { return change }
            return .put(controller.keepingPasses([value])[0], ifMatch: match)
        }
        let lists = controller.lists
        var keys: Set<UUID?>?
        func add(_ need: Set<UUID?>?) throws {
            guard let need else { return }
            let all = (keys ?? []).union(need.isEmpty ? [nil] : need)
            guard all.count == 1 else {
                throw GoalongPlanRefusal(.locked, reason: "Le plan demande deux mots de passe différents : faites une demande par mot de passe.")
            }
            keys = all
        }
        // 1. Each change alone, as `put` or `delete` would read it.
        for change in changes {
            try named(change.id, changes: changes, controller: controller) {
                switch change {
                case .delete(let id, let match):
                    try add(GoalongBlockingConfiguration.deleteNeed(id, expected: match, controller: controller)?.keys)
                case .put(let value, let match):
                    let need = try GoalongBlockingConfiguration.putNeed(value, expected: match, controller: controller)
                    try add(need)
                    _ = try controller.checkPlan(puts: BlockListGroup.completed([value], lists: lists), deletes: [], keys: need)
                }
            }
        }
        // 2. The plan as a whole: what it leaves in every list, those of the same rules included.
        let puts = changes.compactMap { change -> BlockList? in if case .put(let value, _) = change { return value } else { return nil } }
        let deleted = changes.compactMap { change -> UUID? in if case .delete(let id, _) = change { return id } else { return nil } }
        let kept = lists.filter { !deleted.contains($0.id) }
        if let id = BlockListGroup.ambiguous(puts, lists: kept) {
            throw refusal(.invalidArgument, id, changes: changes, controller: controller,
                          reason: "Deux changements du plan donnent un contenu différent à cette liste de la même règle : mettez-la dans le plan.")
        }
        let values = BlockListGroup.completed(puts, lists: kept)
        var weakened = Set(deleted.filter { controller.deletionStop($0) != nil || controller.isStricterOnly($0) })
        for value in values {
            try named(value.id, changes: changes, controller: controller) {
                guard let need = try GoalongBlockingConfiguration.stopNeed(value, carried: [], controller: controller) else { return }
                try add(need); weakened.insert(value.id)
            }
        }
        var written: [BlockList] = []
        try named(nil, changes: changes, controller: controller) {
            written = try controller.checkPlan(puts: values, deletes: deleted, keys: keys)
        }
        let order = changes.map(\.id) + values.map(\.id).filter { id in !changes.contains { $0.id == id } }
        return Review(values: values, written: written, deleted: deleted, before: order.compactMap(controller.list),
                      keys: keys, weakened: weakened, order: order)
    }

    /// « Accepter »: the plan read again, on the lists as they are now, then written if it is still the shown one.
    static func accept(_ body: Data?, shown review: Review, password: String, controller: BlockingController) throws -> Data {
        let changes = try changes(body)
        let now = try self.review(changes, controller: controller)
        guard now == review else {
            let moved = review.order.first { id in now.before.first { $0.id == id } != review.before.first { $0.id == id } }
            throw refusal(.conflict, moved, changes: changes, controller: controller)
        }
        return try apply(now, password: password, controller: controller)
    }

    private static func apply(_ review: Review, password: String?, controller: BlockingController) throws -> Data {
        do { try controller.applyPlan(puts: review.values, deletes: review.deleted, keys: review.keys, password: password) }
        catch BlockingController.PlanRefusal.password(let answer) {
            switch answer {
            case .wrong: throw GoalongFocusError.wrongPassword
            case .wait: throw GoalongFocusError.passwordWait
            // The try could not be written: nothing else was.
            case .ok, .refused: throw GoalongPlanRefusal(.storageFailed, reason: "Le mot de passe n’a pas pu être vérifié.")
            }
        } catch let failure as BlockingController.PlanRefusal { throw refusal(failure, changes: [], controller: controller) }
        let rows: [[String: Any]] = try review.order.map { id in
            guard let list = controller.list(id) else { return ["id": id.uuidString, "deleted": true] }
            return ["id": id.uuidString, "fingerprint": try GoalongBlockingConfiguration.fingerprint(list)]
        }
        return try JSONSerialization.data(withJSONObject: ["schema": 1, "applied": rows], options: [.sortedKeys])
    }

    // MARK: Refusals: which list, and why (never a password)

    private static func named(_ id: UUID?, changes: [Change], controller: BlockingController, _ body: () throws -> Void) throws {
        do { try body() }
        catch let error as GoalongFocusError { throw refusal(error, id, changes: changes, controller: controller) }
        catch let failure as BlockingController.PlanRefusal { throw refusal(failure, id, changes: changes, controller: controller) }
    }
    private static func refusal(_ failure: BlockingController.PlanRefusal, _ id: UUID? = nil, changes: [Change], controller: BlockingController) -> GoalongPlanRefusal {
        switch failure {
        case .list(let id, let reason):
            return refusal(controller.isStricterOnly(id) ? .locked : .invalidArgument, id, changes: changes, controller: controller, reason: reason)
        case .document: return refusal(.invalidArgument, id, changes: changes, controller: controller)
        case .password: return refusal(.locked, id, changes: changes, controller: controller)
        case .storage: return refusal(.storageFailed, nil, changes: changes, controller: controller)
        }
    }
    private static func refusal(_ code: GoalongFocusError, _ id: UUID?, changes: [Change], controller: BlockingController, reason: String? = nil) -> GoalongPlanRefusal {
        let given = changes.compactMap { change -> BlockList? in if case .put(let value, _) = change { return value } else { return nil } }
        let name = id.flatMap { id in controller.list(id)?.name ?? given.first { $0.id == id }?.name }
        let why: String?
        switch code {
        case .locked: why = "Plage « Verrouillé » ou « Difficile », séance, ou blocage en cours : ce changement se fait dans Goalong."
        case .conflict: why = "La liste a changé depuis sa lecture : relisez-la avec block-list show."
        case .notFound: why = "Liste inconnue."
        case .invalidArgument: why = "Horaires, plages ou contenu refusés."
        case .storageFailed: why = "Goalong n’a pas pu enregistrer le blocage."
        default: why = nil
        }
        return GoalongPlanRefusal(code, list: id?.uuidString, name: name.map { shown($0) }, reason: reason ?? why)
    }

    // MARK: What the window says

    /// One line of text whatever the agent wrote: no line break or control character, a bounded length.
    static func shown(_ text: String, limit: Int = 200) -> String {
        let flat = text.unicodeScalars.map { scalar -> String in
            CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) || CharacterSet.whitespaces.contains(scalar) ? " " : String(scalar)
        }.joined()
        return flat.count > limit ? flat.prefix(limit) + "…" : flat
    }

    /// Each list with the lines `BlockListAsk.prompt` gives it alone, then what becomes weaker. One list: its own window.
    static func prompt(_ review: Review, profileName: (UUID) -> String?) -> BlockListAsk.Prompt {
        let keys = review.keys ?? []
        let rows = review.order.map { id -> (section: BlockListAsk.Prompt.Section, single: BlockListAsk.Prompt) in
            let current = review.before.first { $0.id == id }, next = review.written.first { $0.id == id }
            // A new list: every line is an addition to an empty one.
            let single = BlockListAsk.prompt(current: current ?? BlockList(id: id, name: next?.name ?? ""), next: next, keys: keys, profileName: profileName)
            let section = BlockListAsk.Prompt.Section(name: shown(single.listName, limit: 80),
                                                      lines: (current == nil ? ["Nouvelle liste"] : []) + single.lines.map { shown($0) },
                                                      weaker: review.weakened.contains(id) ? shown(single.weaker) : nil)
            return (section, single)
        }
        guard var prompt = rows.first?.single else { return .init(listName: "", lines: [], weaker: "", passwordWords: "") }
        if rows.count > 1 { prompt.sections = rows.map(\.section) }
        return prompt
    }
}
#endif
