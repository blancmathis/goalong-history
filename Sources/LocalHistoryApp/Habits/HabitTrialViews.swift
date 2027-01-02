#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// Under a habit tried for two weeks, once they are over. No answer: the habit goes on, and the question stays.
struct HabitTrialRow: View {
    let habit: Habit
    let trial: PracticeTrial
    @ObservedObject var center: HabitsCenter
    let store: PracticeStore
    /// A rule of « Blocage » waits for this habit: it cannot be stopped now.
    @State private var refusal: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("Tes deux semaines d’essai sont finies.").homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Arrêter", action: stop).buttonStyle(HomeLinkButtonStyle()).help("Ses jours cochés restent gardés.")
                    .accessibilityLabel("Arrêter « \(habit.name) »").accessibilityIdentifier("habit-trial-stop")
                Button("Garder", action: keep).buttonStyle(HomeSecondaryButtonStyle())
                    .accessibilityLabel("Garder « \(habit.name) »").accessibilityIdentifier("habit-trial-keep")
            }
            if let refusal { Text(refusal).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("habit-trial-refused") }
        }
        .padding(.leading, 38).padding(.bottom, 14).accessibilityElement(children: .contain)
    }

    private func keep() {
        guard let back = store.keep(trial) else { return }
        center.undo = PageUndo(text: "« \(habit.name) » : gardée.", restore: back)
    }
    private func stop() {
        var back: () -> Void = {}
        guard center.stop(habit.id, onUndo: { back() }) else { refusal = center.refusal; return }
        back = store.end(trial)
    }
}

/// The habits stopped, with their days: folded, under the list.
struct StoppedHabitsSection: View {
    @ObservedObject var center: HabitsCenter
    @State private var isOpen: Bool

    init(center: HabitsCenter, isOpen: Bool = false) { self.center = center; _isOpen = State(initialValue: isOpen) }

    var body: some View {
        let habits = center.stoppedHabits
        VStack(alignment: .leading, spacing: 0) {
            Button(isOpen ? "Masquer les habitudes arrêtées" : FrenchCount.count(habits.count, "habitude arrêtée", "habitudes arrêtées")) { isOpen.toggle() }
                .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("habits-stopped")
            if isOpen {
                ForEach(habits) { habit in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(habit.name).homeText(13, .medium, HomeTheme.active).lineLimit(1).truncationMode(.tail)
                            Text(detail(habit)).homeText(12, HomeTheme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button("Reprendre") { resume(habit) }.buttonStyle(HomeSecondaryButtonStyle())
                            .accessibilityLabel("Reprendre « \(habit.name) »").accessibilityIdentifier("habit-resume")
                    }.frame(height: 56)
                }
            }
        }
        .padding(.horizontal, 24).accessibilityElement(children: .contain)
    }

    private func detail(_ habit: Habit) -> String {
        let days = center.book.ticks(habit.id).count
        let ticked = days == 0 ? "aucun jour coché" : FrenchCount.count(days, "jour coché", "jours cochés")
        return habit.stopped.map { "Arrêtée le \($0.text("d MMMM")) · \(ticked)" } ?? ticked
    }
    private func resume(_ habit: Habit) {
        guard center.resume(habit.id) else { return }
        center.undo = PageUndo(text: "« \(habit.name) » : reprise.") { [weak center] in
            center?.change { book in
                guard let index = book.habits.firstIndex(where: { $0.id == habit.id }) else { return }
                book.habits[index].stops = habit.stops
            }
        }
    }
}
#endif
