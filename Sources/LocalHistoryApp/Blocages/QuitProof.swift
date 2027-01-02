#if os(macOS)
import Foundation
import LocalHistoryCore

/// « Quitter » with password blocks: one window for every password the quit needs (the running blocks', then the rules'),
/// checked in it. A wrong password stays there for another try; it used to open a second alert and drop the quit.
@MainActor enum QuitProof {
    enum Answer: Equatable {
        /// Cancelled, or left alone: Goalong stays.
        case kept
        /// The passwords proved.
        case quit(Set<UUID?>)
        /// The member chose « Arrêter le blocage »: Goalong stays open.
        case ended
    }

    static let title = "Mot de passe de blocage exigé"
    static let installTitle = "Une installation demande de quitter Goalong"

    static func words(keys: [UUID?], forInstall: Bool) -> String {
        (forInstall ? "Goalong se rouvre à la fin de l’installation. " : "") + "Quitter Goalong suspend le blocage jusqu’au prochain lancement. "
            + (keys.count > 1 ? tu("Entrez les mots de passe pour continuer.") : tu("Entrez \(RuleStopGrant.passwordWords(keys.first ?? nil)) pour continuer."))
    }

    /// `ruleKeys`: the passwords of the protected rules that do not run now (asked in the same window).
    static func ask(blocking: BlockingController, braise: BraiseController?, ruleKeys: Set<UUID?> = [], rules: [String] = [], forInstall: Bool = false,
                    grant: RuleStopGrant = .shared) -> Answer {
        // An earlier answer that did not end in a quit is worth nothing now.
        blocking.revokeQuitAuthorization()
        let running = blocking.quitPasswordKeysMissing
        let others = ruleKeys.subtracting(blocking.quitPasswordKeys).sorted { ($0?.uuidString ?? "") < ($1?.uuidString ?? "") }
        let keys = running + others
        guard !keys.isEmpty else { return .quit(Set(blocking.quitPasswordKeys)) }
        // Mathis (2026-11-21): the password ends a block « Mot de passe », not only this quit.
        let other = !running.isEmpty && PasswordDisengagement.hasSomething(blocking: blocking, braise: braise)
            ? ProofWindow.Other(title: "Arrêter le blocage", keys: running) : nil
        var ended = false
        let passed = ProofWindow.ask(title: forInstall ? installTitle : title, words: words(keys: keys, forInstall: forInstall) + RuleStopGrant.namesText(rules), proof: .passwords(keys),
                                     confirm: "Quitter", other: other) { answer in
            if answer.other {
                let refusal = end(running, answer.passwords, blocking: blocking, braise: braise)
                ended = refusal == nil
                return refusal
            }
            for key in running {
                if let refusal = BlockRuleSwitchAction.passwordWords(blocking.authorizeQuit(password: answer.passwords[key] ?? "", profile: key)) { return refusal }
            }
            for key in others {
                if let refusal = grant.pass(.password, proof: .password(answer.passwords[key] ?? ""), key: key) { return refusal }
            }
            return nil
        }
        if ended { return .ended }
        // Half of the proofs is no proof: none of them stays valid after « Annuler ».
        defer { if !others.isEmpty { grant.revoke() } }
        guard passed else { blocking.revokeQuitAuthorization(); return .kept }
        return .quit(Set(blocking.quitPasswordKeys).union(others))
    }

    /// Every block of these passwords, all checked before the first one ends.
    private static func end(_ keys: [UUID?], _ passwords: [UUID?: String], blocking: BlockingController, braise: BraiseController?) -> String? {
        if keys.count > 1 {
            for key in keys {
                let result = key.map { blocking.verifyProfilePassword(passwords[key] ?? "", profile: $0) } ?? blocking.verifyRedScreenPassword(passwords[key] ?? "")
                if let refusal = BlockRuleSwitchAction.passwordWords(result) { return refusal }
            }
        }
        for key in keys {
            if let refusal = PasswordDisengagement.end(password: passwords[key] ?? "", key: key, blocking: blocking, braise: braise) { return refusal }
        }
        return nil
    }
}
#endif
