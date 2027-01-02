#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// « Accueil », the first page of the new interface: the time measured, the day, what to reduce, the longest uses.
/// The time and the activity keep their place without data; any other block without real data is not drawn.
struct HomePage: View {
    let model: DashboardViewModel
    @ObservedObject private var runtimeStore: DashboardRuntimeState
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var work = GoalongWorkStore.shared
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var habits = HabitsCenter.current
    @ObservedObject private var goals = GoalsCenter.current
    @ObservedObject private var notes = QuickNotes.current
    @ObservedObject private var questions = OttoQuestions.current
    @ObservedObject private var routines = RoutinesCenter.current
    @ObservedObject private var rounds = RoundsCenter.current
    @ObservedObject private var checkin = CheckinCenter.current
    @ObservedObject private var questionSets = QuestionSetCenter.current
    @ObservedObject private var less = LessCenter.current
    @State private var scoreIsOpen = false
    @State private var focusing: HomeFocusSheet.Reason?
    @State private var session: HomeSessionSheet?
    @StateObject private var home: HomeModel
    @State private var period: HomePeriod
    @State private var day = GoalongCalendarDay(GoalongToday.now)
    @State private var revision = 0
    @State private var classifying = false
    @State private var lastReadSeconds: TimeInterval = 0
    @State private var lastAutomaticRefresh = Date.distantPast
    /// Otto is at the top from the opening of the page, or under the day when he comes later: nothing is pushed under the mouse.
    @State private var ottoHasPlace = HomeOttoPlace.wasThere
    private let refreshTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    #if DEBUG
    /// Test gallery only: the period the page opens on.
    static var galleryPeriod: HomePeriod?
    private static var firstPeriod: HomePeriod { galleryPeriod ?? .week }
    #else
    private static var firstPeriod: HomePeriod { .week }
    #endif

    init(model: DashboardViewModel) {
        self.model = model
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        _home = StateObject(wrappedValue: HomeModel(reader: model.analyticsReader))
        _period = State(initialValue: Self.firstPeriod)
    }

    private var request: GoalongAnalyticsLoadRequest {
        GoalongAnalyticsLoadRequest(day: day.start(), count: period.rawValue, revision: revision, preview: false,
                                    dashboardIsVisible: runtimeStore.dashboardIsVisible)
    }

    var body: some View {
        GeometryReader { area in
            ScrollView { followingOtto(content(HomeLayout(width: area.size.width))) }
        }
        .background(HomeTheme.canvas)
        .overlay(alignment: .top) {
            if home.today?.sessionRuns == true { HomeTheme.limeBand.frame(height: 3).accessibilityHidden(true) }
        }
        .sheet(isPresented: $classifying) { JournalClassifySheet(days: daysToClassify) { classifying = false }.goalongControls().goalongDismissOnOutsideClick() }
        .sheet(isPresented: $scoreIsOpen) { HomeScoreSheet(center: habits, period: period) { scoreIsOpen = false }.goalongControls() }
        .sheet(isPresented: $notes.sheetIsOpen) { QuickNotesSheet(notes: notes, plan: home.plan) { notes.sheetIsOpen = false }.goalongControls() }
        .modifier(HomeSessionSheets(model: model, home: home, focusing: $focusing, session: $session))
        .onAppearWhenShown { placeOtto(); followDay(); home.tick(); habits.refresh(); goals.refresh(); routines.refresh(); rounds.refresh(); less.refresh() }
        .taskWhenShown(id: request) {
            let request = request
            guard request.permitsLoading else { return }
            let started = ProcessInfo.processInfo.systemUptime
            await home.analytics.load(request, force: false, verdicts: work.verdicts)
            lastReadSeconds = ProcessInfo.processInfo.systemUptime - started
            if !Task.isCancelled { GoalongSwitchTiming.end(DashboardSection.home.rawValue, stage: "data", last: true) }
            if !Task.isCancelled, home.analytics.error == nil, !home.analytics.paused {
                await home.analytics.preloadOtherPeriods(day: request.day, count: request.count, verdicts: work.verdicts)
            }
        }
        .taskWhenShown(id: "\(day)|\(isPausedByHand)|\(runtimeStore.runtime.manualPause)") { await home.readPause(isPausedByHand, window: runtimeStore.runtime.manualPause) }
        .taskWhenShown(id: "\(day)|\(home.today?.sessionRuns == true)|\(runtimeStore.dashboardIsVisible)|\(checkin.book.records.count)") { await home.readTomorrow() }
        .onChange(of: work.verdicts) { _ in revision += 1; habits.refresh() }
        .onChange(of: runtimeStore.dashboardIsVisible) { visible in if visible { placeOtto(); refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in
            if navigationStore.selectedSection == .home { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if runtimeStore.dashboardIsVisible { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in followDay() }
        .onReceiveWhileShown(refreshTimer) { _ in
            followDay()
            home.tick()
            routines.refresh()
            rounds.refresh()
            guard runtimeStore.dashboardIsVisible, !home.analytics.busy,
                  Date().throttleElapsed(since: lastAutomaticRefresh) >= max(30, lastReadSeconds * 10) else { return }
            lastAutomaticRefresh = Date()
            habits.refresh()
            less.refresh()
            revision += 1
        }
        .onChange(of: notes.document) { _ in home.tick() }
        .onDisappear { classifying = false; scoreIsOpen = false; focusing = nil; session = nil; notes.sheetIsOpen = false }
    }

    private func refresh() { followDay(); home.tick(); habits.refresh(); goals.refresh(); routines.refresh(); rounds.refresh(); less.refresh(); revision += 1 }
    /// The page is always about today.
    private func followDay() {
        let today = GoalongCalendarDay(GoalongToday.now)
        if day != today { day = today; goals.refresh() }
    }

    // MARK: Blocks

    private func content(_ layout: HomeLayout) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if ottoHasPlace, ottoSpeaks || isFirstRead {
                otto.frame(maxWidth: .infinity, minHeight: HomeOttoPlace.height, alignment: .leading)
            }
            // « Tout suspendre » has its own banner above the page.
            if isPausedByHand, !home.paused { HomePauseRow(text: home.pauseText, onResume: model.resumeRecording) }
            timeRow(layout)
            if home.today != nil || !home.blocks.isEmpty {
                HomeTodayCard(today: home.today, tomorrow: home.tomorrow, blocks: home.blocks, refusal: home.refusal,
                              onAction: home.perform, onFinish: home.finish, onReplan: home.replan,
                              onPlan: { home.openPlan(); model.selectSection(.concentration) },
                              onTomorrow: { model.selectSection(.calendar) },
                              onBlocks: { model.selectSection(.blocking) },
                              controls: home.controls, sessionAnswer: home.sessionAnswer?.text,
                              onPause: home.pauseSession, onResume: home.resumeSession, onExtend: home.extendSession,
                              onReturn: { session = .live }, onFocus: { focusing = $0 }, notes: notes,
                              pills: habitPills(layout), moment: moment, only: only, isFirstDay: isBare,
                              suspended: home.paused || isPausedByHand ? MenuBarPanelModel.resumeToFocus : !isRecordingChosen ? MenuBarPanelModel.recordToFocus : nil, onResumeRecording: resumeByHand)
            } else {
                if let only { HomeOnlyLine(text: only).padding(.horizontal, 24).padding(.vertical, 4).homeCard() }
                if let moment { moment.padding(.horizontal, 24).padding(.vertical, 4).homeCard() }
                if let pills = habitPills(layout) { pills.padding(.horizontal, 24).padding(.vertical, 4).homeCard() }
                HomeNoteBar(notes: notes, alone: true).frame(maxWidth: .infinity, minHeight: 43, alignment: .leading)
                    .padding(.horizontal, 24).padding(.vertical, 4).homeCard()
            }
            if !ottoHasPlace { otto }
            if !goals.rules.tops.isEmpty {
                HomeGoalsCard(center: goals, period: period, limits: home.limits, limitColumns: layout.limitColumns, less: lessToday,
                              onOpen: { goals.open($0); model.selectSection(.goals) }, onLimits: { model.selectSection(.blocking) }, onLess: openLess)
            } else if !home.limits.isEmpty || !less.book.limits.isEmpty {
                HomeLimitsCard(values: home.limits, less: lessToday, columns: layout.limitColumns, onOpen: { model.selectSection(.blocking) }, onLess: openLess)
            }
            // A first day: the card of the time already says that it fills by itself.
            if !isBare {
                HomeActivityCard(period: home.summary?.period ?? period, usage: home.paused ? [] : home.summary?.usage ?? [],
                                 message: activityMessage, onOpen: openActivity)
            }
        }
        .frame(maxWidth: HomeLayout.column)
        .padding(.horizontal, layout.margin).padding(.top, layout.top).padding(.bottom, layout.isNarrow ? 36 : 48)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var otto: some View {
        if asks {
            HomeOttoQuestion(center: questions, onYes: home.answerYes, onNo: home.answerNo, onUndo: home.undoAnswer)
        } else if let summary = home.summary, let seconds = toClassify {
            HomeOttoLine(seconds: seconds, total: summary.parts.total, period: summary.period,
                         isReady: home.analytics.payload != nil, onClassify: { classifying = true })
        }
    }
    private var toClassify: TimeInterval? { home.today?.sessionRuns != true && !home.paused ? home.summary?.toClassify : nil }
    private var ottoSpeaks: Bool { asks || toClassify != nil }
    /// Nothing is known yet: his place waits for him, if he was there last time.
    private var isFirstRead: Bool { home.summary == nil && home.readError == nil && !home.paused && home.today?.sessionRuns != true }
    private func followingOtto(_ page: some View) -> some View {
        page.onChange(of: ottoSpeaks) { speaks in HomeOttoPlace.keep(speaks) }
            .onChange(of: ottoSpeaks || isFirstRead) { held in if !held { ottoHasPlace = false; HomeOttoPlace.keep(false) } }
    }
    private func placeOtto() {
        let speaks = ottoSpeaks
        ottoHasPlace = speaks || (isFirstRead && HomeOttoPlace.wasThere)
        if speaks { HomeOttoPlace.keep(true) }
    }

    /// One thing at a time: his question first, the time to classify when he has none.
    private var asks: Bool { HomeOttoQuestion.hasSomething(questions) && home.today?.sessionRuns != true && !home.paused && !isPausedByHand }
    /// A first day: no measure at all, and nothing that keeps it from being read.
    private var isBare: Bool { home.isNew && !home.paused && home.readError == nil }
    private var isRecordingChosen: Bool { consents.isEnabled(.localComputerHistory) }
    private var isPausedByHand: Bool {
        isRecordingChosen && [.paused, .suppressed(.manualPause)].contains(runtimeStore.runtime.state)
    }
    /// « Tout suspendre » is resumed from its banner, always in view above the page.
    private var resumeByHand: (() -> Void)? { isPausedByHand && !home.paused ? { model.resumeRecording() } : nil }
    private var activityMessage: String {
        if home.summary == nil, home.readError == nil, !home.paused { return " " }
        return isRecordingChosen && runtimeStore.runtime.state == .recording && !home.paused
            ? "Rien pour l’instant. Ça se remplit tout seul pendant que tu travailles." : "Rien de mesuré sur cette période."
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Accueil").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Text(HomeDate.text(day.start(), "EEE d MMM")).homeText(13, HomeTheme.muted).lineLimit(1)
                .accessibilityLabel(HomeDate.text(day.start(), "EEEE d MMMM"))
            HomePeriodPicker(period: $period)
        }.frame(height: HomeLayout.titleHeight)
    }

    @ViewBuilder private func timeRow(_ layout: HomeLayout) -> some View {
        let hasHabits = !habits.habits.isEmpty, hasCard = hasHabits || !routines.routines.isEmpty || !rounds.rules.due.isEmpty, days = habits.digest.series
        let score = habits.digest.value(period)
        // With habits, the series and the score are theirs, and their card takes the place of the commitments.
        let series = hasHabits ? (days > 0 ? FrenchCount.count(days, "jour", "jours") : nil) : home.series
        // The chart grows with the card of the habits beside it.
        let rows = min(HomeHabitsCard.shown, habits.habits.count + routines.routines.count + min(2, rounds.rules.due.count))
        // Beside the score, the total has one line more.
        let tall: CGFloat = (hasHabits ? -17 : 0) + (rows > 7 ? 238 : rows == 7 ? 205 : rows == 6 ? 162 : 150)
        let time = HomeTimeCard(summary: home.summary, period: period, series: series,
                                score: hasHabits ? HomeScoreRow(value: score, period: period) { scoreIsOpen = true } : nil, paused: home.paused, error: home.readError,
                                chartHeight: layout.isWide ? tall : 136, isBare: isBare) { date in
            model.selectDay(date)
            model.selectSection(.history)
        }
        let commitments = HomeCommitmentsCard(values: home.commitments) { model.openWorkFold(.commitments) }
        // One line has nothing to put beside it: the habits go in the card of the day.
        let isWide = layout.isWide && !isBare
        if hasCard {
            if isWide {
                HStack(alignment: .top, spacing: 20) {
                    time.focusSection() // Tab reads this card to its end before the next one
                    HomeHabitsCard(center: habits, routines: routines, rounds: rounds) { model.selectSection(.habits) }.frame(width: 264)
                }.fixedSize(horizontal: false, vertical: true)
            } else { time.fixedSize(horizontal: false, vertical: true) }
        } else if home.commitments.isEmpty { time.fixedSize(horizontal: false, vertical: true) } else if isWide {
            HStack(alignment: .top, spacing: 20) { time.focusSection(); commitments.frame(width: 264) }.fixedSize(horizontal: false, vertical: true)
        } else {
            time.fixedSize(horizontal: false, vertical: true)
            HomeCommitmentsCard(values: home.commitments, spread: true) { model.openWorkFold(.commitments) }
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lessToday: [HomeLess] { less.book.limits.map { HomeLess(limit: $0, day: less.day($0)) } }
    /// The list of Objectifs, where each « Moins de » has its line and its sheet.
    private func openLess() { goals.open(nil); model.selectSection(.goals) }
    private var only: String? { HomeTodayCard.only(checkin.book, HabitDay(day.start())) }
    /// The questions, or the routine that asks them, when it is their time.
    private var moment: HomeMomentLine? {
        HomeMoment.now(checkin: checkin, routines: routines.rules, today: home.today, sets: questionSets).map { HomeMomentLine(moment: $0, onOpen: open) }
    }
    private func open(_ moment: HomeMoment) {
        switch moment {
        case .questions(let kind): MomentStage.shared.ask(kind, go: model.openPage)
        case .set(let set): MomentStage.shared.ask(set.id, go: model.openPage)
        case .routine(let routine, _): MomentStage.shared.play(routine.id, go: model.openPage)
        }
    }

    /// Under 1 240 pt the habits have no card: the ones of today are a line of the card « Aujourd’hui ».
    private func habitPills(_ layout: HomeLayout) -> HomeHabitPills? {
        (layout.isWide && !isBare) || (HomeHabitPills.shown(habits.rules).isEmpty && rounds.rules.due.isEmpty) ? nil : HomeHabitPills(center: habits, rounds: rounds) { model.selectSection(.habits) }
    }

    /// The days of « Il reste … à classer ».
    private var daysToClassify: [GoalongTrendDay] { (home.analytics.payload?.current.days ?? []).map { GoalongTrendDay($0) } }
    /// Activité opens on the day these figures are about, not on the last day looked at.
    private func openActivity() {
        model.selectDay(day.start())
        model.selectSection(.overview)
    }
}

/// The widths of the mock-up, read from the page (the window less its menu).
struct HomeLayout: Equatable {
    let width: CGFloat
    /// Window up to 1 080 pt.
    var isNarrow: Bool { width <= 840 }
    /// Window from 1 240 pt: tall chart, commitments at its right.
    var isWide: Bool { width >= 1_000 }
    var margin: CGFloat { isNarrow ? 24 : 48 }
    var top: CGFloat { isNarrow ? 24 : 32 }
    /// The same column and the same title row on every page: nothing jumps from one page to the next (D35, D40, D43).
    static let column: CGFloat = 1_024
    static let titleHeight: CGFloat = 34
    var limitColumns: Int { isNarrow ? 1 : 3 }
}
#endif
