#if os(macOS)
import AppKit
import AppleScreenTime
import SwiftUI

/// T-portage: « Nouvelle interface » in Réglages › Affichage. On: the menu and the page « Accueil » of the mock-up.
/// Off: the sidebar and the pages as before. A member who never chose gets it in the owner's daily build only
/// (`make perso`, GoalongPersoSourceCommit in Info.plist): a release shows nothing new.
enum GoalongNewInterface {
    /// Absent: on in a perso build, off anywhere else.
    static let key = "goalong.interface.new"

    static func isOn(stored: Bool?, perso: Bool = PersoBuildInfo.current != nil) -> Bool { stored ?? perso }
    static func isOn(in defaults: UserDefaults = GoalongDefaults.standard, perso: Bool = PersoBuildInfo.current != nil) -> Bool {
        isOn(stored: defaults.object(forKey: key) as? Bool, perso: perso)
    }

    /// Tests and the gallery only: the interface seen by code that has no preferences at hand.
    nonisolated(unsafe) static var currentOverride: Bool?
    /// For code outside a view: the names of the pages, the clock, the logos. Under XCTest it reads no preference (the
    /// gallery forbids it) and stays the old interface unless a test asks.
    static var current: Bool {
        if let currentOverride { return currentOverride }
        return GoalongTestEnvironment.isXCTest ? false : isOn()
    }

    /// The switch exists in the owner's build only. Someone who already chose keeps it: never on without a way back.
    static func isOffered(stored: Bool?, perso: Bool = PersoBuildInfo.current != nil) -> Bool { perso || stored != nil }
    static func isOffered(in defaults: UserDefaults = GoalongDefaults.standard, perso: Bool = PersoBuildInfo.current != nil) -> Bool {
        isOffered(stored: defaults.object(forKey: key) as? Bool, perso: perso)
    }

    /// The page the app opens on when nothing else is asked.
    static func startSection(on: Bool) -> DashboardSection { on ? .home : .overview }

    /// The main page the window reopens on. On: Activité, the page the app always opened on, gives way to Accueil.
    /// Off: a last page « Accueil » is Activité.
    static func resumed(_ last: DashboardSection, on: Bool) -> DashboardSection {
        on ? (last == .overview ? .home : last) : (last == .home ? .overview : last)
    }
}

extension DashboardSection {
    /// The entries of the new menu, in the order of the mock-up. An entry is a page that exists. The others come with
    /// their page, at their place: Accueil · Calendrier · Objectifs · Habitudes · Blocage · Journal | Entraînement · Sons ·
    /// Écran · Bonnes pratiques | Sources · Together. Réglages sits alone at the bottom. Activité has no entry: Accueil
    /// leads to it (« Toute l’activité »), and ⌘5.
    static func homeMenuGroups(modules: Set<GoalongModule>, showing: DashboardSection? = nil) -> [[DashboardSection]] {
        // Same rule as the sidebar (R-73): the open page of a module turned off keeps its entry until the user leaves it.
        let sounds: [DashboardSection] = modules.contains(.ambiance) || showing == .ambiance ? [.ambiance] : []
        return [[.home, .blocking, .history], sounds + [.braise]]
    }

    /// The menu entry lit for a page. « Écran » is a part of the page « Blocage » with its own entry here; Activité and
    /// the pages opened from it belong to Accueil.
    static func homeMenuSelection(selected: DashboardSection, highlighted: DashboardSection) -> DashboardSection {
        if selected == .braise { return .braise }
        return highlighted == .overview ? .home : highlighted
    }

    /// ⌘1 opens Accueil; the other pages keep the key the member knows (⌘2 Journal, ⌘3 Blocage, ⌘4 Sons), and
    /// Activité takes the next free one.
    func shortcutKey(newInterface: Bool) -> String? {
        guard newInterface else { return sidebarShortcutKey }
        switch self {
        case .home: return "1"
        case .overview: return "5"
        default: return sidebarShortcutKey
        }
    }

    var homeMenuTooltip: String { shortcutKey(newInterface: true).map { "\(simpleTitle) (⌘\($0))" } ?? simpleTitle }
}

/// The switch itself, in the group « Affichage » of the Réglages home (GoalongMotionSettings).
struct GoalongNewInterfaceSettings: View {
    @AppStorage(GoalongNewInterface.key) private var stored: Bool?

    static func matches(_ raw: String, offered: Bool = GoalongNewInterface.isOffered()) -> Bool {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard offered, !query.isEmpty else { return false }
        return "nouvelle interface accueil menu affichage".localizedStandardContains(query)
            || query.split(whereSeparator: \.isWhitespace).contains { $0.count >= 4 && "nouvelle interface accueil".localizedStandardContains(String($0)) }
    }

    var body: some View {
        Group {
            Toggle("Nouvelle interface", isOn: Binding(get: { GoalongNewInterface.isOn(stored: stored) }, set: { stored = $0 }))
                .toggleStyle(.goalongSwitch)
                .accessibilityIdentifier("settings-new-interface")
            Text("Une page Accueil et un nouveau menu. Vos données et les autres pages ne changent pas.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
