#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// The choices of the page: a hollow bar, the chosen one raised. Same drawing as the tabs of the Journal.
struct JournalSegments<Value: Hashable & Identifiable>: View {
    let label: String
    let values: [Value]
    let selected: Value
    let title: (Value) -> String
    let onSelect: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values) { value in
                let on = value == selected
                Button { if !on { onSelect(value) } } label: {
                    Text(title(value)).homeText(12, .medium, on ? HomeTheme.ink : HomeTheme.muted).lineLimit(1).fixedSize()
                        .padding(.horizontal, 11).frame(height: 25)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.thumb)
                                    .shadow(color: HomeTheme.shadow, radius: 1, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(HomeTheme.sidebar))
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

/// One column per week, and the dashed line of the habit behind them.
struct JournalTrendBars: View {
    let trends: GoalongTrends
    let metric: GoalongTrendMetric
    let height: CGFloat
    /// Room above and under the bars that answers the pointer too.
    var above: CGFloat = 0
    var under: CGFloat = 0
    let barWidth: CGFloat
    var chosen: Int?
    let onHover: (Int, Bool) -> Void
    let onPick: (Int) -> Void

    private var top: TimeInterval {
        max(1, max(trends.read.compactMap { $0.value(metric).seconds }.max() ?? 0, trends.usual(metric) ?? 0) * 1.05)
    }
    private func length(_ seconds: TimeInterval) -> CGFloat { seconds > 0 ? max(2, height * CGFloat(seconds / top)) : 0 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(trends.weeks.enumerated()), id: \.offset) { index, week in
                Button { onPick(index) } label: {
                    ZStack(alignment: .bottom) {
                        Color.clear
                        if let seconds = week?.value(metric).seconds {
                            UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous).fill(metric.color)
                                .frame(width: barWidth, height: length(seconds))
                        }
                    }
                    .padding(.top, above).padding(.bottom, under)
                    .frame(maxWidth: .infinity).frame(height: above + height + under).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(week == nil)
                .onHover { onHover(index, $0) }
                .help(week.map { JournalTrendsText.spoken($0, metric) } ?? "")
                .accessibilityLabel(JournalTrendsText.spoken(week, metric)).accessibilityHidden(week == nil && index > 0) // « Lecture en cours » once
                .accessibilityAddTraits(chosen == index ? .isSelected : [])
            }
        }
        .background(alignment: .bottom) {
            if let usual = trends.usual(metric) {
                JournalDashedLine().padding(.bottom, under + length(usual))
            }
        }
    }
}

struct JournalDashedLine: View {
    var body: some View {
        GeometryReader { area in
            Path { path in path.move(to: CGPoint(x: 0, y: 0.5)); path.addLine(to: CGPoint(x: area.size.width, y: 0.5)) }
                .stroke(HomeTheme.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        .frame(height: 1).accessibilityHidden(true)
    }
}

/// The Monday of each week; the week read is written strong.
struct JournalTrendAxis: View {
    let starts: [Date?]
    let read: Int
    let onHover: (Int, Bool) -> Void
    /// Nil: a date is only a label.
    var onPick: ((Int) -> Void)?

    /// One date in two when they would touch, the last one always.
    static func skips(_ labels: [String], width: CGFloat) -> Bool {
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let widest = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return widest + 4 > width / CGFloat(max(1, labels.count))
    }

    var body: some View {
        GeometryReader { area in dates(everyOther: Self.skips(starts.map { $0.map { JournalTrendsText.axis($0) } ?? "" }, width: area.size.width)) }
            .frame(height: 31).accessibilityHidden(true)
    }

    private func dates(everyOther: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(starts.enumerated()), id: \.offset) { index, start in
                let shown = index == read || !everyOther || ((starts.count - 1 - index) % 2 == 0 && abs(index - read) > 1)
                Text(shown ? start.map { JournalTrendsText.axis($0) } ?? " " : " ")
                    .homeText(11, index == read ? .semibold : .regular, index == read ? HomeTheme.ink : HomeTheme.muted)
                    .lineLimit(1).fixedSize().frame(width: 1).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onHover { onHover(index, $0) }
                    .onTapGesture { onPick?(index) }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The ground behind the week read, over the whole height of what it covers.
struct JournalTrendBand: View {
    let index: Int
    let count: Int
    var leading: CGFloat = 0
    var trailing: CGFloat = 0
    var strong = false

    var body: some View {
        GeometryReader { area in
            let column = max(0, area.size.width - leading - trailing) / CGFloat(max(1, count))
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(strong ? HomeTheme.hover : HomeTheme.chip)
                .frame(width: column, height: area.size.height).offset(x: leading + column * CGFloat(index))
        }
        .accessibilityHidden(true)
    }
}

// MARK: Overview

/// « Tes données »: one line per measure, all of them read on the same week.
struct JournalTrendsSummaryCard: View {
    let trends: GoalongTrends
    let starts: [Date?]
    let isNarrow: Bool
    var training: TrainingHistory?
    /// The measure, and the week when a column was clicked.
    let onOpen: (GoalongTrendMetric, Int?) -> Void
    var onTraining: (Int?) -> Void = { _ in }
    @State private var hovered: Int?

    private var last: Int { trends.weeks.count - 1 }
    private var read: Int { min(hovered ?? last, last) }
    private var nameWidth: CGFloat { isNarrow ? 144 : 176 }
    private var valueWidth: CGFloat { isNarrow ? 92 : 172 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Tes données").homeText(14, .semibold, HomeTheme.ink).frame(height: 20).padding(.bottom, 14)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(GoalongTrendMetric.allCases) { metric in
                    HomeLine()
                    row(metric)
                }
                if let training { HomeLine(); row(training) }
                JournalTrendAxis(starts: starts, read: read, onHover: hover)
                    .padding(.leading, nameWidth).padding(.trailing, valueWidth)
            }
            .background { JournalTrendBand(index: read, count: trends.weeks.count, leading: nameWidth, trailing: valueWidth) }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 24).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("trends-summary")
    }

    /// Leaving a column after entering the next one changes nothing.
    private func hover(_ index: Int, _ inside: Bool) { if inside { hovered = index } else if hovered == index { hovered = nil } }

    /// « Entraînement »: the boxes of the workouts, on the same week as the lines above.
    private func row(_ training: TrainingHistory) -> some View {
        let week = training.weeks.indices.contains(read) ? training.weeks[read] : nil
        return HStack(spacing: 0) {
            Button { onTraining(nil) } label: { name("Entraînement", "séances faites") }
                .buttonStyle(.plain).accessibilityLabel("Entraînement, séances faites").accessibilityHint("Ouvre le détail").accessibilityIdentifier("trends-open-training")
            TrainingBoxes(history: training, starts: starts.compactMap { $0 }.count == training.weeks.count ? starts.compactMap { $0 } : training.weeks.map { $0?.start ?? .distantPast },
                          height: 38, above: 12, under: 12, width: 14, gap: 1.5, tallest: 5, onHover: hover, onPick: { onTraining($0) })
            VStack(alignment: .trailing, spacing: 2) {
                Text(TrainingHistoryText.value(week, .sessions)).homeText(17, .semibold, tracking: -0.3, HomeTheme.ink).monospacedDigit()
                Text(isNarrow ? (week?.isCurrent == true ? "jusqu’ici" : " ") : TrainingHistoryText.note(week, .sessions, usual: training.usual(.sessions))).homeText(12, HomeTheme.muted).minimumScaleFactor(0.9)
            }
            .lineLimit(1).frame(width: valueWidth, alignment: .trailing).accessibilityElement(children: .combine)
        }
        .frame(height: 62)
    }
    private func name(_ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title).homeText(13, .medium, HomeTheme.ink)
                HomeIcon(path: HomeIcons.chevron, size: 11, stroke: 2).foregroundStyle(HomeTheme.muted)
            }
            Text(caption).homeText(12, HomeTheme.muted)
        }
        .lineLimit(1).fixedSize().frame(width: nameWidth, height: 62, alignment: .leading).contentShape(Rectangle())
    }

    private func row(_ metric: GoalongTrendMetric) -> some View {
        let week = trends.weeks[read]
        return HStack(spacing: 0) {
            Button { onOpen(metric, nil) } label: { name(metric.title, metric.caption) }
            .buttonStyle(.plain).accessibilityLabel("\(metric.title), \(metric.caption)").accessibilityHint("Ouvre le détail")
            .accessibilityIdentifier("trends-open-\(metric.rawValue)")
            JournalTrendBars(trends: trends, metric: metric, height: 38, above: 12, under: 12, barWidth: 14,
                             onHover: hover, onPick: { onOpen(metric, $0) })
            VStack(alignment: .trailing, spacing: 2) {
                Text(JournalTrendsText.value(week, metric)).homeText(17, .semibold, tracking: -0.3, HomeTheme.ink).monospacedDigit()
                if let note = JournalTrendsText.note(week, metric, usual: trends.usual(metric), short: isNarrow) {
                    Text(note).homeText(12, HomeTheme.muted).minimumScaleFactor(0.9)
                }
            }
            .lineLimit(1).frame(width: valueWidth, alignment: .trailing)
            .accessibilityElement(children: .combine)
        }
        .frame(height: 62)
    }
}

// MARK: One subject

/// The measure chosen: its figure for the week read, what changed over the weeks, its columns.
struct JournalTrendsMetricCard: View {
    let trends: GoalongTrends
    let starts: [Date?]
    let isNarrow: Bool
    let metric: GoalongTrendMetric
    let chosen: Int?
    let onMetric: (GoalongTrendMetric) -> Void
    let onPick: (Int) -> Void
    @State private var hovered: Int?

    private var read: Int { min(hovered ?? chosen ?? .max, trends.weeks.count - 1) }
    private func hover(_ index: Int, _ inside: Bool) { if inside { hovered = index } else if hovered == index { hovered = nil } }

    var body: some View {
        let week = trends.weeks[read]
        VStack(alignment: .leading, spacing: 0) {
            JournalSegments(label: "Donnée", values: GoalongTrendMetric.allCases, selected: metric, title: \.title, onSelect: onMetric)
            Group {
                if isNarrow {
                    VStack(alignment: .leading, spacing: 10) { figure(week); sentence }
                } else {
                    HStack(alignment: .bottom, spacing: 24) {
                        figure(week).frame(width: 353, alignment: .leading)
                        sentence.frame(maxWidth: 370, minHeight: 44, alignment: .bottomLeading)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.top, 20).padding(.bottom, 13)
            VStack(spacing: 0) {
                JournalTrendBars(trends: trends, metric: metric, height: 150, above: 10, barWidth: 26, chosen: chosen,
                                 onHover: hover, onPick: onPick)
                JournalTrendAxis(starts: starts, read: read, onHover: hover, onPick: onPick)
            }
            .background { JournalTrendBand(index: read, count: trends.weeks.count, strong: chosen == read) }
            HStack(spacing: 8) {
                Text(JournalTrendsText.measured(week) ?? " ")
                Spacer(minLength: 8)
                if trends.usual(metric) != nil {
                    JournalDashedLine().frame(width: 17)
                    Text("Habituel pour toi")
                }
            }
            .homeText(12, HomeTheme.muted).lineLimit(1).frame(height: 27).padding(.top, 10)
        }
        .padding(.horizontal, 28).padding(.vertical, 18).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("trends-metric")
    }

    private func figure(_ week: GoalongTrendWeek?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(JournalTrendsText.value(week, metric)).homeText(32, .semibold, tracking: -0.8, HomeTheme.strong).monospacedDigit()
            Text(JournalTrendsText.detail(week, metric, usual: trends.usual(metric))).homeText(12, HomeTheme.muted)
        }
        .lineLimit(1).accessibilityElement(children: .combine)
    }
    @ViewBuilder private var sentence: some View {
        if let text = JournalTrendsText.change(trends, metric) {
            (Text(text.before) + Text(text.figure).fontWeight(.semibold).foregroundColor(HomeTheme.ink) + Text(text.after))
                .homeText(14, HomeTheme.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("trends-change")
        } else { Text(" ").homeText(14, HomeTheme.body) }
    }
}

/// « Où est passé ton temps »: the measured time, by task, application, site or day.
struct JournalTrendsListCard: View {
    static let limit = 8
    let trends: GoalongTrends
    let range: JournalTrendsRange
    /// The week chosen above; nil for all of them.
    let week: GoalongTrendWeek?
    let isNarrow: Bool
    let now: Date
    @Binding var grouping: GoalongTrends.Grouping
    let onShowAll: () -> Void
    let onDay: (Date) -> Void
    let onClarify: () -> Void
    @State private var expanded = false

    var body: some View {
        let rows = GoalongTrends.rows(week?.days ?? trends.read.flatMap(\.days), by: grouping)
        let named = rows.filter { !$0.isRemainder }
        let cut = !expanded && named.count > Self.limit
        let shown = (cut ? Array(named.prefix(Self.limit)) : named) + rows.filter(\.isRemainder)
        let longest = rows.map(\.parts.total).max() ?? 1
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { title; Spacer(minLength: 12); reset; groupings }
                VStack(alignment: .leading, spacing: 12) { title; HStack(spacing: 12) { groupings; Spacer(minLength: 0); reset } }
            }
            .padding(.bottom, 11)
            if rows.isEmpty {
                Text(empty).homeText(13, HomeTheme.muted).frame(maxWidth: .infinity).padding(.vertical, 28)
                    .accessibilityIdentifier("trends-list-empty")
            } else {
                VStack(spacing: 0) { ForEach(shown) { row($0, longest: longest) } }
                if cut || (expanded && named.count > Self.limit) {
                    Button(cut ? "Tout voir (\(named.count))" : "Voir moins") { expanded.toggle() }
                        .buttonStyle(HomeLinkButtonStyle()).frame(maxWidth: .infinity).padding(.vertical, 6)
                        .accessibilityIdentifier("trends-list-more")
                }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 18).homeCard(shadow: true)
        .onChange(of: grouping) { _ in expanded = false }
        .onChange(of: week?.start) { _ in expanded = false }
        .accessibilityElement(children: .contain).accessibilityIdentifier("trends-list")
    }

    private var title: some View {
        HStack(spacing: 4) {
            Text("Où est passé ton temps").homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Text("· " + (week.map { JournalTrendsText.week($0.start) } ?? range.caption)).homeText(12, HomeTheme.muted)
        }
        .lineLimit(1).fixedSize()
    }
    @ViewBuilder private var reset: some View {
        if week != nil {
            Button(action: onShowAll) {
                HStack(spacing: 4) { Text("Tout afficher"); HomeIcon(path: HomeIcons.close, size: 9, stroke: 2.4) }
            }
            .buttonStyle(HomeLinkButtonStyle()).help("Revenir à toutes les semaines").accessibilityIdentifier("trends-show-all")
        }
    }
    private var groupings: some View {
        JournalSegments(label: "Ranger par", values: GoalongTrends.Grouping.allCases, selected: grouping, title: \.title) { grouping = $0 }
    }
    private var empty: String {
        if !trends.isRead, week == nil { return "Lecture en cours…" }
        return grouping == .website ? "Aucun site mesuré." : "Rien d’enregistré."
    }

    @ViewBuilder private func row(_ row: GoalongTrends.Row, longest: TimeInterval) -> some View {
        if case .day(let date) = row.kind {
            Button { onDay(date) } label: { line(row, longest: longest) }
                .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 10)).accessibilityHint("Ouvre cette journée dans le Journal")
        } else { line(row, longest: longest) }
    }

    private func line(_ row: GoalongTrends.Row, longest: TimeInterval) -> some View {
        let caption = JournalTrendsText.caption(row, now: now)
        let grey = row.parts.work <= 0
        return HStack(spacing: 0) {
            HStack(spacing: 10) {
                if case .use(let use) = row.kind {
                    GoalongActivityUsageIcon(item: GoalongActivityUsageItem(id: use.id, name: use.name, bundleIdentifier: use.bundleIdentifier,
                                                                            isWebsite: use.isWebsite, seconds: row.parts.total), size: 28)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(JournalTrendsText.name(row)).homeText(13, grey ? .regular : .medium, grey ? HomeTheme.muted : HomeTheme.ink).lineLimit(1)
                        .help(JournalTrendsText.name(row))
                    if let caption { Text(caption).homeText(11, HomeTheme.muted).lineLimit(1) }
                }
                if row.kind == .unclassified {
                    Button("Préciser", action: onClarify).buttonStyle(HomeSecondaryButtonStyle())
                        .accessibilityIdentifier("trends-clarify")
                }
            }
            .frame(width: isNarrow ? 180 : 196, alignment: .leading).padding(.trailing, 22)
            GeometryReader { area in
                let scale = area.size.width / CGFloat(max(1, longest))
                HStack(spacing: 0) {
                    HomeTheme.lime.frame(width: scale * CGFloat(row.parts.work))
                    HomeTheme.rest.frame(width: scale * CGFloat(row.parts.other))
                    HomeTheme.unclassified.frame(width: scale * CGFloat(row.parts.unclassified))
                    Spacer(minLength: 0)
                }
                .background(HomeTheme.track)
            }
            .frame(height: 6).clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous)).accessibilityHidden(true)
            Text(JournalTrendsText.duration(row.parts.total)).homeText(13, grey ? .regular : .medium, grey ? HomeTheme.muted : HomeTheme.ink)
                .monospacedDigit().lineLimit(1).frame(width: 72, alignment: .trailing).padding(.leading, 18)
        }
        .frame(height: 45).accessibilityElement(children: row.kind == .unclassified ? .contain : .combine)
    }
}
#endif
