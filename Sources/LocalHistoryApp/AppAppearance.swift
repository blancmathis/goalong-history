#if os(macOS)
import AppKit
import AppleScreenTime
import SwiftUI

/// « Apparence » in Réglages (new interface): light, dark, or the one of the Mac. The old interface has no such choice and
/// always follows the Mac.
enum AppAppearance: String, CaseIterable {
    case light, dark, system
    static let key = "goalong.appearance"

    var title: String {
        switch self {
        case .light: return "Clair"
        case .dark: return "Sombre"
        case .system: return "Comme le Mac"
        }
    }

    /// Nil = the app follows the Mac.
    var name: NSAppearance.Name? {
        switch self {
        case .light: return .aqua
        case .dark: return .darkAqua
        case .system: return nil
        }
    }

    static func stored(in defaults: UserDefaults = GoalongDefaults.standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .system
    }

    /// What the app wears: the choice in the new interface, the Mac's in the old one.
    static func worn(stored: Self, newInterface: Bool) -> NSAppearance.Name? { newInterface ? stored.name : nil }

    /// At launch, after a choice, and when the interface changes.
    @MainActor static func apply(in defaults: UserDefaults = GoalongDefaults.standard) {
        guard !GoalongTestEnvironment.isXCTest else { return }
        let name = worn(stored: stored(in: defaults), newInterface: GoalongNewInterface.current)
        guard NSApplication.shared.appearance?.name != name else { return }
        NSApplication.shared.appearance = name.flatMap(NSAppearance.init(named:))
    }
}
#endif
