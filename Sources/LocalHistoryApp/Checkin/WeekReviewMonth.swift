#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Bilan du mois »: figures and goals, to read. Every line opens its page.
struct WeekReviewMonth: View {
    /// Its first day.
    let first: HabitDay
    @ObservedObject var reading: WeekReviewReading
    let goals: GoalRules
    let rounds: [Round]
    let evenings: [CheckinRecord]
    let onGoal: (UUID?) -> Void
    let onRetry: () -> Void

    struct Figure: Identifiable, Equatable { let id: String; let name: String; let value: String; let note: String? }
    private var range: ClosedRange<HabitDay> { first...(WeekReviewRules.next(first) - 1) }

    var body: some View {
        WeekReviewCard(title: "Tes chiffres", id: "month-review-figures") {
            let figures = figures
            if figures.isEmpty { WeekReviewWaiting(state: reading.state, ready: "Rien n’est mesuré ni noté ce mois-là.", onRetry: onRetry) } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 20, alignment: .topLeading)], alignment: .leading, spacing: 20) {
                    ForEach(figures) { figure in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(figure.name).homeText(12, HomeTheme.muted)
                            Text(figure.value).homeText(21, .semibold, tracking: -0.3, HomeTheme.strong).monospacedDigit()
                            if let note = figure.note { Text(note).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if reading.month == nil { WeekReviewWaiting(state: reading.state, ready: nil, onRetry: onRetry).padding(.top, 12) }
            }
        }
        WeekReviewCard(title: "Tes objectifs", id: "month-review-goals") {
            let moved = WeekGoal.all(goals.book, rounds: rounds, time: WeekGoalDay.total(reading.days, in: range), days: range)
            let quiet = goals.acting.filter { goal in goal.created <= range.upperBound && !moved.contains { $0.id == goal.id } }
            ForEach(Array(moved.enumerated()), id: \.element.id) { index, value in
                if index > 0 { HomeLine() }
                WeekReviewRow(title: value.title, note: purpose(value.id), detail: value.facts.prefix(2).joined(separator: " · "), spoken: value.facts.joined(separator: ", "),
                              id: "month-review-goal-\(index)") { onGoal(value.id) }
            }
            ForEach(Array(quiet.enumerated()), id: \.element.id) { index, goal in
                if index > 0 || !moved.isEmpty { HomeLine() }
                WeekReviewRow(title: goal.title, note: purpose(goal.id), detail: "rien de noté", id: "month-review-quiet-\(index)") { onGoal(goal.id) }
            }
            if moved.isEmpty, quiet.isEmpty { WeekReviewRow(title: WeekReviewText.noGoal(isBlank: goals.book.goals.isEmpty, isCurrent: range.contains(goals.today)), id: "month-review-goals-none") { onGoal(nil) } }
        }
    }

    private func purpose(_ id: UUID) -> String? { goals.book.goal(id).flatMap(goals.parent).map { "Pour « \($0.title) »" } }

    private var figures: [Figure] {
        Self.figures(reading.month, scores: WeekEvening.all(evenings, days: range).compactMap(\.score), before: (first - 1).text("MMMM"))
    }
    static func figures(_ work: MonthWork?, scores: [Int], before: String) -> [Figure] {
        var values: [Figure] = []
        if let work {
            if let seconds = work.seconds {
                let known = "sur " + FrenchCount.count(work.days, "jour mesuré", "jours mesurés")
                values.append(.init(id: "work", name: "Travail", value: WeekReviewText.duration(seconds), note: known))
            }
            // The week says it too: without it, the work looks tiny.
            if work.toClassify >= WeekReviewText.leastToClassify {
                values.append(.init(id: "classify", name: "Reste à classer", value: WeekReviewText.duration(work.toClassify), note: "pas compté dans ton travail"))
            }
            if let average = work.average {
                values.append(.init(id: "average", name: "Travail, par jour mesuré", value: WeekReviewText.duration(average),
                                    note: WeekReviewText.change(work, before: before)))
            }
            if work.missing > 0 { values.append(.init(id: "missing", name: "Sans mesure", value: FrenchCount.count(work.missing, "jour", "jours"), note: nil)) }
        }
        if !scores.isEmpty {
            let average = (Double(scores.reduce(0, +)) / Double(scores.count) * 10).rounded() / 10
            values.append(.init(id: "day", name: "Ta journée, notée le soir", value: "\(GoalongUIFormat.number(average)) sur 5",
                                note: FrenchCount.count(scores.count, "soir noté", "soirs notés")))
        }
        return values
    }
}

/// What is said in the place of figures that are not there.
struct WeekReviewWaiting: View {
    let state: WeekReviewReading.State
    /// Read, and there is nothing. Nil: nothing to say.
    let ready: String?
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            switch state {
            case .reading: text("Lecture en cours…")
            case .ready: if let ready { text(ready) }
            case .suspended: text("Tout est suspendu. Ton temps revient dès que tu reprends ; rien n’est effacé.")
            case .failed:
                text("La lecture a échoué. Tes enregistrements n’ont pas changé.")
                Button("Réessayer", action: onRetry).buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("week-review-retry")
            }
        }
    }
    private func text(_ words: String) -> some View { Text(words).homeText(13, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
}
#endif
