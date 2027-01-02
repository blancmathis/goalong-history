#if os(macOS)
import AppKit
import AppleScreenTime
import LocalHistoryCore
import SwiftUI

/// « Journal », tab « Jour » (new interface): what was done that day, in rows. The tab « Tendances » is the section
/// `.overview` (GoalongAnalyticsPage) under the same header.
struct JournalDayPage: View {
    let model: DashboardViewModel
    @ObservedObject private var runtimeStore: DashboardRuntimeState
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var snapshotStore: DashboardSnapshotStore
    @ObservedObject private var work = GoalongWorkStore.shared
    @ObservedObject private var goals: GoalsCenter
    @ObservedObject private var goalTime: GoalTimeCenter
    @ObservedObject private var away: JournalAwayCenter
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var runs = PhoneRuns.current
    @StateObject private var journal: JournalDayModel
    @State private var revision = 0
    @State private var forceNext = false
    @State private var expanded: Set<Date> = []
    @State private var calendarOpen = false
    @State private var searching = false
    @State private var query = ""
    @State private var now = GoalongToday.now
    @State private var shift: CGFloat = 0
    @State private var veil: Double = 1
    @State private var lastReadSeconds: TimeInterval = 0
    @State private var lastAutomaticRefresh = Date.distantPast
    @State private var counting: JournalCount?
    /// Its menu shows the goals.
    @State private var choosingGoal = false
    @State private var classifying = false
    /// The times away being named, by their start.
    @State private var naming: [Date: JournalAwayDraft] = [:]
    @State private var undo: PageUndo?
    /// The row « N blocs à vérifier » or « N moments à nommer » went to.
    @State private var checking: Date?
    @FocusState private var countFocus: String?
    @FocusState private var searchFocused: Bool
    @Environment(\.goalongReduceMotion) private var reduceMotion
    private let refreshTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    #if DEBUG
    /// Test gallery only: what a click would have opened.
    struct Gallery { var opensLongest = false, calendar = false, query: String?, loading = false, error: String?, counts: Int?, goals = false, checks = false, names = false, opensRuns = false, mixed = false }
    static var gallery: Gallery?
    #endif

    init(model: DashboardViewModel) {
        self.model = model
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        _snapshotStore = ObservedObject(wrappedValue: model.snapshotStore)
        _journal = StateObject(wrappedValue: JournalDayModel(reader: model.analyticsReader))
        let goals = GoalsCenter.current
        _goals = ObservedObject(wrappedValue: goals); _goalTime = ObservedObject(wrappedValue: goals.time)
        _away = ObservedObject(wrappedValue: JournalAwayCenter.current)
    }

    private var date: Date { navigationStore.selectedDay }
    private var isToday: Bool { Calendar.current.isDate(date, inSameDayAs: now) }
    private var request: GoalongAnalyticsLoadRequest {
        GoalongAnalyticsLoadRequest(day: date, count: 1, revision: revision, preview: false, dashboardIsVisible: runtimeStore.dashboardIsVisible)
    }
    private var shown: JournalDay? {
        #if DEBUG
        if Self.gallery?.loading == true { return nil }
        #endif
        return journal.day(on: date)
    }
    private var readError: String? {
        #if DEBUG
        if let error = Self.gallery?.error { return error }
        #endif
        return journal.readError
    }

    var body: some View {
        GeometryReader { area in
            ScrollViewReader { scroll in
                ScrollView { content(HomeLayout(width: area.size.width)) }
                    .onChange(of: checking) { row in if let row { scroll.scrollTo(row, anchor: .center) } }
            }
        }
        .overlayPreferenceValue(JournalDateAnchor.self) { anchor in calendar(anchor) }
        .overlayPreferenceValue(JournalCountAnchor.self) { anchor in countMenu(anchor) }
        .background(HomeTheme.canvas)
        .sheet(isPresented: $classifying) {
            JournalClassifySheet(days: [shown?.toClassify].compactMap { $0 }) { classifying = false }.goalongControls().goalongDismissOnOutsideClick()
        }
        // One bar for both: the last thing taken off.
        .overlay(alignment: .bottom) { if runs.undo != nil { PageUndoBar(undo: $runs.undo) } else { PageUndoBar(undo: $undo) } }
        .onChange(of: undo?.id) { id in if id != nil { runs.undo = nil } }
        .onChange(of: runs.undo?.id) { id in if id != nil { undo = nil } }
        .onAppearWhenShown { now = GoalongToday.now; openGallery() }
        .taskWhenShown(id: request) {
            let request = request
            guard request.permitsLoading else { return }
            let force = forceNext, started = ProcessInfo.processInfo.systemUptime
            forceNext = false
            await journal.analytics.load(request, force: force, verdicts: work.verdicts)
            lastReadSeconds = ProcessInfo.processInfo.systemUptime - started
        }
        .taskWhenShown(id: journal.day) { journal.readTitles(); openGallery() }
        .onChange(of: work.verdicts) { _ in revision += 1 }
        .onChange(of: runtimeStore.dashboardIsVisible) { visible in if visible { refresh() } }
        .onChange(of: date) { [date] new in changeDay(from: date, to: new) }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in
            if navigationStore.selectedSection == .history { forceNext = true; refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRecordingChoicesDidChange)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if runtimeStore.dashboardIsVisible { refresh() }
        }
        .onReceive(navigationStore.searchRequests) { section in if section == .history { openSearch() } }
        .onReceiveWhileShown(refreshTimer) { _ in
            now = GoalongToday.now
            guard runtimeStore.dashboardIsVisible, isToday, !journal.analytics.busy,
                  Date().throttleElapsed(since: lastAutomaticRefresh) >= max(30, lastReadSeconds * 10) else { return }
            lastAutomaticRefresh = Date()
            revision += 1
        }
        .onDisappear { calendarOpen = false; counting = nil; classifying = false }
    }

    private func refresh() { now = GoalongToday.now; revision += 1 }

    private func openGallery() {
        #if DEBUG
        guard let gallery = Self.gallery else { return }
        if gallery.opensLongest, let longest = shown?.blocks.blocks.max(by: { $0.visits.count < $1.visits.count }) { expanded = [longest.id] }
        if gallery.calendar { calendarOpen = true }
        if let index = gallery.counts, let shown, let block = shown.blocks.blocks.dropFirst(index).first { count(block, nil); choosingGoal = gallery.goals }
        if gallery.mixed, counting == nil, let shown,
           let block = shown.blocks.blocks.first(where: { JournalCount($0, day: shown, verdicts: work.verdicts)?.isSeveralToClassify == true }) { count(block, nil) }
        if gallery.checks, checking == nil { checkNext() }
        if gallery.names, naming.isEmpty, let shown, let gap = JournalAway.gaps(shown.blocks.rows).first { openAway(gap) }
        if let text = gallery.query { searching = true; query = text }
        #endif
    }

    // MARK: Days

    /// The first day with something to show: the history, or a run of the phone.
    private var earliest: Date? { [snapshotStore.snapshot.availableDays.min(), runs.book.runs.first?.day.start()].compactMap { $0 }.min() }
    private func step(_ direction: Int) {
        guard let day = DateSelectionControl.steppedDay(from: date, by: direction, now: now,
                                                        earliest: direction < 0 ? earliest : nil) else { return }
        model.selectDay(day)
    }
    /// The new day comes from the side it is on, once; nothing moves with Reduce Motion.
    private func changeDay(from old: Date, to new: Date) {
        expanded = []; calendarOpen = false; counting = nil; checking = nil; naming = [:]; undo = nil
        guard !reduceMotion, old != new else { return }
        shift = new > old ? 10 : -10; veil = 0.7
        DispatchQueue.main.async { withAnimation(.timingCurve(0.22, 0.68, 0.32, 1, duration: 0.21)) { shift = 0; veil = 1 } }
    }

    @ViewBuilder private func calendar(_ anchor: Anchor<CGRect>?) -> some View {
        if calendarOpen, let anchor {
            GeometryReader { area in
                let button = area[anchor]
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { calendarOpen = false }.accessibilityHidden(true)
                    Button("") { calendarOpen = false }.keyboardShortcut(.cancelAction).buttonStyle(.plain)
                        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                    JournalCalendar(selected: date, now: now, earliest: earliest) { day in
                        calendarOpen = false
                        model.selectDay(day)
                    }
                    .offset(x: min(button.minX, max(0, area.size.width - JournalCalendar.width - 16)), y: button.maxY + 6)
                }
            }
        }
    }

    // MARK: What a time counts for

    private func count(_ block: GoalongDayBlocks.Block, _ visit: GoalongDayBlocks.Visit?) {
        guard let shown else { return }
        calendarOpen = false; choosingGoal = false
        counting = visit.map { JournalCount($0, day: shown) } ?? JournalCount(block, day: shown, verdicts: work.verdicts)
    }
    private func closeCount() {
        let id = counting?.id
        counting = nil
        countFocus = id
    }

    private func showsGoal(_ count: JournalCount) -> Bool { count.kind == .work && !goalTime.isReadOnly && !goals.rules.tops.isEmpty }
    private func goalName(_ count: JournalCount) -> String? { goalTime.rules.goal(of: count.visits).flatMap { goals.book.goal($0)?.title } }

    @ViewBuilder private func countMenu(_ anchor: Anchor<CGRect>?) -> some View {
        if let counting, let anchor {
            GeometryReader { area in
                let pill = area[anchor], below = pill.maxY + 4
                let onGoals = choosingGoal && showsGoal(counting)
                let height = onGoals ? JournalGoalMenu.height(counting, rules: goals.rules)
                    : JournalCountMenu.height(counting, tasks: work.knownTasks, showsGoal: showsGoal(counting))
                let fits = below + height <= area.size.height - 8
                let above = pill.minY > area.size.height - pill.maxY
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { closeCount() }.accessibilityHidden(true)
                    Group { if onGoals { goalMenu(counting) } else { workMenu(counting) } }
                        .id(counting.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: fits || !above ? .topLeading : .bottomLeading)
                        .padding(.top, fits || !above ? max(8, below) : 0)
                        .padding(.bottom, fits || !above ? 0 : max(8, area.size.height - pill.minY + 4))
                        .padding(.leading, min(max(8, pill.maxX - JournalCountMenu.width), max(8, area.size.width - JournalCountMenu.width - 8)))
                }
            }
        }
    }

    private func workMenu(_ counting: JournalCount) -> some View {
        JournalCountMenu(count: counting, tasks: work.knownTasks, isToday: isToday, hasRule: counting.hasRule(work.verdicts.rules),
            showsGoal: showsGoal(counting), goal: goalName(counting),
            onChoose: { choice, always in
                counting.apply(choice, always: always, day: date, titles: journal.titles)
                closeCount()
            },
            onAlways: { on in
                if !on { counting.stopAlways(day: date, titles: journal.titles) }
                else if let choice = counting.choice { counting.apply(choice, always: true, day: date, titles: journal.titles) }
            },
            onGoal: { choosingGoal = true },
            onClassify: counting.isSeveralToClassify && shown?.toClassify != nil ? { closeCount(); classifying = true } : nil,
            onClose: closeCount)
    }
    private func goalMenu(_ counting: JournalCount) -> some View {
        JournalGoalMenu(count: counting, rules: goals.rules, time: goalTime.rules,
            onChoose: { goal, always in
                counting.apply(goal: goal, always: always, day: date, center: goalTime)
                closeCount()
            },
            onAlways: { habit, on in
                if !on { counting.stopGoal(habit, day: date, center: goalTime) }
                // An ended goal takes no new habit.
                else if let goal = goalTime.rules.goal(of: counting.visits), goals.book.goal(goal)?.status == .active {
                    counting.apply(goal: goal, always: [habit], day: date, center: goalTime)
                }
            },
            onBack: { choosingGoal = false },
            onClose: closeCount)
    }

    /// The next row of today nobody classified, in a loop: brought to the middle, its pill ready for the keyboard.
    private func checkNext() {
        guard let shown, let next = JournalToCheck.next(after: checking, in: JournalToCheck.rows(shown)) else { return }
        if searching { closeSearch() }
        if checking == next { checking = nil }
        DispatchQueue.main.async {
            checking = next
            DispatchQueue.main.async {
                if let block = shown.blocks.blocks.first(where: { $0.id == next }) { countFocus = JournalCount.id(block) }
            }
        }
    }
    @ViewBuilder private var toCheck: some View {
        if isToday, state == .day, let shown {
            let rows = JournalToCheck.rows(shown).count
            if rows > 0 {
                Button(action: checkNext) {
                    HStack(spacing: 5) { Text(JournalToCheck.title(rows)); HomeIcon(path: HomeIcons.arrow, size: 11, stroke: 2).rotationEffect(.degrees(90)) }
                }
                .buttonStyle(HomeLinkButtonStyle()).padding(.trailing, 8)
                .help("Va au prochain bloc à classer. Pas besoin de tout vérifier.").accessibilityIdentifier("journal-to-check")
            }
        }
    }

    // MARK: Time away from the screen

    /// Several rows can be open: what is typed in one is not lost by opening another.
    private func openAway(_ gap: GoalongDayBlocks.Gap) {
        guard !away.isReadOnly else { return }
        if naming[gap.start] == nil {
            let note = away.book.note(gap)
            naming[gap.start] = JournalAwayDraft(text: note?.text ?? "", goal: note?.goal)
        }
        DispatchQueue.main.async { countFocus = JournalAway.fieldID(gap.start) }
    }
    private func closeAway(_ gap: GoalongDayBlocks.Gap) {
        naming[gap.start] = nil
        DispatchQueue.main.async { countFocus = JournalAway.rowID(gap.start) }
    }
    private func saveAway(_ gap: GoalongDayBlocks.Gap) {
        guard let draft = naming[gap.start] else { return }
        if away.name(gap, draft.text, goal: draft.goal) { closeAway(gap) } else { naming[gap.start]?.refused = true }
    }
    private func forgetAway(_ gap: GoalongDayBlocks.Gap) {
        guard let note = away.forget(gap) else { naming[gap.start]?.refused = true; return }
        closeAway(gap)
        let center = away
        undo = PageUndo(text: "Nom retiré : \(note.text)") { center.restore(note) }
    }

    /// The next gap of today without a name, in a loop: brought to the middle, its field open.
    private func nameNext() {
        guard let shown else { return }
        let gaps = JournalAway.unnamed(shown.blocks.rows, away.book)
        guard let next = JournalToCheck.next(after: checking, in: gaps.map(\.start)), let gap = gaps.first(where: { $0.start == next }) else { return }
        if searching { closeSearch() }
        if checking == next { checking = nil }
        DispatchQueue.main.async {
            checking = next
            openAway(gap)
        }
    }
    @ViewBuilder private var toName: some View {
        if isToday, state == .day, !away.isReadOnly, let shown {
            let gaps = JournalAway.unnamed(shown.blocks.rows, away.book).count
            if gaps > 0 {
                Button(action: nameNext) {
                    HStack(spacing: 5) { Text(JournalAway.title(gaps)); HomeIcon(path: HomeIcons.arrow, size: 11, stroke: 2).rotationEffect(.degrees(90)) }
                }
                .buttonStyle(HomeLinkButtonStyle()).padding(.trailing, 8)
                .help("Va au prochain moment hors écran et ouvre son champ. Rien n’oblige à les nommer.").accessibilityIdentifier("journal-to-name")
            }
        }
    }

    // MARK: Search in the day

    private func openSearch() {
        guard state != .firstTime, !journal.paused else { return }
        searching = true
        DispatchQueue.main.async { searchFocused = true }
    }
    private func closeSearch() { searching = false; query = "" }

    private var searchField: some View {
        HStack(spacing: 10) {
            HomeIcon(path: HomeIcons.search, size: 16, stroke: 1.8).foregroundStyle(HomeTheme.muted)
            TextField("Rechercher une tâche, une app ou un site", text: $query).textFieldStyle(.plain)
                .homeText(13, HomeTheme.ink).focused($searchFocused).onExitCommand(perform: closeSearch)
                .accessibilityIdentifier("journal-search")
            JournalIconButton(path: HomeIcons.close, help: "Fermer la recherche", size: 14, action: closeSearch)
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(height: 40).homeCard()
    }

    // MARK: State

    enum PageState: Equatable { case suspended, firstTime, failed(String), loading, empty, day }
    private var recordingIssue: GoalongRecordingStateNotice.Kind? {
        GoalongRecordingStateNotice.kind(localEnabled: consents.isEnabled(.localComputerHistory), globallyPaused: journal.paused,
            dashboardVisible: runtimeStore.recordingStatusIsLive, runtime: runtimeStore.runtime.state,
            captureHealth: runtimeStore.runtime.captureHealth?.state)
    }
    private var needsAccess: Bool { recordingIssue == .off || recordingIssue == .permissions }

    private var state: PageState {
        if journal.paused { return .suspended }
        if needsAccess, shown?.isEmpty != false, snapshotStore.snapshot.availableDays.isEmpty { return .firstTime }
        if let error = readError { return .failed(error) }
        guard let shown else { return .loading }
        if shown.isIncomplete, shown.isEmpty { return .failed("Cette journée n’a pas pu être lue entièrement.") }
        return shown.isEmpty ? .empty : .day
    }

    /// Stopped or paused now, today only: where it began, as the journal or the recorder says it.
    private var ongoing: JournalOngoing? {
        guard isToday, let shown, !shown.isEmpty else { return nil }
        if runtimeStore.runtime.storageFailure != nil {
            return (runtimeStore.runtime.storageInterruptedSince ?? shown.blocks.lastActivity).map { JournalOngoing(start: $0, kind: .off) }
        }
        guard let kind = JournalText.ongoing(recordingIssue, journalStopped: shown.blocks.trailing != nil) else { return nil }
        return (shown.blocks.trailing?.start ?? shown.blocks.lastActivity).map { JournalOngoing(start: $0, kind: kind) }
    }

    // MARK: Page

    private func content(_ layout: HomeLayout) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            header(layout)
            if searching, state != .firstTime { searchField }
            VStack(alignment: .leading, spacing: 20) {
                notice
                switch state {
                case .suspended:
                    JournalMessage(title: "Tout est suspendu", text: "Ton journal revient dès que tu reprends. Rien n’est effacé.")
                case .firstTime: firstTime
                case let .failed(text):
                    JournalNotice(title: "Ta journée ne s’affiche pas", text: text, action: "Réessayer") { forceNext = true; refresh() }
                case .loading: JournalSkeleton(isNarrow: layout.isNarrow)
                case .empty: if isToday { emptyToday } else { JournalMessage(title: "Aucune activité ce jour-là.", text: nil) }
                case .day:
                    if let shown {
                        dayCard(shown, layout)
                        JournalDayExtras(day: shown, isToday: isToday, now: now, isStoppedNow: ongoing != nil,
                                         localEnabled: consents.isEnabled(.localComputerHistory), columns: JournalColumns(isNarrow: layout.isNarrow))
                            .id(shown.date)
                    }
                }
                if state != .suspended, state != .loading {
                    JournalRunsCard(day: HabitDay(date), runs: runs, columns: JournalColumns(isNarrow: layout.isNarrow), isToday: isToday, opensAll: opensRuns)
                    CheckinDayCard(day: HabitDay(date), center: .current, routines: .current)
                    JournalRounds(day: HabitDay(date)) { model.selectSection($0) }
                    if state != .firstTime { JournalWeekRow(day: HabitDay(date), go: model.openPage) }
                }
            }
            .opacity(veil)
        }
        .frame(maxWidth: JournalMetrics.pageWidth)
        .padding(.horizontal, layout.margin).padding(.top, layout.isNarrow ? 24 : 32).padding(.bottom, layout.isNarrow ? 36 : 48)
        .frame(maxWidth: .infinity)
    }

    private var opensRuns: Bool {
        #if DEBUG
        return Self.gallery?.opensRuns == true
        #else
        return false
        #endif
    }

    private func header(_ layout: HomeLayout) -> some View {
        JournalHeader(tab: .day, isNarrow: layout.isNarrow, onSelect: { model.selectSection($0.section) }) {
            JournalDayPicker(day: date, now: now, earliest: earliest, isOpen: $calendarOpen,
                             onStep: step, onToday: { model.selectDay(now) })
                .offset(x: shift)
        } trailing: {
            if state == .day, shown?.toClassify != nil {
                Button("Classer") { classifying = true }.buttonStyle(HomeLinkButtonStyle()).padding(.trailing, 8)
                    .help("Une réponse par app ou par site, pour tous les jours.").accessibilityIdentifier("journal-classify")
            }
            toCheck
            toName
            if state != .firstTime {
                JournalIconButton(path: HomeIcons.search, help: "Chercher dans cette journée (⌘F)", selected: searching) {
                    if searching { closeSearch() } else { openSearch() }
                }
                .disabled(journal.paused).accessibilityIdentifier("journal-search-open")
                JournalIconButton(path: HomeIcons.share, help: shareReason ?? "Partager ce jour") { navigationStore.showingWebsiteShare = true }
                    .disabled(shareReason != nil).accessibilityIdentifier("journal-share")
            }
        }
    }
    private var shareReason: String? {
        if journal.paused { return "Tout l’enregistrement suspendu : rien à partager pour l’instant" }
        return shown?.blocks.blocks.isEmpty == false ? nil : "Rien à partager ce jour-là"
    }

    // MARK: Notices

    /// At most one, above the day.
    @ViewBuilder private var notice: some View {
        if state != .suspended, state != .firstTime {
            if let failure = runtimeStore.runtime.storageFailure, isToday { storage(failure) }
            else if recordingIssue == .paused, isToday {
                HomePauseRow(text: ongoing.map { HomePause.sentence(since: $0.start, until: runtimeStore.runtime.manualPause.end, now: now) } ?? "Rien ne s’ajoute à ton journal.",
                             onResume: model.resumeRecording)
            } else if recordingIssue == .permissions, isToday {
                let missing = JournalText.missingAccess(titles: JournalText.missesTitles(runtimeStore.runtime))
                JournalNotice(title: missing.title, text: missing.text, action: "Autoriser…", perform: authorize)
            } else if needsAccess, isToday {
                JournalNotice(title: "L’enregistrement est coupé", text: "Rien ne s’ajoute à ton journal tant que Goalong ne voit pas ce Mac.",
                              action: "Autoriser…", perform: authorize)
            }
        }
    }

    private func storage(_ failure: CaptureStorageFailureKind) -> some View {
        let time = runtimeStore.runtime.storageInterruptedSince.map(GoalongUIFormat.time)
        let title = time.map { "Enregistrement arrêté à \($0)" } ?? "Enregistrement arrêté"
        let saved = time.map { "Ta journée est sauvegardée jusqu’à \($0)." } ?? "Ce qui est déjà mesuré est sauvegardé."
        switch failure {
        case .diskFull:
            return JournalNotice(title: title, text: "Ce Mac n’a plus de place. \(saved)", action: "Libérer de la place", symbol: HomeIcons.disk) {
                GoalongWorkspaceOpenPolicy.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!, purpose: .systemSettings)
            }
        case .permissionDenied:
            return JournalNotice(title: title, text: "Goalong n’a plus le droit d’écrire dans son dossier. \(saved)",
                                 action: "Afficher le dossier dans le Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([AppPaths.applicationSupportDirectory])
            }
        case .unavailable:
            return JournalNotice(title: title, text: "Goalong n’arrive plus à écrire. \(saved)", action: "Signaler le problème…") {
                SupportRequestController.shared.present()
            }
        }
    }

    private func authorize() {
        if recordingIssue == .permissions { model.openSettingsPane(.permissions) } else { model.openRecordingSettings() }
    }
    private var firstTime: some View {
        JournalMessage(title: "Goalong ne voit pas encore ce Mac",
                       text: "Autorise-le une fois, et ta journée s’affiche ici toute seule. Tout reste sur ce Mac.") {
            Button("Autoriser…", action: authorize).buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("journal-authorize")
        }
    }

    // MARK: Day

    private var emptyToday: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Chronologie du jour").homeText(14, .semibold, HomeTheme.ink).frame(height: 20).padding(.bottom, 18)
            JournalBand(day: date, rows: [], ongoing: nil, end: now, isToday: true).padding(.bottom, 16)
            HomeLine()
            VStack(spacing: 6) {
                Text("Ta journée commence ici").homeText(14, .semibold, HomeTheme.ink)
                Text("Goalong remplit cette page au fil du temps : ce que tu as fait et combien de temps.")
                    .homeText(13, HomeTheme.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if DateSelectionControl.steppedDay(from: date, by: -1, now: now, earliest: snapshotStore.snapshot.availableDays.min()) != nil,
                   !snapshotStore.snapshot.availableDays.isEmpty {
                    Button { step(-1) } label: {
                        HStack(spacing: 6) { Text("Voir hier"); HomeIcon(path: HomeIcons.arrow, size: 12, stroke: 2) }
                    }
                    .buttonStyle(HomeLinkButtonStyle()).padding(.top, 6).accessibilityIdentifier("journal-yesterday")
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 48)
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 8).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("journal-empty")
    }

    private func dayCard(_ day: JournalDay, _ layout: HomeLayout) -> some View {
        let ongoing = ongoing
        let rows = query.isEmpty ? day.blocks.rows : day.blocks.rows.compactMap {
            JournalText.found($0, query, titles: journal.titles) ?? (JournalAway.matches($0, query, away.book) ? $0 : nil)
        }
        let filtering = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { cardTitle(day); Spacer(minLength: 0); totals(day) }
                VStack(alignment: .leading, spacing: 10) { cardTitle(day); totals(day) }
            }
            .padding(.bottom, 18)
            JournalBand(day: day.date, rows: rows, ongoing: filtering ? nil : ongoing,
                        end: isToday ? max(now, day.blocks.lastActivity ?? now) : day.blocks.lastActivity ?? day.date, isToday: isToday,
                        names: JournalAway.names(rows, away.book))
                .padding(.bottom, 16).zIndex(1)
            if day.isIncomplete { line("Cette journée n’a pas pu être lue entièrement : il peut en manquer.") }
            else if let error = work.lastError ?? goalTime.notice ?? away.notice { line(error) }
            else if !day.hasDetail { line("Le détail des fenêtres de ce jour n’est plus gardé sur ce Mac.") }
            if filtering {
                let found = rows.compactMap(\.block)
                if rows.isEmpty {
                    HomeLine()
                    Text("Rien ce jour-là pour « \(query.trimmingCharacters(in: .whitespacesAndNewlines)) ».").homeText(13, HomeTheme.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 40).accessibilityIdentifier("journal-search-empty")
                } else {
                    // A time the person noted is never added to what was measured.
                    if !found.isEmpty {
                        line("\(GoalongUIFormat.count(found.count, "créneau", plural: "créneaux")) · \(DashboardFormatters.duration(seconds: found.reduce(0) { $0 + $1.seconds }))")
                    }
                    table(rows, nil, layout)
                }
            } else { table(rows, ongoing, layout) }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 8).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("journal-day")
    }

    private func table(_ rows: [GoalongDayBlocks.Row], _ ongoing: JournalOngoing?, _ layout: HomeLayout) -> some View {
        JournalTable(rows: rows, titles: journal.titles, ongoing: ongoing, columns: JournalColumns(isNarrow: layout.isNarrow),
                     goals: JournalGoals(goals.book, time: goalTime.rules, verdicts: work.verdicts), expanded: $expanded,
                     counting: counting?.id, pointed: checking, away: awayRows, focus: $countFocus, onCount: count)
    }
    private var awayRows: JournalAwayRows? {
        guard !away.isReadOnly else { return nil }
        return JournalAwayRows(book: away.book, goals: goals.rules, drafts: $naming, onOpen: openAway, onSave: saveAway,
                               onForget: forgetAway, onCancel: closeAway)
    }
    private func line(_ text: String) -> some View { Text(text).homeText(12, HomeTheme.muted).padding(.bottom, 14) }

    private func cardTitle(_ day: JournalDay) -> some View {
        Text(isToday ? "Chronologie du jour" : "Chronologie").homeText(14, .semibold, HomeTheme.ink).lineLimit(1).fixedSize().frame(height: 20)
            .help(day.hasDetail && day.eventCount > 0
                ? "Durées mesurées sur la fenêtre au premier plan : \(GoalongUIFormat.count(day.eventCount, "événement")) ce jour-là."
                : "Durées mesurées sur la fenêtre au premier plan.")
            .accessibilityAddTraits(.isHeader)
    }
    private func totals(_ day: JournalDay) -> some View {
        HStack(spacing: 20) {
            ForEach(day.totals, id: \.kind) { total in
                HStack(spacing: 7) {
                    Circle().fill(JournalTone.color(total.kind)).frame(width: 8, height: 8)
                    Text(JournalText.kind(total.kind)).homeText(12, HomeTheme.muted)
                    Text(DashboardFormatters.duration(seconds: total.seconds)).homeText(12, .medium, HomeTheme.ink).monospacedDigit()
                }
                .lineLimit(1).fixedSize().accessibilityElement(children: .combine)
            }
        }
        .accessibilityIdentifier("journal-totals")
    }
}

enum JournalMetrics {
    static let pageWidth: CGFloat = 1_024
}

// MARK: Pieces

/// One thing to do about the journal: what happened, one button.
struct JournalNotice: View {
    let title: String
    let text: String
    let action: String
    var symbol = HomeIcons.alert
    let perform: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { icon; words(1); Spacer(minLength: 12); button }
            HStack(alignment: .top, spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 12) { words(nil); button }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 22).frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("journal-notice")
    }
    private var icon: some View {
        HomeIcon(path: symbol, size: 20).foregroundStyle(HomeTheme.ink).frame(width: 40, height: 40)
            .background(Circle().fill(HomeTheme.chip))
    }
    private func words(_ lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).homeText(13, .semibold, HomeTheme.ink)
            Text(text).homeText(13, HomeTheme.soft).lineLimit(lines).fixedSize(horizontal: lines != nil, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
    private var button: some View { Button(action, action: perform).buttonStyle(HomeSecondaryButtonStyle(tall: true)).fixedSize() }
}

/// Nothing to list: one sentence, sometimes one more, sometimes one button.
struct JournalMessage<Action: View>: View {
    let title: String
    let text: String?
    @ViewBuilder let action: Action

    init(title: String, text: String?, @ViewBuilder action: () -> Action) { self.title = title; self.text = text; self.action = action() }

    var body: some View {
        VStack(spacing: 8) {
            Text(title).homeText(14, .semibold, HomeTheme.ink)
            if let text { Text(text).homeText(13, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
            action.padding(.top, 10)
        }
        .multilineTextAlignment(.center).frame(maxWidth: 460).frame(maxWidth: .infinity)
        .padding(.horizontal, 24).padding(.vertical, 56).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("journal-message")
    }
}
extension JournalMessage where Action == EmptyView {
    init(title: String, text: String?) { self.init(title: title, text: text) { EmptyView() } }
}

/// The shape of a day while it is read. Still, and only if the read is long enough to be seen.
struct JournalSkeleton: View {
    let isNarrow: Bool
    @State private var shown = GoalongTestEnvironment.isXCTest

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar(130, 12).frame(height: 20).padding(.bottom, 18)
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(HomeTheme.track).frame(height: 22).padding(.bottom, 38)
            ForEach(0..<4, id: \.self) { index in
                HomeLine()
                HStack(spacing: 0) {
                    bar(78, 10).frame(width: isNarrow ? 107 : 126, alignment: .leading).padding(.leading, 22)
                    bar([190, 120, 230, 150][index], 10)
                    Spacer(minLength: 0)
                    bar(44, 10)
                }
                .frame(height: 54)
            }
        }
        .opacity(shown ? 1 : 0)
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 8).homeCard(shadow: true)
        .taskWhenShown(id: 0) {
            try? await Task.sleep(nanoseconds: 180_000_000)
            shown = true
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Lecture de la journée").accessibilityIdentifier("journal-loading")
    }
    private func bar(_ width: CGFloat, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(HomeTheme.track).frame(width: width, height: height)
    }
}
#endif
