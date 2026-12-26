#if os(macOS)
import AppleScreenTime
import SwiftUI

/// The name of a page, as the member reads it: menus, titles, tooltips, buttons, VoiceOver. This is the one place that
/// decides it. The new interface takes the names of the mock-up; the old one keeps its own.
/// « Écran rouge » stays the name of the red filter itself (a switch, a part of a rule); only its page is « Écran ».
enum GoalongPageName {
    static func of(_ section: DashboardSection, newInterface: Bool = GoalongNewInterface.current) -> String {
        switch section {
        // Journal › Tendances: the second tab of the page « Journal ».
        case .overview, .analytics: return newInterface ? "Tendances" : "Activité"
        case .history: return newInterface ? "Journal" : "Historique"
        case .blocking: return newInterface ? "Blocage" : "Garde-fous"
        case .ambiance: return newInterface ? "Sons" : "Ambiance"
        case .braise: return newInterface ? "Écran" : "Écran rouge"
        default: return section.simpleTitle
        }
    }

    static var blocking: String { of(.blocking) }
    static var sounds: String { of(.ambiance) }
    static var screen: String { of(.braise) }

    /// A sentence that carries the name with its article (« l’historique », « le Journal »).
    static func choose(_ old: String, _ new: String) -> String { GoalongNewInterface.current ? new : old }
    static var returnToActivity: String { choose("Retour à l’activité", "Retour aux tendances") }
    /// « Activité », then « Journal › Tendances »: where a sentence sends the member.
    static var trends: String { choose("Activité", "Journal › Tendances") }
    static var inHistory: String { choose("dans l’historique", "dans le Journal") }

    /// A text written outside the app target (LocalHistoryCore) with the old name in it.
    static func renamed(_ text: String) -> String {
        text.replacingOccurrences(of: of(.blocking, newInterface: false), with: blocking)
    }
}

/// The title at the top of a page. It follows the switch « Nouvelle interface » while the page stays alive.
struct GoalongPageTitle: View {
    let section: DashboardSection
    @AppStorage(GoalongNewInterface.key) private var stored: Bool?

    init(_ section: DashboardSection) { self.section = section }

    var body: some View {
        Text(GoalongPageName.of(section, newInterface: GoalongNewInterface.isOn(stored: stored))).goalongPageTitle()
    }
}
#endif
