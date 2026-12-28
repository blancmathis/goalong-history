#if os(macOS)
import Foundation

/// T-mobile D4: `block.start`. It only blocks more: nothing here stops, pauses or shortens (the v1 does, with its password).
extension PhoneLinkBlockingPage {
    static let longest: TimeInterval = 12 * 3_600

    var actions: [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "block.start", right: .app, keeps: nil) { [unowned self] in try start($0) }]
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
#endif
