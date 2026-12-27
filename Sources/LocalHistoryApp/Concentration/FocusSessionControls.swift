#if os(macOS)
import Foundation

/// What the running session allows now besides its stop (T-portage D2): one pause, « Continuer », « + 15 min ». Accueil and
/// the menu bar show the same. It adds no rule: a pause is the one the blocked lists already allow (their budget, their
/// password, their wait), or the rest of a Pomodoro.
struct FocusSessionControls: Equatable {
    enum Pause: Equatable {
        /// A pause of the lists this session blocks. `asks`: a text or a password first, in Blocage.
        case lists(UUID, minutes: Int, asks: Bool)
        /// The rest of the Pomodoro, now.
        case rest
    }
    enum Resting: Equatable {
        case lists(UUID, until: Date)
        case rest(until: Date?)
        var until: Date? {
            switch self {
            case .lists(_, let until): return until
            case .rest(let until): return until
            }
        }
    }
    var pause: Pause?
    var resting: Resting?
    var canExtend = false
    /// Set when the pause opens only some of the lists the session blocks.
    var listName: String?
    /// « Pauses : 2 restantes »: the engine's own words.
    var budget: String?
    var session: UUID?
    /// T-portage E1: the pause (offered, or in progress) stops the timer. `endsAt`: the end of the session, only then.
    var stopsTimer = false
    var endsAt: Date?

    /// Under the buttons, while the lists rest.
    var restingText: String? {
        guard case .lists? = resting else { return nil }
        return stopsTimer ? FocusPauseText.end(endsAt).map { $0 + "." } ?? "Le minuteur est arrêté." : "La séance continue."
    }

    var pauseTitle: String { if case .lists(_, _, asks: true)? = pause { return "Pause…" }; return "Pause" }
    /// What the click does, for the tooltip and VoiceOver.
    var pauseHelp: String {
        switch pause {
        case .lists(_, let minutes, let asks):
            let what = "Pause de \(BlockingFormat.duration(minutes: minutes))" + (listName.map { " : « \($0) » seulement" } ?? "") + ". " + FocusPauseText.effect(stopsTimer: stopsTimer, hasEnd: endsAt != nil)
            return asks ? what + " Blocage demande d’abord ta preuve." : what
        case .rest: return "Passer au repos maintenant"
        case nil: return ""
        }
    }

    @MainActor static func make(_ controller: ConcentrationController?, _ blocking: BlockingController?) -> FocusSessionControls? {
        guard let controller, let session = controller.currentSession, let phase = controller.phase, phase.kind != .ended else { return nil }
        var value = FocusSessionControls(canExtend: controller.canExtend(), session: session.id)
        if !phase.isWork {
            value.resting = .rest(until: phase.endsAt)
            value.canExtend = false
            return value
        }
        let sessionEnd = FocusPhases.plannedEnd(session) ?? phase.endsAt
        if let blocking, let owned = controller.ownedPhaseBlockID, let block = blocking.activeBlocks.first(where: { $0.id == owned }) {
            let now = blocking.now
            if let (list, end) = block.listIDs.compactMap({ id in block.breakEnds[id].map { (id, $0) } }).filter({ $0.1 > now }).min(by: { $0.1 < $1.1 }) {
                value.resting = .lists(list, until: blocking.wallFrame(end))
                value.budget = blocking.pauseBudget(listID: list)
                value.stopsTimer = controller.timerFrozenUntil != nil
                if value.stopsTimer { value.endsAt = sessionEnd }
                return value
            }
            // The pause of another rule stopped the timer: « Continuer » ends it too.
            if let until = controller.timerFrozenUntil, let pause = session.timerPauses?.last(where: { $0.end >= until }) {
                value.resting = .lists(pause.listID, until: until); value.stopsTimer = true; value.endsAt = sessionEnd
                value.budget = blocking.pauseBudget(listID: pause.listID)
                return value
            }
            for list in block.listIDs {
                guard let policy = block.pauses[list], let minutes = blocking.pauseMinutes(listID: list) else { continue }
                let extra = blocking.offersExtraBreak(listID: list)
                guard minutes > 0 || extra else { continue }
                let asks: Bool
                switch policy.gate { case .typing, .password: asks = true; default: asks = extra }
                value.pause = .lists(list, minutes: extra ? policy.extraMinutes : minutes, asks: asks)
                value.budget = blocking.pauseBudget(listID: list)
                if block.listIDs.contains(where: { block.pauses[$0]?.id != policy.id }) { value.listName = blocking.list(list)?.name }
                value.stopsTimer = blocking.pauseStopsTimer(listID: list)
                if value.stopsTimer { value.endsAt = sessionEnd }
                return value
            }
        }
        // The last cycle has no rest: leaving it would end the session.
        if session.mode.kind == .pomodoro, !controller.hasLockedSessionBlock, session.mode.cycles.map({ phase.cycle < $0 }) ?? true { value.pause = .rest }
        return value
    }

    // MARK: Actions

    /// The sentence to show. Nil: the new state says it.
    @MainActor static func takePause(_ controller: ConcentrationController, _ blocking: BlockingController?) -> String? {
        switch make(controller, blocking)?.pause {
        case .lists(let list, _, asks: true): blocking?.breakFromVeil(listID: list); return nil
        case .lists(let list, _, asks: false):
            switch blocking?.takeBreak(listID: list) {
            case .ok?, nil: return nil
            case .refused(let reason)?: return tu(reason)
            case .wrong?, .wait?: return "La pause n’a pas pu être prise."
            }
        case .rest: return attempt { try controller.skipPhase() }
        case nil: return "Aucune pause n’est possible maintenant."
        }
    }
    @MainActor static func resume(_ controller: ConcentrationController, _ blocking: BlockingController?) -> String? {
        switch make(controller, blocking)?.resting {
        case .lists(let list, _): blocking?.endBreak(listID: list); return nil
        case .rest: return attempt { try controller.skipPhase() }
        case nil: return nil
        }
    }
    @MainActor static func extend(_ controller: ConcentrationController) -> String? { attempt { try controller.extendSession() } }

    @MainActor private static func attempt(_ work: () throws -> Void) -> String? {
        do { try work(); return nil } catch { return FocusUIError.message(error) }
    }
}

/// The answer to the last click on these buttons. It goes with its session, or after ten minutes.
struct FocusSessionAnswer: Equatable {
    var text: String
    var session: UUID?
    var at: Date
    func holds(session id: UUID?, now: Date) -> Bool { session == id && now >= at && now.throttleElapsed(since: at) < 600 }
}
#endif
