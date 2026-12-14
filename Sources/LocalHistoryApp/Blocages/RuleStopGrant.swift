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
        case .typing: return "Cette règle est protégée. Pour réduire sa protection, recopiez le texte demandé."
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

    /// The name shown for a profile in the stop alert (T-060 L2).
    static var profileName: @MainActor (UUID) -> String? = { BlockingRuntime.shared.controller?.passwordProfileName($0) }

    /// Asks the blocking password to end a running « Mot de passe » range first (Mathis, 2026-11-21). Nil = cancelled.
    /// `key`: the range's password profile (T-060 L2; nil = the blocking password), named in the alert.
    static func askPassword(action: String, key: UUID? = nil) -> String? {
        if NSClassFromString("XCTestCase") != nil { return nil }
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = action
        alert.informativeText = "Une plage « \(BlockLock.password.title) » de cette règle est en cours. Entrez \(passwordWords(key)) pour l’arrêter, puis la règle change."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        alert.accessoryView = BlockingPasswordHelp.accessory(field)
        alert.addButton(withTitle: "Continuer")
        alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        alert.layout()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    /// Asks the stop of `lock` in a modal alert and passes it. True = the grant covers `lock`.
    static func confirm(_ lock: BlockLock, keys: Set<UUID?> = [nil], action: String = "Affaiblir la règle",
                        grant suppliedGrant: RuleStopGrant? = nil) -> Bool {
        let grant = suppliedGrant ?? .shared
        if grant.covers(lock, keys: keys) { return true }
        // T-060 L2: one password step per profile the change needs, global first.
        if lock == .password, keys != [nil], !keys.isEmpty {
            if NSClassFromString("XCTestCase") != nil { return false }
            let ordered = keys.sorted { ($0?.uuidString ?? "") < ($1?.uuidString ?? "") }
            for key in ordered where !grant.covers(.password, keys: [key]) {
                guard confirmPassword(key: key, action: action, grant: grant) else { return false }
            }
            return grant.covers(lock, keys: keys)
        }
        // Tests never show a modal alert (nor take focus): no proof = refused.
        if NSClassFromString("XCTestCase") != nil { return false }
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = action
        var field: NSTextField?
        var text = ""
        switch lock {
        case .free: return true
        case .locked:
            alert.informativeText = lockedText
            alert.addButton(withTitle: "Fermer")
            alert.runModal()
            return false
        case .typing:
            text = grant.newChallenge()
            alert.informativeText = "Pour réduire la protection de cette règle, recopiez le texte suivant.\n\n\(text)"
            field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        case .password:
            alert.informativeText = "Cette règle est « \(BlockLock.password.title) ». Entrez le mot de passe de blocage pour l’affaiblir."
            field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        }
        // « Mot de passe »: « Verr. Maj activé » under the field while Caps Lock is on.
        if lock == .password, let field { alert.accessoryView = BlockingPasswordHelp.accessory(field) } else { alert.accessoryView = field }
        alert.addButton(withTitle: "Continuer")
        // NSAlert gives Esc only to a button titled « Cancel »: set it (T-063).
        alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        // T-063: the field takes the keys at once; Enter = « Continuer », Esc = « Annuler ».
        alert.window.initialFirstResponder = field
        alert.layout()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        let typed = field?.stringValue ?? ""
        let proof: BlockRuleStopProof = lock == .typing ? .typed(typed, challenge: text) : .password(typed)
        if let reason = grant.pass(lock, proof: proof) {
            let failure = NSAlert(); failure.messageText = action; failure.informativeText = reason
            failure.runModal()
            return false
        }
        return true
    }

    /// One password of a « Mot de passe » need (T-060 L2). True = passed.
    private static func confirmPassword(key: UUID?, action: String, grant: RuleStopGrant) -> Bool {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = action
        alert.informativeText = "Cette règle est « \(BlockLock.password.title) ». Entrez \(passwordWords(key)) pour l’affaiblir."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        alert.accessoryView = BlockingPasswordHelp.accessory(field)
        alert.addButton(withTitle: "Continuer")
        alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        alert.layout()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        if let reason = grant.pass(.password, proof: .password(field.stringValue), key: key) {
            let failure = NSAlert(); failure.messageText = action; failure.informativeText = reason
            failure.runModal()
            return false
        }
        return true
    }

    /// « le mot de passe de blocage » or « le mot de passe « Travail » ».
    static func passwordWords(_ key: UUID?) -> String {
        guard let key else { return "le mot de passe de blocage" }
        return profileName(key).map { "le mot de passe « \($0) »" } ?? "le mot de passe de cette règle"
    }
}
#endif
