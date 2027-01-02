#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The routine of the moment in the panel of the menu bar.
enum MenuBarRoutine {
    static let sunrise = HomePathData.path("M7 18a5 5 0 0 1 10 0M3 18h18M12 4v5M9 6.5l3-2.8l3 2.8M4.6 11.6l1.6 1.6M19.4 11.6l-1.6 1.6M7 21h10")
    static let moon = HomePathData.path("M19.5 14.5A8 8 0 0 1 9.5 4.5a8 8 0 1 0 10 10z")
    static let steps = HomePathData.path("M9 6.5h11M9 12h11M9 17.5h11M4.5 6.5h.01M4.5 12h.01M4.5 17.5h.01")

    static func icon(_ routine: Routine) -> Path { routine.order < 14 * 60 ? sunrise : routine.order >= RoutineRules.evening ? moon : steps }

    /// Takes the main place only when nothing is planned now.
    @MainActor static func due(_ face: MenuBarFace, _ model: MenuBarPanelModel, _ rules: RoutineRules) -> RoutineRules.Next? {
        guard model.dayAction == nil, face.act != .startRoutine, face.act != .finishRoutine else { return nil }
        return rules.due
    }
    static func name(_ routine: Routine) -> String {
        let title = RoutineText.title(routine)
        return title == routine.name && !title.hasPrefix("Routine ") ? "« \(title) »" : "la " + title.prefix(1).lowercased() + title.dropFirst()
    }
}

/// « Bonjour, Alex. », and the routine to start.
struct MenuBarRoutineProposal: View {
    let next: RoutineRules.Next
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject private var profile = ProfileCenter.current

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(next.routine.order < RoutineRules.noon ? hello : RoutineText.title(next.routine)).homeText(27, .semibold, tracking: -0.1, HomeTheme.ink)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10).accessibilityAddTraits(.isHeader).accessibilityIdentifier("menubar-title")
            Button {
                RoutinePlayer.current.start(next.routine.id)
                model.show(.routine)
            } label: {
                HStack(spacing: 9) {
                    SoundGlyph(pause: false).frame(width: 12, height: 12).accessibilityHidden(true)
                    Text("\(next.isLive ? "Continuer" : "Démarrer") \(MenuBarRoutine.name(next.routine))")
                }
            }
            .buttonStyle(MenuBarBigButtonStyle()).keyboardShortcut(.defaultAction).padding(.top, 26).accessibilityIdentifier("menubar-routine-start")
            Text(RoutineText.size(next.routine).replacingOccurrences(of: " · ", with: ", ")).homeText(13, HomeTheme.soft).frame(maxWidth: .infinity).padding(.top, 14)
            if model.concentrationEnabled {
                Button("Se concentrer") { model.show(.session) }.buttonStyle(MenuBarHushButtonStyle()).frame(maxWidth: .infinity).padding(.top, 4)
                    .accessibilityIdentifier("menubar-session-line")
            }
        }
        .onAppearWhenShown { profile.load() }
    }
    private var hello: String { profile.profile.firstName.isEmpty ? "Bonjour." : "Bonjour, \(profile.profile.firstName)." }
}

/// Its steps and its button; started, the same player as in the window.
struct MenuBarRoutineRoom: View {
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject private var center = RoutinesCenter.current
    @ObservedObject private var player = RoutinePlayer.current

    var body: some View {
        Group {
            if player.routine != nil {
                RoutinePlayerView(player: player, compact: true) { player.close(); model.show(.main) }
            } else if let next = center.rules.next { steps(next) } else {
                VStack(spacing: 0) {
                    MenuBarRoomHead(title: "Routines") { model.show(.main) }
                    Text("Rien de prévu.").homeText(13, HomeTheme.soft).padding(.vertical, 30)
                }.padding(MenuBarNewPanel.margin)
            }
        }
        .onAppearWhenShown { center.refresh() }
    }

    private func steps(_ next: RoutineRules.Next) -> some View {
        VStack(spacing: 0) {
            MenuBarRoomHead(title: RoutineText.title(next.routine)) { model.show(.main) }
            Text(next.isLive ? "En cours, \(center.rules.startTitle(next.routine).lowercased())" : RoutineText.when(next, today: center.rules.today))
                .homeText(13, HomeTheme.soft).monospacedDigit().padding(.top, 8).padding(.bottom, 18)
            GoalongSheetScroll(cap: 380) {
                VStack(spacing: 0) {
                    ForEach(Array(next.routine.steps.enumerated()), id: \.element.id) { index, step in
                        if index > 0 { MenuBarRule() }
                        HStack(spacing: 12) {
                            Text(step.name).homeText(15, HomeTheme.ink).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(RoutineText.length(step.seconds)).homeText(13, HomeTheme.soft).monospacedDigit()
                        }.frame(height: 49).accessibilityElement(children: .combine)
                    }
                }
            }
            if next.days == 0 {
                Button(next.isLive ? "Continuer" : next.isDue ? "Démarrer" : "Commencer") { player.start(next.routine.id) }
                    .buttonStyle(MenuBarBigButtonStyle(soft: !next.isDue)).padding(.top, 20).accessibilityIdentifier("menubar-routine-go")
            } else {
                Button("La modifier") { center.unfolded = next.routine.id; model.openHabits() }
                    .buttonStyle(MenuBarBigButtonStyle(soft: true)).padding(.top, 20).accessibilityIdentifier("menubar-routine-edit")
            }
        }
        .padding(MenuBarNewPanel.margin)
    }
}
#endif
