#if os(macOS)
import SwiftUI

/// The time of the period: its total, how it splits, one tube per day (or per hour of today).
struct HomeTimeCard: View {
    /// Nil while the first read runs: the same card, its tubes empty.
    let summary: HomeSummary?
    let period: HomePeriod
    let series: String?
    /// With habits: the score takes the left, the total goes to the right.
    var score: HomeScoreRow?
    let paused: Bool
    let error: String?
    var chartHeight: CGFloat = 238
    /// Nothing was ever measured: one line, no legend and no empty chart.
    var isBare = false
    /// Paused by hand: nothing fills by itself until the person resumes.
    var isWaiting = false
    let onOpen: (Date) -> Void

    /// The card keeps its shape in every state: scale, tubes, days. What changes is the total and one line under the chart.
    enum Shown: Equatable {
        /// These figures; `note` when they are those of an older read.
        case figures(note: String?)
        /// Nothing was read: no total, empty tubes, and why.
        case nothing(String)
    }
    static func shown(_ summary: HomeSummary?, period: HomePeriod, paused: Bool, error: String?) -> Shown {
        if let error {
            guard let summary, summary.period == period else { return .nothing(error) }
            return summary.isEmpty ? .nothing("Actualisation impossible. Goalong réessaie tout seul.")
                : .figures(note: "Actualisation impossible. Ces chiffres sont ceux de la dernière lecture ; Goalong réessaie tout seul.")
        }
        return paused ? .nothing("Tes chiffres reviennent quand tu reprends.") : .figures(note: nil)
    }

    var body: some View {
        switch Self.shown(summary, period: period, paused: paused, error: error) {
        case .figures(let note): card(summary, total: Self.total(summary), note: note)
        case .nothing(let why): card(.unmeasured(period, now: GoalongToday.now), total: "–", note: why)
        }
    }

    private func card(_ summary: HomeSummary?, total: String, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                if let score { score; Spacer(minLength: 0) }
                VStack(alignment: score == nil ? .leading : .trailing, spacing: 2) {
                    Text(total).homeText(22, .semibold, tracking: -0.5, HomeTheme.strong).monospacedDigit()
                        .accessibilityLabel(total == "–" ? "Aucun total" : total)
                    let caption = (summary?.period ?? period).caption, change = summary?.changeText
                    HStack(spacing: 6) {
                        Text(Self.name).homeText(12, .medium, HomeTheme.body)
                        if score == nil {
                            ForEach([caption, change].compactMap { $0 }, id: \.self) { text in
                                Text("·").homeText(12, HomeTheme.muted).accessibilityHidden(true)
                                Text(text).homeText(12, HomeTheme.muted)
                            }
                        }
                    }.lineLimit(1)
                    // Beside the score, always two lines: « 34 min de plus qu’hier » says the day by itself.
                    if score != nil { Text(change ?? caption).homeText(12, HomeTheme.muted).lineLimit(1) }
                }.accessibilityElement(children: .combine).layoutPriority(score == nil ? 0 : 1)
                if score == nil { Spacer(minLength: 0) }
            }
            if isBare {
                Text(Self.bare(isWaiting: isWaiting)).homeText(13, HomeTheme.soft).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("home-time-bare")
            } else {
                legend(summary)
                HomeChart(summary: summary, period: period, height: chartHeight, onOpen: onOpen)
            }
            if let note { Text(note).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-time")
    }

    /// What the big figure counts: Santé is beside it, in the legend and in the tubes.
    static let name = "Temps sur le Mac"
    static func bare(isWaiting: Bool) -> String {
        isWaiting ? "Ton temps se remplit dès que tu reprends." : "Ton temps se remplit tout seul pendant que tu travailles."
    }
    static func total(_ summary: HomeSummary?) -> String {
        guard let summary else { return " " }
        return summary.isEmpty ? "Rien de mesuré" : GoalongAnalyticsFormatting.duration(summary.parts.total)
    }

    private func legend(_ summary: HomeSummary?) -> some View {
        HStack(spacing: 14) {
            if let parts = summary?.parts {
                if parts.work >= 60 { item(HomeTheme.lime, "Travail", parts.work) }
                if parts.other >= 60 { item(HomeTheme.rest, "Hors travail", parts.other) }
                if parts.unclassified >= 60 { item(HomeTheme.unclassified, "À classer", parts.unclassified) }
                if parts.health >= 60 { item(HomeTheme.health, "Santé", parts.health) }
            }
            Spacer(minLength: 0)
            if let text = summary?.incompleteText { Text(text).homeText(12, HomeTheme.muted).lineLimit(1) }
            if let series {
                HStack(spacing: 6) {
                    Text("Série").homeText(12, HomeTheme.muted)
                    Text(series).homeText(12, .semibold, HomeTheme.ink)
                }.lineLimit(1).fixedSize().padding(.leading, 4).accessibilityElement(children: .combine)
                    .help(score == nil ? "" : "Une journée compte quand tu fais au moins une habitude prévue ce jour-là.")
            }
        }
        .frame(height: 24)
    }
    private func item(_ color: Color, _ name: String, _ seconds: TimeInterval) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(name).homeText(12, HomeTheme.muted)
            Text(GoalongAnalyticsFormatting.duration(seconds)).homeText(12, .semibold, HomeTheme.ink).monospacedDigit()
        }
        .lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }
}

/// The tubes, their scale and their labels.
struct HomeChart: View {
    let summary: HomeSummary?
    let period: HomePeriod
    let height: CGFloat
    let onOpen: (Date) -> Void
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @State private var grown = false
    @State private var hovered: Date?

    private var shown: HomePeriod { summary?.period ?? period }
    private var gap: CGFloat { shown == .week ? 12 : shown == .today ? 4 : 2 }
    private var width: CGFloat { shown == .month ? 8 : 14 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let summary {
                rule(summary.topLabel, y: 0)
                rule(summary.halfLabel, y: height / 2)
            }
            HStack(alignment: .top, spacing: gap) {
                if let summary {
                    ForEach(summary.bars) { bar in column(bar, top: summary.top) }
                } else {
                    ForEach(0..<(period == .today ? 18 : period.rawValue), id: \.self) { _ in
                        tube(nil, top: 1).frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.leading, 34)
        }
        .frame(minHeight: height + (shown == .week ? 41 : 25), alignment: .top)
        .onAppearWhenShown {
            guard !grown else { return }
            if reduceMotion { grown = true } else { withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.65)) { grown = true } }
        }
    }

    private func rule(_ label: String, y: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(label).homeText(10, HomeTheme.muted).lineLimit(1).fixedSize().frame(width: 26, alignment: .leading)
            Path { path in path.move(to: .zero); path.addLine(to: CGPoint(x: 4_000, y: 0)) }
                .stroke(HomeTheme.border, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(height: 1).clipped()
        }
        .frame(height: 12).offset(y: y - 6).accessibilityHidden(true)
    }

    private func column(_ bar: HomeSummary.Bar, top: TimeInterval) -> some View {
        let hourly = shown == .today, inert = bar.measure == .none || bar.measure == .future
        return Button { onOpen(bar.id) } label: {
            VStack(spacing: 0) {
                tube(bar, top: top)
                    .overlay {
                        if hovered == bar.id {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(HomeTheme.lineMark, lineWidth: 1).padding(-3)
                        }
                    }
                Text(bar.label)
                    .homeText(shown == .week ? 12 : 11, bar.isCurrent ? .semibold : shown == .week ? .medium : .regular,
                              bar.isCurrent ? HomeTheme.strong : HomeTheme.muted)
                    .fixedSize().frame(width: 1, height: 15).padding(.top, 10)
                if shown == .week {
                    Text(Self.caption(bar, inEmptyPeriod: summary?.isEmpty == true)).homeText(11, bar.isCurrent ? HomeTheme.ink : HomeTheme.muted)
                        .monospacedDigit().lineLimit(1).fixedSize().frame(width: 1, height: 14).padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(HomeColumnButtonStyle()).disabled(inert)
        .overlay(alignment: .top) {
            if hovered == bar.id, !inert {
                HomeBarTip(bar: bar).fixedSize().alignmentGuide(.top) { $0[.bottom] + 8 }.allowsHitTesting(false)
            }
        }
        .zIndex(hovered == bar.id ? 1 : 0)
        .onHover { inside in hovered = inside ? bar.id : hovered == bar.id ? nil : hovered }
        .accessibilityLabel(Self.spoken(bar)).accessibilityHidden(hourly && inert)
        .accessibilityHint(inert ? "" : "Ouvre cette journée dans le Journal")
    }

    /// Bottom to top: work, other, still to classify, then the workouts. A day with a hole keeps its real time inside a dashed tube.
    private func tube(_ bar: HomeSummary.Bar?, top: TimeInterval) -> some View {
        let parts = bar?.parts ?? .init()
        func length(_ seconds: TimeInterval) -> CGFloat { grown ? height * CGFloat(min(1, max(0, seconds / top))) : 0 }
        return ZStack(alignment: .bottom) {
            HomeTheme.track.opacity(bar?.measure == HomeSummary.Measure.none ? 0 : 1)
            VStack(spacing: 0) {
                HomeTheme.health.frame(height: length(parts.health))
                HomeTheme.unclassified.frame(height: length(parts.unclassified))
                HomeTheme.rest.frame(height: length(parts.other))
                HomeTheme.lime.frame(height: length(parts.work))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            if bar?.measure == .incomplete || bar?.measure == HomeSummary.Measure.none {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(HomeTheme.lineMark, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
    }

    /// « Non mesuré » names the exception of a measured week; seven of them would only repeat the title.
    static func caption(_ bar: HomeSummary.Bar, inEmptyPeriod: Bool) -> String {
        if bar.measure == .none { return inEmptyPeriod ? "–" : "Non mesuré" }
        // A hole is not a zero.
        if bar.measure == .incomplete, bar.parts.total < 60 { return "Incomplet" }
        return GoalongAnalyticsFormatting.duration(bar.parts.total)
    }

    /// « 1 h 25 de santé », never counted in the time of the Mac. Nil: no workout.
    private static func health(_ parts: HomeSummary.Parts) -> String? {
        parts.health >= 60 ? GoalongAnalyticsFormatting.duration(parts.health) + " de santé" : nil
    }
    /// « 7 h 29 sur le Mac · 1 h 25 de santé ».
    static func both(_ parts: HomeSummary.Parts) -> String {
        [GoalongAnalyticsFormatting.duration(parts.total) + " sur le Mac", health(parts)].compactMap { $0 }.joined(separator: " · ")
    }
    static func spoken(_ bar: HomeSummary.Bar) -> String {
        guard bar.measure != .none else { return "\(bar.fullLabel) : non mesuré" + (health(bar.parts).map { " · " + $0 } ?? "") }
        return "\(bar.fullLabel) : \(both(bar.parts)). Travail : \(GoalongAnalyticsFormatting.duration(bar.parts.work))" + (bar.measure == .incomplete ? ". Mesure incomplète" : "")
    }
}

/// A day without a measure is not clickable, and its name stays as readable as the others.
private struct HomeColumnButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct HomeBarTip: View {
    let bar: HomeSummary.Bar
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(bar.fullLabel).homeText(12, .semibold, HomeTheme.ink)
            Text(HomeChart.both(bar.parts)).homeText(12, HomeTheme.soft).monospacedDigit()
            if bar.parts.work >= 60 { row(HomeTheme.lime, "Travail", bar.parts.work) }
            if bar.parts.other >= 60 { row(HomeTheme.rest, "Hors travail", bar.parts.other) }
            if bar.parts.unclassified >= 60 { row(HomeTheme.unclassified, "À classer", bar.parts.unclassified) }
            if bar.parts.health >= 60 { row(HomeTheme.health, "Santé", bar.parts.health) }
            if bar.measure == .incomplete { Text("Mesure incomplète").homeText(11, HomeTheme.muted) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.card).shadow(color: HomeTheme.shadow, radius: 8, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityHidden(true)
    }
    private func row(_ color: Color, _ name: String, _ seconds: TimeInterval) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 8, height: 8)
            Text(name).homeText(12, HomeTheme.muted)
            Spacer(minLength: 16)
            Text(GoalongAnalyticsFormatting.duration(seconds)).homeText(12, .medium, HomeTheme.ink).monospacedDigit()
        }
    }
}
#endif
