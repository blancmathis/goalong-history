#if os(macOS)
import AppKit
import Foundation
import LocalHistoryCore

/// P3 (T-059): a rule whose stop is stronger than « Libre » is protected at all times, running or not. Weakening it
/// (weaker stop, fewer lists or hours, more pauses, red screen or brightness weaker, off, deleted) goes through its stop.
/// The member passes the stop here once; each engine (lists, red screen, surveillance) reads this grant before a write
/// that weakens and refuses without it. Hardening never asks. A grant covers one change: its caller revokes it, and it
/// ends alone after `lifetime` seconds of uptime (a clock set back does not extend it). « Verrouillé » is never granted.
@MainActor final class RuleStopGrant {
    static let shared = RuleStopGrant()

    static let lockedText = "Cette règle est « Verrouillé » : elle peut seulement devenir plus stricte. La désactiver, la supprimer ou l’affaiblir est refusé."
    static let keptText = "La règle protégée reste inchangée."
    static let wrongText = "Texte différent. La règle protégée reste inchangée."

    /// The engines' refusal when the stop was not passed.
    static func needText(_ lock: BlockLock) -> String {
        switch lock {
        case .free: return keptText
        case .typing: return "Cette règle est protégée (« \(BlockLock.typing.title) ») : l’affaiblir demande de recopier son texte."
        case .password: return "Cette règle est protégée (« \(BlockLock.password.title) ») : l’affaiblir demande le mot de passe de blocage."
        case .locked: return lockedText
        }
    }

    var lifetime: TimeInterval = 60
    private let uptime: () -> TimeInterval
    private let verifyPassword: @MainActor (String) -> BlockingPasswordResult
    /// T-060 L2: a password profile's check (`BlockingController.verifyPassword(_:profile:)`).
    private let verifyProfile: @MainActor (String, UUID) -> BlockingPasswordResult
    private var granted: (lock: BlockLock, until: TimeInterval)?
    /// T-060 L2: the passwords passed under this grant (nil = the global password). A « Mot de passe » need covers
    /// only the passwords it names.
    private var grantedKeys: Set<UUID?> = []
    /// The text the member must retype for « Difficile », issued here so a caller cannot choose it.
    private(set) var challenge: String?

    init(uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         verifyPassword: @escaping @MainActor (String) -> BlockingPasswordResult = {
             BlockingRuntime.shared.controller?.verifyRedScreenPassword($0)
                 ?? .refused(reason: "Les blocages sont arrêtés : aucun mot de passe n’est disponible.")
         },
         verifyProfile: @escaping @MainActor (String, UUID) -> BlockingPasswordResult = { password, key in
             BlockingRuntime.shared.controller?.verifyProfilePassword(password, profile: key)
                 ?? .refused(reason: "Les blocages sont arrêtés : aucun mot de passe n’est disponible.")
         }) {
        self.uptime = uptime; self.verifyPassword = verifyPassword; self.verifyProfile = verifyProfile
    }

    func newChallenge() -> String {
        let text = BlockingController.newTypingChallenge()
        challenge = text
        return text
    }

    /// True when a change that needs `lock` may be written now. `keys`: the passwords a « Mot de passe » need names
    /// (T-060 L2; nil = the global password, the only one without profiles).
    func covers(_ lock: BlockLock, keys: Set<UUID?> = [nil]) -> Bool {
        if lock == .free { return true }
        guard lock != .locked, let granted, uptime() < granted.until else { return false }
        guard granted.lock.strength >= lock.strength else { return false }
        return lock != .password || (keys.isEmpty ? [nil] : keys).isSubset(of: grantedKeys)
    }

    /// Checks the proof of `lock`. Nil = passed: the grant covers `lock` until `revoke()` or `lifetime`.
    /// `verify` replaces the blocking password check (the page's own controller).
    func pass(_ lock: BlockLock, proof: BlockRuleStopProof,
              verify: (@MainActor (String) -> BlockingPasswordResult)? = nil, key: UUID? = nil) -> String? {
        switch (lock, proof) {
        case (.free, _): return nil
        case (.locked, _): return Self.lockedText
        case (.typing, .typed(let typed, let shown)):
            guard let challenge, shown == challenge, typed == challenge else { return Self.wrongText }
        case (.password, .password(let password)):
            let answer = key.map { verifyProfile(password, $0) } ?? (verify ?? verifyPassword)(password)
            if answer != .ok { return RedScreenPasswordSheet.text(answer) }
        default: return Self.needText(lock)
        }
        challenge = nil
        if granted.map({ uptime() >= $0.until }) ?? true { granted = nil; grantedKeys = [] }
        if lock == .password { grantedKeys.insert(key) }
        let strongest = granted.map { $0.lock.strength >= lock.strength ? $0.lock : lock } ?? lock
        granted = (strongest, uptime() + lifetime)
        return nil
    }

    func revoke() { granted = nil; grantedKeys = []; challenge = nil }

    /// The name shown for a profile in the stop window (T-060 L2).
    static var profileName: @MainActor (UUID) -> String? = { BlockingRuntime.shared.controller?.passwordProfileName($0) }

    /// Asks the blocking password to end a running « Mot de passe » range first (Mathis, 2026-11-21). Nil = cancelled.
    /// `key`: the range's password profile (T-060 L2; nil = the blocking password), named over the field.
    /// Checked in the window: a wrong one stays there for another try, and `grant` then covers this key.
    static func askPassword(action: String, key: UUID? = nil, grant: RuleStopGrant = .shared) -> String? {
        var given: String?
        let words = tu("Une plage « \(BlockLock.password.title) » de cette règle est en cours. Entrez son mot de passe pour l’arrêter, puis la règle change.")
        guard ProofWindow.ask(title: action, words: words, proof: .passwords([key]), check: {
            let typed = $0.passwords[key] ?? ""
            if let refusal = grant.pass(.password, proof: .password(typed), key: key) { return refusal }
            given = typed; return nil
        }) else { return nil }
        return given
    }

    /// Asks the stop of `lock` in its window and passes it. True = the grant covers `lock`. A refusal shows in the window,
    /// where the member tries again. T-060 L2: one field per password the change needs, the blocking password first.
    static func confirm(_ lock: BlockLock, keys: Set<UUID?> = [nil], action: String = "Affaiblir la règle", rules: [String] = [],
                        grant: RuleStopGrant = .shared) -> Bool {
        if grant.covers(lock, keys: keys) { return true }
        let named = namesText(rules)
        switch lock {
        case .free: return true
        case .locked: return ProofWindow.ask(title: action, words: tu(lockedText) + named, proof: .none)
        case .typing:
            let text = grant.newChallenge()
            return ProofWindow.ask(title: action, words: "Une règle est protégée (« \(lock.title) »)." + named, proof: .text(text)) {
                grant.pass(.typing, proof: .typed($0.typed, challenge: text))
            }
        case .password:
            let missing = (keys.isEmpty ? [nil] : keys).filter { !grant.covers(.password, keys: [$0]) }
                .sorted { ($0?.uuidString ?? "") < ($1?.uuidString ?? "") }
            let words = missing.count > 1 ? tu("Des règles sont protégées (« \(lock.title) »). Entrez leurs mots de passe pour continuer.")
                : tu("Une règle est protégée (« \(lock.title) »). Entrez son mot de passe pour continuer.")
            return ProofWindow.ask(title: action, words: words + named, proof: .passwords(missing)) { answer in
                for key in missing where !grant.covers(.password, keys: [key]) {
                    if let refusal = grant.pass(.password, proof: .password(answer.passwords[key] ?? ""), key: key) { return refusal }
                }
                return nil
            } && grant.covers(lock, keys: keys)
        }
    }

    /// Which rules ask, two at most. Empty when none has a name.
    static func namesText(_ rules: [String]) -> String {
        guard !rules.isEmpty else { return "" }
        let more = rules.count - 2
        return "\n" + (rules.count == 1 ? "Règle : " : "Règles : ") + rules.prefix(2).joined(separator: " ; ") + (more > 0 ? " ; et \(more) de plus." : ".")
    }

    /// « le mot de passe de blocage » or « le mot de passe « Travail » ».
    static func passwordWords(_ key: UUID?) -> String {
        guard let key else { return "le mot de passe de blocage" }
        return profileName(key).map { "le mot de passe « \($0) »" } ?? "le mot de passe de cette règle"
    }
}
#endif
