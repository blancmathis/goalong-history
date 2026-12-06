#if os(macOS)
import SwiftUI

/// The app the cover offers to go back to: the last regular app in front that no list stopped (T-060 L1).
struct BlockingCoverReturn: Equatable {
    var bundleIdentifier: String
    var pid: Int32
}

/// What the cover over an app says: the app, the list, until when, and where to go back.
struct CoveredAppPresentation: Equatable {
    var appName: String
    var bundleIdentifier: String
    var listName: String
    var end: Date
    var lock: BlockLock
    /// Nil = no allowed app seen yet: the cover points to ⌘⇥.
    var returnName: String?
}

/// T-060 L1 « Recouvrir sans fermer »: the app stays open and keeps its work; Goalong covers it and takes the
/// keyboard. The way out is another app, never a stop of the rule.
struct CoveredAppShield: View {
    let presentation: CoveredAppPresentation
    var onReturn: () -> Void = {}
    /// T-061: hide the app (default action). It keeps running and keeps its work.
    var onHide: () -> Void = {}
    /// T-061: the only way Goalong asks a blocked app to quit, on this click alone.
    var onQuit: () -> Void = {}

    static let keptLine = "L’app reste ouverte : rien n’est fermé, votre travail est gardé."
    static let switchLine = "Passez à une autre app avec ⌘⇥."
    static func hideLabel(_ value: CoveredAppPresentation) -> String { "Masquer \(value.appName)" }
    static func quitLabel(_ value: CoveredAppPresentation) -> String { "Quitter \(value.appName)" }

    static func title(_ value: CoveredAppPresentation) -> String { "\(value.appName) est recouverte" }
    static func untilLine(_ value: CoveredAppPresentation) -> String {
        let until = BlockingFormat.isOpenEnded(value.end) ? "pendant votre travail" : "jusqu’à \(BlockingFormat.endTime(value.end))"
        return "\(value.listName), \(until)"
    }

    var body: some View {
        ZStack {
            LHTheme.pageBackground.ignoresSafeArea()
            VStack(spacing: 22) {
                BlockingStruckIcon(item: .app(BlockAppRule(bundleIdentifier: presentation.bundleIdentifier, name: presentation.appName)), size: 64)
                VStack(spacing: 8) {
                    Text(Self.title(presentation)).font(LHTheme.pageTitleFont).tracking(LHTheme.pageTitleTracking)
                        .multilineTextAlignment(.center).lineLimit(2)
                    Label(Self.untilLine(presentation), systemImage: presentation.lock == .locked ? "lock.fill" : "rectangle.on.rectangle")
                        .font(.system(size: 15, weight: .medium))
                }
                Text(Self.keptLine).font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                VStack(spacing: 10) {
                    Button { onHide() } label: { Text(Self.hideLabel(presentation)).frame(minWidth: 180) }
                        .buttonStyle(LHPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("blocking-cover-hide")
                    Button { onQuit() } label: { Text(Self.quitLabel(presentation)).frame(minWidth: 180) }
                        .buttonStyle(LHSecondaryButtonStyle())
                        .accessibilityIdentifier("blocking-cover-quit")
                }
                if let name = presentation.returnName {
                    Button { onReturn() } label: { Text("Revenir à \(name)") }
                        .buttonStyle(.plain).foregroundStyle(LHTheme.secondaryText)
                        .accessibilityIdentifier("blocking-cover-return")
                } else {
                    Text(Self.switchLine).font(.system(size: 13, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                }
            }
            .padding(40)
            .frame(maxWidth: 520)
        }
        .foregroundStyle(LHTheme.text)
        .accessibilityElement(children: .contain)
    }
}
#endif
