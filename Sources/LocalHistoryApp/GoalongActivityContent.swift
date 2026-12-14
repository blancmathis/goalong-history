#if os(macOS)
import Foundation
import SwiftUI
import Charts
import LocalHistoryCore

/// Where the classification of work stands, as Activité should explain it.
struct GoalongWorkStatus: Equatable {
    var hasDefinition = true
    var isClassifying = false
    var progress: String? = nil
    var problem: String? = nil
    /// Opening Activité sends contexts not yet classified to ChatGPT (automatic, consented, connected).
    var classifiesOnOpen = false
    /// The sentence the person wrote for what counts as work (nil: not written yet).
    var definitionText: String? = nil
    /// The three states of the contexts on screen; nil until they are read.
    var counts: [GoalongWorkState.Bucket: Int]? = nil
    var seconds: [GoalongWorkState.Bucket: TimeInterval] = [:]
    var passLine: GoalongWorkPassLine.Line? = nil
    var stateIssue: String? = nil
    /// What the counts cover when it is more than one day (« 7 derniers jours »).
    var scopeNote: String? = nil
    /// « À classer » of a one-day view, from the same states as the card (waiting, to clarify, too short); nil
    /// until they are read, or when the view covers several days.
    var unclassifiedSeconds: TimeInterval? = nil

    /// A newer read of work states must never count already classified time twice.
    func pendingSeconds(available: TimeInterval) -> TimeInterval {
        guard let unclassifiedSeconds, stateIssue == nil, (0...max(0, available)).contains(unclassifiedSeconds) else {
            return available
        }
        return unclassifiedSeconds
    }
    static let preview = GoalongWorkStatus()

    /// Pure: the time not classified yet, read off the work states of a single day (review of PR #320, finding 9).
    static func unclassifiedSeconds(_ seconds: [GoalongWorkState.Bucket: TimeInterval]?, dayCount: Int?) -> TimeInterval? {
        guard let seconds, dayCount == 1 else { return nil }
        return [.waiting, .toClarify, .tooShort].reduce(0) { $0 + (seconds[$1] ?? 0) }
    }
}

/// The secondary views of Activité. The summary answers « combien, quand, sur quoi » ;
/// each view below answers one further question and is reached by its name.
enum GoalongActivityDetail: String, CaseIterable, Identifiable {
    case rhythm, usage, sessions, texture, agenda, code, sleep, reports, screenTime, coverage
    var id: String { rawValue }

    func title(isDay: Bool) -> String {
        switch self {
        case .rhythm: return isDay ? "Rythme" : "Jour par jour"
        case .usage: return "Applications et sites"
        case .sessions: return "Séances et concentration"
        case .texture: return "Clavier et lecture"
        case .agenda: return "Appels et agenda"
        case .code: return "Agents et code"
        case .sleep: return "Sommeil et activité"
        case .reports: return "Bilans et projets"
        case .screenTime: return "Temps d’écran Apple"
        case .coverage: return "Couverture et sources"
        }
    }

    /// R-75 (R4d-10): the title the detail header shows. Nil where the first section already carries the same
    /// words (« Applications et sites », « Appels et agenda »…): the page never says its name twice.
    func headerTitle(isDay: Bool) -> String? {
        switch self {
        case .rhythm: return "Rythme"
        case .texture, .coverage, .screenTime: return title(isDay: isDay)
        case .usage, .sessions, .agenda, .code, .sleep, .reports: return nil
        }
    }

    static let fullDayHelp = "Montrer les 24 heures, de minuit à minuit, et pas seulement les heures actives."
    static let noDurationCaption = "Aucune durée mesurée pour l’instant"
    static func exploreItems(isPreview: Bool, isAvailable: (Self) -> Bool) -> [Self] {
        allCases.filter { !($0 == .screenTime && isPreview) && isAvailable($0) }
    }

    /// Views that only read the observations of the period.
    var needsObservations: Bool { self == .rhythm || self == .usage || self == .sessions || self == .texture }
}

/// R-75 (R4d-10): the one header of every Activité detail: the way back, then the title, at one spacing.
struct GoalongDetailHeader: View {
    var title: String?
    var backHelp: String
    var titleIdentifier = "activity-detail-title"
    var onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onBack) { Label("Retour à l’activité", systemImage: "chevron.left") }
                .buttonStyle(LHQuietButtonStyle()).font(.system(size: 13))
                .help(backHelp)
                .accessibilityIdentifier("activity-detail-back")
            if let title {
                Text(title).font(LHTheme.sheetTitleFont).tracking(-0.4)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier(titleIdentifier)
            }
        }
    }
}

/// Pure presentation. Native snapshot tests render this without opening user stores.
struct GoalongAnalyticsContent: View {
    let payload: GoalongAnalyticsPayload
    @Binding var focusMinutes: Int
    var lanes = GoalongActivityLanes()
    var workStatus = GoalongWorkStatus.preview
    /// Why nothing new is recorded right now, as the banner above the page says; nil when recording runs.
    var recording: GoalongRecordingStateNotice.Kind? = nil
    /// Writes refused (disk full or folder refused) and since when; the banner above holds the action.
    var storageStop: GoalongActivityEmptyCopy.StorageStop? = nil
    var onDay: (Date) -> Void = { _ in }
    var onWork: () -> Void = {}
    /// Opens the correction of the day on screen; the task is the one clicked, if any.
    var onReview: (String?) -> Void = { _ in }
    /// « À préciser (N) » opens the sheet of questions.
    var onClarify: () -> Void = {}
    var onHistory: () -> Void = {}
    /// « Réessayer » of an unreadable day: reads the sources again (T-057 U1, idea 10).
    var onRetry: () -> Void = {}
    var onProjects: () -> Void = {}
    var onHistoryDay: (Date) -> Void = { _ in }
    var onRecap: (Date) -> Void = { _ in }
    /// The named view on screen; nil is the summary. Owned by the page so it survives a change of day.
    var detail: Binding<GoalongActivityDetail?> = .constant(nil)
    @State private var grouping: GoalongActivityUsageGrouping = .sites
    @State private var allCards = false
    @State private var module = "all"
    @State private var hourly = true
    @State private var fullDay = false
    @State private var selectedUsage: GoalongActivityUsageItem?
    @State private var exportMessage: String?
    @State private var allTasks = false
    @Environment(\.goalongReduceMotion) private var reduceMotion

    private var current: GoalongLocalAnalytics.Period { payload.current }
    private var isDay: Bool { current.days.count == 1 }
    private var focus: [GoalongLocalAnalytics.Focus] { current.focus(minimumMinutes: focusMinutes) }
    private var focusSeconds: Double { current.focusSeconds(minimumMinutes: focusMinutes) }
    private var sparse: Bool { current.activeSeconds > 0 && current.activeSeconds < 600 }
    private var summary: GoalongActivitySummary {
        GoalongActivitySummary(payload: payload)
    }
    private var usageItems: [GoalongActivityUsageItem] {
        GoalongActivityProjection.usage(current, grouping: grouping, previous: payload.previous)
    }

    #if DEBUG
    /// Tests only (R14c): bodies evaluated per period length. The view-switch timing checks that a click on a period
    /// built that period inside its measured window: a measure that saw no work fails, it never passes silently.
    @MainActor static var builtPeriods: [Int: Int] = [:]
    #endif

    var body: some View {
        #if DEBUG
        let _ = Self.builtPeriods[current.days.count, default: 0] += 1
        #endif
        let summary = self.summary
        let tasks = payload.tasks
        // R14a: lazy inside the page's lazy stack: the sections under the window are built when scrolled to.
        LazyVStack(alignment: .leading, spacing: LHTheme.sectionSpacing) {
            if let shown = detail.wrappedValue, isAvailable(shown) {
                detailView(shown, summary: summary)
            } else if current.observedSeconds > 0 {
                hero(summary)
                if showsWorkCard(summary) { workCard(summary) }
                if !tasks.isEmpty { tasksSection(tasks) }
                recapSection
                // A written note is a section of the day; the way to write one is an entry of the index below.
                let hasNote = !(lanes.note ?? "").isEmpty
                if isDay && lanes.noteAvailable && hasNote {
                    GoalongDayNoteBlock(note: lanes.note, isPreview: payload.isPreview, onEdit: lanes.editNote)
                }
                exploreSection(offersNote: isDay && lanes.noteAvailable && !hasNote)
            } else if GoalongActivityEmptyCopy.bannerHoldsEmptyDay(isDay: isDay, isToday: isEmptyTodayCandidate,
                        eventCount: current.eventCount, incompleteDays: current.incompleteDays,
                        purged: isDay && current.days.first?.dayReason == .purgedWithoutSummary, recording: recording) {
                // R-74: recording stopped today with nothing read; the banner above says it and holds the one action.
                // No second block, no empty « Explorer » list (R-80).
                if isDay && lanes.noteAvailable {
                    GoalongDayNoteBlock(note: lanes.note, isPreview: payload.isPreview, onEdit: lanes.editNote)
                }
            } else {
                // The note belongs to the empty day: 16 pt under it (8 + the empty state's own 8), not a section gap (UI-14, écran 13/17).
                VStack(alignment: .leading, spacing: 8) {
                    emptyState
                    if isDay && lanes.noteAvailable {
                        GoalongDayNoteBlock(note: lanes.note, isPreview: payload.isPreview, onEdit: lanes.editNote)
                    }
                }
                exploreSection(offersNote: false)
            }
            // Apple's source has its own explanations; these describe Goalong's observations only.
            if detail.wrappedValue != .screenTime {
                VStack(alignment: .leading, spacing: 4) {
                    // The row's hover background spills out of the text: the chevron sits on the titles' edge.
                    methodology.padding(.horizontal, -6)
                    Text(payload.isPreview ? "Données fictives, non enregistrées."
                         : workStatus.classifiesOnOpen
                         ? "Durées calculées sur ce Mac ; nouveaux contextes classés automatiquement par ChatGPT deux fois par jour au plus. Actualisé à \(time(payload.updatedAt))."
                         : "Calculé sur ce Mac, sans envoi. Actualisé à \(time(payload.updatedAt)).")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.tertiaryText)
                        .padding(.top, 12)
                }
            }
        }
        .sheet(item: $selectedUsage) { item in
            GoalongActivityUsageDetail(item: item, period: current, grouping: grouping,
                isPreview: payload.isPreview, onHistoryDay: { day in
                    selectedUsage = nil
                    if !payload.isPreview { onHistoryDay(day) }
                })
                .goalongControls()
                .goalongDismissOnOutsideClick()
        }
        // Without a container, the identifier below replaces the ids of every control inside the page.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity-content")
    }

    // MARK: - Hero: the figure, its three figures, the thread

    /// The statement of the period, always in this order (DESIGN.md, Activité): the figure, one line of context,
    /// the figures that complete it, then the period itself as a thread. Each number is written once.
    private func hero(_ summary: GoalongActivitySummary) -> some View {
        let figures = heroFigures(summary)
        return VStack(alignment: .leading, spacing: 0) {
            headline(summary, figures: figures)
                .accessibilityIdentifier("activity-primary-metrics")
            secondaryFigures(summary, figures: figures)
                .padding(.top, 24)
            // The marks beside the figures above are the thread's legend: no second line of names here.
            if isDay, let day = current.days.first {
                // The day thread keeps its own 16-pt line above the band, for the pointer's readout.
                let range = chartDateRange
                GoalongDayThread(day: day, range: range, hourStride: Self.strideHours(for: range), showsLegend: false)
                    .padding(.top, 8)
            } else {
                GoalongThreadWeave(period: current, onDay: onDay, showsLegend: false)
                    .padding(.top, 24)
            }
            coverage.padding(.top, 16)
        }
    }

    /// « À classer » of one day: the work states the card counts when read, so both say the same time.
    private func dayUnclassified(_ summary: GoalongActivitySummary) -> Double {
        workStatus.pendingSeconds(available: summary.unclassifiedSeconds)
    }

    /// What the big figure holds: work once a verdict exists, else the time left to classify, else nothing (words).
    private func heroFigures(_ summary: GoalongActivitySummary) -> (work: String?, pending: String?) {
        let known = summary.workIsMeasurable || summary.workSeconds > 0
        let work = isDay ? summary.workSeconds : summary.averagePerDay(.work)
        let workFigure = GoalongActivityHeadline.workFigure(known: known, seconds: work)
        // R-91 (R4d-11): before any verdict the hero is still a figure, the time left to classify, at the same size.
        let pending = workFigure == nil ? GoalongActivityHeadline.pendingFigure(
            known: known, seconds: isDay ? dayUnclassified(summary) : summary.averagePerDay(.unclassified)) : nil
        return (workFigure, pending)
    }

    /// The big figure is always work, beside the mark of its series in the thread. Without any verdict yet,
    /// work is unknown: the page says so in words, never zero. One line of context under it; the rest of the
    /// same active time is the figures below.
    private func headline(_ summary: GoalongActivitySummary, figures: (work: String?, pending: String?)) -> some View {
        let figure = figures.work ?? figures.pending
        let unit = GoalongActivityHeadline.unit(work: figures.work != nil, isDay: isDay)
        let value = figure ?? GoalongActivityHeadline.unknownWork
        // VoiceOver still hears the whole statement in this one element; the figures below repeat it part by part.
        let split = headlineSplit(summary, showsPending: figures.pending == nil)
        // Read once: in Day view the line measures the gaps of the day.
        let context = headlineContext(summary)
        let details = headlineDetails(summary, context: context)
        return VStack(alignment: .leading, spacing: 8) {
            if let figure {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(figure).font(LHTheme.heroFont).tracking(LHTheme.heroTracking)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .goalongNumericTransition()
                        .animation(reduceMotion ? nil : LHTheme.settle, value: figure)
                    // The mark hangs in the unit's own leading padding: the unit keeps the figure's baseline.
                    Text(unit).font(.system(size: 17, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                        .padding(.leading, 15)
                        .overlay(alignment: .leading) { seriesMark(figures.work != nil ? .work : .unclassified) }
                }
            } else {
                Text(value).font(.system(size: 34, weight: .bold)).tracking(-0.6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(context).font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Temps de travail")
        .accessibilityValue("\(figure.map { "\($0) \(unit)" } ?? value), \(split). \(details.joined(separator: ". "))")
    }

    /// The colour of a class of the thread, always beside its name.
    private func seriesMark(_ kind: GoalongLocalAnalytics.Kind) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(GoalongActivityClassStyle.color(kind))
            .frame(width: 8, height: 8).accessibilityHidden(true)
    }

    /// The figures that complete the hero, in the thread's order: the other classes beside their marks, then the
    /// active time they add up to with work. With the hero they name every colour of the thread.
    private func secondaryFigures(_ summary: GoalongActivitySummary, figures: (work: String?, pending: String?)) -> some View {
        let value: (GoalongLocalAnalytics.Kind) -> Double = { kind in
            guard isDay else { return summary.averagePerDay(kind) ?? 0 }
            return kind == .other ? summary.otherSeconds : dayUnclassified(summary)
        }
        let active = isDay ? current.activeSeconds : (summary.averageActivePerDay ?? 0)
        let unit = isDay ? nil : "par jour"
        let share: (Double) -> String = { "\(percent(active > 0 ? $0 / active : 0)) du temps actif" }
        let other = value(.other), unclassified = value(.unclassified)
        // Short columns read as one group: the series keep a fixed width and do not spread over a wide window.
        // « Temps actif » comes last and takes the rest: its comparison stays on one line when the window allows.
        // While the hero holds « à classer », that column is not repeated here.
        let column: CGFloat = 232
        // Before any verdict nothing is known to be outside work: a dash, never a zero that reads as a measure.
        let otherKnown = summary.workIsMeasurable || summary.workSeconds > 0 || other >= 60
        return HStack(alignment: .top, spacing: 24) {
            figure(GoalongActivityClassStyle.label(.other), value: otherKnown ? duration(other) : "—",
                   unit: otherKnown ? unit : nil, mark: GoalongActivityClassStyle.color(.other),
                   detail: otherKnown ? share(other) : "Pas encore classé",
                   help: "Temps actif que votre définition ne compte pas comme travail.", maxWidth: column)
            if figures.pending == nil {
                figure(GoalongActivityClassStyle.label(.unclassified), value: duration(unclassified), unit: unit,
                       mark: GoalongActivityClassStyle.color(.unclassified),
                       detail: unclassified > 0 ? share(unclassified) : "Tout est classé",
                       help: "Temps actif qui n’a pas encore de verdict.", maxWidth: column)
            }
            figure("Temps actif", value: duration(active), unit: unit, detail: activeDetail(summary),
                   help: "Temps actif = Travail + Hors travail + À classer.")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity-secondary-metrics")
    }

    /// Under « Temps actif »: how it compares, or why nothing compares yet; else what it adds up. While the
    /// comparison is read the line stays empty (its height kept): no sentence shows for an instant, then changes.
    private func activeDetail(_ summary: GoalongActivitySummary) -> String {
        if let comparison = summary.comparison { return comparison.figureLine }
        if payload.comparisonPending { return "\u{00A0}" }
        return GoalongActivityHeadline.noComparisonReason(isDay: isDay, hasComparison: false,
                                                          pending: payload.comparisonPending, days: current.days.count)
            ?? "Travail, hors travail et à classer"
    }

    /// « sur 5 h 22 actives · 40 min hors travail · 7 min à classer » : work + the rest = active (VoiceOver's sentence).
    private func headlineSplit(_ summary: GoalongActivitySummary, showsPending: Bool = true) -> String {
        let value: (GoalongLocalAnalytics.Kind) -> Double = { kind in
            guard isDay else { return summary.averagePerDay(kind) ?? 0 }
            return kind == .other ? summary.otherSeconds : dayUnclassified(summary)
        }
        let active = isDay ? current.activeSeconds : (summary.averageActivePerDay ?? 0)
        var parts = ["sur \(duration(active)) de temps actif"]
        if value(.other) >= 60 { parts.append("\(duration(value(.other))) hors travail") }
        if showsPending && value(.unclassified) >= 60 { parts.append("\(duration(value(.unclassified))) à classer") }
        return parts.joined(separator: ", ")
    }

    /// The one line under the figure: where the day sits (or what the period adds up to), and whether it still runs.
    private func headlineContext(_ summary: GoalongActivitySummary) -> String {
        let running = isDay && !payload.isPreview && current.days.contains { GoalongToday.isToday($0.date) }
        if let bounds = summary.dayBounds {
            // Gaps inside the day change how its figures read; the night around it does not.
            let missing = payload.missingObservationSeconds
            return "De \(GoalongActivitySummary.time(bounds.start)) à \(GoalongActivitySummary.time(bounds.end))"
                + (missing >= 600 ? ", dont \(duration(missing)) non observées" : "")
                + (running ? ", journée en cours" : "")
        }
        if isDay { return "Activité observée au premier plan" + (running ? ", journée en cours" : "") }
        let days = current.daysWithObservations
        return "\(duration(current.activeSeconds)) de temps actif sur \(days) jour\(days > 1 ? "s" : "") observé\(days > 1 ? "s" : "")"
            + (summary.averageExcludesToday ? ", moyenne sans aujourd’hui" : "")
    }

    /// VoiceOver's sentence: the context line, then the comparison the « Temps actif » figure shows.
    private func headlineDetails(_ summary: GoalongActivitySummary, context: String) -> [String] {
        var lines = [context]
        if let line = summary.comparison?.headlineLine(isDay: isDay) { lines.append(line) }
        else if let reason = GoalongActivityHeadline.noComparisonReason(isDay: isDay, hasComparison: summary.comparison != nil,
                                                                        pending: payload.comparisonPending, days: current.days.count) {
            lines.append(reason)
        }
        return lines
    }

    /// The figures of « Séances et concentration »: plain columns, no tiles.
    private func sessionFigures(_ summary: GoalongActivitySummary) -> some View {
        HStack(alignment: .top, spacing: 24) {
            concentrationFigure(summary); switchesFigure(summary)
            figure("Focus observé", value: duration(focusSeconds),
                   detail: "\(focus.count) séance\(focus.count > 1 ? "s" : "") de \(focusMinutes) min ou plus",
                   help: "Temps passé dans des séances continues d’au moins \(focusMinutes) minutes.")
        }
    }

    private func concentrationFigure(_ summary: GoalongActivitySummary) -> some View {
        if summary.workIsMeasurable, let block = summary.longestWorkBlock {
            let blocks = summary.workBlocks.count
            return figure("Plus longue séance de travail", value: duration(block.workSeconds),
                          detail: block.task.map { "Sur \($0)" } ?? "Sur une même tâche",
                          help: "Plus longue séance sur une même tâche. \(blocks) séance\(blocks > 1 ? "s" : "") de 25 min ou plus.")
        }
        let longest = summary.longestSequence
        return figure("Plus longue séance", value: longest.map { duration($0.seconds) } ?? "—",
                      detail: longest.map { "Dans \(GoalongActivityPresentation.displayName($0.host ?? $0.application))" }
                        ?? "Aucune période continue",
                      help: "Plus longue période continue dans une même app ou un même site.")
    }

    private func switchesFigure(_ summary: GoalongActivitySummary) -> some View {
        guard let perHour = summary.changesPerActiveHour, let every = summary.secondsPerChange else {
            return figure("Changements d’app", value: "—", detail: "Pas assez d’activité", help: nil)
        }
        let sameTask = current.sameTaskChanges
        return figure("Changements d’app", value: "\(Int(perHour.rounded()))", unit: "/ h",
                      detail: "Un changement toutes les \(GoalongActivitySummary.shortInterval(every))",
                      help: "\(FrenchCount.count(summary.contextChanges, "changement", "changements")) d’app ou de site au total"
                        + (sameTask > 0 ? ", dont \(sameTask) sans quitter la tâche." : "."))
    }

    private func figure(_ title: String, value: String, unit: String? = nil, mark: Color? = nil,
                        detail: String, help: String?, maxWidth: CGFloat = .infinity) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let mark {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(mark).frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                }
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(LHTheme.figureFont(22)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
                    .goalongNumericTransition()
                    .animation(reduceMotion ? nil : LHTheme.settle, value: value)
                if let unit { Text(unit).font(.system(size: 12, weight: .medium)).foregroundStyle(LHTheme.secondaryText) }
            }
            Text(detail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: maxWidth, alignment: .leading)
        .help(help ?? detail)
        .accessibilityElement(children: .combine)
        .accessibilityHint(help ?? "")
    }

    /// Only what changes how the figures should be read; nothing when the period is complete.
    @ViewBuilder private var coverage: some View {
        let restored = current.days.filter { $0.observedSeconds > 0 && !$0.hasDetailedSource }.count
        if current.incompleteDays > 0 {
            GoalongNote("\(FrenchCount.count(current.incompleteDays, "jour illisible ou incomplet, exclu", "jours illisibles ou incomplets, exclus")) des totaux. Actualisez ou consultez l’historique.",
                        tone: .warning)
        } else if restored > 0 {
            GoalongNote(isDay ? "Détail effacé après la durée de conservation. Cette journée est relue depuis son résumé : durées, apps et sites, sans titres de fenêtre."
                        : "\(restored) jour\(restored > 1 ? "s" : "") relu\(restored > 1 ? "s" : "") depuis leur résumé : leur détail a été effacé après la durée de conservation.")
        } else if sparse {
            GoalongNote("Vos premières observations sont déjà visibles. Le graphique adapte son échelle aux petites durées.")
        } else if !isDay && current.daysWithObservations < current.days.count {
            GoalongNote("\(GoalongUIFormat.count(current.daysWithObservations, "jour")) sur \(current.days.count) \(current.daysWithObservations > 1 ? "ont" : "a") une activité mesurée. Les jours sans données restent vides : ils ne comptent pas comme des journées à zéro.")
        }
    }

    // MARK: - Insights and classification

    /// Explains why work is not measured yet and offers the one useful next step.
    private func showsWorkCard(_ summary: GoalongActivitySummary) -> Bool {
        guard !payload.isPreview, summary.activeSeconds > 0 else { return false }
        return true
    }

    /// "À retenir" only adds what the headline figures and the classification card do not already say.
    static func additionalInsights(_ insights: [GoalongActivitySummary.Insight], isDay: Bool,
                                   showsClassification: Bool) -> [GoalongActivitySummary.Insight] {
        insights.filter { insight in
            switch insight.id {
            case "switches", "comparison", "work": return false
            case "bounds": return !isDay
            case "classify": return !showsClassification
            default: return true
            }
        }
    }

    private func insightsSection(_ summary: GoalongActivitySummary, items: [GoalongActivityUsageItem],
                                 showsClassification: Bool) -> some View {
        let insights = Self.additionalInsights(
            summary.insights(topUsage: items.first, biggestChange: GoalongActivitySummary.biggestChange(items)),
            isDay: isDay, showsClassification: showsClassification)
        return Group {
            if !insights.isEmpty {
                GoalongSection(title: "À retenir") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(insights) { insight in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Group {
                                    if let app = insight.app {
                                        AppIconView(bundleIdentifier: app.bundleIdentifier, appName: app.name, size: 16)
                                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                                    } else {
                                        Image(systemName: insight.symbol).font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(insight.tone == .attention ? LHTheme.warning
                                                : insight.tone == .positive ? LHTheme.success : LHTheme.secondaryText)
                                    }
                                }
                                .frame(width: 18)
                                .accessibilityHidden(true)
                                Text(insight.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }.accessibilityIdentifier("activity-insights")
            }
        }
    }

    private func stateColumn(_ title: String, bucket: GoalongWorkState.Bucket, id: String) -> some View {
        let count = workStatus.counts?[bucket] ?? 0
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(workStatus.counts == nil ? "…" : "\(count) contexte\(count > 1 ? "s" : "")")
                .font(.system(size: 17, weight: .semibold)).monospacedDigit()
            if workStatus.counts != nil, count > 0 {
                Text(duration(workStatus.seconds[bucket] ?? 0)).font(.system(size: 12)).monospacedDigit().foregroundStyle(LHTheme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine).accessibilityIdentifier(id)
    }

    /// The three states of the classification. « À préciser » is the only one that asks for something.
    private func workCard(_ summary: GoalongActivitySummary) -> some View {
        LHCard {
            VStack(alignment: .leading, spacing: 14) {
                GoalongWorkDefinitionText.view(sentence: workStatus.definitionText, onEdit: onWork)
                Divider()
                if let issue = workStatus.stateIssue {
                    GoalongNote(issue, tone: .warning)
                    Button("Actualiser l’activité", action: onRetry).buttonStyle(LHSecondaryButtonStyle())
                        .accessibilityIdentifier("activity-retry-classification-read")
                } else {
                    workStateColumns
                    if let seconds = workStatus.seconds[.tooShort], seconds > 0 {
                        Text("Activités trop courtes pour le classement automatique · \(duration(seconds))")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("activity-state-too-short")
                    }
                }
                if let line = workStatus.passLine {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        if workStatus.isClassifying { ProgressView().controlSize(.small) }
                        Text(line.text).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("activity-pass-line")
                        if let title = line.linkTitle {
                            Button(title, action: onWork).buttonStyle(LHQuietButtonStyle()).font(.system(size: 12, weight: .medium))
                                .accessibilityIdentifier("activity-pass-link")
                        }
                    }
                }
                if let note = workStatus.scopeNote {
                    Text(note).font(.system(size: 12)).foregroundStyle(LHTheme.tertiaryText)
                }
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("activity-classification")
    }

    private var workStateColumns: some View {
        let clarify = workStatus.counts?[.toClarify] ?? 0
        return HStack(alignment: .top, spacing: 16) {
            stateColumn("Classé", bucket: .classified, id: "activity-state-classified")
            stateColumn("En attente du classement automatique", bucket: .waiting, id: "activity-state-waiting")
            VStack(alignment: .leading, spacing: 8) {
                if clarify > 0 {
                    Text("Le classement n’a pas su trancher").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                    Button("À préciser (\(clarify))", action: onClarify).buttonStyle(LHPrimaryButtonStyle())
                        .accessibilityIdentifier("activity-clarify")
                    Text(duration(workStatus.seconds[.toClarify] ?? 0)).font(.system(size: 12)).monospacedDigit()
                        .foregroundStyle(LHTheme.secondaryText)
                } else {
                    stateColumn("À préciser", bucket: .toClarify, id: "activity-state-clarify")
                }
            }.frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func tasksSection(_ tasks: [GoalongWorkTask]) -> some View {
        let total = max(1, tasks.reduce(0) { $0 + $1.seconds })
        let visible = allTasks ? tasks : Array(tasks.prefix(5))
        return GoalongSection(title: "Tâches") {
            if !payload.isPreview {
                Button("Corriger l’attribution") { onReview(nil) }.buttonStyle(LHQuietButtonStyle()).font(.system(size: 13))
                    .help(isDay ? "Corriger le classement d’une tâche de cette journée"
                          : "Corriger le classement d’une tâche du \(shortDate(anchorDay))")
                    .accessibilityIdentifier("activity-tasks-review")
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(visible) { task in
                    Group {
                        if payload.isPreview {
                            taskRow(task, total: total).help(task.name)
                        } else {
                            Button { onReview(task.name) } label: { taskRow(task, total: total) }
                                .buttonStyle(LHNavigationButtonStyle(cornerRadius: 6))
                                .help("\(task.name), cliquer pour corriger son classement")
                                .accessibilityHint("Ouvre la correction du classement de cette tâche")
                        }
                    }
                    // The text starts on the section title's edge; the hover fill reaches 6 pt past it, as in « Explorer ».
                    .padding(.horizontal, -6)
                }
                tasksFooter(count: tasks.count)
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("activity-tasks")
    }

    /// One row per task, the anatomy of every row of the page: the name above where it happened, then its share
    /// of the tasks' time as the same short bar on every row, and the figures on the right edge.
    private func taskRow(_ task: GoalongWorkTask, total: Double) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                let detail = taskDetail(task)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            GoalongShareBar(share: task.seconds / total, color: LHTheme.workData).frame(width: 160)
            Text(duration(task.seconds)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .frame(width: 64, alignment: .trailing)
            Text(percent(task.seconds / total)).font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(LHTheme.secondaryText).frame(width: 42, alignment: .trailing)
        }
        .padding(.vertical, 6).padding(.horizontal, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Under the list: the rest of the tasks when there are more, then what the section counts and where to change it.
    @ViewBuilder private func tasksFooter(count: Int) -> some View {
        if count > 5 {
            GoalongListLink(allTasks ? "Réduire" : "Voir les \(count) tâches") { allTasks.toggle() }
                .padding(.top, 8)
        }
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Votre travail par projet, quelles que soient les applications.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            if !payload.isPreview {
                // « Définition du travail » opens over Activité: the definition changes where its effect shows.
                Button("Définition du travail…", action: onWork).buttonStyle(LHQuietButtonStyle()).font(.system(size: 12))
                    .help("Changer ce qui compte comme travail pour vous")
                    .accessibilityIdentifier("activity-tasks-definition")
            }
        }
        .padding(.top, 12)
    }

    private func taskDetail(_ task: GoalongWorkTask) -> String {
        task.mainApplications.prefix(3).map { GoalongActivityPresentation.displayName($0) }.joined(separator: ", ")
    }

    // MARK: - Summary end: the day's recap, then the named views

    /// A saved daily recap of the day, in a few lines; nothing when there is none.
    @ViewBuilder private var recapSection: some View {
        if isDay, let day = current.days.first,
           let card = payload.cards.first(where: { card in
               card.module == "dailyRecap" && cardDay(card.day).map { Calendar.current.isDate($0, inSameDayAs: day.date) } == true
           }) {
            GoalongSection(title: "Bilan du jour") {
                Button("Lire le bilan") { onRecap(day.date) }.buttonStyle(LHQuietButtonStyle()).font(.system(size: 13))
                    .disabled(payload.isPreview).accessibilityIdentifier("activity-recap-open")
            } content: {
                Text(.init(card.summary)).font(.system(size: 13)).lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }.accessibilityElement(children: .contain).accessibilityIdentifier("activity-recap")
        }
    }

    /// R-91 (R4d-11): the same list whatever the state of the period; only a missing source or a preview removes a line.
    private var exploreItems: [GoalongActivityDetail] {
        GoalongActivityDetail.exploreItems(isPreview: payload.isPreview, isAvailable: isAvailable)
    }

    /// A day-only view needs one day and its source; the others are always there.
    private func isAvailable(_ item: GoalongActivityDetail) -> Bool {
        switch item {
        case .agenda: return isDay && lanes.agenda != nil
        case .code: return isDay && lanes.code != nil
        case .sleep: return isDay && lanes.sleep != nil
        default: return true
        }
    }

    private func exploreCaption(_ item: GoalongActivityDetail) -> String {
        // A single shared explanation above the first four rows. Their positions and actions stay put.
        if item.needsObservations && current.observedSeconds == 0 { return "" }
        switch item {
        case .rhythm: return isDay ? "À quel moment, dans quelle app" : "Le détail de chaque jour"
        case .usage: return "Le temps passé dans chaque app et chaque site"
        case .sessions: return "Plus longues séances, changements d’app, comparaison"
        case .texture: return GoalongActivityTexture.caption(current.breakdown)
        case .agenda: return lanes.agenda?.caption ?? ""
        case .code: return lanes.code?.caption ?? ""
        case .sleep: return lanes.sleep?.caption ?? ""
        case .coverage: return coverageCaption
        case .reports:
            let count = payload.cards.count
            return count == 0 ? "Aucun bilan enregistré, analyse facultative"
                : "\(FrenchCount.count(count, "bilan ou projet enregistré", "bilans ou projets enregistrés"))"
        case .screenTime: return "Source Apple distincte, jamais additionnée"
        }
    }

    /// The key figure of « Couverture et sources »: time without observation inside the day.
    private var coverageCaption: String {
        let summary = self.summary
        let missing = payload.missingObservationSeconds
        if isDay, let range = summary.dayBounds {
            let span = "entre \(GoalongActivitySummary.time(range.start)) et \(GoalongActivitySummary.time(range.end))"
            return missing >= 1 ? "\(duration(missing)) sans observation \(span)" : "Suivi continu \(span)"
        }
        return missing >= 1 ? "\(duration(missing)) sans observation pendant les journées" : "Ce que Goalong observe et les sources disponibles"
    }

    /// Named entries, one per question, instead of every view stacked on the page: a two-column index, each entry
    /// its name above what it holds. A day without a note gets one more entry, to write it.
    private func exploreSection(offersNote: Bool) -> some View {
        var entries = exploreItems.map(GoalongExploreEntry.view)
        if offersNote { entries.append(.note) }
        let rows = stride(from: 0, to: entries.count, by: 2).map { Array(entries[$0..<min($0 + 2, entries.count)]) }
        let empty = current.observedSeconds == 0
        return GoalongSection(title: isDay ? "Explorer la journée" : "Explorer la période",
                              subtitle: empty ? "\(GoalongActivityDetail.noDurationCaption) sur ce Mac." : nil) {
            LazyVStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(rows[index]) { entry in exploreEntry(entry) }
                        // A last entry alone keeps its half: the index stays on two columns.
                        if rows[index].count == 1 {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 0).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        .id("activity-explore")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity-explore")
    }

    @ViewBuilder private func exploreEntry(_ entry: GoalongExploreEntry) -> some View {
        switch entry {
        case .view(let item):
            Button { detail.wrappedValue = item } label: {
                exploreLabel(item.title(isDay: isDay), caption: exploreCaption(item)) { GoalongRowChevron(size: 12) }
            }
            .buttonStyle(LHNavigationButtonStyle(cornerRadius: 6))
            // The text starts on the section title's edge; the hover fill reaches 6 pt past it (UI-16B, écran 49).
            .padding(.horizontal, -6)
            .accessibilityIdentifier("activity-explore-\(item.rawValue)")
        case .note:
            Button(action: lanes.editNote) {
                exploreLabel("Note du jour", caption: "Ajouter une note sur cette journée") {
                    Image(systemName: "square.and.pencil").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LHTheme.secondaryText).accessibilityHidden(true)
                }
            }
            .buttonStyle(LHNavigationButtonStyle(cornerRadius: 6))
            .padding(.horizontal, -6)
            .disabled(payload.isPreview)
            .accessibilityIdentifier("activity-note-add")
        }
    }

    private func exploreLabel<Glyph: View>(_ title: String, caption: String, @ViewBuilder glyph: () -> Glyph) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                if !caption.isEmpty {
                    Text(caption).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            glyph()
        }
        .padding(.vertical, 6).padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: - Named views

    @ViewBuilder private func detailView(_ shown: GoalongActivityDetail, summary: GoalongActivitySummary) -> some View {
        // The way back and the title of the sub-page form one header; the sections follow it (R-75, R4d-10).
        GoalongDetailHeader(
            title: shown.needsObservations && current.observedSeconds == 0 ? nil : shown.headerTitle(isDay: isDay),
            backHelp: "Revenir à l’activité de la \(isDay ? "journée" : "période")",
            titleIdentifier: shown == .rhythm ? "activity-rhythm-title" : shown == .screenTime ? "activity-screen-time-title"
                : "activity-detail-title",
            onBack: { detail.wrappedValue = nil })
        if shown.needsObservations && current.observedSeconds == 0 {
            emptyState
        } else {
            switch shown {
            case .rhythm:
                insightsSection(summary, items: usageItems, showsClassification: showsWorkCard(summary))
                rhythmSection
            case .usage:
                usageCard(usageItems)
            case .sessions:
                sessionsSection(summary)
            case .texture:
                GoalongActivityTextureSection(period: current)
            case .agenda:
                if let agenda = lanes.agenda, let day = current.days.first {
                    GoalongAgendaSection(agenda: agenda, day: day, isPreview: payload.isPreview,
                                         onSettings: lanes.openSettings, onAllowCalendar: lanes.allowCalendar)
                }
            case .sleep:
                if let sleep = lanes.sleep { GoalongSleepSection(sleep: sleep) }
            case .code:
                if let code = lanes.code, let day = current.days.first {
                    GoalongCodeSection(code: code, day: day, isPreview: payload.isPreview,
                                       onSettings: lanes.openSettings, onProjects: lanes.chooseProjects)
                }
            case .coverage:
                GoalongActivityCoverageSection(period: current, bounds: summary.activityBounds,
                                               sources: lanes.sources, isPreview: payload.isPreview)
            case .reports:
                projectsSection
            case .screenTime:
                // The page shows the Apple source itself; it is not part of these observations.
                EmptyView()
            }
        }
    }

    // MARK: - Rhythm

    private var rhythmSection: some View {
        GoalongSection(title: isDay ? "Heure par heure" : "Jour par jour",
                       subtitle: isDay ? (hourly || sparse ? nil : "Quelle app ou quel site, à quel moment")
                           : "Cliquez sur un jour pour l’ouvrir") {
            if isDay {
                HStack(spacing: 14) {
                    // R-91 (R4d-11): the box says what it changes, and is off when the hours shown are already the whole day.
                    Toggle("Journée entière", isOn: $fullDay).toggleStyle(.goalongCheckbox)
                        .font(.system(size: 12)).fixedSize()
                        .disabled(!fullDay && !Self.fullDayChangesRange(current.days.first))
                        .help(GoalongActivityDetail.fullDayHelp)
                        .accessibilityIdentifier("activity-full-day")
                    GoalongSegmentedControl("Affichage du rythme", selection: $hourly, options: [true, false]) {
                        $0 ? "Par heure" : "Par usage"
                    }.controlSize(.small).disabled(sparse)
                        .accessibilityIdentifier("activity-rhythm-mode")
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if isDay, let day = current.days.first {
                    if hourly || sparse {
                        GoalongHourlyClassChart(day: day, minimumMinutes: focusMinutes, dateRange: hourlyRange(day),
                                                hourStride: Self.strideHours(for: hourlyRange(day)))
                    } else {
                        GoalongUsageTimelineChart(day: day, grouping: grouping, dateRange: chartDateRange, hourStride: hourStride)
                    }
                    GoalongDisclosureGroup("Heures et valeurs") {
                        VStack(spacing: 8) {
                            ForEach(day.hours(minimumMinutes: focusMinutes).filter { $0.seconds > 0 }) { hour in
                                HStack {
                                    Text("\(time(hour.start))–\(time(hour.end))").monospacedDigit()
                                    Spacer()
                                    Text(duration(hour.seconds) + " actives")
                                    if hour.workSeconds > 0 {
                                        Text("dont " + duration(hour.workSeconds) + " de travail").foregroundStyle(LHTheme.secondaryText)
                                    }
                                }.font(.system(size: 12)).accessibilityElement(children: .combine)
                            }
                            Button("Examiner cette journée dans l’historique") { onHistoryDay(day.date) }
                                .buttonStyle(LHQuietButtonStyle()).disabled(payload.isPreview)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(.top, 10)
                    }.font(.system(size: 13))
                } else {
                    let averageLine = GoalongDailyClassChart.averageLine(for: summary)
                    GoalongDailyClassChart(period: current, dateRange: dateRange, average: averageLine?.value,
                                           averageExcludesToday: averageLine?.excludesToday ?? false, onDay: onDay)
                    GoalongDisclosureGroup("Jours et valeurs") {
                        LazyVStack(spacing: 0) {
                            ForEach(current.days) { day in
                                Button { onDay(day.date) } label: {
                                    HStack {
                                        Text(GoalongActivitySummary.weekdayDate(day.date)).frame(width: 110, alignment: .leading)
                                        Text(GoalongActivityProjection.dayLabel(day))
                                        if day.seconds(.work) > 0 {
                                            Text("dont \(duration(day.seconds(.work))) de travail").foregroundStyle(LHTheme.secondaryText)
                                        }
                                        Spacer(minLength: 8)
                                        GoalongRowChevron(size: 12)
                                    }.font(.system(size: 12)).padding(.vertical, 8).padding(.horizontal, 6).contentShape(Rectangle())
                                }.buttonStyle(LHNavigationButtonStyle(cornerRadius: 6))
                                    .accessibilityLabel("Explorer le \(shortDate(day.date))")
                            }
                        }.padding(.top, 8)
                    }.font(.system(size: 13))
                }
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("activity-primary-chart")
    }

    private func usageCard(_ items: [GoalongActivityUsageItem]) -> some View {
        // Aggregate outside the search view: typing only filters the small usage list.
        VStack(alignment: .leading, spacing: 8) {
            GoalongActivityUsageList(items: items, totalSeconds: current.activeSeconds, grouping: $grouping,
                isPreview: payload.isPreview,
                onExport: {
                    exportMessage = GoalongActivityExport.save(period: current, grouping: grouping)
                }, comparedTo: summary.previousLabel) { selectedUsage = $0 }
            if let exportMessage {
                Label(exportMessage, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(LHTheme.warning)
            }
        }
    }

    private var projectsSection: some View {
        let cards = payload.cards.filter { module == "all" || $0.module == module }
        let visible = allCards ? cards : Array(cards.prefix(3))
        return GoalongSection(title: "Bilans et projets",
                              subtitle: payload.cards.isEmpty ? "Aucun bilan enregistré sur cette période. L’analyse par IA est facultative." : nil) {
            // A period is analysed one day at a time: the button names that day.
            Button(isDay ? "Comprendre mon travail" : "Analyser le \(shortDate(anchorDay))…", action: onProjects)
                .buttonStyle(LHSecondaryButtonStyle()).controlSize(.small).disabled(payload.isPreview).accessibilityIdentifier("analytics-projects")
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                if !payload.cards.isEmpty {
                    GoalongMenuPicker("Rubrique", selection: $module,
                                      options: [("all", "Tous les éléments"), ("dailyRecap", "Bilans quotidiens")]
                                        + GoalongProfileAnalysis.modules.map { ($0, GoalongProfileAnalysis.labels[$0] ?? $0) })
                        .frame(maxWidth: 260, alignment: .leading)
                    if cards.isEmpty {
                        GoalongEmptyState(title: "Rien dans cette rubrique", kind: .empty,
                                          message: "Aucun élément enregistré dans cette rubrique.") {
                            Button("Voir tous les éléments") { module = "all" }.buttonStyle(LHSecondaryButtonStyle())
                        }
                    }
                }
                ForEach(visible) { card in
                    GoalongDisclosureGroup {
                        VStack(alignment: .leading, spacing: 9) {
                            Text(.init(card.summary)).textSelection(.enabled)
                            if !card.caveat.isEmpty { Text(card.caveat).foregroundStyle(LHTheme.secondaryText) }
                            if card.module == "dailyRecap", let day = cardDay(card.day) {
                                Button("Ouvrir le bilan et ses sources") { onRecap(day) }
                                    .buttonStyle(LHQuietButtonStyle()).disabled(payload.isPreview)
                            }
                        }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.title).font(.system(size: 13, weight: .medium))
                            Text("\(cardDay(card.day).map { GoalongUIFormat.day($0) } ?? card.day), \(payload.isPreview ? "exemple fictif, " : "")\(statusLabel(card.status).lowercased())")
                                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        }.padding(.vertical, 5)
                    }
                }
                if cards.count > 3 {
                    GoalongListLink(allCards ? "Réduire" : "Voir les \(cards.count) éléments") { allCards.toggle() }
                }
                if let notice = payload.archiveNotice {
                    GoalongNote(notice, tone: .warning)
                }
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("activity-reports")
    }

    private func sessionsSection(_ summary: GoalongActivitySummary) -> some View {
        GoalongSection(title: "Séances et concentration") {
            VStack(alignment: .leading, spacing: 18) {
                sessionFigures(summary)
                GoalongFocusExplanation(hasFocus: !focus.isEmpty, minimumMinutes: $focusMinutes)
                if !focus.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Plus longues séances de focus").font(.system(size: 13, weight: .semibold))
                        ForEach(focus.sorted { $0.seconds > $1.seconds }.prefix(5)) { block in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(block.task ?? GoalongActivityPresentation.displayName(block.host ?? block.application)).font(.system(size: 13, weight: .medium))
                                    Text("\(shortDate(block.start)), \(time(block.start))–\(time(block.end))")
                                        .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                                }
                                Spacer()
                                Text(duration(block.seconds)).font(.system(size: 13)).monospacedDigit()
                            }.accessibilityElement(children: .combine)
                        }
                    }
                }
                let blocks = current.workBlocks(minimumMinutes: 25)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Séances de travail").font(.system(size: 13, weight: .semibold))
                    Text("Au moins 25 minutes sur une même tâche, même en changeant d’application ; un détour de deux minutes au plus (message, recherche, courte pause) ne coupe pas la séance.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                    if blocks.isEmpty {
                        Text(current.workSeconds > 0 ? "Aucune séance de 25 minutes ou plus sur cette période."
                             : "Décrivez votre travail dans « Définition du travail » pour voir apparaître vos séances.")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    }
                    ForEach(blocks.sorted { $0.workSeconds > $1.workSeconds }.prefix(5)) { block in
                        HStack {
                            Text("\(shortDate(block.start)), \(time(block.start))–\(time(block.end))")
                            if let task = block.task { Text(task).foregroundStyle(LHTheme.secondaryText).lineLimit(1) }
                            Spacer()
                            Text(duration(block.workSeconds)).monospacedDigit()
                        }.font(.system(size: 12)).accessibilityElement(children: .combine)
                    }
                }
                comparisonDetails
            }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("activity-sessions")
    }

    private var comparisonDetails: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Comparaison avec la période précédente").font(.system(size: 13, weight: .semibold))
            Text("Période sélectionnée : \(duration(current.activeSeconds)), \(current.daysWithObservations)/\(current.days.count) \(FrenchCount.word(current.days.count, "jour", "jours")) avec activité mesurée.")
            if payload.comparisonPending {
                Text("Période précédente : lecture en cours.")
            } else {
                Text("Période précédente : \(payload.previous.observedSeconds > 0 ? duration(payload.previous.activeSeconds) : "—"), \(payload.previous.daysWithObservations)/\(payload.previous.days.count) \(FrenchCount.word(payload.previous.days.count, "jour", "jours")) avec activité mesurée.")
            }
            if let first = payload.previous.days.first, let last = payload.previous.days.last {
                Text("Référence : " + (first.id == last.id ? shortDate(first.date) : "\(shortDate(first.date)) – \(shortDate(last.date))"))
            }
            Text("Les comparaisons utilisent la moyenne des jours observés (ou la veille à la même heure pour aujourd’hui). Un écart de temps ne mesure pas l’efficacité.")
                .foregroundStyle(LHTheme.secondaryText)
        }.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
    }

    /// The day shown is today (its emptiness may only mean it has not started).
    private var isEmptyTodayCandidate: Bool {
        isDay && current.days.contains { GoalongToday.isToday($0.date) }
    }

    @ViewBuilder private var emptyState: some View {
        let copy = GoalongActivityEmptyCopy.copy(isDay: isDay, isToday: isEmptyTodayCandidate,
            eventCount: current.eventCount, incompleteDays: current.incompleteDays,
            purged: isDay && current.days.first?.dayReason == .purgedWithoutSummary, recording: recording,
            storage: storageStop)
        VStack(alignment: .leading, spacing: 12) {
            GoalongEmptyState(title: copy.title, kind: copy.kind, message: copy.message) {
                if copy.offersRetry {
                    Button("Réessayer", action: onRetry).buttonStyle(LHSecondaryButtonStyle()).disabled(payload.isPreview)
                        .accessibilityIdentifier("activity-retry-read")
                }
                if copy.offersHistory {
                    Button("Consulter l’historique", action: onHistory).buttonStyle(LHSecondaryButtonStyle()).disabled(payload.isPreview)
                }
            }
            if copy.showsObservationCount && current.eventCount > 0 {
                Text(current.eventCount > 1 ? "\(current.eventCount) observations reçues" : "1 observation reçue").font(.system(size: 13, weight: .medium)).monospacedDigit()
                    .foregroundStyle(LHTheme.secondaryText)
                    // R-91 (R4d-11): the count is not glued to « Ajouter une note » under it.
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("analytics-first-observations")
            }
        }
    }

    private var methodology: some View {
        GoalongDisclosureGroup("Comment lire ces chiffres ?") {
            VStack(alignment: .leading, spacing: 9) {
                // R-96 (R4d-15): the agenda page has one help disclosure; what Goalong reads there comes first.
                if detail.wrappedValue == .agenda {
                    ForEach(GoalongAgendaSection.readingNotes, id: \.self) { Text($0) }
                }
                Text("Temps actif = Travail + Hors travail + À classer. Le travail et le focus sont inclus dans l’actif ; ce ne sont pas des heures supplémentaires.")
                Text("Goalong ne décide jamais qu’une app ou un site est productif. Le classement automatique (ChatGPT) applique votre définition du travail à chaque contexte — app, site et titre de fenêtre — et vos corrections priment. Sans verdict, le temps reste en attente ou « à préciser », pas à zéro. Hors travail ne signifie pas procrastination.")
                Text("Les moyennes par jour ne comptent que les jours observés. Aujourd’hui est comparé à hier à la même heure ; une période, à la moyenne de la précédente.")
                Text("La plus longue séance de travail suit une même tâche, même en changeant d’application. Sans tâche connue, Goalong montre à la place la plus longue séance dans une même app ou un même site. Aucune des deux ne mesure l’attention ni l’efficacité.")
                Text("Un écart de plus de deux minutes entre observations ou une interruption de collecte coupe la continuité. Les appels, lectures et présentations observés au premier plan comptent même sans clavier ni souris. Les périodes sans saisie et sans signal d’usage, privées ou non observées restent distinctes. Rien n’est prolongé avant la première trace ou après la dernière.")
                Text("Chaque minute active est décrite par le signal le plus fort observé : appel, média, écran gardé allumé, clavier ou souris ; sinon, elle compte comme sans saisie. Ces signaux décrivent le Mac, pas l’attention.")
                Text("Après la durée de conservation, chaque journée reste lisible depuis un résumé : durées, apps, sites et raisons des trous, sans titres de fenêtre ni textes.")
                Text("Le Temps d’écran Apple garde ses propres sources et appareils. Il n’est jamais additionné aux observations Goalong. Les conversations et le temps machine ne s’ajoutent pas non plus au temps actif.")
                Text("Les bilans et projets sont des analyses déjà enregistrées. "
                     + (workStatus.classifiesOnOpen
                        ? "Le classement en arrière-plan est activé : deux envois par jour au plus vers votre compte ChatGPT, selon vos choix de données. Consulter cette page n’envoie rien. "
                        : "Consulter cette page ne lance ni classement ni bilan. ")
                     + "Sport, sommeil et travail hors ordinateur ne sont pas déduits de l’activité du Mac.")
            }.font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10).padding(.bottom, 8)
        }.font(.system(size: 13))
    }

    private var hourStride: Int { Self.strideHours(for: chartDateRange) }
    private static func strideHours(for range: ClosedRange<Date>) -> Int {
        let hours = range.upperBound.timeIntervalSince(range.lowerBound) / 3600
        return hours > 16 ? 4 : hours > 8 ? 2 : 1
    }
    /// « Heure par heure » ends with the last hour that has a bar: no empty hours on the right.
    /// Same threshold as the chart and the list, so the range never cuts a bar (UI-12C, screen 23).
    private func hourlyRange(_ day: GoalongLocalAnalytics.Day) -> ClosedRange<Date> {
        let hours = day.hours(minimumMinutes: focusMinutes).filter { $0.seconds > 0 }
        guard !fullDay else { return chartDateRange }
        return GoalongHourlyClassChart.wholeHours(starts: hours.map(\.start), ends: hours.map(\.end)) ?? chartDateRange
    }
    /// True when « Journée entière » shows more hours than the active ones.
    nonisolated static func fullDayChangesRange(_ day: GoalongLocalAnalytics.Day?, calendar: Calendar = .current) -> Bool {
        guard let day else { return false }
        return GoalongActivityPresentation.chartRange(day, fullDay: false, calendar: calendar)
            != GoalongActivityPresentation.chartRange(day, fullDay: true, calendar: calendar)
    }
    private var chartDateRange: ClosedRange<Date> {
        guard isDay, let day = current.days.first else { return dateRange }
        return GoalongActivityPresentation.chartRange(day, fullDay: fullDay)
    }
    private var dateRange: ClosedRange<Date> {
        GoalongActivityPresentation.periodRange(dates: current.days.map(\.date), fallback: payload.updatedAt)
    }
    /// The day a period is anchored on: the one sharing, correcting and analysing act on.
    private var anchorDay: Date { current.days.last?.date ?? payload.updatedAt }
    private func heading(_ text: String) -> some View {
        Text(text).font(LHTheme.cardTitleFont).foregroundStyle(LHTheme.text).accessibilityAddTraits(.isHeader)
    }
    private func duration(_ value: Double) -> String { GoalongAnalyticsFormatting.duration(value) }
    private func percent(_ share: Double) -> String { "\(Int((max(0, min(1, share)) * 100).rounded()))\u{00A0}%" }
    private func time(_ date: Date) -> String { GoalongUIFormat.time(date) }
    private func shortDate(_ date: Date) -> String { date.formatted(.dateTime.locale(Locale(identifier: "fr_FR")).day().month(.abbreviated)) }
    private func cardDay(_ value: String) -> Date? {
        GoalongDayParser.date(value)
    }
    private func statusLabel(_ value: String) -> String {
        switch value { case "observed": return "Observé"; case "inferred": return "Déduit"; case "declared": return "Déclaré"; default: return "À préciser" }
    }
}
/// What the big figure of Activité says.
/// One entry of « Explorer »: a named view, or the way to write the day's note.
private enum GoalongExploreEntry: Identifiable {
    case view(GoalongActivityDetail), note
    var id: String {
        switch self {
        case .view(let item): return item.rawValue
        case .note: return "note"
        }
    }
}

enum GoalongActivityHeadline {
    static let unknownWork = "Travail pas encore classé"
    /// The work duration, or nil while no verdict says what is work yet (never « — », never zero).
    static func workFigure(known: Bool, seconds: Double?) -> String? {
        guard known, let seconds else { return nil }
        return GoalongAnalyticsFormatting.duration(seconds)
    }
    /// R-91 (R4d-11): without a work verdict, the time still to classify, when there is a minute of it.
    static func pendingFigure(known: Bool, seconds: Double?) -> String? {
        guard !known, let seconds, seconds >= 60 else { return nil }
        return GoalongAnalyticsFormatting.duration(seconds)
    }
    static func unit(work: Bool, isDay: Bool) -> String {
        (work ? "de travail" : "à classer") + (isDay ? "" : " par jour")
    }
    /// R-91 (R4d-11): a period without a comparison line says why, with the data it already has.
    static func noComparisonReason(isDay: Bool, hasComparison: Bool, pending: Bool, days: Int) -> String? {
        guard !isDay, !hasComparison, !pending else { return nil }
        let span = days > 1 ? "les \(FrenchCount.count(days, "jour précédent", "jours précédents"))" : "le jour précédent"
        return "Aucune comparaison : rien n’est observé \(span)"
    }
}

/// What Activité says when the period shown has no measurable activity.
enum GoalongActivityEmptyCopy {
    struct Copy: Equatable {
        let title: String
        let message: String
        var offersHistory = true
        var showsObservationCount = false
        /// R4e-2: a stop, an unreadable day or a missing app is « indisponible »; only a day that may still start is « pas encore ».
        var kind: GoalongStateKind = .notYet
        /// An unreadable reading is not an empty day: it offers to read again.
        var offersRetry: Bool { title == GoalongActivityEmptyCopy.unreadableTitle }
    }
    static let unreadableTitle = "Lecture incomplète"

    struct StorageStop: Equatable {
        let kind: CaptureStorageFailureKind
        let since: Date?
        /// « X interactions non enregistrées entre HH:MM et HH:MM »; nil until something was lost.
        var loss: CaptureStorageLoss? = nil
    }

    /// R-74 (déc. 1): today, recording off, paused or missing a permission, and nothing read: the recording banner
    /// already says it with its action, so the page shows no empty state repeating it.
    static func bannerHoldsEmptyDay(isDay: Bool, isToday: Bool, eventCount: Int, incompleteDays: Int, purged: Bool,
                                    recording: GoalongRecordingStateNotice.Kind?) -> Bool {
        !purged && isDay && isToday && eventCount == 0 && incompleteDays == 0 && recording.flatMap(stoppedReason) != nil
    }

    static func copy(isDay: Bool, isToday: Bool, eventCount: Int, incompleteDays: Int, purged: Bool,
                     recording: GoalongRecordingStateNotice.Kind?, storage: StorageStop? = nil) -> Copy {
        if purged {
            return Copy(title: "Détail effacé",
                message: "Ce jour a été effacé après la durée de conservation, avant que Goalong garde un résumé de chaque journée. Une absence de données n’est pas une journée à zéro.",
                offersHistory: false)
        }
        // Today, a stopped recording is the known cause, never a promise of minutes to come; a real read error still shows.
        if isDay && isToday,
           let reason = recording.flatMap(stoppedReason) {
            // An unreadable day must not read as "nothing recorded": keep the cause, say the reading is incomplete.
            if incompleteDays > 0 {
                return Copy(title: "Lecture incomplète",
                    message: reason + " Certaines sources n’ont pas pu être lues : cela ne signifie pas une absence d’activité.",
                    offersHistory: false, kind: .unavailable)
            }
            // DEF-06: a few traces before the stop never read as « premières traces » (no more minutes are coming).
            if eventCount > 0 {
                return Copy(title: "Aucune durée mesurable aujourd’hui",
                    message: reason + " Les traces reçues avant l’arrêt sont trop isolées pour mesurer une durée.",
                    offersHistory: false, showsObservationCount: true, kind: .unavailable)
            }
            return Copy(title: "Aucune activité enregistrée aujourd’hui", message: reason, offersHistory: false, kind: .unavailable)
        }
        // Writes refused today: the page says the effect and its time, never a promise of minutes to come.
        // R8-6: the cause is said once per screen, by the top banner, which holds the action (« Gérer le stockage… »).
        // P-1: a stopped recording comes first (above): only then can the banner show the storage alert, so it always does here.
        if isDay && isToday, let storage {
            let stop = storage.since.map { "Aucune donnée depuis \(GoalongUIFormat.time($0))" } ?? "Aucune nouvelle donnée"
            // R-74 (R9C-40): the banner says it resumes on its own and stays visible; this says what it means for the day.
            let message = [storage.loss?.line(), "Une absence de données n’est pas une journée à zéro."]
                .compactMap { $0 }.joined(separator: ". ")
            // P-2: an unreadable day still says so, with the stop.
            if incompleteDays > 0 {
                return Copy(title: "Lecture incomplète",
                    message: stop + ". " + message + " Certaines sources n’ont pas pu être lues : cela ne signifie pas une absence d’activité.",
                    offersHistory: false, kind: .unavailable)
            }
            return Copy(title: stop, message: message, offersHistory: false, kind: .unavailable)
        }
        if incompleteDays > 0 {
            return Copy(title: "Lecture incomplète",
                message: "Certaines sources n’ont pas pu être lues. Cela ne signifie pas une absence d’activité.",
                showsObservationCount: true, kind: .unavailable)
        }
        if eventCount > 0 {
            return Copy(title: "Les premières traces sont reçues",
                message: "La durée devient mesurable dès que deux observations d’activité sont assez proches. Aucune durée n’est estimée entre des traces isolées.",
                showsObservationCount: true)
        }
        if isDay && isToday {
            return Copy(title: "Pas encore d’activité aujourd’hui",
                message: "Vos durées, vos apps et votre rythme apparaissent ici dès les premières minutes d’utilisation de ce Mac.",
                offersHistory: false)
        }
        return Copy(title: "Pas encore d’enregistrement",
            message: "Choisissez une autre date ou consultez les sources dans l’historique. Une absence de données n’est pas une journée à zéro.")
    }

    /// Why nothing is written, after « tant que » (P-4: an unavailable storage cannot write, it refuses nothing).
    static func storageCause(_ kind: CaptureStorageFailureKind) -> String {
        switch kind {
        case .diskFull: return "le disque est plein"
        case .permissionDenied: return "le dossier refuse l’écriture"
        case .unavailable: return "Goalong ne peut pas écrire dans son dossier d’historique"
        }
    }

    private static func stoppedReason(_ kind: GoalongRecordingStateNotice.Kind) -> String? {
        switch kind {
        case .off: return "L’enregistrement de ce Mac est désactivé : vos durées, vos apps et votre rythme apparaîtront ici une fois qu’il sera activé."
        case .paused: return "L’enregistrement est suspendu : rien de nouveau n’arrive ici avant la reprise."
        case .permissions: return "Une autorisation macOS manque : vos durées apparaîtront ici une fois l’accès rétabli."
        case .input: return nil
        }
    }
}
#endif
