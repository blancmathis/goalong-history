#if os(macOS)
import Foundation

/// T-mobile D4: `block.start`, and D7: `pause.end`. They only block more: nothing here stops, pauses or shortens (the v1
/// does, with its password).
extension PhoneLinkBlockingPage {
    static let longest: TimeInterval = 12 * 3_600

    var actions: [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "block.start", right: .app, keeps: nil) { [unowned self] in try start($0) },
         PhoneLinkActionType(name: "pause.end", right: .app, keeps: nil) { [unowned self] in try endPause($0) }]
    }

    /// `{listId}`: ends now what opens this list before its time. No way back: it would open it again.
    private func endPause(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        guard let blocking = environment.blocking() else { throw PhoneLinkRefusal(.off, "Blocage est éteint sur ce Mac.") }
        let id = try action.uuid("listId")
        blocking.refresh(enforceLast: false)
        guard blocking.list(id) != nil else { throw PhoneLinkRefusal(.notFound, "Cette liste n’existe plus sur le Mac.") }
        // What the engine says when it refuses goes to the phone, not on the Mac's page.
        let shown = blocking.error, ended = blocking.closeAgain(listID: id)
        guard ended != false else {
            let said = blocking.error
            blocking.error = shown
            throw PhoneLinkRefusal(.off, said ?? "Le Mac n’a pas pu finir cette pause. Réessayez.")
        }
        let isClosed = blocking.activeBlocks.contains { $0.listIDs.contains(id) } && blocking.pauseEnd(of: id, at: blocking.now) == nil
        return PhoneLinkActionResult(applied: ended == true, result: ["listId": id.uuidString, "activeNow": isClosed], pages: [name, "home", "focus"])
    }

    /// `{listIds, until, lock}`: the block takes the gesture's id. No way back: taking it back would open its lists.
    private func start(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        guard let blocking = environment.blocking() else { throw PhoneLinkRefusal(.off, "Blocage est éteint sur ce Mac.") }
        guard let lock = (action.args["lock"] as? String).flatMap(BlockLock.init(rawValue:)) else { throw PhoneLinkRefusal(.badRequest, "lock : free ou password.") }
        guard lock != .locked else { throw PhoneLinkRefusal(.needsMac, "Un blocage verrouillé se démarre sur le Mac.") }
        guard lock == .free || lock == .password else { throw PhoneLinkRefusal(.badRequest, "lock : free ou password.") }
        let lists = try PhoneLinkFocusPage.lists(action.args["listIds"] ?? NSNull(), blocking), now = environment.wallClock()
        guard !lists.isEmpty else { throw PhoneLinkRefusal(.badRequest, "listIds : au moins une liste.") }
        guard let until = (action.args["until"] as? String).flatMap(PhoneLinkJSON.date), until > now, until <= now.addingTimeInterval(Self.longest) else {
            throw PhoneLinkRefusal(.badRequest, "until : dans les 12 heures, à l’heure du Mac.")
        }
        blocking.refresh(enforceLast: false)
        func done(_ applied: Bool) -> PhoneLinkActionResult { PhoneLinkActionResult(applied: applied, result: ["blockId": action.id.uuidString], pages: [name, "home"]) }
        guard !blocking.activeBlocks.contains(where: { $0.id == action.id }) else { return done(false) }
        guard lock != .password || blocking.passwordAvailable(nil) else { throw PhoneLinkRefusal(.needsMac, "Définissez d’abord le mot de passe de blocage sur le Mac.") }
        // What the engine says when it refuses goes to the phone, not on the Mac's page.
        let shown = blocking.error
        guard blocking.startSession(listIDs: lists, until: until, lock: lock, id: action.id) != nil else {
            let said = blocking.error
            blocking.error = shown
            throw PhoneLinkRefusal(.off, said ?? "Le Mac n’a pas pu démarrer ce blocage. Réessayez.")
        }
        return done(true)
    }
}

/// The rules « tant que je n’ai pas fait… » of « Blocage » (T-deblocage): the click that does the thing opens their lists. From
/// a phone nothing opens a list, whatever the lock (contract §6.4): that click is for the Mac. What only closes stays allowed.
extension BlockingController {
    /// Nil: no rule waits for this habit, a phone may tick, lighten or delete it.
    func phoneRefusal(habit id: UUID) -> PhoneLinkRefusal? {
        untilRules.first { rule in rule.things.contains { $0.kind == .habit && $0.id == id.uuidString } }.map {
            PhoneLinkRefusal(.needsMac, "\(untilNames($0)) attend cette habitude : faites-le sur le Mac.")
        }
    }
    /// Nil: no rule still waits for this measure in its period.
    func phoneRefusal(measure kind: BlockUntilThing.Kind) -> PhoneLinkRefusal? {
        guard let thing = untilWants().things.first(where: { $0.kind == kind }) else { return nil }
        return PhoneLinkRefusal(.needsMac, "\(untilRules.first { $0.things.contains(thing) }.map(untilNames) ?? "Une liste") attend ce temps : faites-le sur le Mac.")
    }
    /// The habits a rule waits for, each with the names of its lists: what `phoneRefusal(habit:)` refuses, said before the tap.
    var phoneWaits: [UUID: [String]] {
        untilRules.reduce(into: [:]) { waits, rule in
            let names = rule.listIDs.compactMap { list($0)?.name }
            for thing in rule.things where thing.kind == .habit {
                guard let id = UUID(uuidString: thing.id) else { continue }
                waits[id] = names.reduce(into: waits[id] ?? []) { if !$0.contains($1) { $0.append($1) } }
            }
        }
    }
    private func untilNames(_ rule: BlockUntilRule) -> String {
        let names = rule.listIDs.compactMap { list($0)?.name }
        return names.isEmpty ? "Une liste" : "« \(names.joined(separator: ", ")) »"
    }
}
#endif
