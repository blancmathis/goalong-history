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

/// One column per period, or a line when the measure is a mean, and the dashed line of the habit behind them.
struct JournalTrendChart: View {
    let series: JournalTrendSeries
    let height: CGFloat
    /// Room above and under the columns that answers the pointer too.
    var above: CGFloat = 0
    var under: CGFloat = 0
    let barWidth: CGFloat
    var chosen: Int?
    let onHover: (Int, Bool) -> Void
    let onPick: (Int) -> Void

    /// How high a value stands, in points. A column starts at zero; a line keeps 22 % of its own height above and under it.
    private func level(_ value: Double) -> CGFloat {
        let values = series.columns.compactMap(\.value) + (series.usual.map { [$0] } ?? [])
        guard let low = values.min(), let high = values.max() else { return 0 }
        guard series.data.isLine else { return value > 0 ? max(2, height * CGFloat(value / max(1, high * 1.05))) : 0 }
        guard high > low else { return height / 2 }
        return height * CGFloat(((value - low) / (high - low) + 0.22) / 1.44)
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(series.columns.enumerated()), id: \.offset) { index, column in
                Button { onPick(index) } label: {
                    ZStack(alignment: .bottom) {
                        Color.clear
                        if let value = column.value, !series.data.isLine {
                            UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous).fill(series.data.color)
                                .frame(width: barWidth, height: level(value))
                        }
                    }
                    .padding(.top, above).padding(.bottom, under)
                    .frame(maxWidth: .infinity).frame(height: above + height + under).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!column.isRead)
                .onHover { onHover(index, $0) }
                .help(column.isRead ? column.spoken : "")
                .accessibilityLabel(column.spoken).accessibilityHidden(!column.isRead && index > 0) // « Lecture en cours » once
                .accessibilityAddTraits(chosen == index ? .isSelected : [])
            }
        }
        .background { if series.data.isLine { line } }
        .background(alignment: .bottom) {
            if let usual = series.usual {
                JournalDashedLine().padding(.bottom, under + level(usual))
            }
        }
    }

    /// A period without a value has no point: the line joins its neighbours.
    private var line: some View {
        GeometryReader { area in
            let step = area.size.width / CGFloat(max(1, series.columns.count))
            let points: [CGPoint] = series.columns.enumerated().compactMap { index, column in
                column.value.map { CGPoint(x: step * (CGFloat(index) + 0.5), y: above + height - level($0)) }
            }
            ZStack {
                if points.count > 1 {
                    Path { $0.addLines(points) }.stroke(series.data.color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    ZStack {
                        Circle().fill(HomeTheme.card).frame(width: 12, height: 12)
                        Circle().fill(series.data.color).frame(width: 8, height: 8)
                    }
                    .position(point)
                }
            }
        }
        .accessibilityHidden(true)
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

/// The Monday of each week, or the name of each month; the one read is written strong.
struct JournalTrendAxis: View {
    let starts: [Date?]
    let read: Int
    let onHover: (Int, Bool) -> Void
    /// Nil: a date is only a label.
    var onPick: ((Int) -> Void)?
    var period = JournalTrendPeriod.week

    /// One date in two when they would touch, the last one always.
    static func skips(_ labels: [String], width: CGFloat) -> Bool {
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let widest = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return widest + 4 > width / CGFloat(max(1, labels.count))
    }

    var body: some View {
        GeometryReader { area in dates(everyOther: Self.skips(starts.map { $0.map { JournalTrendsText.axis($0, period: period) } ?? "" }, width: area.size.width)) }
            .frame(height: 31).accessibilityHidden(true)
    }

    private func dates(everyOther: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(starts.enumerated()), id: \.offset) { index, start in
                let shown = index == read || !everyOther || ((starts.count - 1 - index) % 2 == 0 && abs(index - read) > 1)
                Text(shown ? start.map { JournalTrendsText.axis($0, period: period) } ?? " " : " ")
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

/// « Tes données »: one line per measure, all of them read on the same period.
struct JournalTrendsSummaryCard: View {
    let series: [JournalTrendSeries]
    /// The weeks of « Entraînement », drawn as boxes. Nil over a year: columns.
    var boxes: TrainingHistory?
    let starts: [Date?]
    let period: JournalTrendPeriod
    let isNarrow: Bool
    /// « Choisir les données »; nil when there is nothing to choose.
    var onChoose: (() -> Void)?
    /// The measure, and the period when a column was clicked.
    let onOpen: (JournalTrendData, Int?) -> Void
    @State private var hovered: Int?

    private var last: Int { max(0, starts.count - 1) }
    private var read: Int { min(hovered ?? last, last) }
    private var nameWidth: CGFloat { isNarrow ? 144 : 176 }
    private var valueWidth: CGFloat { isNarrow ? 92 : 184 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Tes données").homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let onChoose {
                    Button("Choisir les données", action: onChoose).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("trends-choose")
                }
            }
            .frame(height: 20).padding(.bottom, 14)
            VStack(spacing: 0) {
                ForEach(series) { one in
                    HomeLine()
                    row(one)
                }
                JournalTrendAxis(starts: starts, read: read, onHover: hover, period: period)
                    .padding(.leading, nameWidth).padding(.trailing, valueWidth)
            }
            .background { JournalTrendBand(index: read, count: starts.count, leading: nameWidth, trailing: valueWidth) }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 24).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("trends-summary")
    }

    /// Leaving a column after entering the next one changes nothing.
    private func hover(_ index: Int, _ inside: Bool) { if inside { hovered = index } else if hovered == index { hovered = nil } }

    private func row(_ one: JournalTrendSeries) -> some View {
        let column = one.columns.indices.contains(read) ? one.columns[read] : .reading
        let title = one.data.title, caption = one.data.caption(period)
        return HStack(spacing: 0) {
            Button { onOpen(one.data, nil) } label: { name(title, caption) }
                .buttonStyle(.plain).accessibilityLabel("\(title), \(caption)").accessibilityHint("Ouvre le détail")
                .accessibilityIdentifier("trends-open-\(one.data.rawValue)")
            if one.data == .training, let boxes {
                TrainingBoxes(history: boxes, starts: starts.compactMap { $0 }.count == boxes.weeks.count ? starts.compactMap { $0 } : boxes.weeks.map { $0?.start ?? .distantPast },
                              height: 38, above: 12, under: 12, width: 14, gap: 1.5, tallest: 5, onHover: hover, onPick: { onOpen(.training, $0) })
            } else {
                JournalTrendChart(series: one, height: 38, above: 12, under: 12, barWidth: 14, onHover: hover, onPick: { onOpen(one.data, $0) })
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(column.figure).homeText(17, .semibold, tracking: -0.3, HomeTheme.ink).monospacedDigit()
                if let note = isNarrow ? column.shortNote : column.note {
                    Text(note).homeText(12, HomeTheme.muted).minimumScaleFactor(0.9)
                }
            }
            .lineLimit(1).frame(width: valueWidth, height: 62, alignment: .trailing)
            // The whole line opens the measure; the name is its button.
            .contentShape(Rectangle()).onTapGesture { onOpen(one.data, nil) }
            .accessibilityElement(children: .combine)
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
}

// MARK: One subject

/// The measure chosen: its figure for the period read, what changed, its columns, and another measure under them to compare.
struct JournalTrendsMetricCard: View {
    let options: [JournalTrendData]
    let series: JournalTrendSeries
    /// What « Comparer avec » offers; empty: no menu.
    var others: [JournalTrendData] = []
    var compared: JournalTrendSeries?
    let starts: [Date?]
    let period: JournalTrendPeriod
    let isNarrow: Bool
    let chosen: Int?
    let onData: (JournalTrendData) -> Void
    var onCompare: (JournalTrendData?) -> Void = { _ in }
    let onPick: (Int) -> Void
    @State private var hovered: Int?

    private var read: Int { min(hovered ?? chosen ?? .max, max(0, starts.count - 1)) }
    private func hover(_ index: Int, _ inside: Bool) { if inside { hovered = index } else if hovered == index { hovered = nil } }
    private func column(_ series: JournalTrendSeries) -> JournalTrendSeries.Column {
        series.columns.indices.contains(read) ? series.columns[read] : .reading
    }

    var body: some View {
        let column = column(series)
        VStack(alignment: .leading, spacing: 0) {
            JournalSegments(label: "Donnée", values: options, selected: series.data, title: \.title, onSelect: onData)
            Group {
                if isNarrow {
                    VStack(alignment: .leading, spacing: 10) { figure(column); sentence }
                } else {
                    HStack(alignment: .bottom, spacing: 24) {
                        figure(column).frame(width: 353, alignment: .leading)
                        sentence.frame(maxWidth: 370, minHeight: 44, alignment: .bottomLeading)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.top, 20).padding(.bottom, 13)
            VStack(spacing: 0) {
                JournalTrendChart(series: series, height: 150, above: 10, barWidth: 26, chosen: chosen, onHover: hover, onPick: onPick)
                if let compared { second(compared) }
                JournalTrendAxis(starts: starts, read: read, onHover: hover, onPick: onPick, period: period)
            }
            .background { JournalTrendBand(index: read, count: starts.count, strong: chosen == read) }
            foot(column).padding(.top, 10)
        }
        .padding(.horizontal, 28).padding(.vertical, 18).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("trends-metric")
    }

    private func figure(_ column: JournalTrendSeries.Column) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(column.figure).homeText(32, .semibold, tracking: -0.8, HomeTheme.strong).monospacedDigit()
                if let scale = series.data.scale, column.value != nil { Text(scale).homeText(15, .medium, HomeTheme.muted) }
            }
            Text(column.detail).homeText(12, HomeTheme.muted)
        }
        .lineLimit(1).accessibilityElement(children: .combine)
    }
    @ViewBuilder private var sentence: some View {
        if let text = series.sentence {
            (Text(text.before) + Text(text.figure).fontWeight(.semibold).foregroundColor(HomeTheme.ink) + Text(text.after))
                .homeText(14, HomeTheme.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("trends-change")
        } else { Text(" ").homeText(14, HomeTheme.body) }
    }

    /// The measure compared, on the same columns.
    private func second(_ compared: JournalTrendSeries) -> some View {
        let column = column(compared)
        return VStack(alignment: .leading, spacing: 0) {
            HomeLine().padding(.top, 18)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(compared.data.title).homeText(13, .medium, HomeTheme.ink)
                Text(column.figure).homeText(15, .semibold, tracking: -0.2, HomeTheme.ink).monospacedDigit()
                if let scale = compared.data.scale, column.value != nil { Text(scale).homeText(12, HomeTheme.muted) }
                if let note = column.note { Text(note).homeText(12, HomeTheme.muted) }
            }
            .lineLimit(1).frame(height: 48).accessibilityElement(children: .combine).accessibilityIdentifier("trends-compared")
            JournalTrendChart(series: compared, height: 38, above: 4, under: 8, barWidth: 26, chosen: chosen, onHover: hover, onPick: onPick)
        }
    }

    private func foot(_ column: JournalTrendSeries.Column) -> some View {
        HStack(spacing: 8) {
            if !others.isEmpty { menu }
            if compared == nil {
                Text(column.measured ?? " ").padding(.leading, others.isEmpty ? 0 : 8)
            }
            Spacer(minLength: 8)
            if let compared {
                let text = JournalTrendLink(series, compared).sentence(period)
                (Text(text.before) + Text(text.figure).fontWeight(.semibold).foregroundColor(HomeTheme.ink) + Text(text.after))
                    .homeText(13, HomeTheme.body).minimumScaleFactor(0.85).accessibilityIdentifier("trends-link")
            } else if series.usual != nil {
                JournalDashedLine().frame(width: 17)
                Text("Habituel pour toi")
            }
        }
        .homeText(12, HomeTheme.muted).lineLimit(1).frame(height: 27)
    }
    private var menu: some View {
        HStack(spacing: 8) {
            Text("Comparer avec").fixedSize().accessibilityHidden(true)
            Menu {
                Picker("Comparer avec", selection: Binding(get: { compared?.data }, set: { onCompare($0) })) {
                    Text("Rien").tag(JournalTrendData?.none)
                    ForEach(others) { Text($0.title).tag(JournalTrendData?.some($0)) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 8) {
                    Text(compared?.data.title ?? "Rien").homeText(12, HomeTheme.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    HomeIcon(path: HomeIcons.chevron, size: 11, stroke: 2).foregroundStyle(HomeTheme.muted).rotationEffect(.degrees(90))
                }
                .padding(.horizontal, 10).frame(width: 145, height: 27)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Comparer avec").accessibilityValue(compared?.data.title ?? "Rien").accessibilityIdentifier("trends-compare")
        }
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
    /// « Classer », on this application or this site first when one was clicked.
    let onClarify: (GoalongTrendDay.Use?) -> Void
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
                legend(rows)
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
            Text("· " + (week.map { range.period.name($0.start) } ?? range.caption)).homeText(12, HomeTheme.muted)
        }
        .lineLimit(1).fixedSize()
    }
    @ViewBuilder private var reset: some View {
        if week != nil {
            Button(action: onShowAll) {
                HStack(spacing: 4) { Text("Tout afficher"); HomeIcon(path: HomeIcons.close, size: 9, stroke: 2.4) }
            }
            .buttonStyle(HomeLinkButtonStyle()).help("Revenir à \(range.period.all)").accessibilityIdentifier("trends-show-all")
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
        } else if case .use(let use) = row.kind, row.parts.unclassified >= 60 {
            Button { onClarify(use) } label: { line(row, longest: longest) }
                .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 10)).help("Classer : travail ou hors travail")
                .accessibilityHint("Ouvre Classer").accessibilityIdentifier("trends-classify")
        } else { line(row, longest: longest) }
    }

    /// What the colours of the bars mean; only those drawn.
    private func legend(_ rows: [GoalongTrends.Row]) -> some View {
        HStack(spacing: 16) {
            if rows.contains(where: { $0.parts.work > 0 }) { key(HomeTheme.lime, "Travail") }
            if rows.contains(where: { $0.parts.other > 0 }) { key(HomeTheme.rest, "Hors travail") }
            if rows.contains(where: { $0.parts.unclassified > 0 }) { key(HomeTheme.unclassified, "À classer") }
        }
        .padding(.top, 10).accessibilityElement(children: .combine).accessibilityIdentifier("trends-list-legend")
    }
    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 8, height: 8)
            Text(text).homeText(12, HomeTheme.muted).lineLimit(1)
        }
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
                    Button("Préciser") { onClarify(nil) }.buttonStyle(HomeSecondaryButtonStyle())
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
