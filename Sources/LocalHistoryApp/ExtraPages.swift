#if os(macOS)
import AppleScreenTime
import SwiftUI

/// « Pages en plus »: the pages the member may take out of the menu. One line of `all` is the line of Réglages and the
/// entry of the second group of the menu, in the order of the mock-up: Entraînement · Repas · Respirer · Sons · Écran ·
/// Bonnes pratiques. To add a page: its case in `DashboardSection`, a case in `SettingsRow`, one line here.
struct ExtraPage: Identifiable {
    enum Choice: Equatable {
        /// In the menu while its module is on.
        case module(GoalongModule)
        /// In the menu unless the member took it out. The key holds this choice alone: it stops nothing, and a rule
        /// that runs goes on. `start` is the answer before any choice.
        case key(String, start: Bool)
    }
    let row: SettingsRow
    let section: DashboardSection
    let text: String
    /// What the search finds it by, besides its name.
    let words: String
    let choice: Choice

    static let all: [ExtraPage] = [
        .init(row: .training, section: .training, text: "Tes séances écrites avec tes mots, un jour pour chacune, et un minuteur pour les suivre.",
              words: "séance sport exercice musculation course minuteur page menu", choice: .key("goalong.page.training", start: true)),
        .init(row: .food, section: .food, text: "Écris ce que tu as mangé : énergie, protéines, glucides et fibres, estimés sur ton Mac.",
              words: "repas nourriture manger alimentation calories protéines glucides fibres café page menu", choice: .key("goalong.page.food", start: false)),
        .init(row: .breathe, section: .breathe, text: "Respiration guidée, à la main ou lancée par une règle.",
              words: "respiration souffle calme carrée sommeil détente pause page menu", choice: .key("goalong.page.breathe", start: false)),
        .init(row: .sounds, section: .ambiance, text: "Musique et sons continus, à la main ou avec tes séances de concentration.",
              words: "module musique ambiance son page menu", choice: .module(.ambiance)),
        .init(row: .screen, section: .braise, text: "Lumière rouge, luminosité et rétroéclairage, à la main ou par une règle.",
              words: "module lumière rouge luminosité rétroéclairage clavier lumière du clavier touches maximum heures nuit plages horaires filtre braise page menu",
              choice: .key("goalong.page.screen", start: true)),
        .init(row: .practices, section: .practices, text: "Ce qui marche pour dormir, travailler et bouger, avec l’étude derrière chaque conseil.",
              words: "conseils études preuves sommeil santé pratiques page menu", choice: .key("goalong.page.practices", start: true)),
    ]

    static func of(_ row: SettingsRow) -> ExtraPage? { all.first { $0.row == row } }

    var id: String { row.rawValue }
    var title: String { GoalongPageName.of(section, newInterface: true) }

    func isInMenu(modules: Set<GoalongModule>, choices: [String: Bool]) -> Bool {
        switch choice {
        case .module(let module): return modules.contains(module)
        case .key(let key, let start): return choices[key] ?? start
        }
    }
}

/// What the member chose for the pages without a module.
final class ExtraPageStore: ObservableObject {
    static let shared = ExtraPageStore()
    @Published private(set) var choices: [String: Bool]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = GoalongDefaults.standard, pages: [ExtraPage] = ExtraPage.all) {
        self.defaults = defaults
        choices = pages.reduce(into: [:]) { choices, page in
            if case .key(let key, _) = page.choice { choices[key] = defaults.object(forKey: key) as? Bool }
        }
    }

    func set(_ key: String, _ value: Bool) {
        guard choices[key] != value else { return }
        defaults.set(value, forKey: key)
        choices[key] = value
    }
}
#endif
