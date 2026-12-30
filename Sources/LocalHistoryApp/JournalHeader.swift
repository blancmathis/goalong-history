#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The two tabs of the page « Journal »: each is a section of the dashboard, so links, ⌘2, ⌘5 and the last page work as before.
enum JournalTab: String, CaseIterable, Identifiable {
    case day, trends
    var id: String { rawValue }
    var title: String { self == .day ? "Jour" : "Tendances" }
    var help: String { self == .day ? "Ce que tu as fait ce jour-là" : "Ce que tu as fait au fil des semaines" }
    var section: DashboardSection { self == .day ? .history : .overview }
}

struct JournalTabs: View {
    let tab: JournalTab
    let onSelect: (JournalTab) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(JournalTab.allCases) { value in
                let selected = value == tab
                Button { if !selected { onSelect(value) } } label: {
                    Text(value.title).homeText(12, .medium, selected ? HomeTheme.ink : HomeTheme.muted).lineLimit(1).fixedSize()
                        .padding(.horizontal, 11).frame(height: 25)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.thumb)
                                    .shadow(color: HomeTheme.shadow, radius: 1, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(value.help).accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("journal-tab-\(value.rawValue)")
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(HomeTheme.sidebar))
        .accessibilityElement(children: .contain).accessibilityLabel("Vue du Journal")
    }
}

/// A 30 × 30 icon of the header.
struct JournalIconButton: View {
    let path: Path
    let help: String
    var size: CGFloat = 16
    var selected = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HomeIcon(path: path, size: size, stroke: 1.8)
                .foregroundStyle(!isEnabled ? HomeTheme.lineStrong : hovered || selected ? HomeTheme.ink : HomeTheme.soft)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected || (hovered && isEnabled) ? HomeTheme.chip : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.help(help).accessibilityLabel(help)
    }
}

/// Title, what the tab puts beside it, tabs. On a narrow page the middle goes to its own line.
struct JournalHeader<Leading: View, Trailing: View>: View {
    let tab: JournalTab
    let isNarrow: Bool
    let onSelect: (JournalTab) -> Void
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        if isNarrow {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) { title; Spacer(minLength: 0); JournalTabs(tab: tab, onSelect: onSelect) }.frame(height: HomeLayout.titleHeight)
                HStack(spacing: 8) { leading; Spacer(minLength: 0); trailing }.frame(minHeight: 30)
            }
        } else {
            HStack(spacing: 14) {
                title
                HStack(spacing: 2) { leading }
                Spacer(minLength: 8)
                HStack(spacing: 2) { trailing }
                JournalTabs(tab: tab, onSelect: onSelect)
            }
            .frame(height: HomeLayout.titleHeight)
        }
    }

    private var title: some View {
        Text(GoalongPageName.of(.history, newInterface: true)).homeText(26, .medium, tracking: -0.6, HomeTheme.ink)
            .lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
    }
}

/// The width of the page « Tendances », for the margin it shares with « Jour ».
struct JournalWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    /// A view that says nothing gives 0: the measured width wins.
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: Calendar

/// Where the date button is: the calendar opens under it, over the page.
struct JournalDateAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// ‹ › and the date.
struct JournalDayPicker: View {
    let day: Date
    let now: Date
    let earliest: Date?
    @Binding var isOpen: Bool
    let onStep: (Int) -> Void
    let onToday: () -> Void
    @State private var hovered = false

    private var next: Date? { DateSelectionControl.steppedDay(from: day, by: 1, now: now) }
    private var previous: Date? { DateSelectionControl.steppedDay(from: day, by: -1, now: now, earliest: earliest) }

    var body: some View {
        HStack(spacing: 2) {
            JournalIconButton(path: HomeIcons.chevronLeft, help: "Jour précédent") { onStep(-1) }
                .disabled(previous == nil).accessibilityIdentifier("journal-previous")
            JournalIconButton(path: HomeIcons.chevron, help: "Jour suivant") { onStep(1) }
                .disabled(next == nil).accessibilityIdentifier("journal-next")
            Button { isOpen.toggle() } label: {
                Text(JournalText.date(day, now: now)).homeText(13, .medium, HomeTheme.ink).lineLimit(1).fixedSize()
                    .padding(.horizontal, 8).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isOpen || hovered ? HomeTheme.chip : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovered = $0 }.help("Choisir un jour").accessibilityIdentifier("journal-date")
            .anchorPreference(key: JournalDateAnchor.self, value: .bounds) { $0 }
            if !Calendar.current.isDate(day, inSameDayAs: now) {
                Button("Aujourd’hui", action: onToday).buttonStyle(HomeSecondaryButtonStyle()).help("Revenir à aujourd’hui (T)")
                    .padding(.leading, 6).accessibilityIdentifier("journal-today")
            }
        }
    }
}

/// A real month: Monday first, the days to come and the days before the journal are grey.
struct JournalCalendar: View {
    static let width: CGFloat = 270
    let selected: Date
    let now: Date
    let earliest: Date?
    let onPick: (Date) -> Void
    @State private var month: Date
    private var calendar: Calendar { Self.calendar }
    static var calendar: Calendar { var value = Calendar.current; value.firstWeekday = 2; return value }

    init(selected: Date, now: Date, earliest: Date?, onPick: @escaping (Date) -> Void) {
        self.selected = selected; self.now = now; self.earliest = earliest; self.onPick = onPick
        _month = State(initialValue: Self.calendar.dateInterval(of: .month, for: selected)?.start ?? selected)
    }

    /// The days of the month, after one empty place per weekday before the first.
    static func cells(month: Date, calendar: Calendar = calendar) -> [Date?] {
        guard let days = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let blank = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: blank) + days.map { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
    }
    private func shifted(_ months: Int) -> Date? { calendar.date(byAdding: .month, value: months, to: month) }
    private func isOpen(_ day: Date) -> Bool {
        day <= now && (earliest.map { day >= calendar.startOfDay(for: $0) } ?? true)
    }

    var body: some View {
        let before = shifted(-1), after = shifted(1)
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Text(HomeDate.text(month, "MMMM yyyy", calendar)).homeText(13, .semibold, HomeTheme.ink).padding(.leading, 8)
                Spacer(minLength: 0)
                JournalIconButton(path: HomeIcons.chevronLeft, help: "Mois précédent", size: 14) { if let before { month = before } }
                    .disabled(earliest.map { month <= $0 } ?? false)
                JournalIconButton(path: HomeIcons.chevron, help: "Mois suivant", size: 14) { if let after { month = after } }
                    .disabled(after.map { $0 > now } ?? true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 2), count: 7), spacing: 2) {
                ForEach(Array("LMMJVSD".enumerated()), id: \.offset) { _, letter in
                    Text(String(letter)).homeText(11, HomeTheme.muted).frame(height: 24).accessibilityHidden(true)
                }
                ForEach(Array(Self.cells(month: month).enumerated()), id: \.offset) { _, day in
                    if let day { cell(day) } else { Color.clear.frame(height: 28) }
                }
            }
        }
        .padding(10).frame(width: Self.width)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HomeTheme.card)
            .shadow(color: .black.opacity(0.12), radius: 16, y: 8))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityLabel("Calendrier").accessibilityIdentifier("journal-calendar")
    }

    private func cell(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selected), isToday = calendar.isDate(day, inSameDayAs: now)
        return Button { onPick(day) } label: {
            Text("\(calendar.component(.day, from: day))")
                .homeText(12, isSelected || isToday ? .semibold : .regular, isSelected ? HomeTheme.onInk : isOpen(day) ? HomeTheme.ink : HomeTheme.lineStrong)
                .monospacedDigit().frame(width: 34, height: 28)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isSelected ? HomeTheme.ink : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6)).disabled(!isOpen(day))
        .accessibilityLabel(HomeDate.text(day, "EEEE d MMMM yyyy", calendar))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
#endif
