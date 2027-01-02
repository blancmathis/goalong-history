#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What the member chose in Tendances › Entraînement; kept while the page is away.
struct TrainingHistoryChoice: Equatable {
    var metric = TrainingHistory.Metric.sessions
    /// Nil: every workout.
    var name: String?
    /// The run open in place of the two cards.
    var run: UUID?
}

/// Journal › Tendances › Entraînement (T-portage D3): the weeks, the list, and one workout on its own.
struct TrainingHistoryView: View {
    @ObservedObject var store: TrainingStore
    let range: JournalTrendsRange
    let now: Date
    let isNarrow: Bool
    @Binding var choice: TrainingHistoryChoice
    /// The Monday of the week chosen.
    @Binding var week: Date?
    let onTraining: () -> Void
    let onDay: (Date) -> Void

    static func history(_ store: TrainingStore, weeks: Int, now: Date, name: String? = nil) -> TrainingHistory {
        TrainingHistory(book: store.book, runs: store.runs, starts: GoalongTrends.weekStarts(count: weeks, now: now, calendar: .current), now: now, name: name)
    }

    var body: some View {
        let runs = store.runs.sorted { $0.startedAt > $1.startedAt }
        VStack(alignment: .leading, spacing: 20) {
            if let run = choice.run.flatMap({ id in runs.first { $0.id == id } }) {
                TrainingRunSheet(store: store, run: run, runs: runs, change: TrainingHistory.changes(runs)[run.id], isNarrow: isNarrow, onOpen: { choice.run = $0 }, onDay: onDay).id(run.id)
            } else if store.runs.isEmpty, !store.hasPlan {
                JournalMessage(title: "Aucune séance pour l’instant", text: "Suis une séance dans Entraînement : elle arrive ici dès qu’elle est finie.") {
                    Button("Ouvrir Entraînement", action: onTraining).buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("training-past-open")
                }
            } else {
                let starts = GoalongTrends.weekStarts(count: range.rawValue, now: now, calendar: .current)
                let all = Self.history(store, weeks: range.rawValue, now: now).names, first = Array(all.prefix(3))
                // The chosen workout keeps its button, also when another period puts three others before it.
                let names = choice.name.map { first.contains($0) || !all.contains($0) ? first : Array(first.prefix(2)) + [$0] } ?? first
                let history = Self.history(store, weeks: range.rawValue, now: now, name: choice.name)
                let chosen = week.flatMap { week in starts.firstIndex(of: week) }
                Button("← Entraînement", action: onTraining).buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Retour à Entraînement").accessibilityIdentifier("training-past-back")
                TrainingWeeksCard(history: history, starts: starts, names: names, isNarrow: isNarrow, chosen: chosen, choice: $choice) { week = chosen == $0 ? nil : starts[$0] }
                TrainingRunsCard(history: history, range: range, week: chosen.map { ($0, starts[$0]) }, isNarrow: isNarrow,
                                 onShowAll: { week = nil }, onOpen: { choice.run = $0 })
            }
            Text("Seules les séances suivies dans Goalong comptent. Une semaine va du lundi au dimanche.").homeText(12, HomeTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("training-past")
    }
}

// MARK: The weeks

/// One box for each workout of the week: done, missed or to come, from the bottom.
struct TrainingBoxes: View {
    let history: TrainingHistory
    let starts: [Date]
    let height: CGFloat
    var above: CGFloat = 0
    var under: CGFloat = 0
    let width: CGFloat
    let gap: CGFloat
    /// A box is never higher than this.
    let tallest: CGFloat
    var chosen: Int?
    let onHover: (Int, Bool) -> Void
    let onPick: (Int) -> Void

    private enum Kind { case done, missed, next }
    private static func kinds(_ week: TrainingHistory.Week) -> [Kind] {
        Array(repeating: .next, count: week.next) + Array(repeating: .missed, count: week.missed) + Array(repeating: .done, count: week.done)
    }

    var body: some View {
        let most = CGFloat(max(1, history.known.map(\.total).max() ?? 1))
        let box = max(1, min(tallest, (height - gap * (most - 1)) / most))
        HStack(spacing: 0) {
            ForEach(Array(history.weeks.enumerated()), id: \.offset) { index, week in
                Button { onPick(index) } label: {
                    VStack(spacing: gap) {
                        Spacer(minLength: 0)
                        ForEach(Array((week.map(Self.kinds) ?? []).enumerated()), id: \.offset) { _, kind in TrainingBoxes.box(kind == .done, kind == .missed, radius: box < 8 ? 1.5 : 2).frame(width: width, height: box) }
                    }
                    .padding(.top, above).padding(.bottom, under)
                    .frame(maxWidth: .infinity).frame(height: above + height + under).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(week == nil).onHover { onHover(index, $0) }
                .help(TrainingHistoryText.spoken(week, start: starts[index], .sessions)).accessibilityLabel(TrainingHistoryText.spoken(week, start: starts[index], .sessions))
                .accessibilityHidden(week == nil && index > 0)
                .accessibilityAddTraits(chosen == index ? .isSelected : [])
            }
        }
    }

    @ViewBuilder static func box(_ done: Bool, _ missed: Bool, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if missed { shape.strokeBorder(HomeTheme.lineStrong, lineWidth: 1) } else { shape.fill(done ? HomeTheme.health : HomeTheme.track) }
    }
}

/// The minutes or the effort of each week, and the dashed line of what is usual.
private struct TrainingColumns: View {
    let history: TrainingHistory
    let starts: [Date]
    let metric: TrainingHistory.Metric
    let height: CGFloat
    let above: CGFloat
    let chosen: Int?
    let onHover: (Int, Bool) -> Void
    let onPick: (Int) -> Void

    var body: some View {
        let usual = history.usual(metric), top = max(1, max(history.known.compactMap { $0.value(metric) }.max() ?? 0, usual ?? 0) * 1.05)
        HStack(spacing: 0) {
            ForEach(Array(history.weeks.enumerated()), id: \.offset) { index, week in
                Button { onPick(index) } label: {
                    ZStack(alignment: .bottom) {
                        Color.clear
                        if let value = week?.value(metric), value > 0 {
                            UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous).fill(HomeTheme.health)
                                .frame(width: 26, height: max(2, height * CGFloat(value / top)))
                        }
                    }
                    .padding(.top, above).frame(maxWidth: .infinity).frame(height: above + height).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(week == nil).onHover { onHover(index, $0) }
                .help(TrainingHistoryText.spoken(week, start: starts[index], metric)).accessibilityLabel(TrainingHistoryText.spoken(week, start: starts[index], metric))
                .accessibilityHidden(week == nil && index > 0)
                .accessibilityAddTraits(chosen == index ? .isSelected : [])
            }
        }
        .background(alignment: .bottom) { if let usual { JournalDashedLine().padding(.bottom, height * CGFloat(usual / top)) } }
    }
}

private struct TrainingWeeksCard: View {
    let history: TrainingHistory
    let starts: [Date]
    let names: [String]
    let isNarrow: Bool
    let chosen: Int?
    @Binding var choice: TrainingHistoryChoice
    let onPick: (Int) -> Void
    @State private var hovered: Int?

    /// « Effort » is there when an answer was given: an empty choice says nothing.
    private var metrics: [TrainingHistory.Metric] { TrainingHistory.Metric.allCases.filter { $0 != .effort || history.hasEffort || choice.metric == .effort } }
    private var read: Int { min(hovered ?? chosen ?? .max, starts.count - 1) }
    private func hover(_ index: Int, _ inside: Bool) { if inside { hovered = index } else if hovered == index { hovered = nil } }

    var body: some View {
        let metric = choice.metric
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if names.count > 1 || choice.name != nil {
                    HStack(spacing: 8) {
                        chip("Tout", nil)
                        ForEach(names, id: \.self) { chip($0, $0) }
                    }
                    .accessibilityElement(children: .contain).accessibilityLabel("Séance")
                }
                Spacer(minLength: 0)
                JournalSegments(label: "Donnée", values: metrics, selected: metric, title: \.title) { choice.metric = $0 }.accessibilityIdentifier("training-past-metric")
            }
            .frame(minHeight: 31)
            Group {
                if isNarrow { VStack(alignment: .leading, spacing: 10) { figure; sentence } } else {
                    HStack(alignment: .bottom, spacing: 24) { figure; Spacer(minLength: 0); sentence }
                }
            }
            .padding(.top, 20).padding(.bottom, 13)
            VStack(spacing: 0) {
                if metric == .sessions {
                    TrainingBoxes(history: history, starts: starts, height: 112, above: 10, width: 26, gap: 2, tallest: 17, chosen: chosen, onHover: hover, onPick: onPick)
                } else {
                    TrainingColumns(history: history, starts: starts, metric: metric, height: 150, above: 10, chosen: chosen, onHover: hover, onPick: onPick)
                }
                JournalTrendAxis(starts: starts, read: read, onHover: hover, onPick: { if history.weeks[$0] != nil { onPick($0) } })
            }
            .background { JournalTrendBand(index: read, count: starts.count, strong: chosen == read) }
            legend.homeText(12, HomeTheme.muted).lineLimit(1).frame(height: 27).padding(.top, 10)
        }
        .padding(.horizontal, 28).padding(.vertical, 18).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("training-past-weeks")
    }

    private func chip(_ title: String, _ name: String?) -> some View {
        let on = choice.name == name
        return Button { choice.name = name } label: {
            Text(title).homeText(12, .medium, on ? HomeTheme.onInk : HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 12).frame(height: 27)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? HomeTheme.ink : HomeTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(on ? HomeTheme.ink : HomeTheme.border, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var figure: some View {
        let week = history.weeks[read]
        return VStack(alignment: .leading, spacing: 4) {
            Text(TrainingHistoryText.value(week, choice.metric)).homeText(32, .semibold, tracking: -0.8, HomeTheme.strong).monospacedDigit()
            Text(TrainingHistoryText.detail(week, start: starts[read], choice.metric, usual: history.usual(choice.metric))).homeText(12, HomeTheme.muted)
        }
        .lineLimit(1).fixedSize().accessibilityElement(children: .combine).accessibilityIdentifier("training-past-figure")
    }
    @ViewBuilder private var sentence: some View {
        if let text = TrainingHistoryText.sentence(history, choice.metric) {
            (Text(text.before) + Text(text.figure).fontWeight(.semibold).foregroundColor(HomeTheme.ink) + Text(text.after))
                .homeText(14, HomeTheme.body).lineSpacing(4).multilineTextAlignment(isNarrow ? .leading : .trailing).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("training-past-sentence")
        }
    }
    private var legend: some View {
        HStack(spacing: 14) {
            if choice.metric == .effort { Text("Minutes × effort ressenti. Une séance sans réponse n’y est pas.") }
            Spacer(minLength: 0)
            if choice.metric != .sessions {
                if history.usual(choice.metric) != nil { HStack(spacing: 8) { JournalDashedLine().frame(width: 17); Text("Habituel pour toi") } }
            } else {
                swatch("Fait", done: true)
                if history.hasPlan { swatch("Manqué", missed: true); swatch("À venir") }
            }
        }
    }
    private func swatch(_ title: String, done: Bool = false, missed: Bool = false) -> some View {
        HStack(spacing: 6) { TrainingBoxes.box(done, missed, radius: 2).frame(width: 8, height: 8); Text(title) }
    }
}

/// Five squares, the effort in ink.
struct TrainingEffortSquares: View {
    let effort: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { RoundedRectangle(cornerRadius: 2, style: .continuous).fill($0 <= effort ? HomeTheme.ink : HomeTheme.track).frame(width: 8, height: 8) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Effort \(effort) sur 5")
    }
}

// MARK: The list

private struct TrainingRunsCard: View {
    static let limit = 8
    enum Order { case day, name, result, effort }
    let history: TrainingHistory
    let range: JournalTrendsRange
    let week: (index: Int, start: Date)?
    let isNarrow: Bool
    let onShowAll: () -> Void
    let onOpen: (UUID) -> Void
    @State private var expanded = false
    @State private var order = Order.day
    @State private var ascending = false

    private var entries: [TrainingHistory.Entry] {
        let all = week.map { history.weeks[$0.index]?.entries ?? [] } ?? history.entries
        // The day breaks the ties, the newest first.
        let sorted: [TrainingHistory.Entry]
        switch order {
        case .day: sorted = all
        case .name: sorted = all.enumerated().sorted { ($0.element.name.lowercased(), $0.offset) < ($1.element.name.lowercased(), $1.offset) }.map(\.element)
        case .result: sorted = all.enumerated().sorted { ($1.element.run?.activeSeconds ?? -1, $0.offset) < ($0.element.run?.activeSeconds ?? -1, $1.offset) }.map(\.element)
        case .effort: sorted = all.enumerated().sorted { ($1.element.run?.effort ?? 0, $0.offset) < ($0.element.run?.effort ?? 0, $1.offset) }.map(\.element)
        }
        return ascending ? sorted.reversed() : sorted
    }

    var body: some View {
        let entries = entries, done = entries.filter { $0.run?.finished == true }.count
        let shown = expanded ? entries : Array(entries.prefix(Self.limit))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Text(FrenchCount.count(done, "séance", "séances")).homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                    Text("· " + (week.map { JournalTrendsText.week($0.start) } ?? range.caption)).homeText(12, HomeTheme.muted)
                }
                .lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                if week != nil {
                    Button(action: onShowAll) { HStack(spacing: 4) { Text("Tout afficher"); HomeIcon(path: HomeIcons.close, size: 9, stroke: 2.4) } }
                        .buttonStyle(HomeLinkButtonStyle()).help("Revenir à toutes les semaines").accessibilityIdentifier("training-past-all")
                } else if !isNarrow { Text("Clique sur une semaine ci-dessus pour ne voir qu’elle").homeText(12, HomeTheme.muted).lineLimit(1) }
            }
            .frame(minHeight: 29).padding(.bottom, 8)
            if entries.isEmpty {
                Text("Rien ici.").homeText(13, HomeTheme.muted).frame(maxWidth: .infinity).padding(.vertical, 28).accessibilityIdentifier("training-past-empty")
            } else {
                header
                ForEach(shown) { HomeLine(); row($0) }
                if entries.count > Self.limit {
                    Button(expanded ? "Voir moins" : "Tout voir (\(entries.count))") { expanded.toggle() }
                        .buttonStyle(HomeLinkButtonStyle()).frame(maxWidth: .infinity).padding(.vertical, 6).accessibilityIdentifier("training-past-more")
                }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 18).homeCard(shadow: true)
        .onChange(of: week?.start) { _ in expanded = false }
        .accessibilityElement(children: .contain).accessibilityIdentifier("training-past-list")
    }

    private var header: some View {
        columns(day: { title("Jour", .day) }, name: { title("Séance", .name) }, result: { title("Résultat", .result) },
                change: { Text("Par rapport à la dernière fois").homeText(11, HomeTheme.muted).lineLimit(1) }, effort: { title("Effort", .effort) }, end: { Color.clear.frame(height: 1) })
            .frame(height: 30)
    }
    /// A click sorts, a second one turns the order round.
    private func title(_ text: String, _ value: Order) -> some View {
        let on = order == value
        return Button { if on { ascending.toggle() } else { (order, ascending) = (value, false) } } label: {
            HStack(spacing: 4) {
                Text(text).homeText(11, on && value != .day ? .medium : .regular, on && value != .day ? HomeTheme.ink : HomeTheme.muted)
                if on, value != .day || ascending { HomeIcon(path: HomeIcons.chevron, size: 9, stroke: 2.2).foregroundStyle(HomeTheme.muted).rotationEffect(.degrees(ascending ? -90 : 90)) }
            }
            .lineLimit(1).frame(maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Trier par \(text.lowercased())").accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func row(_ entry: TrainingHistory.Entry) -> some View {
        if let run = entry.run {
            Button { onOpen(run.id) } label: { line(entry) }.buttonStyle(HomeRowButtonStyle(radius: 6, spread: 10))
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityHint("Ouvre cette séance")
        } else { line(entry).accessibilityElement(children: .combine) }
    }
    private func line(_ entry: TrainingHistory.Entry) -> some View {
        let missed = entry.isMissed
        return columns(day: { Text(TrainingHistoryText.day(entry.date)).homeText(13, HomeTheme.muted).monospacedDigit() },
                       name: { Text(entry.name).homeText(13, missed ? .regular : .medium, missed ? HomeTheme.muted : HomeTheme.ink).help(entry.name) },
                       result: { Text(TrainingHistoryText.result(entry)).homeText(13, entry.run?.finished == true ? HomeTheme.body : HomeTheme.muted).monospacedDigit() },
                       change: { Text(TrainingHistoryText.change(entry) ?? "").homeText(13, HomeTheme.body).monospacedDigit() },
                       effort: { if let effort = entry.run?.effort { TrainingEffortSquares(effort: effort) } },
                       end: { if !missed { HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 1.8).foregroundStyle(HomeTheme.muted) } })
            .frame(height: 38)
    }
    private func columns<Day: View, Name: View, Result: View, Change: View, Effort: View, End: View>(
        @ViewBuilder day: () -> Day, @ViewBuilder name: () -> Name, @ViewBuilder result: () -> Result, @ViewBuilder change: () -> Change,
        @ViewBuilder effort: () -> Effort, @ViewBuilder end: () -> End) -> some View {
        HStack(spacing: 14) {
            ZStack(alignment: .leading) { Color.clear; day() }.frame(width: isNarrow ? 88 : 112)
            ZStack(alignment: .leading) { Color.clear; name() }.frame(minWidth: 0, maxWidth: .infinity)
            ZStack(alignment: .leading) { Color.clear; result() }.frame(minWidth: 0, maxWidth: .infinity)
            if !isNarrow { ZStack(alignment: .leading) { Color.clear; change() }.frame(minWidth: 0, maxWidth: .infinity) }
            ZStack(alignment: .leading) { Color.clear; effort() }.frame(width: 62)
            ZStack(alignment: .trailing) { Color.clear; end() }.frame(width: 14)
        }
        .lineLimit(1)
    }
}

// MARK: One workout

private struct TrainingRunSheet: View {
    @ObservedObject var store: TrainingStore
    let run: TrainingRun
    /// The newest first.
    let runs: [TrainingRun]
    let change: Int?
    let isNarrow: Bool
    let onOpen: (UUID?) -> Void
    let onDay: (Date) -> Void
    /// The correction being typed; nil: the run as it is.
    @State private var draft: Draft?
    private struct Draft { var minutes: String; var effort: Int? }

    private var entry: TrainingHistory.Entry { .init(id: run.id.uuidString, date: run.startedAt, name: run.workoutName, run: run, change: change) }
    private var index: Int { runs.firstIndex { $0.id == run.id } ?? 0 }
    /// Six of the finished runs of this workout around this one, the oldest first.
    private var same: [TrainingRun] {
        let all = Array(runs.filter { $0.finished && ($0.workoutID == run.workoutID && run.workoutID != nil || $0.workoutName == run.workoutName) }.reversed())
        guard let here = all.firstIndex(where: { $0.id == run.id }) else { return Array(all.suffix(6)) }
        let end = min(all.count, max(6, here + 3))
        return Array(all[max(0, end - 6)..<end])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Button("← Toutes les séances") { onOpen(nil) }.buttonStyle(HomeLinkButtonStyle()).keyboardShortcut(.cancelAction).accessibilityIdentifier("training-run-back")
                Text(run.workoutName).homeText(18, .semibold, tracking: -0.3, HomeTheme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(JournalTrendsText.day(run.startedAt) + " · " + GoalongUIFormat.time(run.startedAt)).homeText(13, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    arrow(index + 1, "‹", "Séance d’avant")
                    arrow(index - 1, "›", "Séance d’après")
                }
            }
            .frame(minHeight: 29)
            Group {
                if isNarrow { VStack(alignment: .leading, spacing: 24) { steps; side } } else {
                    HStack(alignment: .top, spacing: 40) { steps; side.frame(width: 300) }
                }
            }
            .padding(24).homeCard(shadow: true).accessibilityElement(children: .contain).accessibilityIdentifier("training-run-result")
            if same.count > 1 { TrainingOverTime(runs: same, here: run.id) { onOpen($0) } }
            Button { onDay(run.startedAt) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Cette journée dans ton journal").homeText(12, HomeTheme.muted)
                        Text(HomeDate.text(run.startedAt, "EEEE", .current).capitalizedFirst + " " + JournalTrendsText.day(run.startedAt)).homeText(14, .semibold, HomeTheme.ink)
                    }
                    Spacer(minLength: 0)
                    HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 1.8).foregroundStyle(HomeTheme.muted)
                }
                .padding(.horizontal, 24).frame(height: 68)
            }
            .buttonStyle(HomeRowButtonStyle(radius: HomeTheme.cardRadius)).homeCard(shadow: true).accessibilityIdentifier("training-run-day")
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("training-run")
    }

    private func arrow(_ target: Int, _ sign: String, _ name: String) -> some View {
        Button { onOpen(runs[target].id) } label: { Text(sign).homeText(17, .medium, HomeTheme.body).frame(width: 26, height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(!runs.indices.contains(target)).opacity(runs.indices.contains(target) ? 1 : 0.3)
            .help(name).accessibilityLabel(name)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let steps = run.steps, !steps.isEmpty {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    if index > 0 { HomeLine() }
                    HStack(spacing: 14) {
                        Text(step.name).homeText(13, .medium, HomeTheme.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text((step.sets > 1 ? "\(step.sets) × " : "") + TrainingText.goal(step.goal, short: true)).homeText(13, HomeTheme.muted).monospacedDigit().frame(width: 96, alignment: .leading)
                        Text(TrainingHistoryText.step(step)).homeText(13, step.setsDone > 0 ? HomeTheme.body : HomeTheme.muted).frame(width: 104, alignment: .trailing)
                    }
                    .lineLimit(1).frame(height: 38).accessibilityElement(children: .combine)
                }
            } else {
                Text("Le détail des étapes n’a pas été gardé pour cette séance.").homeText(13, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 32) {
                number(TrainingText.spent(run.activeSeconds).capitalizedFirst, "Durée")
                number("\(run.stepsDone) sur \(run.stepsTotal)", "Étapes faites")
            }
            VStack(spacing: 0) {
                if !run.finished { fact("Résultat") { Text("Arrêtée avant la fin").homeText(13, .medium, HomeTheme.ink) }; HomeLine() }
                if let change = TrainingHistoryText.change(entry) { fact("Par rapport à la dernière fois") { Text(change).homeText(13, .medium, HomeTheme.ink) }; HomeLine() }
                fact("Effort ressenti") {
                    if let effort = run.effort { TrainingEffortSquares(effort: effort) } else { Text("Pas noté").homeText(13, HomeTheme.muted) }
                }
            }
            if let draft { correction(draft) } else {
                HStack(spacing: 14) {
                    Button("Corriger") { draft = Draft(minutes: Self.minutes(run), effort: run.effort) }.accessibilityIdentifier("training-run-correct")
                    Button("Supprimer") { if store.remove(run, text: "Séance « \(run.workoutName) » supprimée.") { onOpen(nil) } }.accessibilityIdentifier("training-run-delete")
                }
                .buttonStyle(HomeLinkButtonStyle())
            }
            if let notice = store.notice { Text(notice).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private static func minutes(_ run: TrainingRun) -> String { String(max(1, (run.activeSeconds + 30) / 60)) }
    /// Nil: not a length from a minute to a day. A length left as it was keeps its seconds.
    private func seconds(_ draft: Draft) -> Int? {
        if draft.minutes == Self.minutes(run) { return run.activeSeconds }
        return Int(draft.minutes.trimmingCharacters(in: .whitespaces)).flatMap { (1...1_440).contains($0) ? $0 * 60 : nil }
    }
    private func correction(_ value: Draft) -> some View {
        let typed = Binding(get: { draft?.minutes ?? "" }, set: { draft?.minutes = $0 }), seconds = seconds(value)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Durée").homeText(13, HomeTheme.muted)
                TextField("Durée en minutes", text: typed).textFieldStyle(.plain).modifier(TrainingFieldBox(error: seconds == nil)).frame(width: 72)
                    .accessibilityLabel("Durée en minutes").accessibilityIdentifier("training-run-minutes")
                Text("min").homeText(13, HomeTheme.muted)
            }
            if seconds == nil { Text("Un nombre de minutes, de 1 à 1440.").homeText(12, HomeTheme.error) }
            TrainingEffortPills(effort: value.effort) { draft?.effort = value.effort == $0 ? nil : $0 }
            HStack(spacing: 8) {
                Button("Annuler") { draft = nil }.buttonStyle(HomeSecondaryButtonStyle())
                Button("Enregistrer") { if let seconds, store.correct(run, seconds: seconds, effort: value.effort) { draft = nil } }
                    .buttonStyle(HomeSecondaryButtonStyle()).disabled(seconds == nil).keyboardShortcut(.defaultAction).accessibilityIdentifier("training-run-save")
            }
        }
    }
    private func number(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).homeText(20, .semibold, tracking: -0.5, HomeTheme.ink).monospacedDigit()
            Text(name).homeText(12, HomeTheme.muted)
        }
        .lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }
    private func fact<Value: View>(_ name: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 12) { Text(name).homeText(13, HomeTheme.muted); Spacer(minLength: 0); value() }
            .lineLimit(1).frame(height: 36).accessibilityElement(children: .combine)
    }
}

/// « Au fil du temps »: how long the same workout took, each point opens its own.
private struct TrainingOverTime: View {
    let runs: [TrainingRun]
    let here: UUID
    let onOpen: (UUID) -> Void
    private static let height: CGFloat = 96

    var body: some View {
        let values = runs.map { Double($0.activeSeconds) }, low = values.min() ?? 0, high = values.max() ?? 1
        func y(_ value: Double) -> CGFloat { Self.height * (0.86 - 0.5 * CGFloat(high == low ? 0.5 : (value - low) / (high - low))) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 4) {
                Text("Au fil du temps").homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Text("· durée").homeText(12, HomeTheme.muted)
            }
            VStack(spacing: 6) {
                ZStack {
                    GeometryReader { area in
                        let column = area.size.width / CGFloat(max(1, runs.count))
                        Path { path in
                            for (index, value) in values.enumerated() {
                                let point = CGPoint(x: column * (CGFloat(index) + 0.5), y: y(value))
                                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                            }
                        }
                        .stroke(HomeTheme.health, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                    .accessibilityHidden(true)
                    HStack(spacing: 0) {
                        ForEach(runs) { run in
                            let level = y(Double(run.activeSeconds)), mine = run.id == here
                            Button { onOpen(run.id) } label: {
                                ZStack(alignment: .top) {
                                    Color.clear
                                    Text(TrainingText.length(run.activeSeconds)).homeText(12, mine ? .semibold : .medium, mine ? HomeTheme.ink : HomeTheme.muted).monospacedDigit().padding(.top, level - 24)
                                    Circle().fill(mine ? HomeTheme.ink : HomeTheme.health).overlay(Circle().strokeBorder(HomeTheme.card, lineWidth: 2)).frame(width: 11, height: 11).padding(.top, level - 5.5)
                                }
                                .frame(maxWidth: .infinity).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel(JournalTrendsText.day(run.startedAt) + ", " + TrainingText.length(run.activeSeconds)).accessibilityAddTraits(mine ? .isSelected : [])
                        }
                    }
                }
                .frame(height: Self.height)
                HStack(spacing: 0) {
                    ForEach(runs) { Text(HomeDate.text($0.startedAt, "d MMM", .current)).homeText(11, $0.id == here ? .semibold : .regular, $0.id == here ? HomeTheme.ink : HomeTheme.muted).frame(maxWidth: .infinity) }
                }
                .accessibilityHidden(true)
            }
        }
        .padding(24).homeCard(shadow: true).accessibilityElement(children: .contain).accessibilityIdentifier("training-run-time")
    }
}

#endif
