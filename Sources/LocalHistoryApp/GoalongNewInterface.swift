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
    /// For code outside a view: the colours (`LHTheme`), the names of the pages, the clock, the logos. A stored value,
    /// never a preference read: a colour asks at each resolution. Under XCTest it follows no preference (the gallery
    /// forbids it) and stays the old interface unless a test asks.
    static var current: Bool {
        if let currentOverride { return currentOverride }
        _ = following
        return followed
    }
    /// Written on the main thread by the switch, read by the colours wherever SwiftUI resolves them.
    nonisolated(unsafe) private static var followed = false
    /// Reads the preference once, then after each change of the preferences.
    private static let following: Void = {
        guard !GoalongTestEnvironment.isXCTest else { return }
        followed = isOn()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in follow(isOn()) }
    }()

    /// The interface changed. The two switches call it before they store the choice, so the redraw that follows already
    /// finds the new colours. SwiftUI redraws by itself (`goalongControls()`); a window's own ground is told here.
    static func follow(_ on: Bool) {
        guard on != followed else { return }
        followed = on
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                AppAppearance.apply()
                RoutinesCenter.onBlockChange?() // A routine blocks lists in the new interface only.
                for window in NSApplication.shared.windows where window.titlebarAppearsTransparent {
                    let ground = window.backgroundColor
                    window.backgroundColor = nil
                    window.backgroundColor = ground
                }
            }
        }
    }

    /// Why the new interface cannot be switched off now: a protected rule « tant que je n’ai pas fait… » waits for a habit or
    /// a routine, which live there. Nil: it can. Every switch asks before `follow(false)`; a preference changed by another
    /// way opens nothing (`BlockingController.untilFactsWhenOff`).
    @MainActor static var offRefusal: String? { UntilLinks.interfaceRefusal?() }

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
        on ? (last == .overview ? .home : last) : (last.isNewInterfaceOnly ? .overview : last)
    }
}

extension DashboardSection {
    /// The entries of the new menu, in the order of the mock-up. An entry is a page that exists. The others come with
    /// their page, at their place: Accueil · Calendrier · Objectifs · Habitudes · Blocage · Journal | Entraînement · Sons ·
    /// Écran · Bonnes pratiques | Sources · Together. Réglages sits alone at the bottom. Tendances has no entry: it is a
    /// tab of Journal (Accueil, « Toute l’activité », and ⌘5 lead to it).
    static func homeMenuGroups(modules: Set<GoalongModule>, choices: [String: Bool] = [:], showing: DashboardSection? = nil) -> [[DashboardSection]] {
        // Same rule as the sidebar (R-73): the open page of a module turned off keeps its entry until the user leaves it.
        let extras = ExtraPage.all.filter { $0.section == showing || $0.isInMenu(modules: modules, choices: choices) }.map(\.section)
        return [[.home, .calendar, .goals, .habits, .blocking, .history], extras, [.sources]].filter { !$0.isEmpty }
    }

    /// The pages the old interface does not have: their place there is Activité.
    var isNewInterfaceOnly: Bool {
        switch self {
        case .home, .calendar, .goals, .habits, .training, .practices, .breathe, .food, .sources: return true
        default: return false
        }
    }

    /// The menu entry lit for a page. « Écran » is a part of the page « Blocage » with its own entry here; « Tendances »
    /// (`.overview`) and the pages opened from it are the second tab of « Journal ».
    static func homeMenuSelection(selected: DashboardSection, highlighted: DashboardSection) -> DashboardSection {
        if selected == .braise { return .braise }
        return highlighted == .overview ? .history : highlighted
    }

    /// ⌘1 opens Accueil; the other pages keep the key the member knows (⌘2 Journal, ⌘3 Blocage, ⌘4 Sons), and
    /// Journal › Tendances takes the next free one.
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

private struct GoalongNewLookKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The interface the views under a root are drawn in: a view that reads it is drawn again when the switch turns.
    var goalongNewLook: Bool {
        get { self[GoalongNewLookKey.self] }
        set { self[GoalongNewLookKey.self] = newValue }
    }
}

/// Under a root (`goalongControls()`): the switch in Réglages repaints everything below at once, without a new page.
///
/// SwiftUI resolves a colour once and keeps it while the colour scheme and the contrast stay the same: a value of our own
/// in the environment repaints nothing (measured, GoalongBrandThemeTests). So the contrast SwiftUI sees changes for one
/// update, then comes back. `LHTheme` picks its tones from the Mac's setting, not from this value: the new colours are
/// right from the first frame. The value is absolute, so a root inside another (a kept page, a sheet) agrees with it.
struct GoalongLookFollower: ViewModifier {
    @AppStorage(GoalongNewInterface.key) private var stored: Bool?
    @State private var painted = GoalongNewInterface.current

    func body(content: Content) -> some View {
        _ = stored
        let look = GoalongNewInterface.current, repaints = painted != look
        return content
            .environment(\.goalongNewLook, look)
            .transformEnvironment(\._colorSchemeContrast) { contrast in
                guard repaints else { return }
                contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? .standard : .increased
            }
            .onChange(of: look) { look in DispatchQueue.main.async { painted = look } }
    }
}

/// The switch itself, in the group « Affichage » of the Réglages home (GoalongMotionSettings).
struct GoalongNewInterfaceSettings: View {
    @AppStorage(GoalongNewInterface.key) private var stored: Bool?
    /// Why it stays on, after a click that was refused.
    @State private var refusal: String?

    static func matches(_ raw: String, offered: Bool = GoalongNewInterface.isOffered()) -> Bool {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard offered, !query.isEmpty else { return false }
        return "nouvelle interface accueil menu affichage".localizedStandardContains(query)
            || query.split(whereSeparator: \.isWhitespace).contains { $0.count >= 4 && "nouvelle interface accueil".localizedStandardContains(String($0)) }
    }

    var body: some View {
        Group {
            Toggle("Nouvelle interface", isOn: Binding(get: { GoalongNewInterface.isOn(stored: stored) }, set: { turn($0) }))
                .toggleStyle(.goalongSwitch)
                .accessibilityIdentifier("settings-new-interface")
            Text(refusal ?? "Une page Accueil, un nouveau menu et de nouvelles couleurs. Vos données ne changent pas.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @MainActor private func turn(_ on: Bool) {
        let why = on ? nil : GoalongNewInterface.offRefusal
        refusal = why
        guard why == nil else { return }
        GoalongNewInterface.follow(on)
        stored = on
    }
}
#endif
