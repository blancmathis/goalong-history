#if os(macOS)
import SwiftUI
import AppleScreenTime

/// The explicit mode determines which engine will run, independently of the optional intention.
enum SessionMode: String, Codable, Hashable, CaseIterable, Identifiable {
    case work, block
    var id: String { rawValue }
    var title: String { self == .work ? "Séance de travail" : "Blocage ponctuel" }
    var symbol: String { self == .work ? "timer" : "nosign" }
    /// What you get, in one line, and what you do not.
    var promise: String {
        self == .work ? "Un minuteur et un bilan, avec ou sans blocage."
                      : "Bloquez les listes choisies pour une durée précise, sans bilan."
    }
    private static let key = "goalong.blocking.sessionMode.v1"
    /// The last type started from the editor; « Séance de travail » the first time.
    static func remembered(_ defaults: UserDefaults = GoalongDefaults.standard) -> SessionMode {
        defaults.string(forKey: key).flatMap(SessionMode.init(rawValue:)) ?? .work
    }
    static func remember(_ mode: SessionMode, _ defaults: UserDefaults = GoalongDefaults.standard) {
        defaults.set(mode.rawValue, forKey: key)
    }
    /// The mode a draft already implies, so an existing draft opens on what it would have done.
    static func implied(kind: FocusMode.Kind, intent: String, focusAvailable: Bool) -> SessionMode {
        guard focusAvailable else { return .block }
        return kind == .pomodoro || !intent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .work : .block
    }
}

/// The same selector as duration and stop, with a single description of the current choice.
struct SessionModeChoice: View {
    @Binding var selection: SessionMode
    var blockUnavailable: String?
    var workUnavailable: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GoalongSegmentedControl("Type de séance", selection: $selection, options: SessionMode.allCases,
                                    unavailable: { $0 == .work ? workUnavailable : blockUnavailable }) { $0.title }
                .frame(minHeight: 32, alignment: .leading)
                .accessibilityIdentifier("block-rule-mode")
            Text(selection.promise).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
