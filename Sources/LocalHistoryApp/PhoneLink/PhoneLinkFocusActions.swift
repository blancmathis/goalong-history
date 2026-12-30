#if os(macOS)
import Foundation

/// T-mobile D4: `focus.start`, `focus.pause`, `focus.resume`, `focus.extend`, `focus.stop`, `focus.outcome`, by the engines of
/// the Mac. No gesture opens a list (contract §6.4): what would, even a free block, is refused with `needsMac`.
extension PhoneLinkFocusPage {
    static let longestText = 140
    static let allowedMinutes = 5...240

    var actions: [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "focus.start", right: .app, keeps: nil) { [unowned self] in try start($0) },
         PhoneLinkActionType(name: "focus.pause", right: .app, keeps: nil) { [unowned self] in try pause($0) },
         PhoneLinkActionType(name: "focus.resume", right: .app, keeps: nil) { [unowned self] in try resume($0) },
         PhoneLinkActionType(name: "focus.extend", right: .app, keeps: nil) { [unowned self] in try extend($0) },
         PhoneLinkActionType(name: "focus.stop", right: .app, keeps: nil) { [unowned self] in try stop($0) },
         PhoneLinkActionType(name: "focus.outcome", right: .app, keeps: 2 * PhoneLinkActionType.day) { [unowned self] in try outcome($0) }]
    }

    /// The gestures `/v2/focus` and `/v2/now` offer for the running session (`phoneCan`); the others are for the Mac.
    static func gestures(_ controller: ConcentrationController, _ blocking: BlockingController?) -> [String] {
        guard let session = controller.currentSession else { return [] }
        let controls = FocusSessionControls.make(controller, blocking)
        var value: [String] = []
        if controls?.pause != nil, pauseRefusal(controls, session) == nil { value.append("pause") }
        if controls?.resting != nil { value.append("resume") }
        if controls?.canExtend == true { value.append("extend") }
        if stopRefusal(controller, blocking) == nil { value.append("stop") }
        return value
    }
    private static func pauseRefusal(_ controls: FocusSessionControls?, _ session: FocusSession) -> PhoneLinkRefusal? {
        let refusal = PhoneLinkRefusal(.needsMac, "Cette pause ouvre des listes : elle se prend sur le Mac.")
        switch controls?.pause {
        case .lists: return refusal
        case .rest: return session.blockListIds.isEmpty || session.blockDuringBreaks ? nil : refusal
        case nil: return PhoneLinkRefusal(.conflict, "Aucune pause n’est possible maintenant.")
        }
    }
    private static func stopRefusal(_ controller: ConcentrationController, _ blocking: BlockingController?) -> PhoneLinkRefusal? {
        if controller.hasLockedSessionBlock { return PhoneLinkRefusal(.locked, "Cette séance est verrouillée jusqu’à sa fin.") }
        if controller.surveillanceProtected { return PhoneLinkRefusal(.locked, "La surveillance de cette séance est protégée : arrêtez-la sur le Mac.") }
        guard controller.currentSession?.blockListIds.isEmpty != false else { return PhoneLinkRefusal(.needsMac, "Cette séance bloque des listes : elle s’arrête sur le Mac.") }
        // Stopped, it counts at once for a rule that waits for a session.
        return blocking?.phoneRefusal(measure: .focus)
    }

    private func controller() throws -> ConcentrationController {
        guard let value = environment.now.concentration() else { throw PhoneLinkRefusal(.off, "Concentration est éteint sur ce Mac.") }
        environment.blocking()?.refresh(enforceLast: false)
        value.refresh()
        return value
    }
    private func row(_ controller: ConcentrationController) -> [String: Any]? {
        Self.session(controller, blocking: environment.blocking(), now: environment.wallClock(), zone: environment.timeZone())
    }
    private func done(_ controller: ConcentrationController, _ id: UUID, applied: Bool) -> PhoneLinkActionResult {
        PhoneLinkActionResult(applied: applied, rev: row(controller)?["rev"] as? String, result: ["sessionId": id.uuidString], pages: [name, "home", "calendar"])
    }
    private func changed(_ controller: ConcentrationController, _ message: String = "La séance a changé sur le Mac.") -> PhoneLinkRefusal {
        PhoneLinkRefusal(.conflict, message, extra: ["current": PhoneLinkJSON.orNull(row(controller))])
    }
    /// The session the phone showed is the one that runs. Nil: it is over.
    private func running(_ action: PhoneLinkAction, _ controller: ConcentrationController) throws -> FocusSession? {
        let id = try action.uuid("sessionId")
        _ = try action.requiredBase()
        guard let session = controller.currentSession, session.id == id else {
            if controller.isOver(id) { return nil }
            guard controller.currentSession == nil else { throw changed(controller) }
            throw PhoneLinkRefusal(.notFound, "Cette séance n’existe plus sur le Mac.")
        }
        return session
    }
    private func check(_ action: PhoneLinkAction, _ controller: ConcentrationController) throws {
        guard try action.requiredBase() == row(controller)?["rev"] as? String else { throw changed(controller) }
    }
    private func said(_ controller: ConcentrationController, _ sentence: String?) throws {
        if let sentence { throw changed(controller, sentence) }
    }

    /// `{slotId}`, as the Mac starts a slot: no list, no lock. Or `{intent, minutes, listIds?, acceptLock?}`, `minutes` null =
    /// without an end. The session takes the gesture's id.
    private func start(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let args = action.args, controller = try controller()
        if let session = controller.currentSession {
            if session.id == action.id { return done(controller, action.id, applied: false) }
            throw changed(controller, "Une séance tourne déjà sur le Mac.")
        }
        if controller.isOver(action.id) { return done(controller, action.id, applied: false) }
        if args["slotId"] != nil {
            let slot = try action.uuid("slotId")
            guard Self.planned(controller.plan).contains(where: { $0["slotId"] as? String == slot.uuidString }) else { throw PhoneLinkRefusal(.notFound, "Ce créneau n’attend plus sur le Mac.") }
            do { try controller.startAgendaSlot(slot, timed: environment.settings.newInterface(), session: action.id) }
            catch FocusFailure.invalidArgument { throw PhoneLinkRefusal(.conflict, "Ce créneau ne peut pas démarrer maintenant.", extra: ["current": NSNull()]) }
            catch { throw PhoneLinkRefusal.of(error) }
            return done(controller, action.id, applied: true)
        }
        guard let intent = try action.words("intent", maximum: Self.longestText), !intent.isEmpty else { throw PhoneLinkRefusal(.badRequest, "intent : 1 à \(Self.longestText) caractères.") }
        guard let raw = args["minutes"] else { throw PhoneLinkRefusal(.badRequest, "minutes : de 5 à 240, ou null.") }
        let minutes = raw is NSNull ? nil : PhoneLinkJSON.double(raw).flatMap { Int(exactly: $0) }
        guard raw is NSNull || minutes.map(Self.allowedMinutes.contains) == true else { throw PhoneLinkRefusal(.badRequest, "minutes : de 5 à 240, ou null.") }
        let lists = try Self.lists(args["listIds"] ?? [Any](), environment.blocking()), accepts = args["acceptLock"].map(PhoneLinkJSON.bool) ?? false
        guard let accepts else { throw PhoneLinkRefusal(.badRequest, "acceptLock doit valoir true ou false.") }
        if accepts, lists.isEmpty || minutes == nil { throw PhoneLinkRefusal(.badRequest, "Une séance verrouillée a des listes et une fin.") }
        if environment.settings.composer().lock, !lists.isEmpty, minutes != nil, !accepts {
            throw PhoneLinkRefusal(.needsMac, "Sur ce Mac, la séance se verrouille jusqu’à sa fin : acceptez-le d’abord.", extra: ["willLock": true])
        }
        do {
            try controller.startSession(intent: intent, mode: FocusMode(minutes: minutes), blockListIds: lists, lock: accepts, ambiance: SoundsWithSessions.isOn, id: action.id)
        } catch { throw PhoneLinkRefusal.of(error) }
        return done(controller, action.id, applied: true)
    }

    /// Lists that hold something, as the page shows them (`startable`).
    static func lists(_ raw: Any, _ blocking: BlockingController?) throws -> [UUID] {
        guard let list = raw as? [Any], list.count <= 200 else { throw PhoneLinkRefusal(.badRequest, "listIds : une liste d’uuid.") }
        let ids = list.compactMap(PhoneLinkJSON.uuid)
        guard ids.count == list.count, Set(ids).count == ids.count else { throw PhoneLinkRefusal(.badRequest, "listIds : une liste d’uuid.") }
        guard !ids.isEmpty else { return [] }
        guard let blocking else { throw PhoneLinkRefusal(.off, "Blocage est éteint sur ce Mac.") }
        guard ids.allSatisfy({ blocking.list($0)?.isEmpty == false }) else { throw PhoneLinkRefusal(.notFound, "Une de ces listes n’existe plus sur le Mac.") }
        return ids
    }

    private func pause(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let controller = try controller()
        guard let session = try running(action, controller) else { throw changed(controller, "Cette séance est finie.") }
        let controls = FocusSessionControls.make(controller, environment.blocking())
        if controls?.resting != nil { return done(controller, session.id, applied: false) }
        try check(action, controller)
        if let refusal = Self.pauseRefusal(controls, session) { throw refusal.code == .conflict ? changed(controller, refusal.message) : refusal }
        try said(controller, FocusSessionControls.takePause(controller, environment.blocking()))
        return done(controller, session.id, applied: true)
    }
    private func resume(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let controller = try controller()
        guard let session = try running(action, controller) else { throw changed(controller, "Cette séance est finie.") }
        guard FocusSessionControls.make(controller, environment.blocking())?.resting != nil else { return done(controller, session.id, applied: false) }
        try check(action, controller)
        try said(controller, FocusSessionControls.resume(controller, environment.blocking()))
        return done(controller, session.id, applied: true)
    }
    /// 15 minutes more, and its blocks with it.
    private func extend(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let controller = try controller()
        guard let session = try running(action, controller) else { throw changed(controller, "Cette séance est finie.") }
        try check(action, controller)
        guard controller.canExtend() else { throw changed(controller, "Cette séance ne peut pas durer plus.") }
        try said(controller, FocusSessionControls.extend(controller))
        return done(controller, session.id, applied: true)
    }

    private static func outcome(_ action: PhoneLinkAction) throws -> FocusSession.Outcome? {
        guard let raw = action.args["outcome"], !(raw is NSNull) else { return nil }
        guard let value = (raw as? String).flatMap(FocusSession.Outcome.init(rawValue:)) else { throw PhoneLinkRefusal(.badRequest, "outcome : done, partly ou not-done.") }
        return value
    }
    private func stop(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let controller = try controller(), outcome = try Self.outcome(action), note = try action.words("note", maximum: Self.longestText)
        guard let session = try running(action, controller) else { return done(controller, try action.uuid("sessionId"), applied: false) }
        if let refusal = Self.stopRefusal(controller, environment.blocking()) { throw refusal }
        try check(action, controller)
        if outcome == .done {
            if session.planItemId != nil { try controller.phoneMayFinish(at: environment.wallClock()) }
            // A session said « finie » gives time back to these lists.
            guard environment.blocking()?.lists.contains(where: { $0.earn != nil && $0.quotaMinutesPerDay != nil }) != true else {
                throw PhoneLinkRefusal(.needsMac, "Une séance finie rend du temps à une liste limitée : dites « fait » sur le Mac, ou arrêtez-la sans réponse.")
            }
        }
        do { try controller.stopSession(outcome: outcome, note: note.flatMap { $0.isEmpty ? nil : $0 }) } catch { throw PhoneLinkRefusal.of(error) }
        return done(controller, session.id, applied: true)
    }

    /// `{sessionId, outcome, note?}`: « C’est fait ? » of a session that is over. A note left out is kept.
    private func outcome(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let id = try action.uuid("sessionId"), note = try action.words("note", maximum: Self.longestText), controller = try controller()
        guard let wanted = try Self.outcome(action) else { throw PhoneLinkRefusal(.badRequest, "outcome : done, partly ou not-done.") }
        let session: FocusSession
        do { session = try controller.endedSession(id) } catch {
            if controller.currentSession?.id == id { throw changed(controller, "Cette séance tourne encore.") }
            throw PhoneLinkRefusal.of(error)
        }
        let words = note.map { $0.isEmpty ? nil : $0 } ?? session.note
        if session.outcome == wanted, session.note == words { return done(controller, id, applied: false) }
        guard session.outcome == nil || session.outcome == wanted else {
            throw PhoneLinkRefusal(.conflict, "Cette séance a déjà sa réponse sur le Mac.", extra: ["current": ["sessionId": id.uuidString, "outcome": PhoneLinkJSON.orNull(session.outcome?.rawValue)]])
        }
        if wanted == .done, session.planItemId != nil { try controller.phoneMayFinish(at: environment.wallClock()) }
        do { try controller.recordOutcome(sessionID: id, outcome: wanted, note: words) } catch { throw PhoneLinkRefusal.of(error) }
        return done(controller, id, applied: true)
    }
}

extension ConcentrationController {
    func isOver(_ id: UUID) -> Bool { (try? endedSession(id)) != nil }
}
#endif
