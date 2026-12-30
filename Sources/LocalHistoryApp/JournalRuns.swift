#if os(macOS)
import SwiftUI

/// The words of a run. Pure, tested. The distance is cut, never rounded up, and the pace goes
/// to the nearest second, as on the phone.
enum JournalRunText {
    static func title(_ run: PhoneRun) -> String { run.partial ? "Course partielle" : "Course" }
    /// « 5,80 km · 31:33 · 5:25 /km »
    static func figures(_ run: PhoneRun) -> String {
        [run.meters.map(distance) ?? "Distance inconnue", length(run.seconds), pace(run).map { $0 + " /km" }].compactMap { $0 }.joined(separator: " · ")
    }
    static func distance(_ meters: Int) -> String { "\(meters / 1_000),\(two(meters % 1_000 / 10)) km" }
    /// « 31:33 », « 1:02:09 »
    static func length(_ seconds: Int) -> String {
        let hours = seconds / 3_600, minutes = seconds / 60 % 60, rest = two(seconds % 60)
        return hours == 0 ? "\(minutes):\(rest)" : "\(hours):\(two(minutes)):\(rest)"
    }
    /// Past half an hour per kilometre it says nothing.
    static func pace(_ run: PhoneRun) -> String? { run.pace.flatMap { $0 < 1_800 ? length($0) : nil } }

    /// The hours of the phone, where it was.
    static func hours(_ run: PhoneRun) -> String { "\(PhoneRun.hour(run.start, run.startOffset)) – \(PhoneRun.hour(run.end, run.endOffset))" }

    struct Split: Identifiable, Equatable { let id: Int; let name: String; let time: String }
    /// « km 1 », « km 2 », then what is left: « 0,80 km ».
    static func splits(_ run: PhoneRun) -> [Split] {
        run.splits.enumerated().map { Split(id: $0.offset, name: "km \($0.offset + 1)", time: length($0.element)) }
            + (run.last.map { [Split(id: run.splits.count, name: distance($0.meters), time: length($0.seconds))] } ?? [])
    }
    static func facts(_ run: PhoneRun) -> String {
        [run.climb.map { "Montée : \($0) m" } ?? "Montée pas mesurée", run.source == PhoneRun.goalong ? nil : "Mesurée par une autre app", "Reçue du téléphone"]
            .compactMap { $0 }.joined(separator: " · ")
    }
    static let partial = "La position a été perdue un moment : tu as peut-être couru plus."
    static let noSplits = "Pas de détail par kilomètre."
}

/// Journal › Jour: the runs of the phone that day, one quiet row each, on the columns of the table above. Without a run,
/// nothing is drawn.
struct JournalRunsCard: View {
    let day: HabitDay
    @ObservedObject var runs: PhoneRuns
    let columns: JournalColumns
    let isToday: Bool
    /// Test gallery only: every row open.
    var opensAll = false
    @State private var expanded: Set<String> = []

    var body: some View {
        let shown = runs.book.runs(on: day)
        // A damaged file is said once, today; a change that was not saved, where it was asked.
        let notice = isToday || !shown.isEmpty ? runs.notice : nil
        if !shown.isEmpty || notice != nil {
            VStack(alignment: .leading, spacing: 0) {
                if let notice {
                    Text(notice).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).padding(.vertical, 14)
                        .accessibilityIdentifier("journal-runs-notice")
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, run in
                    if index > 0 || notice != nil { HomeLine() }
                    JournalRunRow(run: run, columns: columns, isOpen: opensAll || expanded.contains(run.id), onTakeOff: { runs.takeOff(run) }) {
                        if expanded.contains(run.id) { expanded.remove(run.id) } else { expanded.insert(run.id) }
                    }
                }
            }
            .padding(.horizontal, 24).frame(maxWidth: .infinity, alignment: .leading).homeCard()
            .accessibilityElement(children: .contain).accessibilityIdentifier("journal-runs")
        }
    }
}

private struct JournalRunRow: View {
    let run: PhoneRun
    let columns: JournalColumns
    let isOpen: Bool
    let onTakeOff: () -> Void
    let onToggle: () -> Void
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onToggle) { row }.buttonStyle(.plain).onHover { hovered = $0 }
                .accessibilityHint(isOpen ? "Cacher les kilomètres" : "Voir les kilomètres")
                .accessibilityIdentifier("journal-run")
            if isOpen { detail }
        }
    }

    private var row: some View {
        HStack(spacing: 0) {
            HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 2)
                .foregroundStyle(isOpen || hovered ? HomeTheme.ink : HomeTheme.soft)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isOpen)
                .frame(width: columns.arrow, alignment: .leading)
            Text(JournalRunText.hours(run)).homeText(12, isOpen || hovered ? HomeTheme.ink : HomeTheme.soft)
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: columns.hour - 8, alignment: .leading).padding(.trailing, 8)
            HStack(spacing: 8) {
                Text(JournalRunText.title(run)).homeText(13, .medium, HomeTheme.active).fixedSize()
                Text(JournalRunText.figures(run)).homeText(12, HomeTheme.soft)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .monospacedDigit().frame(height: 54).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var detail: some View {
        let splits = JournalRunText.splits(run)
        return VStack(alignment: .leading, spacing: 10) {
            if splits.isEmpty { Text(JournalRunText.noSplits).homeText(12, HomeTheme.soft) } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(splits) { split in
                        HStack(spacing: 8) {
                            Text(split.name).homeText(12, HomeTheme.muted)
                            Text(split.time).homeText(12, HomeTheme.ink)
                        }
                        .lineLimit(1).accessibilityElement(children: .combine)
                    }
                }
            }
            if run.partial { Text(JournalRunText.partial).homeText(12, HomeTheme.soft).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 16) {
                Text(JournalRunText.facts(run)).homeText(12, HomeTheme.soft).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Retirer", action: onTakeOff).buttonStyle(HomeLinkButtonStyle())
                    .help("Retirer cette course de ce Mac. Elle reste sur ton téléphone.")
                    .accessibilityLabel("Retirer cette course de ce Mac").accessibilityIdentifier("journal-run-remove")
            }
        }
        .monospacedDigit()
        .padding(.leading, columns.arrow + columns.hour).padding(.trailing, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.well))
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain).accessibilityIdentifier("journal-run-detail")
    }
}

extension JournalRunText {
    fileprivate static func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
}
#endif
