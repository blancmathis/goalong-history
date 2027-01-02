#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The link of a rule's sheet that stops what runs now. « Règle active » is the switch that turns the rule off for good.
enum BlockRuleSheetStop: Equatable {
    /// This time only. `asks`: a password or a text comes first.
    case thisTime(asks: Bool)
    /// A screen rule in progress behind a password: the password ends it and turns the rule off (Mathis, 2026-11-21).
    case screenPassword

    var title: String {
        switch self {
        case .thisTime(let asks): return asks ? "Désactiver pour cette fois…" : "Désactiver pour cette fois"
        case .screenPassword: return "Désactiver avec le mot de passe…"
        }
    }
    var isThisTimeOnly: Bool { self != .screenPassword }

    /// Nil: nothing to stop now, or not from here. Who may stop is decided by `BlockRuleSwitch`, unchanged.
    static func of(_ rule: BlockRule, canVerifyPassword: Bool) -> Self? {
        guard case .on(let stop) = BlockRuleSwitch.of(rule, canVerifyPassword: canVerifyPassword) else { return nil }
        guard rule.isRedOnly else { return .thisTime(asks: stop != .free) }
        guard let red = rule.red, case .running = red.state else { return nil }
        return stop == .free ? .thisTime(asks: false) : .screenPassword
    }

    /// The range stays on and comes back at its next hours. The engine checks its lock again: a protected one refuses.
    @MainActor static func stopRed(_ rule: BlockRule, braise: BraiseController?) -> String? {
        guard rule.lock == .free, let red = rule.red else { return "Cette règle ne s’arrête pas ici." }
        guard let braise else { return "L’écran rouge n’est pas disponible sur ce Mac pour l’instant." }
        return RedScreenPasswordSheet.stopWords(braise.stopRange(red.rangeID, password: ""))
    }
}
#endif
