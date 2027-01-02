#if os(macOS)
import SwiftUI

/// One habit with its week: on the page Habitudes, and on the page of a goal it serves.
struct HabitRow: View {
    let habit: Habit
    @ObservedObject var center: HabitsCenter
    let narrow: Bool
    /// In grey after the name.
    var note: String?
    let onOpen: () -> Void
    /// « À classer »: Goalong does not know yet what the work is.
    let onClassify: () -> Void
    /// The minutes of a habit the person counts.
    @State private var isAdding = false

    private var gap: CGFloat { narrow ? 14 : 20 }
    private var figureWidth: CGFloat { narrow ? 104 : 124 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Over the row, not in it: a button in the label of another one does not always get its click.
            line.overlay(alignment: .trailing) {
                if habit.isByPerson { HabitAmountButtons(habit: habit, center: center, isOpen: $isAdding).padding(.trailing, figureWidth + 192 + gap * 2) }
            }
            if isAdding, habit.isByPerson, habit.kind == .time { HabitAmountLine(habit: habit, center: center) { isAdding = false } }
        }
    }

    private var line: some View {
        let rules = center.rules, tone = center.tone(habit)
        return HStack(spacing: 0) {
            HabitCheckButton(habit: habit, rules: rules, tone: tone) { center.toggle(habit.id) }
            Button(action: onOpen) {
                HStack(spacing: gap) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(habit.name).homeText(13, .medium, HomeTheme.active).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                            if let note { Text(note).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.tail) }
                        }
                        Text(detail(habit, rules)).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                    if habit.isByPerson { Color.clear.frame(width: HabitAmountButtons.width(habit), height: 1) }
                    HabitWeek(habit: habit, rules: rules, tone: tone)
                    figure(habit, rules).frame(width: figureWidth, alignment: .trailing)
                }
                .padding(.leading, 18).frame(height: 63)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6))
            .accessibilityHint("Ouvre l’habitude").accessibilityIdentifier("habit-row-\(habit.id.uuidString)")
        }
        .frame(height: 63)
    }

    private func detail(_ habit: Habit, _ rules: HabitRules) -> String {
        if habit.kind == .plan { return HabitText.program(rules.session(habit, rules.today)) }
        guard habit.isMeasured, rules.measures.isLoaded else { return HabitText.detail(habit) }
        if habit.kind == .time, rules.measures.needsDefinition { return "Dis à Goalong ce qui est ton travail : il pourra le compter." }
        return rules.week(habit, of: rules.today) == nil ? "\(HabitText.detail(habit)) · rien de mesuré cette semaine" : HabitText.detail(habit)
    }

    @ViewBuilder private func figure(_ habit: Habit, _ rules: HabitRules) -> some View {
        if habit.kind == .time, habit.isMeasured, rules.measures.needsDefinition {
            // Nested in the row on purpose: « À classer » leads to the only thing that can change it.
            Button("À classer", action: onClassify).buttonStyle(HomeSecondaryButtonStyle())
                .accessibilityIdentifier("habit-classify")
        } else if let total = rules.week(habit, of: rules.today) {
            let text = HabitText.figures(habit, total)
            HabitFigure(got: text.got, of: text.of)
        } else { Text("–").homeText(14, HomeTheme.muted).accessibilityLabel("Rien de mesuré") }
    }
}
#endif
