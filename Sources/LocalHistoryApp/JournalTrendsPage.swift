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
    @StateObject private var health: JournalHealthModel
    @State private var choice = JournalTrendsPage.Choice()
    @State private var showsDetail = false
    @ObservedObject private var review = WeekReviewRoute.shared

    init(model: DashboardViewModel, navigation: Binding<GoalongActivityNavigation>, analytics: GoalongAnalyticsModel) {
        self.model = model; _navigation = navigation; self.analytics = analytics
        _trends = StateObject(wrappedValue: JournalTrendsModel(reader: GoalongTrendsReader(analytics: model.analyticsReader)))
        _health = StateObject(wrappedValue: JournalHealthModel(reader: JournalHealthReader(root: model.analyticsReader.root)))
        #if DEBUG
        if JournalTrendsPage.gallery?.detail == true { _showsDetail = State(initialValue: true) }
        #endif
    }

    var body: some View {
        if let place = review.place { WeekReviewHost(model: model, place: place) } else if showsDetail {
            GoalongAnalyticsPage(model: model, navigation: $navigation, analytics: analytics) { showsDetail = false }
        } else {
            JournalTrendsPage(model: model, trends: trends, health: health, choice: $choice) {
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
        /// The first day of the period chosen: a Monday, or the first of a month.
        var week: Date?
        var training = TrainingHistoryChoice()
        /// The measure read in « Sommeil » and in « Santé ». One that has no data gives way to the first that has.
        var sleep = JournalTrendData.sleep
        var health = JournalTrendData.energy
        /// « Comparer avec »
        var compare: JournalTrendData?
    }
    let model: DashboardViewModel
    @ObservedObject var trends: JournalTrendsModel
    @ObservedObject var health: JournalHealthModel
    @Binding var choice: Choice
    let onDetail: () -> Void
    @ObservedObject private var runtimeStore: DashboardRuntimeState
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var work = GoalongWorkStore.shared
    @ObservedObject private var training = TrainingStore.shared
    @ObservedObject private var checkins = CheckinCenter.current
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var dayPlan = DayPlanPresentation.shared
    @ObservedObject private var concentrationRuntime = ConcentrationRuntime.shared
    @State private var revision = 0
    @State private var forceNext = false
    @State private var now = GoalongToday.now
    @State private var pauseText: String?
    /// « Classer », with the application or the site clicked.
    private struct Clarify: Identifiable { let id = UUID(); var first: String? }
    @State private var clarifying: Clarify?
    @State private var choosing = false
    @AppStorage(JournalTrendsShown.key) private var shownText = ""
    @State private var definingWork = false
    @State private var lastReadSeconds: TimeInterval = 0
    @State private var lastAutomaticRefresh = Date.distantPast
    private let refreshTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    #if DEBUG
    /// Test gallery only: what clicks would have chosen, and states a fixture cannot give.
    struct Gallery { var choice = Choice(), weeksAgo: Int?, loading = false, failed = false, detail = false }
    static var gallery: Gallery?
    #endif

    init(model: DashboardViewModel, trends: JournalTrendsModel, health: JournalHealthModel, choice: Binding<Choice>, onDetail: @escaping () -> Void) {
        self.model = model; self.onDetail = onDetail; _choice = choice
        _trends = ObservedObject(wrappedValue: trends)
        _health = ObservedObject(wrappedValue: health)
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
    }

    /// Another request cancels the read under way: leaving « Année » stops the reading of the year.
    private struct Request: Equatable { let revision: Int; let isVisible: Bool; var isYear = false }

    var body: some View {
        GeometryReader { area in
            ScrollView { content(HomeLayout(width: area.size.width)) }
        }
        .background(HomeTheme.canvas)
        .overlay(alignment: .bottom) { PageUndoBar(undo: $training.undo) }
        .onAppearWhenShown { now = GoalongToday.now; training.reload(); openGallery() }
        .taskWhenShown(id: Request(revision: revision, isVisible: runtimeStore.dashboardIsVisible, isYear: range == .year)) { await read() }
        .taskWhenShown(id: Request(revision: revision, isVisible: runtimeStore.dashboardIsVisible)) {
            if runtimeStore.dashboardIsVisible { await health.load(now: GoalongToday.now) }
        }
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
        .sheet(isPresented: $choosing) {
            JournalTrendsChooser(available: material.available, shown: shownBinding) { choosing = false }.goalongControls()
        }
        .sheet(item: $clarifying) { asked in JournalClassifySheet(days: daysToClassify, first: asked.first) { clarifying = nil }.goalongControls().goalongDismissOnOutsideClick() }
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
        await trends.load(now: GoalongToday.now, force: force, year: range == .year, verdicts: work.verdicts)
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
        let starts = trends.starts(value.range)
        value.week = gallery.weeksAgo.flatMap { starts.indices.contains(starts.count - 1 - $0) ? starts[starts.count - 1 - $0] : nil }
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
    /// « Sommeil » and « Santé » wait for an Apple Santé import. The topic open keeps its tab.
    private var topics: [JournalTrendsTopic] {
        JournalTrendsTopic.allCases.filter { topic in
            if topic == choice.topic { return true }
            switch topic {
            case .summary, .work: return true
            case .training: return !training.isBlank || !training.runs.isEmpty
            case .sleep: return health.days.contains { $0.sleep != nil || $0.pulse != nil }
            case .health: return health.isImported && !options(.health).isEmpty
            }
        }
    }
    /// « Entraînement » counts by week: it has no year yet.
    private var range: JournalTrendsRange { choice.topic == .training && choice.range == .year ? .twelve : choice.range }
    static let weeksOnly = "Entraînement compte par semaine, 12 au plus."
    /// The bar keeps its three choices, and its place, from one topic to the next.
    static func greyed(_ topic: JournalTrendsTopic) -> [JournalTrendsRange: String] { topic == .training ? [.year: weeksOnly] : [:] }

    /// The measures of « Sommeil » or « Santé » that have data.
    private func options(_ topic: JournalTrendsTopic) -> [JournalTrendData] {
        let all: [JournalTrendData] = topic == .sleep ? [.sleep, .pulse] : [.energy, .evening, .steps, .workouts], known = material.available
        return all.filter(known.contains)
    }
    private var shownBinding: Binding<JournalTrendsShown> {
        Binding(get: { JournalTrendsShown(shownText) }, set: { shownText = $0.text })
    }
    private var material: JournalTrendsMaterial {
        let range = range, starts = trends.starts(range)
        let blank = GoalongTrends(weeks: Array(repeating: nil, count: range.columns))
        return JournalTrendsMaterial(trends: isLoadingForGallery ? blank : trends.trends(range), starts: starts, period: range.period, now: now,
                                     health: health.days, evenings: JournalEvening.all(checkins.book), history: overview(range), runs: training.runs)
    }

    // MARK: Page

    private func content(_ layout: HomeLayout) -> some View {
        let material = material
        let chosen = choice.week.flatMap { week in material.starts.firstIndex { $0 == week } }
        return VStack(alignment: .leading, spacing: 20) {
            JournalHeader(tab: .trends, isNarrow: false, onSelect: { model.selectSection($0.section) }) { EmptyView() } trailing: { EmptyView() }
            if choice.topic == .summary || choice.topic == .work { notice }
            // Workouts, imports and answers do not depend on the recording of this Mac.
            if state == .figures || topics.count > 2 { choices }
            if choice.topic == .training {
                TrainingHistoryView(store: training, range: range, now: now, isNarrow: layout.isNarrow, choice: $choice.training, week: $choice.week,
                                    onTraining: { model.selectSection(.training) }, onDay: { model.selectDay($0); model.selectSection(.history) })
            } else if choice.topic == .sleep || choice.topic == .health { bodyFigures(layout, material, chosen) }
            else { figures(layout, material, chosen) }
        }
        .frame(maxWidth: JournalMetrics.pageWidth)
        .padding(.horizontal, layout.margin).padding(.top, layout.isNarrow ? 24 : 32).padding(.bottom, layout.isNarrow ? 36 : 56)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain).accessibilityIdentifier("journal-trends")
    }

    /// « Sommeil » and « Santé »: what Apple Santé gave, and the answers of the evening.
    @ViewBuilder private func bodyFigures(_ layout: HomeLayout, _ material: JournalTrendsMaterial, _ chosen: Int?) -> some View {
        let options = options(choice.topic), wanted = choice.topic == .sleep ? choice.sleep : choice.health
        if let selected = options.contains(wanted) ? wanted : options.first {
            subject(options, selected, layout, material, chosen) { if choice.topic == .sleep { choice.sleep = $0 } else { choice.health = $0 } }
            JournalTrendsBodyCard(topic: choice.topic, rows: material.rows(choice.topic, column: chosen), range: choice.range,
                                  chosen: chosen.flatMap { material.starts[$0] }, isNarrow: layout.isNarrow, onShowAll: { choice.week = nil },
                                  onDay: { model.selectDay($0); model.selectSection(.history) })
        } else {
            JournalMessage(title: "Rien pour l’instant", text: "Importe tes données d’Apple Santé depuis Sources : elles arrivent ici.") {
                if let sources = JournalTrendsLinks.sources {
                    Button("Ouvrir Sources") { sources(model) }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                }
            }
        }
        footer(material)
    }

    /// The card of one measure, and the one compared with it.
    private func subject(_ options: [JournalTrendData], _ selected: JournalTrendData, _ layout: HomeLayout, _ material: JournalTrendsMaterial, _ chosen: Int?,
                         onData: @escaping (JournalTrendData) -> Void) -> some View {
        let series = material.series(selected)
        let others = series.canCompare ? material.available.filter { $0 != selected && material.isPresent($0) } : []
        let compared = choice.compare.flatMap { others.contains($0) ? material.series($0) : nil }
        return JournalTrendsMetricCard(options: options, series: series, others: others, compared: compared, starts: material.starts, period: material.period,
                                       isNarrow: layout.isNarrow, chosen: chosen, onData: onData, onCompare: { choice.compare = $0 },
                                       onPick: { choice.week = chosen == $0 ? nil : material.starts[$0] })
    }

    /// A line of the overview, or one of its columns.
    private func open(_ data: JournalTrendData, _ start: Date?) {
        choice.week = start
        switch data {
        case .work, .longest, .other: choice.topic = .work; choice.metric = data.metric ?? .work
        case .training:
            choice.topic = .training; choice.training = TrainingHistoryChoice()
            if choice.range == .year { choice.week = nil }
        case .sleep, .pulse: choice.topic = .sleep; choice.sleep = data
        case .steps, .workouts, .energy, .evening: choice.topic = .health; choice.health = data
        }
    }

    @ViewBuilder private func figures(_ layout: HomeLayout, _ material: JournalTrendsMaterial, _ chosen: Int?) -> some View {
        let shown = material.trends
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
                case .training, .sleep, .health: EmptyView()
                case .summary:
                    let available = material.available
                    JournalTrendsSummaryCard(series: JournalTrendsShown(shownText).data(available).map { material.series($0) }, boxes: material.history,
                                             starts: material.starts, period: material.period, isNarrow: layout.isNarrow,
                                             onChoose: available.count > 3 ? { choosing = true } : nil,
                                             onOpen: { data, index in open(data, index.flatMap { material.starts[$0] }) })
                    WeekReviewLink()
                case .work:
                    subject([.work, .longest, .other], JournalTrendData(choice.metric), layout, material, chosen) { choice.metric = $0.metric ?? .work }
                    JournalTrendsListCard(trends: shown, range: choice.range, week: chosen.flatMap { shown.weeks[$0] }, isNarrow: layout.isNarrow,
                                          now: now, grouping: $choice.grouping, onShowAll: { choice.week = nil },
                                          onDay: { model.selectDay($0); model.selectSection(.history) }, onClarify: { clarify($0) })
                }
            }
            if state != .suspended, state != .noAccess { footer(material) }
        }
    }

    /// The line « Entraînement » of the overview: only when a workout was followed or missed in these weeks.
    private func overview(_ range: JournalTrendsRange) -> TrainingHistory? {
        guard range != .year, !training.isBlank || !training.runs.isEmpty else { return nil }
        let history = TrainingHistoryView.history(training, weeks: range.columns, now: now)
        return history.known.contains { $0.total > 0 } ? history : nil
    }

    private var choices: some View {
        VStack(alignment: .trailing, spacing: 8) {
            choiceBars
            // « Année » was chosen for another topic: why this one shows twelve weeks.
            if choice.range != range { Text(Self.weeksOnly).homeText(12, HomeTheme.muted).accessibilityIdentifier("trends-range-note") }
        }
    }
    private var choiceBars: some View {
        HStack(spacing: 12) {
            JournalSegments(label: "Sujet", values: topics, selected: choice.topic, title: \.title) { choice.topic = $0 }
                .accessibilityIdentifier("trends-topic")
            Spacer(minLength: 0)
            JournalSegments(label: "Durée", values: JournalTrendsRange.allCases, selected: range, title: \.title, greyed: Self.greyed(choice.topic)) {
                choice.range = $0; choice.week = nil; choice.training.run = nil
            }
            .accessibilityIdentifier("trends-range")
        }
    }

    // MARK: Notices

    @ViewBuilder private var notice: some View {
        if state == .figures {
            if recordingIssue == .paused { HomePauseRow(text: pauseText, onResume: model.resumeRecording) }
            else if recordingIssue == .permissions {
                let missing = JournalText.missingAccess(titles: JournalText.missesTitles(runtimeStore.runtime))
                JournalNotice(title: missing.title, text: missing.text, action: "Autoriser…", perform: authorize)
            } else if needsAccess {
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
    private func clarify(_ use: GoalongTrendDay.Use? = nil) { clarifying = Clarify(first: use.map(JournalClassify.id)) }
    /// The days of the list: the chosen week or month, else all the period. The two totals are the same.
    private var daysToClassify: [GoalongTrendDay] {
        let read = trends.trends(range).read
        return (read.first { $0.start == choice.week }.map { [$0] } ?? read).flatMap(\.days)
    }

    /// Sleep is on screen: its limit is said.
    private func showsSleep(_ material: JournalTrendsMaterial) -> Bool {
        guard health.days.contains(where: { $0.sleep != nil }) else { return false }
        if choice.topic == .sleep || choice.topic == .health { return true }
        if choice.topic == .work { return choice.compare == .sleep }
        return JournalTrendsShown(shownText).data(material.available).contains(.sleep)
    }

    private func footer(_ material: JournalTrendsMaterial) -> some View {
        let trends = material.trends
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if choice.range == .year, self.trends.busy, !trends.isRead {
                    HStack(spacing: 8) {
                        Text("Lecture de l’année : \(self.trends.monthsRead) mois sur \(JournalTrendsModel.span).")
                        Button("Arrêter") { choice.range = .twelve; choice.week = nil }.buttonStyle(HomeLinkButtonStyle())
                            .help("Revenir aux 12 dernières semaines").accessibilityIdentifier("trends-year-stop")
                    }
                }
                if failed || self.trends.suspended, state == .figures {
                    Text("Ces chiffres sont ceux de la dernière lecture.")
                }
                if trends.partialDays > 0, state == .figures { Text(JournalTrendsText.partial(trends.partialDays)) }
                if showsSleep(material) {
                    Text("Le sommeil est compté jour par jour, coupé à minuit : l’import d’Apple Santé ne garde pas l’heure du réveil.")
                    if health.days.contains(where: { ($0.sleep ?? .infinity) < JournalHealthDay.shortestNight }) {
                        Text("Un jour de moins de 2 h ne compte pas dans les moyennes : c’est un bout de nuit.")
                    }
                }
                if health.unreadable > 0, choice.topic == .sleep || choice.topic == .health {
                    Text("\(GoalongUIFormat.count(health.unreadable, "jour")) d’Apple Santé \(FrenchCount.word(health.unreadable, "n’a pas pu être lu", "n’ont pas pu être lus")).")
                }
                Text(material.period == .week ? "Calculé sur ce Mac. Une semaine va du lundi au dimanche." : "Calculé sur ce Mac.")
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
