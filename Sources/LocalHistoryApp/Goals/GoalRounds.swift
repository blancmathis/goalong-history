#if os(macOS)
import SwiftUI

/// On the page of a goal: the programmes over several days that serve it. Read here, changed in Habitudes.
struct GoalRoundsCard: View {
    let goalID: UUID
    @ObservedObject var habits: HabitsCenter
    let narrow: Bool
    let onOpen: (UUID) -> Void
    @ObservedObject private var center = RoundsCenter.current

    static func own(_ rounds: [Round], _ goalID: UUID) -> [Round] { rounds.filter { $0.goalID == goalID } }

    /// « 3 » of « 9 » steps; a programme without steps is one thing to do.
    static func figures(_ round: Round, _ rules: RoundRules) -> (got: String, of: String) {
        let state = rules.look(round)
        return state.isSimple ? (round.closed == nil ? "0" : "1", "1") : ("\(state.count)", "\(state.of)")
    }

    var body: some View {
        let own = Self.own(center.rounds, goalID)
        if !own.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Programmes").homeText(17, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Text("Sur plusieurs jours").homeText(12, HomeTheme.muted)
                }.frame(height: 24).padding(.bottom, 8)
                ForEach(own) { row($0) }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
            .accessibilityElement(children: .contain).accessibilityIdentifier("goal-rounds")
        }
    }

    private func row(_ round: Round) -> some View {
        let rules = center.rules, line = RoundText.line(round, rules), figures = Self.figures(round, rules)
        return Button { onOpen(round.id) } label: {
            HStack(spacing: narrow ? 14 : 20) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(round.name).homeText(13, .medium, HomeTheme.active).lineLimit(1).truncationMode(.tail)
                    Text(line).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.tail).help(line)
                }
                Spacer(minLength: 0)
                RoundDays(round: round, rules: rules, tone: habits.tone(round)).frame(width: 192)
                HabitFigure(got: figures.got, of: figures.of).frame(width: narrow ? 60 : 80, alignment: .trailing)
                HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.muted)
            }.frame(height: 56)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 12)).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction { onOpen(round.id) }
        .accessibilityLabel(round.name).accessibilityValue("\(line), \(figures.got) sur \(figures.of)").accessibilityHint("Ouvre le programme dans Habitudes")
        .accessibilityIdentifier("goal-round-\(round.name)")
    }
}
#endif
