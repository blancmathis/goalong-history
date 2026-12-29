#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What one day did for one of the « Sur plusieurs jours »: its steps, and where the round stood that evening.
struct JournalRoundDay: Equatable, Identifiable {
    let id: UUID
    /// « Sortir une app · tour 4 ».
    let title: String
    /// The steps done that day; empty for a round without steps, and for one whose steps are no longer kept by day.
    let steps: [String]
    /// « 2 sur 9 », « Tour terminé », « Fait ».
    let state: String

    /// Read only. The file keeps the days of the steps for the round that goes on; of the ones before, only their end.
    static func all(_ rules: RoundRules, on day: HabitDay) -> [JournalRoundDay] {
        rules.book.rounds.compactMap { round in current(round, rules, day) ?? past(round, day) }
    }
    private static func current(_ round: Round, _ rules: RoundRules, _ day: HabitDay) -> JournalRoundDay? {
        let look = rules.look(round)
        if look.isSimple { return round.closed == day ? JournalRoundDay(id: round.id, title: round.name, steps: [], state: "Fait") : nil }
        let done = look.items.filter { $0.done?.day == day }
        guard !done.isEmpty else { return nil }
        let count = look.items.filter { item in item.done.map { $0.day <= day } ?? false }.count
        return JournalRoundDay(id: round.id, title: title(round.name, round.number, round.title), steps: done.map(\.step.name),
                     state: look.of > 0 && count >= look.of ? "Tour terminé" : "\(count) sur \(look.of)")
    }
    private static func past(_ round: Round, _ day: HabitDay) -> JournalRoundDay? {
        for (index, value) in round.past.enumerated() where value.left == 0 && value.start + (value.days - 1) == day {
            let next = index + 1 < round.past.count ? round.past[index + 1].start : round.start
            // Without steps, a round replaced the very day it ends may never have been done: nothing is said.
            guard !round.steps.isEmpty || next > day else { continue }
            return JournalRoundDay(id: round.id, title: round.steps.isEmpty ? round.name : title(round.name, value.number, value.title), steps: [],
                         state: round.steps.isEmpty ? "Fait" : "Tour terminé")
        }
        return nil
    }
    private static func title(_ name: String, _ number: Int, _ title: String) -> String {
        "\(name) · \(title.isEmpty ? "tour \(number)" : title)"
    }
}

/// In the Journal: the steps of that day. A click opens the round in Habitudes. Without any, nothing is drawn.
struct JournalRounds: View {
    let day: HabitDay
    @ObservedObject var center = RoundsCenter.current
    let select: (DashboardSection) -> Void

    var body: some View {
        let rows = JournalRoundDay.all(center.rules, on: day)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Sur plusieurs jours").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).frame(height: 20).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { HomeLine() }
                    Button { GoalsLinks.showRound(row.id, select) } label: { line(row) }
                        .buttonStyle(HomeRowButtonStyle(spread: 10))
                        .accessibilityLabel(([row.title] + row.steps + [row.state]).joined(separator: ", ")).accessibilityHint("Ouvrir dans Habitudes")
                        .accessibilityIdentifier("journal-round-\(index)")
                }
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading).homeCard()
            .accessibilityElement(children: .contain).accessibilityIdentifier("journal-rounds")
        }
    }

    private func line(_ row: JournalRoundDay) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).homeText(13, .medium, HomeTheme.active).lineLimit(1)
                if !row.steps.isEmpty { Text(row.steps.joined(separator: "\n")).homeText(13, HomeTheme.body).lineSpacing(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            Text(row.state).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize()
            HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.soft).accessibilityHidden(true)
        }
        .padding(.vertical, 12)
    }
}
#endif
