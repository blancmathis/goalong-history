#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// A card of the review.
struct WeekReviewCard<Content: View>: View {
    var title: String?
    let id: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).frame(height: 20).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            }
            content
        }
        .padding(.horizontal, 28).padding(.vertical, 24).frame(maxWidth: .infinity, alignment: .leading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }
}

/// A line that opens the page it comes from.
struct WeekReviewRow: View {
    let title: String
    var note: String?
    var detail = ""
    var spoken: String?
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).homeText(13, .medium, HomeTheme.active).lineLimit(1)
                    if let note { Text(note).homeText(12, HomeTheme.muted).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if !detail.isEmpty { Text(detail).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize() }
                HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.soft).accessibilityHidden(true)
            }
            .padding(.vertical, note == nil ? 0 : 8).frame(minHeight: 40)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 10)).help(title)
        .accessibilityLabel([title, note, detail.isEmpty ? nil : spoken ?? detail].compactMap { $0 }.joined(separator: ", ")).accessibilityIdentifier(id)
    }
}

/// One goal over six weeks. The whole tile opens the goal.
struct WeekGoalTile: View {
    let goal: WeekGoalBars
    /// The older weeks are still being read: nothing is said of them yet.
    let isFilling: Bool
    let open: () -> Void
    private static let height: CGFloat = 94, width: CGFloat = 14

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(goal.title).homeText(13, .medium, HomeTheme.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    if let target = WeekReviewText.target(goal) { Text(target).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).layoutPriority(1) }
                }
                Text(WeekReviewText.value(goal.value, goal.kind, withUnit: true)).homeText(27, .semibold, tracking: -0.3, HomeTheme.strong).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6).padding(.top, 6).padding(.bottom, 12)
                HStack(spacing: 0) {
                    let labelled = goal.labelled
                    ForEach(Array(goal.bars.enumerated()), id: \.offset) { index, bar in
                        column(bar, isLast: index == goal.bars.count - 1, isLabelled: bar.value == nil ? !isFilling : labelled.contains(index))
                    }
                }
                if goal.missing > 0 { Text("\(WeekReviewText.missing(goal.missing)) en six semaines").homeText(12, HomeTheme.muted).padding(.top, 12) }
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(HomeRowButtonStyle()).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.sidebar)).help(goal.title)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction(.default, open)
        .accessibilityLabel(WeekReviewText.spoken(goal)).accessibilityHint("Ouvrir cet objectif").accessibilityIdentifier("week-review-tile-\(goal.side.rawValue)")
    }

    /// The words keep their size, whatever the column: they may go over it, never shrink.
    private func column(_ bar: WeekGoalBars.Bar, isLast: Bool, isLabelled: Bool) -> some View {
        let weight: Font.Weight = isLast ? .semibold : .regular, color = isLast ? HomeTheme.ink : HomeTheme.muted
        let share = goal.top > 0 ? min(1, max(0, (bar.value ?? 0) / goal.top)) : 0
        return VStack(spacing: 8) {
            Text(isLabelled ? WeekReviewText.value(bar.value, goal.kind) : " ").homeText(12, weight, color).fixedSize().frame(width: 1)
            ZStack(alignment: .bottom) {
                Rectangle().fill(HomeTheme.card)
                if share > 0 { Rectangle().fill(goal.side.tone).frame(height: max(2, Self.height * CGFloat(share))) }
            }
            .frame(width: Self.width, height: Self.height).clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            Text(bar.week.text("d MMM")).homeText(12, weight, color).fixedSize().frame(width: 1)
        }
        .monospacedDigit().lineLimit(1).frame(maxWidth: .infinity)
        .help(WeekReviewText.bar(bar, goal.kind))
    }
}

/// « Gardé pour plus tard »: each note is sorted here. One sorted stays until the page is left, with « Annuler ».
struct WeekReviewLater: View {
    @ObservedObject var notes: QuickNotes
    let plan: ConcentrationController?
    @State private var seen: [UUID]

    init(notes: QuickNotes, plan: ConcentrationController?) {
        self.notes = notes; self.plan = plan
        _seen = State(initialValue: notes.later.map(\.id))
    }

    var body: some View {
        let rows = notes.document.notes.filter { $0.place == .later || seen.contains($0.id) }.sorted { $0.at < $1.at }
        Group {
            if !rows.isEmpty {
                WeekReviewCard(title: "Gardé pour plus tard", id: "week-review-later") {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, note in
                        if index > 0 { HomeLine() }
                        row(note)
                    }
                    if let problem = notes.problem { BlocageHelp(problem, error: true).padding(.top, 8) }
                }
            }
        }
        .onChange(of: notes.document) { _ in seen += notes.later.map(\.id).filter { !seen.contains($0) } }
    }

    private func row(_ note: QuickNote) -> some View {
        let waits = note.place == .later
        return HStack(spacing: 14) {
            (Text(note.text).foregroundColor(waits ? HomeTheme.ink : HomeTheme.muted)
                + Text("  \(QuickNotes.hour(of: note, now: notes.now))").font(.system(size: 12)).foregroundColor(HomeTheme.muted))
                .font(.system(size: 13)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                if waits {
                    Button("Demain") { notes.sendToTomorrow(note.id, plan: plan) }.buttonStyle(HomeSecondaryButtonStyle())
                        .accessibilityLabel("Demain : \(note.text)")
                    Button("Abandonner") { notes.put(note.id, .dropped) }.accessibilityLabel("Abandonner : \(note.text)")
                } else {
                    Text(QuickNotes.state(of: note)).homeText(12, HomeTheme.soft).monospacedDigit()
                    Button("Annuler") { notes.putBack(note.id, plan: plan, to: .later) }.accessibilityLabel("Annuler : \(note.text)")
                }
            }
            .buttonStyle(HomeLinkButtonStyle()).fixedSize()
        }
        .padding(.vertical, 7).frame(minHeight: 48).accessibilityElement(children: .contain)
    }
}
#endif
