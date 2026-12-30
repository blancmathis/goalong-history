#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// Colours of what a time counts for. Lime is work and nothing else.
enum JournalTone {
    static func color(_ kind: GoalongLocalAnalytics.Kind) -> Color {
        switch kind {
        case .work: return HomeTheme.lime
        case .other: return HomeTheme.rest
        default: return HomeTheme.unclassified
        }
    }
}

/// The recording stopped or paused and nothing came since: « 14:32 – maintenant ».
struct JournalOngoing: Equatable {
    let start: Date
    let kind: GoalongDayBlocks.GapKind
}

// MARK: Band

/// The day from its first hour to now, one colour per window. Drawn in one canvas: a busy day has hundreds of them.
struct JournalBand: View {
    let day: Date
    let rows: [GoalongDayBlocks.Row]
    let ongoing: JournalOngoing?
    let end: Date
    /// « 17:12 » in ink: the day is still going.
    let isToday: Bool
    /// What the person said of a gap, by its start.
    var names: [Date: String] = [:]
    @State private var pointed: CGFloat?
    private static let height: CGFloat = 22

    private var start: Date {
        GoalongDayBlocks.scaleStart(day: day, firstActivity: rows.first?.start, calendar: .current)
    }

    var body: some View {
        let start = start, end = max(end, start.addingTimeInterval(3_600)), span = end.timeIntervalSince(start)
        GeometryReader { area in
            let width = area.size.width
            VStack(alignment: .leading, spacing: 8) {
                Canvas { context, size in draw(&context, size, start, span) }
                    .frame(height: Self.height)
                    .background(HomeTheme.track.opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .onContinuousHover { phase in
                        if case let .active(point) = phase { pointed = point.x } else { pointed = nil }
                    }
                    .overlay(alignment: .topLeading) { tooltip(width, start, span) }
                hours(width, start, end, span)
            }
        }
        .frame(height: Self.height + 8 + 14)
        .accessibilityElement(children: .ignore).accessibilityLabel("Chronologie")
        .accessibilityValue("De \(GoalongUIFormat.time(start)) à \(GoalongUIFormat.time(end))")
        .accessibilityIdentifier("journal-band")
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ start: Date, _ span: TimeInterval) {
        func x(_ date: Date) -> CGFloat { size.width * min(1, max(0, date.timeIntervalSince(start) / span)) }
        func rect(_ from: Date, _ to: Date) -> CGRect { CGRect(x: x(from), y: 0, width: max(0, x(to) - x(from)), height: size.height) }
        for row in rows {
            switch row {
            case let .block(block):
                for visit in block.visits {
                    var area = rect(visit.start, visit.end)
                    area.size.width = max(area.width, 0.5)
                    context.fill(Path(area), with: .color(JournalTone.color(visit.kind)))
                }
                for visit in block.visits {
                    let area = rect(visit.start, visit.end)
                    if area.width >= 3 { context.fill(Path(CGRect(x: area.minX, y: 0, width: 1, height: size.height)), with: .color(HomeTheme.card)) }
                }
            case let .gap(gap): hole(&context, rect(gap.start, gap.end), gap.kind)
            }
        }
        if let ongoing { hole(&context, rect(ongoing.start, start.addingTimeInterval(span)), ongoing.kind) }
    }

    /// Off screen: a dashed outline. Private: a full outline. Paused or off: hatched.
    private func hole(_ context: inout GraphicsContext, _ area: CGRect, _ kind: GoalongDayBlocks.GapKind) {
        let inner = area.insetBy(dx: 1, dy: 0.5)
        guard inner.width > 2 else { return }
        let shape = Path(roundedRect: inner, cornerRadius: 3)
        switch kind {
        case .away: context.stroke(shape, with: .color(HomeTheme.lineStrong), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        case .hidden: context.stroke(shape, with: .color(HomeTheme.lineStrong), lineWidth: 1)
        case .paused, .off:
            context.drawLayer { layer in
                layer.clip(to: Path(area))
                layer.fill(Path(area), with: .color(HomeTheme.card))
                var lines = Path()
                for offset in stride(from: area.minX - area.height, to: area.maxX, by: 5) {
                    lines.move(to: CGPoint(x: offset, y: area.maxY)); lines.addLine(to: CGPoint(x: offset + area.height, y: area.minY))
                }
                layer.stroke(lines, with: .color(HomeTheme.lineStrong), lineWidth: 1)
            }
        }
    }

    // MARK: Hours

    struct Mark: Identifiable, Equatable { let date: Date, x: CGFloat; var id: Date { date } }
    /// Whole hours far enough apart to be read, none under the last label.
    static func marks(start: Date, end: Date, width: CGFloat, calendar: Calendar = .current) -> [Mark] {
        let span = end.timeIntervalSince(start)
        guard span > 0, width > 0 else { return [] }
        let hour = width / CGFloat(span / 3_600)
        let step = [1, 2, 3, 4, 6].first { hour * CGFloat($0) >= 52 } ?? 6
        var result: [Mark] = [], date = start
        while date < end {
            let x = width * date.timeIntervalSince(start) / span
            if x <= width - 62 { result.append(Mark(date: date, x: x)) }
            guard let next = calendar.date(byAdding: .hour, value: step, to: date), next > date else { break }
            date = next
        }
        return result
    }

    private func hours(_ width: CGFloat, _ start: Date, _ end: Date, _ span: TimeInterval) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.marks(start: start, end: end, width: width)) { mark in
                Text(GoalongUIFormat.time(mark.date)).homeText(11, HomeTheme.muted).fixedSize()
                    .frame(width: 60, alignment: mark.x < 20 ? .leading : .center).offset(x: mark.x < 20 ? 0 : mark.x - 30)
            }
            Text(GoalongUIFormat.time(end)).homeText(11, isToday ? HomeTheme.ink : HomeTheme.muted).fixedSize()
                .frame(width: width, alignment: .trailing)
        }
        .monospacedDigit().frame(height: 14, alignment: .topLeading)
    }

    // MARK: Pointer

    @ViewBuilder private func tooltip(_ width: CGFloat, _ start: Date, _ span: TimeInterval) -> some View {
        if let pointed, width > 0, let text = name(at: start.addingTimeInterval(span * pointed / width)) {
            Text(text).homeText(12, .medium, HomeTheme.onInk).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.ink))
                .alignmentGuide(.leading) { size in -min(max(0, pointed - size.width / 2), max(0, width - size.width)) }
                .offset(y: -32).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    private func name(at date: Date) -> String? {
        if let ongoing, date >= ongoing.start { return "\(GoalongUIFormat.time(ongoing.start)) · \(JournalText.gap(ongoing.kind, ongoing: true))" }
        guard let row = rows.first(where: { $0.start <= date && date < $0.end }) else { return nil }
        let name: String, from: Date, seconds: TimeInterval
        switch row {
        case let .gap(gap): (name, from, seconds) = (names[gap.start] ?? JournalText.gap(gap.kind), gap.start, gap.seconds)
        case let .block(block):
            guard let visit = block.visits.first(where: { $0.start <= date && date < $0.end }) else { return nil }
            (name, from, seconds) = (JournalText.name(application: visit.application, host: visit.host), visit.start, visit.seconds)
        }
        return "\(GoalongUIFormat.time(from)) · \(name) · \(DashboardFormatters.duration(seconds: seconds))"
    }
}

// MARK: Table

struct JournalColumns: Equatable {
    let isNarrow: Bool
    let arrow: CGFloat = 22
    var hour: CGFloat { isNarrow ? 107 : 126 }
    let duration: CGFloat = 74
    var counts: CGFloat { isNarrow ? 150 : 185 }
    let edge: CGFloat = 26
}

/// Heure · Activité · Durée · Compte pour.
struct JournalTable: View {
    let rows: [GoalongDayBlocks.Row]
    let titles: [String: String]
    let ongoing: JournalOngoing?
    let columns: JournalColumns
    let goals: JournalGoals
    @Binding var expanded: Set<Date>
    /// The pill whose menu is open, and the row the header points at.
    var counting: String?
    var pointed: Date?
    /// Nil: the names of the times away cannot be written.
    var away: JournalAwayRows?
    var focus: FocusState<String?>.Binding
    let onCount: (GoalongDayBlocks.Block, GoalongDayBlocks.Visit?) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            HomeLine()
            HStack(spacing: 0) {
                Text("Heure").frame(width: columns.hour, alignment: .leading).padding(.leading, columns.arrow)
                Text("Activité").frame(maxWidth: .infinity, alignment: .leading)
                Text("Durée").frame(width: columns.duration, alignment: .trailing)
                Text("Compte pour").frame(width: columns.counts, alignment: .trailing).padding(.trailing, columns.edge)
            }
            .homeText(12, .medium, HomeTheme.muted).lineLimit(1).frame(height: 40).accessibilityHidden(true)
            ForEach(rows) { row in
                HomeLine()
                switch row {
                case let .block(block):
                    JournalBlockRow(block: block, titles: titles, columns: columns, goals: goals, isOpen: expanded.contains(block.id), counting: counting,
                                    isPointed: pointed == block.id && block.kind == .unclassified, focus: focus, onCount: { onCount(block, $0) }) {
                        if expanded.contains(block.id) { expanded.remove(block.id) } else { expanded.insert(block.id) }
                    }
                case let .gap(gap):
                    if gap.kind == .away, let away {
                        JournalAwayRow(gap: gap, rows: away, columns: columns, focus: focus)
                    } else {
                        JournalGapRow(hours: JournalText.range(gap.start, gap.end), text: JournalText.gap(gap.kind),
                                      duration: DashboardFormatters.duration(seconds: gap.seconds), columns: columns)
                    }
                }
            }
            if let ongoing {
                HomeLine()
                JournalGapRow(hours: "\(GoalongUIFormat.time(ongoing.start)) – maintenant", text: JournalText.gap(ongoing.kind, ongoing: true),
                              duration: nil, columns: columns)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("journal-table")
    }
}

/// Icon of an application or of a site, 16 pt.
struct JournalPlaceIcon: View {
    let application: String?
    let bundleIdentifier: String?
    let host: String?
    var body: some View {
        Group {
            if let host, !host.isEmpty { WebsiteIconView(host: host, size: 16) }
            else { AppIconView(bundleIdentifier: bundleIdentifier, appName: JournalText.name(application: application, host: nil), size: 16) }
        }
        .accessibilityHidden(true)
    }
}

struct JournalKindLabel: View {
    let kind: GoalongLocalAnalytics.Kind
    /// Work given to a goal says its name.
    var goal: String?
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(JournalTone.color(kind)).frame(width: 8, height: 8)
            Text(goal ?? JournalText.kind(kind)).homeText(12, kind == .work ? HomeTheme.ink : HomeTheme.muted).lineLimit(1)
        }
    }
}

private struct JournalGapRow: View {
    let hours: String
    let text: String
    let duration: String?
    let columns: JournalColumns
    var body: some View {
        HStack(spacing: 0) {
            Text(hours).homeText(12, HomeTheme.soft).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: columns.hour - 8, alignment: .leading).padding(.leading, columns.arrow).padding(.trailing, 8)
            Text(text).homeText(13, HomeTheme.muted).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(duration ?? "").homeText(12, HomeTheme.muted).frame(width: columns.duration, alignment: .trailing)
            Color.clear.frame(width: columns.counts + columns.edge, height: 1)
        }
        .monospacedDigit().frame(height: 54).accessibilityElement(children: .combine)
    }
}

private struct JournalBlockRow: View {
    let block: GoalongDayBlocks.Block
    let titles: [String: String]
    let columns: JournalColumns
    let goals: JournalGoals
    let isOpen: Bool
    let counting: String?
    let isPointed: Bool
    var focus: FocusState<String?>.Binding
    /// Nil: the whole row.
    let onCount: (GoalongDayBlocks.Visit?) -> Void
    let onToggle: () -> Void
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @State private var hovered = false
    private static let detailLimit = 120

    private var opens: Bool { block.visits.count > 1 }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if opens {
                    Button(action: onToggle) { row }.buttonStyle(.plain).onHover { hovered = $0 }
                        .accessibilityHint(isOpen ? "Cacher les fenêtres" : "Voir les fenêtres")
                } else { row }
            }
            .overlay(alignment: .topTrailing) {
                pill(JournalCount.id(block), block.kind, block.task, goals.name(block), block.visits) { onCount(nil) }.padding(.top, 13)
            }
            if isOpen, opens { detail }
        }
        .background { if isPointed { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.well).padding(.horizontal, -10) } }
        .accessibilityIdentifier("journal-row")
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .leading) {
                if opens {
                    HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 2)
                        .foregroundStyle(isOpen || hovered ? HomeTheme.ink : HomeTheme.soft)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isOpen)
                }
            }
            .frame(width: columns.arrow, height: 20, alignment: .leading)
            Text(JournalText.range(block.start, block.end)).homeText(12, isOpen || hovered ? HomeTheme.ink : HomeTheme.soft)
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: columns.hour, height: 20, alignment: .leading)
            activity.frame(maxWidth: .infinity, alignment: .leading)
            Text(DashboardFormatters.duration(seconds: block.seconds)).homeText(12, HomeTheme.ink)
                .frame(width: columns.duration, height: 20, alignment: .trailing)
            Color.clear.frame(width: columns.counts + columns.edge, height: 20)
        }
        .monospacedDigit().padding(.vertical, 17).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// What cannot be changed (an old day without its windows) is only said.
    @ViewBuilder private func pill(_ id: String, _ kind: GoalongLocalAnalytics.Kind, _ task: String?, _ goal: String?,
                                   _ visits: [GoalongDayBlocks.Visit], onOpen: @escaping () -> Void) -> some View {
        Group {
            if JournalCount.canChange(visits) {
                JournalCountPill(id: id, kind: kind, task: task, goal: goal, isOpen: counting == id, focus: focus, onOpen: onOpen)
            } else { JournalKindLabel(kind: kind, goal: goal).frame(height: 28).padding(.trailing, columns.edge) }
        }
        // A long name stops before the duration.
        .frame(maxWidth: columns.counts + columns.edge - 12, alignment: .trailing)
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if JournalText.isOnePlace(block), let place = block.places.first {
                    JournalPlaceIcon(application: place.application, bundleIdentifier: place.bundleIdentifier, host: place.host)
                }
                Text(JournalText.title(block)).homeText(13, .medium, HomeTheme.active).lineLimit(1).layoutPriority(1)
                if JournalText.isOnePlace(block), let title = JournalText.windowTitle(block.mainContextKey.flatMap { titles[$0] }, besides: JournalText.title(block),
                                                                                           application: block.places.first?.application, host: block.places.first?.host) {
                    Text(title).homeText(12, HomeTheme.soft).lineLimit(1).truncationMode(.tail).help(title)
                }
            }
            .frame(height: 20)
            let ownLine = !JournalText.isOnePlace(block)
            // One application and short detours: one line. Otherwise each has its own.
            if ownLine, block.places.count == 1, (1...2).contains(block.interruptions.count) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { places; detours }
                    VStack(alignment: .leading, spacing: 6) { places; detours }
                }
            } else {
                if ownLine { places }
                if !block.interruptions.isEmpty { detours }
            }
        }
    }

    private var places: some View {
        line(block.places) { "\(JournalText.name($0)) \(DashboardFormatters.duration(seconds: $0.seconds))" }
    }
    private var detours: some View {
        HStack(spacing: 8) {
            Text(JournalText.detours(block.interruptions)).homeText(12, .medium, HomeTheme.soft).lineLimit(1).fixedSize()
            line(block.interruptions, JournalText.detour)
        }
    }
    /// The longest ones that fit, then how many more.
    private func line(_ places: [GoalongDayBlocks.Place], _ text: @escaping (GoalongDayBlocks.Place) -> String) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array([5, 4, 3, 2, 1].filter { $0 <= max(1, places.count) }), id: \.self) { count in
                HStack(spacing: 16) {
                    ForEach(places.prefix(count)) { place in
                        HStack(spacing: 5) {
                            JournalPlaceIcon(application: place.application, bundleIdentifier: place.bundleIdentifier, host: place.host)
                            Text(text(place)).homeText(12, HomeTheme.soft).lineLimit(1).fixedSize(horizontal: count > 1, vertical: false)
                        }
                    }
                    if places.count > count {
                        Text("et \(GoalongUIFormat.count(places.count - count, "autre"))").homeText(12, HomeTheme.muted).lineLimit(1).fixedSize()
                    }
                }
            }
        }
        .frame(height: 20, alignment: .leading)
    }

    private var detail: some View {
        VStack(spacing: 0) {
            ForEach(block.visits.prefix(Self.detailLimit)) { visit in
                let name = JournalText.name(application: visit.application, host: visit.host)
                HStack(spacing: 0) {
                    Text(JournalText.range(visit.start, visit.end)).homeText(12, HomeTheme.soft).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: columns.hour, alignment: .leading).padding(.leading, columns.arrow)
                    HStack(spacing: 5) {
                        JournalPlaceIcon(application: visit.application, bundleIdentifier: visit.bundleIdentifier, host: visit.host)
                        Text(name).homeText(12, HomeTheme.ink).lineLimit(1).layoutPriority(1)
                        if let title = JournalText.windowTitle(visit.contextKey.flatMap { titles[$0] }, besides: name, application: visit.application, host: visit.host) {
                            Text(title).homeText(12, HomeTheme.muted).lineLimit(1).help(title).padding(.leading, 3)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(DashboardFormatters.duration(seconds: visit.seconds)).homeText(12, HomeTheme.ink)
                        .frame(width: columns.duration, alignment: .trailing)
                    Color.clear.frame(width: columns.counts + columns.edge, height: 1)
                }
                .monospacedDigit().frame(height: 34).accessibilityElement(children: .combine)
                .overlay(alignment: .trailing) { pill(JournalCount.id(visit), visit.kind, visit.task, goals.name(visit), [visit]) { onCount(visit) } }
            }
            if block.visits.count > Self.detailLimit {
                Text("et \(GoalongUIFormat.count(block.visits.count - Self.detailLimit, "autre fenêtre", plural: "autres fenêtres"))")
                    .homeText(12, HomeTheme.muted).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .padding(.leading, columns.arrow + columns.hour)
            }
        }
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.well))
        .padding(.bottom, 12)
        .accessibilityIdentifier("journal-row-detail")
    }
}
#endif
