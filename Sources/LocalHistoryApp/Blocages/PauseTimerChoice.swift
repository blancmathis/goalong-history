#if os(macOS)
import SwiftUI

/// T-portage E1: « Pendant une pause, le minuteur » continue ou s’arrête. Shown with the pauses of a rule or a session.
struct PauseTimerChoice: View {
    static let title = "Pendant une pause, le minuteur"
    static let goesOn = "Continue"
    static let stops = "S’arrête"
    static let explanation = "S’arrête : la fin de la séance recule d’autant."

    let selected: Bool
    /// The new rule sheet draws chips; the older editor and the list's row draw a menu.
    var chips = false
    /// A protected rule in progress never goes back to « Continue ».
    var allows: (Bool) -> Bool = { _ in true }
    let choose: (Bool) -> Void

    var body: some View {
        if chips {
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.title).homeText(13, HomeTheme.ink)
                HStack(spacing: 6) { chip(false); chip(true) }
                BlocageHelp(Self.explanation)
            }
            .padding(.top, 6)
            .accessibilityElement(children: .contain).accessibilityLabel(Self.title).accessibilityIdentifier("block-rule-pause-timer")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                GoalongMenuPicker(Self.title, selection: Binding(get: { selected }, set: { if allows($0) { choose($0) } }),
                                  options: [false, true].filter { $0 == selected || allows($0) }
                                      .map { ($0, "\(Self.title) \($0 ? "s’arrête" : "continue")") })
                    .fixedSize()
                    .accessibilityIdentifier("block-rule-pause-timer")
                Text(Self.explanation).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chip(_ value: Bool) -> some View {
        let open = value == selected || allows(value)
        return BlocageChip(title: value ? Self.stops : Self.goesOn, selected: value == selected, fill: true) { if open { choose(value) } }
            .disabled(!open).opacity(open ? 1 : 0.4)
            .accessibilityIdentifier(value ? "block-rule-pause-timer-stops" : "block-rule-pause-timer-continues")
    }
}

extension BlockRuleEditor {
    /// Only for a rule or a session that blocks a list: nothing else has a timer to stop.
    @ViewBuilder func pauseTimerChoice(chips: Bool) -> some View {
        if let pause = draft.pause, !draft.listIDs.isEmpty {
            PauseTimerChoice(selected: pause.timerStops, chips: chips, allows: { pauseAllows(with($0, pause)) }) { draft.setPause(with($0, pause)) }
        }
    }
    private func with(_ stops: Bool, _ pause: PausePolicy) -> PausePolicy {
        var next = pause; next.timerStops = stops; return next
    }
}
#endif
