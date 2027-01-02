#if os(macOS)
import AppKit
import Combine
import LocalHistoryCore
import SwiftUI

/// What Accueil shows. It owns a second analytics model (same reader as Activité, its own period) and turns the
/// controllers of Concentration and Blocages into small values. It writes nothing by itself.
@MainActor final class HomeModel: ObservableObject {
    let analytics: GoalongAnalyticsModel
    @Published private(set) var summary: HomeSummary?
    /// A whole week or month was read and holds nothing: a first day. Today alone proves nothing.
    @Published private(set) var isNew = false
    @Published private(set) var paused = false
    @Published private(set) var readError: String?
    @Published private(set) var today: HomeToday?
    @Published private(set) var tomorrow: HomeTomorrow?
    @Published private(set) var commitments: [HomeCommitment] = []
    @Published private(set) var series: String?
    @Published private(set) var blocks: [HomeBlock] = []
    @Published private(set) var limits: [HomeLimit] = []
    /// A refusal of the engine, or its own error (a plan not saved, a plan not read), as it says it.
    @Published private(set) var refusal: String?
    /// Pause, « Continuer » and « + 15 min » of the running session, and the answer to the last click on them.
    @Published private(set) var controls: FocusSessionControls?
    @Published private(set) var sessionAnswer: FocusSessionAnswer?
    /// « Lancer en un clic »; nil until the sheet asked for them.
    @Published private(set) var ready: [HomeReadySession]?
    /// « Rien n’est enregistré depuis … »; nil when the recording is not paused, or while the journal is read.
    @Published private(set) var pauseText: String?
    /// Summaries being built (the gallery waits for them).
    private(set) static var inFlight = 0

    #if DEBUG
    /// Test gallery only: the controllers and the plan store the page reads.
    struct Gallery {
        var concentration: ConcentrationController?
        var blocking: BlockingController?
        var store: FocusStore?
        var prepared: PreparedSessionStore?
        var workouts: [HomeSummary.Workout]?
    }
    static var gallery: Gallery?
    #endif

    private var concentration: ConcentrationController?
    private(set) var blocking: BlockingController?
    private var subscriptions = Set<AnyCancellable>()
    private var concentrationChange: AnyCancellable?
    private var blockingChange: AnyCancellable?
    /// The answer to the last click here; it goes with the session it was about.
    private var refused: String?
    private var session: UUID?
    private var build = 0
    private var tomorrowRead = 0
    /// The workouts done with the timer of Entraînement: the blue part of the chart.
    private var workouts: [HomeSummary.Workout] = []
    private var prepared = PreparedSessionStore.shared

    init(reader: GoalongAnalyticsReader) {
        analytics = GoalongAnalyticsModel(reader: reader)
        analytics.readsTodayFirst = true
        #if DEBUG
        if let prepared = Self.gallery?.prepared { self.prepared = prepared }
        #endif
        // Read by the menu when the page is on; nothing is read here.
        TrainingStore.shared.$runs.map { $0.filter { $0.activeSeconds >= 60 }.map { HomeSummary.Workout(start: $0.startedAt, seconds: TimeInterval($0.activeSeconds)) } }
            .removeDuplicates().sink { [weak self] in self?.follow(workouts: $0) }.store(in: &subscriptions)
        analytics.$payload.sink { [weak self] in self?.rebuild($0) }.store(in: &subscriptions)
        // After a launch the week takes long to read: today's hours are shown until it is there (R6).
        analytics.$firstDay.sink { [weak self] in if let first = $0, self?.summary == nil { self?.rebuild(first) } }.store(in: &subscriptions)
        analytics.$paused.removeDuplicates().sink { [weak self] in self?.paused = $0 }.store(in: &subscriptions)
        analytics.$error.removeDuplicates().sink { [weak self] in self?.readError = $0 }.store(in: &subscriptions)
        #if DEBUG
        if let gallery = Self.gallery {
            follow(concentration: gallery.concentration); follow(blocking: gallery.blocking)
            return
        }
        #endif
        ConcentrationRuntime.shared.$controller.sink { [weak self] in self?.follow(concentration: $0) }.store(in: &subscriptions)
        BlockingRuntime.shared.$controller.sink { [weak self] in self?.follow(blocking: $0) }.store(in: &subscriptions)
    }

    // MARK: Measures

    private func follow(workouts value: [HomeSummary.Workout]) {
        var value = value
        #if DEBUG
        if let fixed = Self.gallery?.workouts { value = fixed }
        #endif
        guard workouts != value else { return }
        workouts = value
        if analytics.payload != nil { rebuild(analytics.payload) }
    }

    private func rebuild(_ payload: GoalongAnalyticsPayload?) {
        build += 1
        let id = build, now = GoalongToday.now
        guard let payload else {
            // The figures stay while the next period is read, never under another date (midnight, then no new read).
            if summary?.isAbout(now) == false { summary = nil }
            return
        }
        Self.inFlight += 1
        let workouts = workouts
        Task { [weak self] in
            let value = await Task.detached(priority: .userInitiated) { 
                HomeSummary.make(payload.current, previous: payload.comparisonPending ? nil : payload.previous, workouts: workouts, now: now)
            }.value
            Self.inFlight -= 1
            guard let self, id == self.build else { return }
            self.set(\.isNew, value.isEmpty && (value.period != .today || self.isNew))
            self.set(\.summary, value)
        }
    }

    // MARK: Plan, session, blocks

    private func follow(concentration value: ConcentrationController?) {
        concentration = value
        // The change is published before it is made: read just after.
        concentrationChange = value?.objectWillChange.debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshPlan() }
        refreshPlan()
    }
    private func follow(blocking value: BlockingController?) {
        blocking = value
        blockingChange = value?.objectWillChange.debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshBlocks() }
        refreshBlocks()
    }

    /// The minutes left move with the clock.
    func tick() { refreshPlan(); refreshBlocks() }

    private func refreshPlan() {
        let now = GoalongToday.now
        refreshControls()
        guard let controller = concentration else {
            set(\.today, nil); set(\.commitments, []); set(\.series, nil); set(\.tomorrow, nil)
            refused = nil; session = nil; set(\.refusal, nil)
            return
        }
        if session != controller.currentSession?.id { session = controller.currentSession?.id; refused = nil }
        set(\.refusal, refused ?? controller.error.map(FocusUIError.message(raw:)))
        set(\.today, HomeToday.make(plan: controller.plan, session: controller.currentSession, phase: controller.phase,
                                    lockedUntil: controller.lockedPhaseBlockEnd.map { blocking?.wallFrame($0) ?? $0 }, now: now))
        let day = controller.todayCommitment, week = controller.weekCommitment
        set(\.commitments, [day, week].compactMap { $0 }.map { HomeCommitment.make($0, now: now) })
        set(\.series, HomeCommitment.series(today: day, week: week))
    }

    /// The pause ends with the blocks, the rest with the session.
    private func refreshControls() {
        let next = FocusSessionControls.make(concentration, blocking)
        set(\.controls, next)
        if let answer = sessionAnswer, !answer.holds(session: next?.session, now: GoalongToday.now) { sessionAnswer = nil }
        OttoQuestions.current.update(concentration, notes: .current, now: GoalongToday.now)
    }

    private func refreshBlocks() {
        refreshControls()
        guard let controller = blocking else { set(\.blocks, []); set(\.limits, []); return }
        let trusted = controller.now, usage = controller.todayUsage()
        set(\.blocks, HomeBlock.make(controller.activeBlocks, list: controller.list,
                                     paused: { id in
                                         controller.pauseEnd(of: id, at: trusted) != nil
                                             || controller.list(id).map { HomeBlock.graceOpens($0, usage: usage, at: trusted) } == true
                                     },
                                     wallFrame: controller.wallFrame, now: GoalongToday.now))
        set(\.limits, HomeLimit.make(controller.lists, usage: usage))
    }

    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<HomeModel, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    /// Tomorrow's plan is a file: read off the main thread.
    func readTomorrow() async {
        guard concentration != nil, let date = Calendar.current.date(byAdding: .day, value: 1, to: GoalongToday.now) else { return }
        tomorrowRead += 1
        let id = tomorrowRead, key = BlockingController.dayKey(date)
        var store = FocusStore.standard
        #if DEBUG
        if let galleryStore = Self.gallery?.store { store = galleryStore }
        #endif
        let directory = store.directory
        Self.inFlight += 1
        let value = await Task.detached(priority: .utility) {
            HomeTomorrow.make((try? FocusStore(directory: directory).plan(key)) ?? nil)
        }.value
        Self.inFlight -= 1
        if id == tomorrowRead { set(\.tomorrow, value) }
    }

    /// The last sessions are files, one per day: read off the main thread, only when the sheet opens.
    func readReady() async {
        guard concentration != nil else { set(\.ready, []); return }
        let now = GoalongToday.now
        let keys = (0..<HomeReadySession.days).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: now) }.map { FocusCalendar.dayKey($0) }
        var store = FocusStore.standard
        #if DEBUG
        if let galleryStore = Self.gallery?.store { store = galleryStore }
        #endif
        let directory = store.directory
        Self.inFlight += 1
        let recent = await Task.detached(priority: .userInitiated) {
            let store = FocusStore(directory: directory)
            return keys.flatMap { (try? store.sessions($0)) ?? [] }
        }.value
        Self.inFlight -= 1
        let lists = Dictionary((blocking?.lists ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        set(\.ready, HomeReadySession.make(prepared: prepared.document.sessions, recent: recent, lists: lists, now: now))
    }

    func readPause(_ paused: Bool, window: RecordingPauseWindow = RecordingPauseWindow()) async {
        guard paused else { set(\.pauseText, nil); return }
        let directory = AppPaths.eventsDirectory
        Self.inFlight += 1
        // A pause made before its start was kept: the journal says it.
        let since: Date?
        if let start = window.start { since = start } else { since = await Task.detached(priority: .userInitiated) { HomePause.since(in: directory) }.value }
        Self.inFlight -= 1
        if !Task.isCancelled { set(\.pauseText, HomePause.sentence(since: since, until: window.end, now: GoalongToday.now)) }
    }

    // MARK: Actions

    func perform(_ action: HomeToday.Now.Action) {
        guard let controller = concentration else { return }
        switch action {
        case .focus(let id), .begin(let id):
            attempt(invalid: "Ce créneau ne tient plus avant la suite du plan. Ajuste le plan, puis réessaie.") { try controller.startAgendaSlot(id, timed: true) }
        case .finish(let id): attempt { try controller.finishAgendaSlot(id) }
        case .stop:
            guard JevStopGate.confirm(action: "Arrêter la séance", step: JevStopGate.focusStep()) else { return }
            attempt { try controller.stopSession(surveillanceConfirmed: true) }
        }
    }
    /// « Lancer en un clic »: `startSession`, never locked. What stops it is said on the card.
    func launch(_ value: HomeReadySession) {
        guard let controller = concentration else { return }
        if PreparedSessionLauncher.launch(value.session, blocking: blocking, braise: nil, focus: controller, store: prepared) == .started {
            refused = nil
        } else {
            refused = controller.error.map(FocusUIError.message(raw:)) ?? "La séance n’a pas pu commencer. Rien n’a changé."
        }
        tick()
    }
    func finish(_ slot: UUID) { perform(.finish(slot)) }
    func replan() {
        guard let controller = concentration else { return }
        attempt { try controller.reflowDayPlan() }
    }
    /// Where « Demain » puts a note.
    var plan: ConcentrationController? { concentration }
    func pauseSession() { control { FocusSessionControls.takePause($0, $1) } }
    func resumeSession() { control { FocusSessionControls.resume($0, $1) } }
    func extendSession() { control { controller, _ in FocusSessionControls.extend(controller) } }
    private func control(_ action: (ConcentrationController, BlockingController?) -> String?) {
        guard let controller = concentration else { return }
        let session = controller.currentSession?.id
        sessionAnswer = action(controller, blocking).map { FocusSessionAnswer(text: $0, session: session, at: GoalongToday.now) }
        tick()
    }
    func answerYes() { OttoQuestions.current.yes(notes: .current, now: GoalongToday.now) { QuickNotes.current.sheetIsOpen = true }; tick() }
    func answerNo() { OttoQuestions.current.no(notes: .current, now: GoalongToday.now) }
    func undoAnswer() { OttoQuestions.current.undo(notes: .current, now: GoalongToday.now); tick() }
    func openPlan() { concentration?.requestDayPlan() }

    /// `invalid`: what a refused start means here (started late, a slot no longer fits before a fixed one).
    private func attempt(invalid: String? = nil, _ work: () throws -> Void) {
        do { try work(); refused = nil } catch {
            refused = (error as? FocusFailure) == .invalidArgument ? invalid ?? FocusUIError.message(error) : FocusUIError.message(error)
        }
        tick()
    }
}
#endif
