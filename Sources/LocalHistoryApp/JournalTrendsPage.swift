#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// « Journal », tab « Tendances » (new interface). The former page « Activité » stays one click away, under
/// « Détail des 28 derniers jours », until each of its details has its own place.
struct JournalTrendsSection: View {
    let model: DashboardViewModel
    @Binding var navigation: GoalongActivityNavigation
    let analytics: GoalongAnalyticsModel
    @StateObject private var trends: JournalTrendsModel
    @State private var choice = JournalTrendsPage.Choice()
    @State private var showsDetail = false
    @ObservedObject private var review = WeekReviewRoute.shared

    init(model: DashboardViewModel, navigation: Binding<GoalongActivityNavigation>, analytics: GoalongAnalyticsModel) {
        self.model = model; _navigation = navigation; self.analytics = analytics
        _trends = StateObject(wrappedValue: JournalTrendsModel(reader: GoalongTrendsReader(analytics: model.analyticsReader)))
        #if DEBUG
        if JournalTrendsPage.gallery?.detail == true { _showsDetail = State(initialValue: true) }
        #endif
    }

    var body: some View {
        if let place = review.place { WeekReviewHost(model: model, place: place) } else if showsDetail {
            GoalongAnalyticsPage(model: model, navigation: $navigation, analytics: analytics)
                .safeAreaInset(edge: .top, spacing: 0) { SettingsBackBar(title: "Retour aux tendances") { showsDetail = false } }
        } else {
            JournalTrendsPage(model: model, trends: trends, choice: $choice) {
                navigation.today(); navigation.selectPeriod(28)
                showsDetail = true
            }
            // « Séances passées » and « Voir le résultat », asked before this page was there or after.
            .onReceive(TrainingPast.shared.$request) { if let request = $0 { open(request) } }
        }
    }

    private func open(_ request: TrainingPast.Request) {
        let store = TrainingStore.shared
        store.reload()
        choice.topic = .training; choice.week = nil; choice.training.name = nil
        if case .day(let day) = request { choice.training.run = TrainingPast.run(on: day, in: store.runs) } else { choice.training.run = nil }
        // The value is not written yet while it is being said.
        DispatchQueue.main.async { TrainingPast.shared.request = nil }
    }
}

struct JournalTrendsPage: View {
    /// What the member chose; kept while the page is away.
    struct Choice: Equatable {
        var topic = JournalTrendsTopic.summary
        var range = JournalTrendsRange.twelve
        var metric = GoalongTrendMetric.work
        var grouping = GoalongTrends.Grouping.task
        /// The Monday of the week chosen.
        var week: Date?
        var training = TrainingHistoryChoice()
    }
    let model: DashboardViewModel
    @ObservedObject var trends: JournalTrendsModel
    @Binding var choice: Choice
    let onDetail: () -> Void
    @ObservedObject private var runtimeStore: DashboardRuntimeState
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var work = GoalongWorkStore.shared
    @ObservedObject private var training = TrainingStore.shared
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var dayPlan = DayPlanPresentation.shared
    @ObservedObject private var concentrationRuntime = ConcentrationRuntime.shared
    @StateObject private var states = GoalongWorkStateModel()
    @State private var revision = 0
    @State private var forceNext = false
    @State private var now = GoalongToday.now
    @State private var pauseText: String?
    @State private var clarifying = false
    @State private var definingWork = false
    @State private var lastReadSeconds: TimeInterval = 0
    @State private var lastAutomaticRefresh = Date.distantPast
    private let refreshTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    #if DEBUG
    /// Test gallery only: what clicks would have chosen, and states a fixture cannot give.
    struct Gallery { var choice = Choice(), weeksAgo: Int?, loading = false, failed = false, detail = false }
    static var gallery: Gallery?
    #endif

    init(model: DashboardViewModel, trends: JournalTrendsModel, choice: Binding<Choice>, onDetail: @escaping () -> Void) {
        self.model = model; self.onDetail = onDetail; _choice = choice
        _trends = ObservedObject(wrappedValue: trends)
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
    }

    private struct Request: Equatable { let revision: Int; let isVisible: Bool }

    var body: some View {
        GeometryReader { area in
            ScrollView { content(HomeLayout(width: area.size.width)) }
        }
        .background(HomeTheme.canvas)
        .onAppearWhenShown { now = GoalongToday.now; training.reload(); openGallery() }
        .taskWhenShown(id: Request(revision: revision, isVisible: runtimeStore.dashboardIsVisible)) { await read() }
        .taskWhenShown(id: "\(recordingIssue == .paused)|\(runtimeStore.runtime.manualPause)") { await readPause() }
        .onChange(of: work.verdicts) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in
            if navigationStore.selectedSection == .overview || navigationStore.selectedSection == .analytics { refresh(force: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRecordingChoicesDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRetentionPolicyDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if runtimeStore.dashboardIsVisible { refresh() }
        }
        .onReceiveWhileShown(refreshTimer) { _ in
            now = GoalongToday.now
            guard runtimeStore.dashboardIsVisible, !trends.busy,
                  Date().throttleElapsed(since: lastAutomaticRefresh) >= max(30, lastReadSeconds * 10) else { return }
            lastAutomaticRefresh = Date()
            revision += 1
        }
        .sheet(isPresented: $clarifying) { GoalongWorkClarifySheet(states: states).goalongControls().goalongDismissOnOutsideClick() }
        .sheet(isPresented: $definingWork) {
            GoalongWorkSheet(model: model).goalongControls()
                .goalongDismissOnOutsideClick(isDirty: { JevWorkContextControls.hasUnsavedDefinition },
                                              onCancel: { JevWorkContextControls.discardUnsaved(); definingWork = false })
        }
        // The menu bar opens the plan of the day over this page.
        .sheet(isPresented: $dayPlan.shown) {
            if let controller = planController {
                DayPlanSheet(controller: controller,
                             onAdd: { dayPlan.shown = false; controller.requestDayPlan(); model.selectSection(.concentration) },
                             onRecap: { dayPlan.shown = false; model.selectDay(GoalongToday.now); model.selectSection(.chatGPTRecap) },
                             onClose: { dayPlan.shown = false })
                    .goalongControls().goalongDismissOnOutsideClick()
            }
        }
    }

    private var planController: ConcentrationController? {
        GoalongModuleStore.shared.isEnabled(.concentration) ? concentrationRuntime.controller : nil
    }

    // MARK: Read

    private func refresh(force: Bool = false) { now = GoalongToday.now; if force { forceNext = true }; revision += 1 }

    private func read() async {
        guard runtimeStore.dashboardIsVisible else { return }
        let force = forceNext, started = ProcessInfo.processInfo.systemUptime
        forceNext = false
        await trends.load(now: GoalongToday.now, force: force, verdicts: work.verdicts)
        guard !Task.isCancelled else { return }
        lastReadSeconds = ProcessInfo.processInfo.systemUptime - started
        GoalongSwitchTiming.end(DashboardSection.overview.rawValue, stage: "data", last: true)
        openGallery()
    }
    private func readPause() async {
        guard recordingIssue == .paused else { pauseText = nil; return }
        let directory = AppPaths.eventsDirectory
        let window = runtimeStore.runtime.manualPause, since: Date?
        if let start = window.start { since = start } else { since = await Task.detached(priority: .userInitiated) { HomePause.since(in: directory) }.value }
        if !Task.isCancelled { pauseText = HomePause.sentence(since: since, until: window.end, now: GoalongToday.now) }
    }

    private func openGallery() {
        #if DEBUG
        guard let gallery = Self.gallery else { return }
        var value = gallery.choice
        value.week = gallery.weeksAgo.flatMap { trends.start(value.range.rawValue - 1 - $0, of: value.range.rawValue) }
        if choice != value { choice = value }
        #endif
    }

    // MARK: State

    enum PageState: Equatable { case suspended, noAccess, firstWeek(Date), failed, figures }
    private var recordingIssue: GoalongRecordingStateNotice.Kind? {
        GoalongRecordingStateNotice.kind(localEnabled: consents.isEnabled(.localComputerHistory), globallyPaused: trends.suspended,
            dashboardVisible: runtimeStore.recordingStatusIsLive, runtime: runtimeStore.runtime.state,
            captureHealth: runtimeStore.runtime.captureHealth?.state)
    }
    private var needsAccess: Bool { recordingIssue == .off || recordingIssue == .permissions }
    private var failed: Bool {
        #if DEBUG
        if Self.gallery?.failed == true { return true }
        #endif
        return trends.failed
    }
    private var isLoadingForGallery: Bool {
        #if DEBUG
        return Self.gallery?.loading == true
        #else
        return false
        #endif
    }

    private var state: PageState {
        if trends.suspended { return trends.hasFigures ? .figures : .suspended }
        if failed, !trends.hasFigures { return .failed }
        guard trends.knowsFirstDay, !isLoadingForGallery else { return .figures }
        if needsAccess, trends.firstDay == nil { return .noAccess }
        return Self.firstCurves(firstDay: trends.firstDay, now: now).map(PageState.firstWeek) ?? .figures
    }
    /// The day the first curves are shown: seven days after the first one. Nil once it is past.
    static func firstCurves(firstDay: Date?, now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        guard let ready = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: firstDay ?? today)) else { return nil }
        return ready > today ? ready : nil
    }

    /// « Entraînement » is a topic as soon as there is a workout or a run: a page never used has no tab.
    private var topics: [JournalTrendsTopic] {
        JournalTrendsTopic.allCases.filter { $0 != .training || choice.topic == .training || !training.isBlank || !training.runs.isEmpty }
    }

    // MARK: Page

    private func content(_ layout: HomeLayout) -> some View {
        let count = choice.range.rawValue
        let shown = isLoadingForGallery ? GoalongTrends(weeks: Array(repeating: nil, count: count)) : trends.trends(count)
        let starts = (0..<count).map { trends.start($0, of: count) }
        let chosen = choice.week.flatMap { week in starts.firstIndex { $0 == week } }
        return VStack(alignment: .leading, spacing: 20) {
            JournalHeader(tab: .trends, isNarrow: false, onSelect: { model.selectSection($0.section) }) { EmptyView() } trailing: { EmptyView() }
            if choice.topic != .training { notice }
            // What was done in « Entraînement » does not depend on the recording of this Mac.
            if state == .figures || topics.contains(.training) { choices }
            if choice.topic == .training {
                TrainingHistoryView(store: training, range: choice.range, now: now, isNarrow: layout.isNarrow, choice: $choice.training, week: $choice.week,
                                    onTraining: { model.selectSection(.training) }, onDay: { model.selectDay($0); model.selectSection(.history) })
            } else { figures(layout, shown, starts, chosen) }
        }
        .frame(maxWidth: JournalMetrics.pageWidth)
        .padding(.horizontal, layout.margin).padding(.top, layout.isNarrow ? 24 : 32).padding(.bottom, layout.isNarrow ? 36 : 56)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain).accessibilityIdentifier("journal-trends")
    }

    @ViewBuilder private func figures(_ layout: HomeLayout, _ shown: GoalongTrends, _ starts: [Date?], _ chosen: Int?) -> some View {
        Group {
            switch state {
            case .suspended:
                JournalMessage(title: "Tout est suspendu", text: "Tes tendances reviennent dès que tu reprends. Rien n’est effacé.")
            case .noAccess:
                JournalMessage(title: "Tes premières courbes arrivent au bout d’une semaine",
                               text: "Goalong te compare à toi-même : il lui faut d’abord sept vrais jours. La semaine commence dès que Goalong voit ce Mac.") {
                    Button("Autoriser…", action: authorize).buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("trends-authorize")
                }
            case .firstWeek(let date):
                JournalMessage(title: "Tes premières courbes arrivent le \(HomeDate.text(date, "EEEE", .current)) \(JournalTrendsText.day(date))",
                               text: "Goalong te compare à toi-même : il lui faut d’abord sept vrais jours.") {
                    if let sources = JournalTrendsLinks.sources {
                        Button("Ajouter une source") { sources(model) }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                    }
                }
            case .failed:
                JournalNotice(title: "Tes tendances ne s’affichent pas", text: "La lecture a échoué. Tes enregistrements n’ont pas changé.",
                              action: "Réessayer") { refresh(force: true) }
            case .figures:
                if needsClassifying(shown) { classifyNotice(shown) }
                switch choice.topic {
                case .training: EmptyView()
                case .summary:
                    JournalTrendsSummaryCard(trends: shown, starts: starts, isNarrow: layout.isNarrow, training: overview) { metric, index in
                        choice.topic = .work; choice.metric = metric; choice.week = index.flatMap { starts[$0] }
                    } onTraining: { index in
                        choice.topic = .training; choice.training = TrainingHistoryChoice(); choice.week = index.flatMap { starts[$0] }
                    }
                    WeekReviewLink()
                case .work:
                    JournalTrendsMetricCard(trends: shown, starts: starts, isNarrow: layout.isNarrow, metric: choice.metric, chosen: chosen,
                                            onMetric: { choice.metric = $0 },
                                            onPick: { choice.week = chosen == $0 ? nil : starts[$0] })
                    JournalTrendsListCard(trends: shown, range: choice.range, week: chosen.flatMap { shown.weeks[$0] }, isNarrow: layout.isNarrow,
                                          now: now, grouping: $choice.grouping, onShowAll: { choice.week = nil },
                                          onDay: { model.selectDay($0); model.selectSection(.history) }, onClarify: clarify)
                }
            }
            if state != .suspended, state != .noAccess { footer(shown) }
        }
    }

    /// The line « Entraînement » of the overview: only when a workout was followed or missed in these weeks.
    private var overview: TrainingHistory? {
        guard topics.contains(.training) else { return nil }
        let history = TrainingHistoryView.history(training, weeks: choice.range.rawValue, now: now)
        return history.known.contains { $0.total > 0 } ? history : nil
    }

    private var choices: some View {
        HStack(spacing: 12) {
            JournalSegments(label: "Sujet", values: topics, selected: choice.topic, title: \.title) { choice.topic = $0 }
                .accessibilityIdentifier("trends-topic")
            Spacer(minLength: 0)
            JournalSegments(label: "Durée", values: JournalTrendsRange.allCases, selected: choice.range, title: \.title) {
                choice.range = $0; choice.week = nil; choice.training.run = nil
            }
            .accessibilityIdentifier("trends-range")
        }
    }

    // MARK: Notices

    @ViewBuilder private var notice: some View {
        if state == .figures {
            if recordingIssue == .paused { HomePauseRow(text: pauseText, onResume: model.resumeRecording) }
            else if needsAccess {
                JournalNotice(title: "L’enregistrement est coupé", text: "Tes courbes restent. Rien ne s’y ajoute tant que Goalong ne voit pas ce Mac.",
                              action: "Autoriser…", perform: authorize)
            }
        }
    }
    private func authorize() {
        if recordingIssue == .permissions { model.openSettingsPane(.permissions) } else { model.openRecordingSettings() }
    }

    /// Time was measured, and none of it is said to be work or not: the lines below are all « – ».
    private func needsClassifying(_ trends: GoalongTrends) -> Bool {
        trends.isRead && trends.read.contains { $0.parts.unclassified > 0 } && !trends.read.contains { $0.parts.work > 0 || $0.parts.other > 0 }
    }
    private func classifyNotice(_ trends: GoalongTrends) -> some View {
        let measured = JournalTrendsText.duration(trends.read.reduce(0) { $0 + $1.parts.unclassified })
        let undefined = work.definition.isEmpty
        return JournalNotice(title: "Ton temps n’est pas encore classé",
                             text: undefined ? "\(measured) mesurées. Dis ce que tu appelles « travail », et tes courbes se remplissent."
                                 : "\(measured) mesurées. Dis ce qui compte pour ton travail, et tes courbes se remplissent.",
                             action: undefined ? "Définir mon travail…" : "Préciser…") {
            if undefined { definingWork = true } else { clarify() }
        }
    }
    private func clarify() {
        // The chosen week, or the last days the classification can still ask about.
        let end = choice.week.flatMap { Calendar.current.date(byAdding: .day, value: 6, to: $0) }.map { min($0, GoalongToday.now) } ?? GoalongToday.now
        states.load(day: end, period: 7)
        clarifying = true
    }

    private func footer(_ trends: GoalongTrends) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if failed || self.trends.suspended, state == .figures {
                    Text("Ces chiffres sont ceux de la dernière lecture.")
                }
                if trends.partialDays > 0, state == .figures { Text(JournalTrendsText.partial(trends.partialDays)) }
                Text("Calculé sur ce Mac. Une semaine va du lundi au dimanche.")
            }
            .homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: onDetail) {
                HStack(spacing: 6) { Text("Détail des 28 derniers jours"); HomeIcon(path: HomeIcons.arrow, size: 12, stroke: 2) }
            }
            .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("trends-detail")
        }
    }
}
#endif
