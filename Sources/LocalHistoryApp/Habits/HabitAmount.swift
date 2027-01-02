#if os(macOS)
import SwiftUI

/// On the row of a habit the person counts: « + » opens the minutes, or adds one time; « − » takes one back.
struct HabitAmountButtons: View {
    let habit: Habit
    @ObservedObject var center: HabitsCenter
    @Binding var isOpen: Bool

    static func width(_ habit: Habit) -> CGFloat { habit.isByPerson ? (habit.kind == .count ? 60 : 28) : 0 }

    var body: some View {
        let got = center.book.amount(habit.id, on: center.rules.today)
        HStack(spacing: 4) {
            if habit.kind == .time {
                button(isOpen ? HomeIcons.close : HomeIcons.plus, isOpen ? "Fermer" : "Ajouter du temps", "open") { isOpen.toggle() }
            } else {
                if got > 0 {
                    Button { center.setAmount(habit.id, to: got - 1) } label: { Text("−").homeText(15, .medium, HomeTheme.soft) }
                        .buttonStyle(HomeIconButtonStyle()).help("En retirer une").accessibilityLabel("En retirer une, \(habit.name)")
                        .accessibilityIdentifier("habit-less-\(habit.id.uuidString)")
                }
                button(HomeIcons.plus, "Une de plus", "more") { center.setAmount(habit.id, to: got + 1) }
            }
        }
        .frame(width: Self.width(habit), alignment: .trailing)
    }
    private func button(_ path: Path, _ title: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { HomeIcon(path: path, size: 12, stroke: 2) }
            .buttonStyle(HomeIconButtonStyle()).help(title).accessibilityLabel("\(title), \(habit.name)")
            .accessibilityIdentifier("habit-\(id)-\(habit.id.uuidString)")
    }
}

/// Under its row: 5, 10 or 15 minutes more, or the whole of today, which also corrects it.
struct HabitAmountLine: View {
    let habit: Habit
    @ObservedObject var center: HabitsCenter
    let onClose: () -> Void
    @State private var total = ""
    @State private var isWrong = false

    var body: some View {
        let got = center.book.amount(habit.id, on: center.rules.today)
        VStack(alignment: .leading, spacing: 8) {
            BlockingFlow(spacing: 8) {
                ForEach([5, 10, 15], id: \.self) { more in
                    BlocageChip(title: "+ \(more) min", selected: false, height: 30) { center.setAmount(habit.id, to: got + more) }
                        .accessibilityIdentifier("habit-add-\(more)")
                }
                HStack(spacing: 8) {
                    Text("En tout aujourd’hui").homeText(12, HomeTheme.muted).fixedSize()
                    BlocageField(label: "En tout aujourd’hui", placeholder: HabitText.amount(habit, Double(got)), text: $total, height: 30)
                        .frame(width: 96).onSubmit(set).accessibilityIdentifier("habit-total")
                    Button("OK", action: set).buttonStyle(HomeSecondaryButtonStyle()).disabled(total.isEmpty).accessibilityIdentifier("habit-total-set")
                }
            }
            if isWrong { BlocageHelp("Écris une durée, par exemple 25 min ou 1 h 30.", error: true).accessibilityIdentifier("habit-total-problem") }
        }
        .padding(.leading, 38).padding(.bottom, 14)
        .onChange(of: total) { _ in isWrong = false }
        .accessibilityElement(children: .contain).accessibilityLabel("Temps d’aujourd’hui, \(habit.name)")
    }
    private func set() {
        let text = total.trimmingCharacters(in: .whitespaces)
        guard let minutes = text == "0" ? 0 : HabitDraft.minutes(text, bare: 1) else { isWrong = true; return }
        center.setAmount(habit.id, to: minutes); total = ""; onClose()
    }
}
#endif
