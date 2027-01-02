#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The lines of « Blocage » for the rules « tant que je n’ai pas fait… » (T-deblocage D1b): one per rule, and one for what
/// this build cannot read. Words only; a click opens `BlocageUntilSheet`.
struct BlocageUntilRow: Identifiable, Equatable {
    var id: UUID { rule.id }
    var rule: BlockUntilRule
    var sentence: String
    var note: String?
    var state: String
    var level: String
    var running = false
    var stop: BlocageStop?
    /// Lifted for the day (« Arrêter » or a pass): « Reprendre » closes again.
    var resumes = false

    /// The whole line, for VoiceOver.
    var spoken: String {
        let parts: [String] = [sentence, note, state, "Arrêt : \(level)"].compactMap { $0 }
        return parts.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
    }

    /// One read of the rules: once for each drawing of the page.
    @MainActor static func rows(_ blocking: BlockingController?, now: Date) -> [Self] {
        guard let blocking else { return [] }
        return blocking.untilStates.map { value in
            let rule = value.rule
            var row = Self(rule: rule, sentence: blocking.untilSentence(rule), note: note(value), state: state(value, now: now),
                           level: BlocageWords.level(rule.lock, passwordName: rule.passwordProfileID.flatMap { blocking.passwordProfileName($0) }))
            if case .running = value.moment {
                row.running = true
                row.stop = blocking.activeBlocks.first { $0.origin == .until(rule.id) }.flatMap { BlocageStop.of($0, blocking: blocking, now: now) }
            }
            if case .skipped = value.moment { row.resumes = true }
            return row
        }
    }

    static func state(_ value: BlockingController.UntilState, now: Date) -> String {
        switch value.moment {
        case .running(let end): return value.rule.limitMinute == nil ? "En cours" : "jusqu’à \(BlocageWords.end(end))"
        case .done: return value.rule.things.allSatisfy { $0.per == .week } ? "Fait cette semaine" : "Fait aujourd’hui"
        case .notPlanned: return "Pas prévu aujourd’hui"
        // A pass, or « Arrêter »: the engine keeps both the same way.
        case .skipped(let end): return "Arrêtée \(BlockingFormat.until(end, now: now))"
        case .waiting(let next): return next.map { "Commence \(BlockingFormat.moment($0, now: now))" } ?? "Inactif"
        case .broken: return "Ne bloque rien"
        }
    }

    /// What the sentence does not say: how far, which days, from when. A broken rule says why instead.
    static func note(_ value: BlockingController.UntilState) -> String? {
        let rule = value.rule
        if case .broken(let why) = value.moment {
            switch why {
            case .missing where rule.things.count > 1: return "Les choses à faire n’existent plus."
            case .missing: return rule.things.first?.kind == .routine ? "Cette routine n’existe plus." : "La chose à faire n’existe plus."
            case .unreadable: return "Tes habitudes sont illisibles."
            case .off: return "« Nouvelle interface » est éteinte."
            case .late: return "Tes habitudes ne sont pas encore lues."
            }
        }
        var parts = [value.progress, value.blind.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }].compactMap { $0 }
        if rule.weekdays.count < 7 { parts.append(BlocageWords.weekdays(rule.weekdays)) }
        if rule.startMinute != BlockUntilDay.turn { parts.append("dès \(BlocageWords.hour(rule.startMinute))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func unreadable(_ count: Int) -> String { count == 1 ? "Une règle illisible" : "\(count) règles illisibles" }
    static let unreadableNote = "Le fichier n’a pas été touché."
    /// The rules that use one of these lists, for the card of a list.
    @MainActor static func uses(_ lists: Set<UUID>, _ blocking: BlockingController) -> Int {
        blocking.untilRules.filter { !lists.isDisjoint(with: $0.listIDs) }.count
    }
}

/// « Ouvre Jeux → » asks for one rule: the page « Blocage » shows its sheet, now or once it is open.
@MainActor final class UntilRuleRequest: ObservableObject {
    static let shared = UntilRuleRequest()
    @Published var rule: UUID?
    func ask(_ id: UUID) { rule = id; RoutineBlockLinks.current.openBlocage() }
}
#endif
