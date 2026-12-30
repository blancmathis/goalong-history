#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The columns a day of « Sommeil » or « Santé » can fill. One without any value is not drawn.
enum JournalTrendsBodyColumn: String, CaseIterable, Identifiable {
    case energy, evening, work, sleep, pulse, steps, moved
    var id: String { rawValue }
    var title: String {
        switch self {
        case .energy: return "Énergie"
        case .evening: return "Ta journée"
        case .work: return "Temps de travail"
        case .sleep: return "Sommeil"
        case .pulse: return "Pouls"
        case .steps: return "Pas"
        case .moved: return "Ce qui a avancé"
        }
    }
    func value(_ row: JournalTrendsBodyRow) -> Double? {
        switch self {
        case .energy: return row.energy
        case .evening: return row.evening
        case .work: return row.work
        case .sleep: return row.sleep
        case .pulse: return row.pulse
        case .steps: return row.steps
        case .moved: return nil
        }
    }
    /// Nil: nothing for that day.
    func text(_ row: JournalTrendsBodyRow) -> String? {
        switch self {
        case .energy, .evening: return value(row).map { GoalongUIFormat.number(Int($0)) + " sur 5" }
        case .work: return row.work.map { JournalTrendData.work.figure($0) }
        case .sleep: return row.sleep.map { JournalTrendData.sleep.figure($0) }
        case .pulse: return row.pulse.map { JournalTrendData.pulse.figure($0) }
        case .steps: return row.steps.map { JournalTrendData.steps.figure($0) }
        case .moved: return row.moved
        }
    }
    /// The columns of a subject that these days fill.
    static func shown(_ topic: JournalTrendsTopic, _ rows: [JournalTrendsBodyRow], isNarrow: Bool) -> [JournalTrendsBodyColumn] {
        let wanted: [JournalTrendsBodyColumn] = topic == .sleep ? [.sleep, .pulse] : isNarrow ? [.energy, .evening, .sleep, .steps] : [.energy, .evening, .work, .sleep, .steps, .moved]
        return wanted.filter { column in rows.contains { column.text($0) != nil } }
    }
    /// Sorted by this column, the days without a value last. Equal days stay the newest first.
    static func sort(_ rows: [JournalTrendsBodyRow], by column: JournalTrendsBodyColumn?, ascending: Bool) -> [JournalTrendsBodyRow] {
        guard let column else { return ascending ? rows.sorted { $0.date < $1.date } : rows.sorted { $0.date > $1.date } }
        return rows.sorted { a, b in
            switch (column.value(a), column.value(b)) {
            case let (x?, y?) where x != y: return ascending ? x < y : x > y
            case (.some, .none): return true
            case (.none, .some): return false
            default: return a.date > b.date
            }
        }
    }
}

/// The days under the chart of « Sommeil » and « Santé ». A click on a day opens it in the Journal.
struct JournalTrendsBodyCard: View {
    static let limit = 8
    let topic: JournalTrendsTopic
    let rows: [JournalTrendsBodyRow]
    let range: JournalTrendsRange
    /// The first day of the period chosen above; nil for all of them.
    let chosen: Date?
    let isNarrow: Bool
    let onShowAll: () -> Void
    let onDay: (Date) -> Void
    @State private var expanded = false
    /// Nil: by day.
    @State private var order: JournalTrendsBodyColumn?
    @State private var ascending = false

    var body: some View {
        let columns = JournalTrendsBodyColumn.shown(topic, rows, isNarrow: isNarrow)
        let sorted = JournalTrendsBodyColumn.sort(rows, by: order, ascending: ascending)
        let shown = expanded ? sorted : Array(sorted.prefix(Self.limit))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Text(GoalongUIFormat.count(rows.count, "jour")).homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                    Text("· " + (chosen.map { range.period.name($0) } ?? range.caption)).homeText(12, HomeTheme.muted)
                }
                .lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                if chosen != nil {
                    Button(action: onShowAll) { HStack(spacing: 4) { Text("Tout afficher"); HomeIcon(path: HomeIcons.close, size: 9, stroke: 2.4) } }
                        .buttonStyle(HomeLinkButtonStyle()).help("Revenir à \(range.period.all)").accessibilityIdentifier("trends-days-all")
                } else if !isNarrow {
                    Text(range.period == .week ? "Clique sur une semaine ci-dessus pour ne voir qu’elle" : "Clique sur un mois ci-dessus pour ne voir que lui")
                        .homeText(12, HomeTheme.muted).lineLimit(1)
                }
            }
            .frame(minHeight: 29).padding(.bottom, 8)
            if rows.isEmpty {
                Text("Rien ici.").homeText(13, HomeTheme.muted).frame(maxWidth: .infinity).padding(.vertical, 28).accessibilityIdentifier("trends-days-empty")
            } else {
                HStack(spacing: 12) {
                    title("Jour", nil).frame(width: Self.dayWidth, alignment: .leading)
                    ForEach(columns) { column in cell(column, columns) { title(column.title, column) } }
                }
                .frame(height: 30)
                ForEach(shown) { HomeLine(); row($0, columns) }
                if rows.count > Self.limit {
                    Button(expanded ? "Voir moins" : "Tout voir (\(rows.count))") { expanded.toggle() }
                        .buttonStyle(HomeLinkButtonStyle()).frame(maxWidth: .infinity).padding(.vertical, 6).accessibilityIdentifier("trends-days-more")
                }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 18).homeCard(shadow: true)
        .onChange(of: chosen) { _ in expanded = false }
        .onChange(of: topic) { _ in expanded = false; order = nil; ascending = false }
        .accessibilityElement(children: .contain).accessibilityIdentifier("trends-days")
    }

    private static let dayWidth: CGFloat = 106
    private static let figureWidth: CGFloat = 100
    /// What was written takes the room the figures leave; without it, they share the row.
    private func cell(_ column: JournalTrendsBodyColumn, _ columns: [JournalTrendsBodyColumn], @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(minWidth: 0, maxWidth: column != .moved && columns.contains(.moved) ? Self.figureWidth : .infinity, alignment: .leading)
    }

    /// A click sorts, a second one turns the order round.
    @ViewBuilder private func title(_ text: String, _ column: JournalTrendsBodyColumn?) -> some View {
        if column == .moved { Text(text).homeText(11, HomeTheme.muted).lineLimit(1) }
        else {
            let on = order == column
            Button { if on { ascending.toggle() } else { order = column; ascending = false } } label: {
                HStack(spacing: 4) {
                    Text(text).homeText(11, on && column != nil ? .medium : .regular, on && column != nil ? HomeTheme.ink : HomeTheme.muted)
                    if on, column != nil || ascending {
                        HomeIcon(path: HomeIcons.chevron, size: 9, stroke: 2.2).foregroundStyle(HomeTheme.muted).rotationEffect(.degrees(ascending ? -90 : 90))
                    }
                }
                .lineLimit(1).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Trier par \(text.lowercased())").accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    private func row(_ row: JournalTrendsBodyRow, _ columns: [JournalTrendsBodyColumn]) -> some View {
        Button { onDay(row.date) } label: {
            HStack(spacing: 12) {
                Text(HomeDate.text(row.date, "EEE d MMM")).homeText(13, HomeTheme.muted).lineLimit(1).frame(width: Self.dayWidth, alignment: .leading)
                ForEach(columns) { column in cell(column, columns) { value(row, column) } }
            }
            .frame(height: 38)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 10))
        .accessibilityElement(children: .ignore).accessibilityLabel(Self.spoken(row, columns)).accessibilityAddTraits(.isButton)
        .accessibilityHint("Ouvre cette journée dans le Journal").accessibilityAction { onDay(row.date) }
    }
    @ViewBuilder private func value(_ row: JournalTrendsBodyRow, _ column: JournalTrendsBodyColumn) -> some View {
        if column == .energy || column == .evening, let value = column.value(row) {
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Double(step) <= value ? HomeTheme.ink : HomeTheme.track).frame(width: 8, height: 8)
                }
            }
            .help(column.text(row) ?? "")
        } else {
            let text = column.text(row)
            Text(text ?? JournalTrendsText.absent)
                .homeText(13, column == .sleep && text != nil ? .medium : .regular, text == nil ? HomeTheme.muted : column == .sleep ? HomeTheme.ink : HomeTheme.body)
                .monospacedDigit().lineLimit(1).help(column == .moved ? text ?? "" : "")
        }
    }
    static func spoken(_ row: JournalTrendsBodyRow, _ columns: [JournalTrendsBodyColumn], calendar: Calendar = .current) -> String {
        ([HomeDate.text(row.date, "EEEE d MMMM", calendar)] + columns.compactMap { column in column.text(row).map { column.title + " " + $0 } }).joined(separator: ", ")
    }
}

/// « Choisir les données »: the lines of the overview, six at most.
struct JournalTrendsChooser: View {
    static let width: CGFloat = 520
    let available: [JournalTrendData]
    @Binding var shown: JournalTrendsShown
    let onClose: () -> Void
    @State private var open: JournalTrendData.Group?

    init(available: [JournalTrendData], shown: Binding<JournalTrendsShown>, open: JournalTrendData.Group? = nil, onClose: @escaping () -> Void) {
        self.available = available; _shown = shown; self.onClose = onClose
        _open = State(initialValue: open)
    }

    var body: some View {
        let chosen = shown.data(available)
        let groups = JournalTrendData.Group.allCases.filter { group in available.contains { $0.group == group } }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Choisir les données").homeText(15, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onClose) { HomeIcon(path: HomeIcons.close, size: 14, stroke: 2) }
                    .buttonStyle(HomeIconButtonStyle()).help("Fermer").accessibilityLabel("Fermer")
            }
            Text("Affiches-en jusqu’à \(JournalTrendData.limit).").homeText(12, HomeTheme.muted).padding(.top, 4).padding(.bottom, 16)
            VStack(spacing: 0) {
                ForEach(groups) { group in
                    if group != groups.first { HomeLine() }
                    fold(group, chosen)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
            HStack {
                Text("\(chosen.count) sur \(min(JournalTrendData.limit, available.count)) \(FrenchCount.word(chosen.count, "affichée", "affichées"))").homeText(12, HomeTheme.muted)
                Spacer(minLength: 12)
                Button("Fait", action: onClose).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("trends-choose-done")
            }
            .padding(.top, 20)
        }
        .padding(24).frame(width: Self.width).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .goalongDismissOnOutsideClick(onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier("trends-chooser")
    }

    @ViewBuilder private func fold(_ group: JournalTrendData.Group, _ chosen: [JournalTrendData]) -> some View {
        let names = chosen.filter { $0.group == group }.map(\.title)
        let isOpen = open == group
        Button { open = isOpen ? nil : group } label: {
            HStack(spacing: 10) {
                Text(group.title).homeText(13, HomeTheme.body)
                Spacer(minLength: 12)
                Text(names.isEmpty ? "Aucun" : names.joined(separator: ", ")).homeText(13, .medium, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.muted).rotationEffect(.degrees(isOpen ? -90 : 90))
            }
            .padding(.horizontal, 14).frame(height: 43)
        }
        .buttonStyle(HomeRowButtonStyle()).accessibilityValue(isOpen ? "Ouvert" : "Fermé").accessibilityIdentifier("trends-choose-\(group.rawValue)")
        if isOpen {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(available.filter { $0.group == group }) { data in
                    Toggle(isOn: Binding(get: { chosen.contains(data) }, set: { _ in shown.change(data, available) })) {
                        Text(data.title).homeText(13, HomeTheme.body).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(GoalongCheckboxStyle(ink: true)).disabled(!shown.canChange(data, available))
                    .accessibilityIdentifier("trends-choose-\(data.rawValue)")
                }
            }
            .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 14)
        }
    }
}
#endif
