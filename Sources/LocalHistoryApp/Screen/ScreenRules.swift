#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What a rule of « Écran » does (T-portage C2a). The first two are ranges of the red screen's engine, the last one is the
/// only range of the keyboard's maximum.
enum ScreenRuleAction: Hashable, CaseIterable {
    case red, brightness, keyboard

    var title: String {
        switch self {
        case .red: return "Passer l’écran en rouge"
        case .brightness: return "Limiter la luminosité"
        case .keyboard: return "Limiter le rétroéclairage"
        }
    }
    /// The levels offered after « à », 0…1.
    var levels: [Double] {
        self == .keyboard ? [0, 0.005, 0.01, 0.02, 0.05, 0.10, 0.25] : [0.05, 0.10, 0.20, 0.40, 0.60, 0.80, 1]
    }
    func percent(_ value: Double) -> String {
        self == .keyboard ? KeyboardBacklightSettings.percent(value) : GoalongUIFormat.percent(value * 100)
    }
}

/// The rule sheet opened from « Écran »: the same sheet as Blocage, with the three actions above and no list.
struct ScreenRuleEdit: Equatable {
    var action: ScreenRuleAction
    /// The keyboard's maximum in the form.
    var maximum = KeyboardBacklightLimit.defaultMaximum
    /// The keyboard's rule, when the sheet opened on it. Nil = a rule of the screen, or a new rule.
    var keyboard: KeyboardBacklightLimit?
    /// The keyboard already has its rule: it takes no second one.
    var keyboardTaken = false
    /// What each side of « D’un coup » / « Petit à petit » held when the person left it.
    struct Levels: Equatable {
        var red: Bool
        var intensity: Double
        var brightness: Double?
        var ramp: ScreenRamp?
    }
    var atOnce: Levels?
    var gradual: Levels?

    /// A new rule: red at 80 %, every day, 21:30 to 07:00, « Libre ». Nothing is written before « Enregistrer la règle ».
    static var newRule: BlockRulePreset {
        var draft = BlockRuleDraft()
        draft.weekdays = Set(1...7); draft.startMinute = 21 * 60 + 30; draft.endMinute = 7 * 60
        draft.red = true; draft.intensity = 0.8
        return BlockRulePreset(id: "screen", title: "Écran", trigger: .schedule, draft: draft)
    }

    static func keyboardRule(_ limit: KeyboardBacklightLimit) -> BlockRulePreset {
        var draft = BlockRuleDraft()
        let always = limit.startMinute == limit.endMinute
        draft.weekdays = Set(1...7)
        draft.startMinute = always ? 21 * 60 + 30 : limit.startMinute
        draft.endMinute = always ? 7 * 60 : limit.endMinute == 0 ? 1_440 : limit.endMinute
        return BlockRulePreset(id: "keyboard", title: "Clavier", trigger: always ? .always : .schedule, draft: draft)
    }

    static func action(of rule: BlockRule) -> ScreenRuleAction {
        guard let red = rule.red else { return .red }
        return red.intensity > 0 || red.brightness == nil ? .red : .brightness
    }
}

/// The words of the rules of « Écran ».
enum ScreenWords {
    /// « Passer l’écran en rouge à 80 %, tous les jours, 21:30–07:00 ».
    static func phrase(_ rule: BlockRule, lists: [BlockList]) -> String { "\(what(rule, lists: lists)), \(BlocageWords.when(rule.key))" }

    static func what(_ rule: BlockRule, lists: [BlockList]) -> String {
        var parts: [String] = []
        if let red = rule.red, red.ramp != nil {
            // « Petit à petit, rouge à 80 % et lumière à 40 % ».
            let levels = [red.intensity > 0 || red.brightness == nil ? "rouge à \(ScreenRuleAction.red.percent(red.intensity))" : nil,
                          red.brightness.map { "lumière à \(ScreenRuleAction.brightness.percent($0))" }]
            parts.append("petit à petit, " + levels.compactMap { $0 }.joined(separator: " et "))
        } else if let red = rule.red {
            if red.intensity > 0 || red.brightness == nil { parts.append("passer l’écran en rouge à \(ScreenRuleAction.red.percent(red.intensity))") }
            if let level = red.brightness { parts.append("limiter la luminosité à \(ScreenRuleAction.brightness.percent(level))") }
        }
        if !rule.lists.isEmpty || rule.jev != nil {
            var rest = rule; rest.red = nil
            let words = BlocageWords.what(rest, lists: lists)
            parts.append(words.prefix(1).lowercased() + words.dropFirst())
        }
        guard let first = parts.first else { return "Rien à appliquer" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: " · ")
    }

    /// The state at the right of the row. `paused`: « Pause 15 min » hides the free ranges, never a protected one.
    static func state(_ rule: BlockRule, paused: Bool, now: Date, calendar: Calendar = .current) -> String {
        switch rule.state {
        case .running(let end):
            if paused, rule.lock == .free, rule.lists.isEmpty { return "Coupé pour l’instant" }
            return rule.key.isAlways || BlockingFormat.isOpenEnded(end) ? "Toujours actif" : "jusqu’à \(BlocageWords.end(end))"
        case .stopped: return "Fini pour aujourd’hui"
        case .next(let start):
            if calendar.isDate(start, inSameDayAs: now) { return GoalongUIFormat.time(start) }
            let day = calendar.component(.weekday, from: now)
            return rule.key.weekdays.contains(day == 1 ? 7 : day - 1) ? "Fini pour aujourd’hui" : "Pas aujourd’hui"
        case .paused: return "Désactivée"
        case .idle: return "Inactive"
        }
    }

    // MARK: Keyboard

    static func keyboardPhrase(_ limit: KeyboardBacklightLimit) -> String {
        let when = limit.startMinute == limit.endMinute ? "tout le temps"
            : "tous les jours, \(BlocageWords.hour(limit.startMinute))–\(BlocageWords.hour(limit.endMinute == 0 ? 1_440 : limit.endMinute))"
        return "\(ScreenRuleAction.keyboard.title) à \(ScreenRuleAction.keyboard.percent(limit.maximum)), \(when)"
    }

    static func keyboardState(_ limit: KeyboardBacklightLimit, now: Date, calendar: Calendar = .current) -> String {
        guard limit.enabled else { return "Désactivée" }
        if limit.startMinute == limit.endMinute { return "Toujours actif" }
        return limit.isActive(at: now, calendar: calendar)
            ? "jusqu’à \(BlocageWords.hour(limit.endMinute == 0 ? 1_440 : limit.endMinute))"
            : BlocageWords.hour(limit.startMinute)
    }

    // MARK: Notes

    /// The end of a protection, and its level: « Protégé par une règle jusqu’à 07:00 · Mot de passe. »
    static func held(_ level: String, by window: RedScreenWindow, isRule: Bool) -> String {
        let source = isRule ? "une règle" : "une séance"
        let end = isRule ? "" : ", jusqu’à \(BlocageWords.end(window.end))"
        guard window.isProtected else { return "Activé par \(source), à \(level)\(end)." }
        let until = isRule && !BlockingFormat.isOpenEnded(window.end) ? ", jusqu’à \(BlocageWords.end(window.end))" : end
        return "Activé par \(source), à \(level)\(until) · \(BlocageWords.level(window.lock))."
    }
}
#endif
