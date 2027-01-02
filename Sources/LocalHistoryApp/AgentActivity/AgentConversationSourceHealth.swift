#if os(macOS)
import Foundation
import LocalHistoryCore
import AgentActivity

/// Errors *inside* a readable transcript are not source failures. Index/read
/// failures, bounded analysis work and inventory limits have distinct remedies.
enum AgentConversationSourceHealth: Equatable {
    case ready
    case invalidIndex
    case readFailures(Int)
    case analysisPending
    case capacityLimited(Int)
    /// Their file left this Mac (archived or deleted by its app): a fact, nothing to repair.
    case gone(Int)

    /// The sentence of a source that is no longer there, without its path.
    private static let goneText = AgentSourceReadError.missing("").localizedDescription.trimmingCharacters(in: .whitespaces)
    static func isGone(_ failure: String) -> Bool { failure.contains(goneText) }
    /// What could really not be read.
    static func problems(_ failures: [String]) -> [String] { failures.filter { !isGone($0) } }

    init(indexIsValid: Bool, scan: AgentScanResult) {
        let problems = Self.problems(scan.failures)
        if !indexIsValid { self = .invalidIndex }
        else if !problems.isEmpty { self = .readFailures(problems.count) }
        else if scan.analysisIncomplete { self = .analysisPending }
        else if scan.capacityLimitedFolderCount > 0 { self = .capacityLimited(scan.capacityLimitedFolderCount) }
        else if !scan.failures.isEmpty { self = .gone(scan.failures.count) }
        else { self = .ready }
    }

    var hasReadFailure: Bool {
        switch self {
        case .invalidIndex, .readFailures: return true
        case .ready, .analysisPending, .capacityLimited, .gone: return false
        }
    }

    var title: String {
        switch self {
        case .ready: return "Sources d’origine disponibles"
        case .invalidIndex: return "L’index des conversations est illisible"
        case .readFailures: return "Certaines sources de conversations sont illisibles"
        case .analysisPending: return "Analyse des conversations en cours"
        case .capacityLimited: return "Les conversations récentes sont affichées en priorité"
        case .gone(let count): return "\(FrenchCount.count(count, "conversation n’est", "conversations ne sont")) plus sur ce Mac"
        }
    }

    var message: String { message(hasReadableConversations: true) }

    /// UI-15C (6): « restent disponibles » only when the page still lists conversations.
    func message(hasReadableConversations: Bool) -> String {
        switch self {
        case .ready: return "Les messages d’erreur contenus dans une conversation ne signifient pas que la source est inaccessible."
        case .invalidIndex:
            return "Réessayez pour vérifier l’index local, ou vérifiez vos dossiers autorisés. Les conversations d’origine n’ont pas été modifiées."
        case .readFailures(let count):
            let kept = hasReadableConversations ? " Les conversations lisibles restent disponibles." : ""
            return "\(FrenchCount.count(count, "problème", "problèmes")) de lecture.\(kept) Réessayez, ou vérifiez les dossiers concernés et leurs accès."
        case .analysisPending:
            return "Les sources sont analysées par lots. Les conversations disponibles restent visibles ; gardez cette fenêtre active pour continuer, ou relancez l’analyse."
        case .capacityLimited(let count):
            return "\(FrenchCount.count(count, "dossier dépasse", "dossiers dépassent")) la limite de l’index local. Les conversations récentes restent disponibles. Réduisez le périmètre : réessayer ne lève pas cette limite."
        case .gone(let count): return "\(FrenchCount.word(count, "Son app l’a archivée ou supprimée", "Leur app les a archivées ou supprimées")). Rien à faire."
        }
    }

    var actionTitle: String? {
        switch self {
        case .invalidIndex, .readFailures: return "Réessayer"
        case .analysisPending: return "Reprendre l’analyse"
        case .ready, .capacityLimited, .gone: return nil
        }
    }

    var symbol: String {
        switch self {
        case .invalidIndex, .readFailures: return "exclamationmark.circle"
        case .analysisPending: return "clock.arrow.circlepath"
        case .ready, .capacityLimited, .gone: return "info.circle"
        }
    }
}
#endif
