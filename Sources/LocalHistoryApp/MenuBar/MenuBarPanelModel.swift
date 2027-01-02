#if os(macOS)
import Ambiance
import Combine
import SwiftUI
import Foundation
import LocalHistoryCore

/// A projection of the app's existing controllers. It owns no capture or audio runtime.
@MainActor final class MenuBarPanelModel: ObservableObject {
    enum Tracking: Equatable { case active, paused(since: Date?), attention(String) }
    @Published var tracking: Tracking = .attention("Chargement")
    @Published var trackingDetail = "Chargement de l’état de l’enregistrement…"
    /// Title shown above the detail when the tracking needs attention, so the cause is never lost to truncation.
    var attentionTitle: String? { if case .attention(let title) = tracking { return title }; return nil }
    /// A one-tap repair that goes with the attention message or the unavailable-focus message.
    enum PanelFix {
        case permissions, modules, recording, app
        var label: String {
            switch self {
            case .permissions: return "Rétablir l’accès…"
            case .modules: return "Activer dans Réglages"
            case .recording: return "Ouvrir Réglages"
            case .app: return "Ouvrir Goalong"
            }
        }
    }
    @Published var attentionFix: PanelFix?
    @Published var focusUnavailableFix: PanelFix?
    func perform(_ fix: PanelFix) {
        switch fix {
        case .permissions: onOpenSettingsPane(.permissions)
        case .modules: openModulesSettings()
        case .recording: onOpenSettingsPane(.recording)
        case .app: openApp()
        }
    }
    /// Consent is off: the header action opens Réglages instead of pausing.
    @Published var consentOff = false
    /// Global pause is on: the header action opens Réglages, where the pause is lifted.
    @Published var globalPaused = false
    /// Header button label. During the global pause it says it opens Réglages.
    var headerActionLabel: String {
        if globalPaused { return "\(GoalongGlobalPauseText.resume)…" }
        if consentOff { return "Configurer l’enregistrement…" }
        if case .paused = tracking { return "Reprendre l’enregistrement" }
        return "Suspendre l’enregistrement"
    }

    struct DaySegment: Identifiable {
        let id: Int
        let start: Double
        let end: Double
        let kind: Kind
        enum Kind { case work, other, unclassified }
    }
    @Published var workSeconds: TimeInterval = 0
    /// Same rule as the Activity headline: work is unknown (« — »), never zero, until most active time is classified.
    @Published var workKnown = false
    /// The last day read failed. Kept until a read succeeds; separate from the capture text, which refreshes every second.
    @Published var dayUnavailable = false
    @Published var otherSeconds: TimeInterval = 0
    @Published var segments: [DaySegment] = []
    @Published var nowFraction: Double = 0

    enum FocusKind: String, CaseIterable { case pomodoro, free }
    struct FocusRun: Equatable {
        var phaseTitle: String
        var remaining: TimeInterval?
        var elapsed: TimeInterval
        var progress: Double?
        var cycle: Int?
        var cycles: Int?
        var nextBreak: Date?
        var isPaused: Bool
        var intent: String? = nil
        var nextAction: String? = nil
        /// Set while a locked block refuses the stop: the popover says « Verrouillé jusqu'à HH:MM » and offers no stop.
        var lockedUntil: Date? = nil
        var lockedLine: String? {
            lockedUntil.map { "Verrouillé jusqu’à \(GoalongUIFormat.time($0))" }
        }
    }
    struct DayAction: Equatable {
        var itemID: UUID?
        var slotID: UUID?
        var title: String
        var nextAction: String?
        var time: String?
        var active: Bool
        var isRoutine: Bool { itemID == nil && slotID != nil }
    }
    @Published var dayAction: DayAction?
    /// T-057 M1: the next step of today's plan for the « Plan du jour » row. Nil (no plan today) hides the row.
    @Published var dayPlanSummary: DayPlanSummary?
    /// The day's plan is over (evening): the row says « Journée terminée » and « Bilan » leads.
    @Published var dayPlanEvening = false
    @Published var waitingProcessCount = 0
    @Published var reviewProcessCount = 0
    @Published var focusAvailable = false
    @Published var concentrationEnabled = false
    /// The Ambiance sounds are open under the player (the chevron).
    @Published var ambianceExpanded = false
    /// The sounds' views exist (hidden at zero height while closed). Building them costs one long frame (~25 to 50 ms):
    /// it is paid before the opening animation starts, never inside it (see toggleAmbianceExpanded).
    @Published var ambianceSoundsBuilt = false
    @Published var focusUnavailableReason: String?
    @Published var focusKind: FocusKind = .pomodoro
    @Published var focusMinutes = 25
    let focusMinuteChoices = [25, 50, 90]
    @Published var focusRun: FocusRun?
    /// The « C’est fait ? » of a session stopped from this popover: it takes the place of the popover's content until it
    /// is answered or closed (same data as the floating panel). A session ended anywhere else keeps the floating panel.
    struct InlineReview: Equatable {
        let sessionID: UUID
        let intent: String
        let seconds: TimeInterval
        let facts: FocusFacts
        let note: String?
    }
    /// Set by `syncReview` (renders set it directly).
    @Published var review: InlineReview?

    enum AmbianceTab: String, CaseIterable { case focus, relax, texture, ownFile }
    @Published var ambianceEnabled = false
    @Published var ambianceSources: [AmbianceSource] = []
    @Published var ambianceCurrent: AmbianceSource?
    @Published var ambiancePlaying = false
    @Published var ambianceLoading = false
    @Published var ambianceError: String?
    @Published var ambianceVolume: Double = 0.5 {
        didSet {
            let value = ambianceVolume.isFinite ? min(1, max(0, ambianceVolume)) : 0.5
            if value != ambianceVolume { ambianceVolume = value }
            guard !synchronizingVolume, modules.isEnabled(.ambiance),
                  let controller = ambianceModule.controller, controller.volume != value else { return }
            controller.volume = value
        }
    }

    /// One thing that runs now (T-050 B2c, point 13 and S5): a rule of the page « Blocages », the same object, or a block
    /// started outside a rule. The panel never weakens anything itself beyond what the page's switch does.
    struct LiveItem: Identifiable, Equatable {
        /// `now`: a « Libre » rule the page's switch turns off at once. `page`: its stop asks a proof, the page asks it.
        /// `none`: « Verrouillé », nothing stops it before its end (P4: no dead button).
        enum Stop: Equatable { case now, page, none }
        let id: String
        var title: String
        var detail: String
        var lock: BlockLock
        var stop: Stop
        /// D1b: what is left of its pauses, and the list a « Pause » button takes one from (nil = no button now).
        var pauses: String? = nil
        var pauseList: UUID? = nil
        /// Set only when the line covers several lists: « Pause » suspends this one, not the whole line.
        var pauseListName: String? = nil
        var pauseMinutes: Int? = nil
        /// D1b: a session of the page that « + 15 min » prolongs in one click.
        var extendable = false
        /// A running Jev watch (« Surveillance »): shown with its own eye and what Jev does, never as a block.
        var jevWatch: String? = nil
        /// Something is really blocked: a watch or a red screen alone is not.
        var blocks = true
        /// Nil when no hour is sure (« Préparer la démo d’abord »).
        var end: Date? = nil
    }
    @Published var blockingEnabled = false
    @Published var live: [LiveItem] = []
    /// What the session that runs blocks: « Bloque Réseaux sociaux ».
    @Published var sessionBlocks: String?
    /// The rules behind `live`, kept to stop a « Libre » one with the page's own call.
    private var liveRules: [String: BlockRule] = [:]
    /// The « Surveillance » blocks of the rules: a rule that carries one has no single stop (the page hides its switch).
    var surveillanceRanges: @MainActor () -> [JevSurveillanceRange] = {
        let store = JevSurveillanceStore.shared
        return store.error == nil ? store.document.ranges : []
    }

    /// The « Écran rouge » line. Always shown: no module to enable. Changes apply at once.
    @Published private(set) var redScreen = RedScreenState()
    var hasRedScreen: Bool { redScreenControl != nil }
    func setRedScreen(_ on: Bool) { redScreenControl?.setRedScreen(on) }
    func setRedScreenIntensity(_ value: Double) {
        guard value.isFinite else { return }
        redScreenControl?.setRedScreenIntensity(value)
        // A protected range may hold the value (same state, nothing published): redraw so the thumb goes back to it.
        objectWillChange.send()
    }
    func setRedScreenFilterBrightness(_ value: Double) {
        guard value.isFinite else { return }
        redScreenControl?.setRedScreenFilterBrightness(value)
    }
    func openRedScreenSettings() { onOpenSection(.braise) }
    private let redScreenControl: (any RedScreenControlling)?
    private var redScreenWatch: AnyCancellable?

    // MARK: New interface (T-portage C7, MenuBarPanelRooms.swift)

    @Published var room: MenuBarRoom = .main
    /// The ··· menu, drawn in the panel.
    @Published var menuOpen = false
    /// How far the next room comes from (14 pt right, or left on the way back). 0 = no motion.
    var turn: CGFloat = 0
    /// The hours of the slot shown by `dayAction`. Nil: a task without an hour.
    @Published var slotHours: DateInterval?
    @Published var lamps: MenuBarLamps?
    @Published var updateReady: String?
    /// Pause, « Continuer » and « + 15 min » of the running session (T-portage D2), and the answer to the last click.
    @Published var sessionControls: FocusSessionControls?
    @Published var sessionAnswer: FocusSessionAnswer?
    /// Wired by the app. Without them the panel shows no lamp for them and no update line.
    var light: (any MenuBarLightControlling)?
    var readyUpdate: @MainActor () -> String? = { nil }
    var onShowUpdate: @MainActor () -> Void = {}
    /// The windows and the refusals of today: the panel only opens them.
    var onReport: @MainActor () -> Void = {}
    var onQuit: @MainActor () -> Void = {}
    var now: Date { clock() }

    private let state: CaptureState
    private let modules: GoalongModuleStore
    private let concentration: () -> ConcentrationController?
    private let ambianceModule: AmbianceModule
    private let blocking: () -> BlockingController?
    private let health: () -> CaptureHealthState
    private let suppression: () -> SuppressionReason?
    private let secureInputStuck: () -> Bool
    private let localHistoryEnabled: () -> Bool
    private let configUnreadable: () -> Bool
    private let globalPause: () -> GoalongGlobalPause
    private let clock: () -> Date
    let calendar: Calendar
    private let loadDay: ((Date) async throws -> GoalongLocalAnalytics.Day)?
    private let playAmbiance: @MainActor (AmbianceController, AmbianceSource) -> Void
    private let onTogglePause: () -> Void
    private let onPause: (RecordingPauseLength) -> Void
    /// The end of the pause on screen; nil = none, or not paused.
    @Published var pauseEnd: Date?
    /// T-050 B1 correction 2: the stop of the « Surveillance » the Concentration session carries. Tests replace it.
    var confirmSurveillanceStop: @MainActor () -> Bool = { JevStopGate.confirm(action: "Arrêter la séance", step: JevStopGate.focusStep()) }
    private let onOpenSection: (DashboardSection) -> Void
    /// The prepared sessions (T-050 B2) and the red screen they may hold. Renders give their own store.
    var prepared: PreparedSessionStore = .shared
    var braise: @MainActor () -> BraiseController? = { BraiseRuntime.shared.controller }
    private let onOpenSettingsPane: (SettingsPane) -> Void
    private let onOpenDay: () -> Void
    private let onOpenDayPlan: () -> Void
    private let onOpenRecap: () -> Void
    private let onShowClassicMenu: () -> Void
    private var pausedSince: Date?
    private var synchronizingVolume = false
    private var dayTask: Task<Void, Never>?
    private var dayGeneration = UUID()
    private var displayedDay: Date?

    init(state: CaptureState, modules: GoalongModuleStore, concentration: @escaping () -> ConcentrationController?,
         ambianceModule: AmbianceModule, blocking: @escaping () -> BlockingController?,
         health: @escaping () -> CaptureHealthState = { .ready },
         suppression: @escaping () -> SuppressionReason? = { nil },
         secureInputStuck: @escaping () -> Bool = { false },
         localHistoryEnabled: @escaping () -> Bool = { true },
         configUnreadable: @escaping () -> Bool = { false },
         globalPause: @escaping () -> GoalongGlobalPause = { GoalongGlobalPause.load() },
         clock: @escaping () -> Date = Date.init, calendar: Calendar = .autoupdatingCurrent,
         loadDay: ((Date) async throws -> GoalongLocalAnalytics.Day)? = nil,
         playAmbiance: @escaping @MainActor (AmbianceController, AmbianceSource) -> Void = { $0.play($1) },
         onTogglePause: @escaping () -> Void, onPause: ((RecordingPauseLength) -> Void)? = nil, onOpenSection: @escaping (DashboardSection) -> Void,
         onOpenSettingsPane: ((SettingsPane) -> Void)? = nil,
         onOpenDay: @escaping () -> Void, onOpenDayPlan: (() -> Void)? = nil, onOpenRecap: (() -> Void)? = nil, onShowClassicMenu: @escaping () -> Void,
         redScreen: (any RedScreenControlling)? = nil) {
        self.redScreenControl = redScreen
        self.state = state; self.modules = modules; self.concentration = concentration
        self.ambianceModule = ambianceModule; self.blocking = blocking
        self.health = health; self.suppression = suppression; self.secureInputStuck = secureInputStuck; self.localHistoryEnabled = localHistoryEnabled
        self.configUnreadable = configUnreadable
        self.globalPause = globalPause; self.clock = clock; self.calendar = calendar; self.loadDay = loadDay
        self.playAmbiance = playAmbiance
        self.onTogglePause = onTogglePause; self.onPause = onPause ?? { _ in onTogglePause() }; self.onOpenSection = onOpenSection
        self.onOpenSettingsPane = onOpenSettingsPane ?? { _ in onOpenSection(.settings) }
        self.onOpenDay = onOpenDay; self.onOpenDayPlan = onOpenDayPlan ?? { onOpenSection(.concentration) }
        self.onOpenRecap = onOpenRecap ?? { onOpenSection(.chatGPTRecap) }
        self.onShowClassicMenu = onShowClassicMenu
        if let redScreen {
            self.redScreen = redScreen.redScreen
            redScreenWatch = redScreen.redScreenChanges.sink { [weak self] in self?.redScreen = $0 }
        }
    }

    /// Opens or closes the sounds. Opening first builds them hidden, with no animation; the reveal starts on the
    /// next turn of the main loop, once that long first frame is drawn. Otherwise the window and the rows start
    /// their 240 ms curve during it and show it already 40 % done: the first jerk of the opening.
    /// Builds the closed sounds before the click (the pointer is over the Ambiance row): the build and the first
    /// layout of the grid stalled the main thread for 40 ms or more at the start of the opening, so the window
    /// jumped and the content was cut. Built ahead, the opening starts at once, like the closing.
    func prepareAmbianceSounds() {
        guard ambianceEnabled, !ambianceSoundsBuilt else { return }
        var transaction = Transaction(); transaction.disablesAnimations = true
        withTransaction(transaction) { ambianceSoundsBuilt = true }
    }

    func toggleAmbianceExpanded(animated: Bool) {
        guard animated else {
            ambianceSoundsBuilt = true
            ambianceExpanded.toggle()
            return
        }
        guard !ambianceExpanded, !ambianceSoundsBuilt else {
            withAnimation(LHTheme.settle) { ambianceExpanded.toggle() }
            return
        }
        var transaction = Transaction(); transaction.disablesAnimations = true
        withTransaction(transaction) { ambianceSoundsBuilt = true }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.ambianceSoundsBuilt, !self.ambianceExpanded else { return }
            withAnimation(LHTheme.settle) { self.ambianceExpanded = true }
        }
    }

    /// Called on opening, then once a second only while the popover is visible.
    func refresh() {
        refreshRuntimeState()
        let now = clock(), day = calendar.startOfDay(for: now)
        nowFraction = fraction(now)
        if displayedDay != day {
            stopRefreshing(); displayedDay = day
            workSeconds = 0; workKnown = false; otherSeconds = 0; segments = []; dayUnavailable = false
        }
        guard dayTask == nil, let loadDay else { return }
        let generation = dayGeneration
        dayTask = Task { [weak self] in
            do {
                let value = try await loadDay(now)
                guard let self, !Task.isCancelled, self.dayGeneration == generation else { return }
                defer { self.dayTask = nil }
                guard self.calendar.isDate(value.date, inSameDayAs: self.clock()) else { return }
                self.applyDay(value)
            } catch {
                guard let self, !Task.isCancelled, self.dayGeneration == generation else { return }
                self.dayTask = nil
                self.workSeconds = 0; self.workKnown = false; self.otherSeconds = 0; self.segments = []
                self.dayUnavailable = true
            }
        }
    }

    func stopRefreshing() {
        dayTask?.cancel(); dayTask = nil; dayGeneration = UUID()
        // Closed sounds are not kept built between two openings of the panel (the once-a-second refresh would redo them).
        if !ambianceExpanded { ambianceSoundsBuilt = false }
    }

    func refreshRuntimeState() {
        refreshTracking()
        refreshFocus()
        refreshAmbiance()
        refreshBlocking()
        guard GoalongNewInterface.current else { return }
        if room == .light { refreshLight() }
        let update = readyUpdate()
        if updateReady != update { updateReady = update }
    }

    private func refreshTracking() {
        let pause = globalPause()
        consentOff = !pause.blocksActivity && !localHistoryEnabled()
        globalPaused = pause.blocksActivity
        let end = pause.blocksActivity ? pause.endsAt : state.isManuallyPaused ? state.manualPause.end : nil
        if pauseEnd != end { pauseEnd = end }
        attentionFix = nil
        // Same order as the classic menu: global pause, then consent (consent off also sets the manual pause), then manual pause.
        if pause.blocksActivity {
            if case .paused = tracking {} else { pausedSince = nil }
            tracking = .paused(since: pause.changedAt); trackingDetail = "Sources et envois suspendus"
        } else if configUnreadable() {
            pausedSince = nil
            tracking = .attention("Réglages illisibles")
            trackingDetail = ConfigManager.failClosedNotice
        } else if !localHistoryEnabled() {
            pausedSince = nil
            tracking = .attention("Enregistrement désactivé")
            trackingDetail = "Activez l’enregistrement dans Réglages"
        } else if state.isManuallyPaused {
            if case .paused = tracking {} else { pausedSince = nil }
            tracking = .paused(since: pausedSince ?? state.manualPause.start); trackingDetail = "Enregistrement local suspendu"
        } else if [.storageUnavailable, .permissionRequired, .permissionAppearsEnabledButStaleForBuild,
                   .accessibilityContextUnavailable, .inputTapUnavailable, .awaitingInputEvidence].contains(health()) {
            let health = health()
            tracking = .attention(health.frenchTitle); trackingDetail = health.frenchDetail
            if Self.lacksAccess(health) { attentionFix = .permissions }
        } else if !state.isCapturing || suppression() == .sessionUnavailable {
            tracking = .attention("Session Mac inactive"); trackingDetail = "Le Mac est verrouillé, en veille ou indisponible"
        } else if secureInputStuck() {
            tracking = .attention(SecureInputNotice.title); trackingDetail = SecureInputNotice.detail
        } else if suppression() == .accessibilityUnavailable {
            tracking = .attention("Navigateur non accessible")
            trackingDetail = "Cette fenêtre ne peut pas être lue en toute sécurité"
        } else {
            pausedSince = nil; tracking = .active; trackingDetail = "Enregistrement local actif"
        }
    }

    /// Suspends for this long, or gives this length to the pause already on.
    func pause(_ length: RecordingPauseLength) {
        onPause(length)
        refreshRuntimeState()
    }

    func togglePause() {
        let wasPaused = state.isManuallyPaused
        onTogglePause()
        if !wasPaused, state.isManuallyPaused { pausedSince = clock(); tracking = .paused(since: pausedSince) }
        refreshRuntimeState()
    }

    func applyDay(_ day: GoalongLocalAnalytics.Day) {
        dayUnavailable = false
        workSeconds = day.seconds(.work); otherSeconds = day.seconds(.other)
        let active = day.activeSeconds
        workKnown = workSeconds > 0 || (active > 0 && (workSeconds + otherSeconds) / active >= 0.5)
        segments = day.segments.enumerated().compactMap { index, segment in
            let kind: DaySegment.Kind
            switch segment.kind {
            case .work: kind = .work
            case .other: kind = .other
            case .unclassified: kind = .unclassified
            case .idle, .concealed, .unobserved: return nil
            }
            let start = segment.start <= day.date ? 0 : fraction(segment.start)
            let end = segment.end >= day.end ? 1 : fraction(segment.end)
            guard end > start else { return nil }
            return DaySegment(id: index, start: start, end: end, kind: kind)
        }
    }

    /// Wall-clock coordinates match the view's 0/6/12/18/24 h labels, including DST days.
    private func fraction(_ date: Date) -> Double {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hours = (parts.hour ?? 0) * 3600
        let minutes = (parts.minute ?? 0) * 60
        let seconds = Double(hours + minutes + (parts.second ?? 0))
        return min(1, max(0, seconds / 86400))
    }

    /// Accueil says it too, under its grey « Se concentrer ».
    static let resumeToFocus = "Reprenez le suivi pour lancer une séance."
    /// The recording was never turned on, or was turned off. Accueil says it too.
    static let recordToFocus = "Activez l’enregistrement dans Réglages."
    static let accessToFocus = "Accès à rétablir avant de commencer."
    /// An access of macOS is missing: the recording cannot observe a session.
    static func lacksAccess(_ health: CaptureHealthState?) -> Bool {
        switch health {
        case .permissionRequired, .permissionAppearsEnabledButStaleForBuild, .accessibilityContextUnavailable, .inputTapUnavailable: return true
        default: return false
        }
    }
    private func refreshFocus() {
        let enabled = modules.isEnabled(.concentration)
        concentrationEnabled = enabled
        let observing = state.isCapturing && localHistoryEnabled() && !globalPause().blocksActivity
        let controller = enabled ? concentration() : nil
        focusAvailable = enabled && observing && controller != nil
        focusUnavailableReason = !enabled ? "Activez Concentration dans Réglages."
            : !localHistoryEnabled() ? Self.recordToFocus
            : !observing ? Self.resumeToFocus
            : controller == nil ? "Concentration indisponible. Ouvrez l’app." : nil
        focusUnavailableFix = !enabled ? .modules : !localHistoryEnabled() ? .recording
            : (observing && controller == nil) ? .app : nil
        guard let controller else {
            focusRun = nil; dayAction = nil; dayPlanSummary = nil; dayPlanEvening = false; waitingProcessCount = 0; reviewProcessCount = 0
            slotHours = nil; refreshSessionControls(nil)
            syncReview(nil); return
        }
        controller.refresh()
        refreshDayAction(controller)
        syncReview(controller)
        refreshSessionControls(controller)
        guard let session = controller.currentSession, let phase = controller.phase, phase.kind != .ended else {
            focusRun = nil; return
        }
        let now = clock(), elapsed = max(0, now.timeIntervalSince(session.startedAt) - session.pausedSeconds(until: now))
        // A pause that stops the timer counts in neither.
        let duration = phase.endsAt.map { $0.timeIntervalSince(phase.startedAt) - (phase.isWork ? session.pausedSeconds(cycle: phase.cycle) : 0) }
        let progress = duration.flatMap { $0 > 0 ? min(1, session.elapsed(phase, at: now) / $0) : nil }
        let title: String
        switch phase.kind {
        case .work: title = session.mode.kind == .pomodoro ? "Concentration" : "Séance libre"
        case .shortBreak: title = "Repos court"
        case .longBreak: title = "Repos long"
        case .ended: title = "Terminée"
        }
        focusRun = FocusRun(phaseTitle: title, remaining: session.remaining(phase, at: now),
            elapsed: elapsed, progress: progress, cycle: session.mode.kind == .pomodoro ? phase.cycle : nil,
            cycles: session.mode.cycles, nextBreak: session.mode.kind == .pomodoro && phase.isWork ? phase.endsAt : nil,
            isPaused: session.frozenUntil(phase, at: now) != nil, intent: session.intent,
            nextAction: controller.plan.items.first(where: { $0.id == session.planItemId })?.nextAction,
            lockedUntil: controller.lockedPhaseBlockEnd)
    }

    private func refreshDayAction(_ controller: ConcentrationController) {
        let plan = controller.plan
        waitingProcessCount = FocusDayPlanner.waitingProcesses(plan: plan).count
        reviewProcessCount = (plan.processes ?? []).filter { $0.status == .readyForReview }.count
        dayPlanSummary = DayPlanDigest.summary(plan: plan, now: clock())
        dayPlanEvening = DayPlanDigest.recapIsMain(plan: plan, now: clock(), calendar: calendar)
        var hours: DateInterval?
        defer { if slotHours != hours { slotHours = hours } }
        if let id = controller.currentSession?.planItemId, let item = plan.items.first(where: { $0.id == id }) {
            dayAction = DayAction(itemID: item.id, slotID: nil, title: item.title, nextAction: item.nextAction,
                                  time: nil, active: true)
        } else if let slot = FocusDayPlanner.currentSlot(plan: plan, at: clock()) ?? FocusDayPlanner.nextSlot(plan: plan, at: clock()) {
            let item = FocusDayPlanner.task(for: slot, in: plan)
            dayAction = DayAction(itemID: item?.id, slotID: slot.id, title: slot.title, nextAction: item?.nextAction,
                                  time: FocusDayUI.time(slot.startMinute), active: slot.state == .active)
            if let zone = plan.agenda?.timeZoneID, let start = FocusDayPlanner.date(day: plan.day, minute: slot.startMinute, timeZoneID: zone),
               let end = FocusDayPlanner.date(day: plan.day, minute: slot.endMinute, timeZoneID: zone), end >= start {
                hours = DateInterval(start: start, end: end)
            }
        } else if let item = plan.items.first(where: { $0.status == .open }) {
            dayAction = DayAction(itemID: item.id, slotID: nil, title: item.title, nextAction: item.nextAction,
                                  time: nil, active: false)
        } else { dayAction = nil }
    }

    /// The same view as Activity's « Plan du jour » button.
    func openDayPlan() { onOpenDayPlan() }
    /// « Bilan »: the same place as Activity's recap button.
    func openRecap() { onOpenRecap() }

    /// « Réessayer » under « Journée indisponible »: reads the day again; the message stays until a read succeeds.
    func retryDay() { refresh() }

    func startFocus() {
        refreshRuntimeState()
        guard modules.isEnabled(.concentration) else { openModulesSettings(); return }
        guard let controller = concentration(), controller.currentSession == nil else { return }
        if let action = dayAction, action.isRoutine, let slotID = action.slotID {
            do {
                if action.active { try controller.finishAgendaSlot(slotID) }
                else { try controller.startAgendaSlot(slotID) }
            } catch { controller.error = String(describing: error); onOpenSection(.concentration) }
            refreshFocus()
            return
        }
        guard focusAvailable else { return }
        var mode = FocusMode()
        switch focusKind {
        case .pomodoro:
            guard focusMinuteChoices.contains(focusMinutes) else { return }
            mode.kind = .pomodoro; mode.workMinutes = focusMinutes; mode.cycles = 4
        case .free: mode.kind = .free; mode.minutes = nil
        }
        do {
            if let id = dayAction?.itemID { try controller.startPlannedItem(id, mode: mode) }
            else { try controller.startSession(intent: "Concentration", mode: mode, ambiance: SoundsWithSessions.isOn) }
        }
        catch { controller.error = String(describing: error); onOpenSection(.concentration) }
        refreshFocus()
    }

    /// One click (P2): the session starts at once, or the page opens its window when its stop asks a confirmation.
    func launchPrepared(_ session: PreparedSession) {
        refreshRuntimeState()
        let focus = modules.isEnabled(.concentration) ? concentration() : nil
        switch PreparedSessionLauncher.launch(session, blocking: blocking(), braise: braise(), focus: focus, store: prepared) {
        case .started: refresh()
        case .needsEditor:
            prepared.request = session
            onOpenSection(.concentration)
        }
    }

    func pauseOrResumeFocus() {
        // FocusSession only persists start/skip/stop. Never fake a paused timer or release its blocks.
        onOpenSection(.concentration)
    }

    func stopFocus() {
        guard modules.isEnabled(.concentration), let controller = concentration() else { return }
        // T-050 B1 correction 2: a session that carries a protected « Surveillance » asks its stop.
        guard confirmSurveillanceStop() else { return }
        // Claimed before the stop: the controller announces the question during it, and no floating panel must open.
        controller.inlineReviewSessionID = controller.currentSession?.id
        do { try controller.stopSession(surveillanceConfirmed: true) }
        catch {
            if controller.panel?.kind != .sessionReview { controller.inlineReviewSessionID = nil }
            controller.error = String(describing: error); onOpenSection(.concentration)
        }
        refreshFocus(); refreshBlocking()
    }

    /// « Fait »: the session is over and what it was for is done, with its slot. Said by the click: nothing more to ask.
    func finishFocus() {
        guard modules.isEnabled(.concentration), let controller = concentration(), let session = controller.currentSession else { return }
        guard confirmSurveillanceStop() else { return }
        // Claimed before the stop, like `stopFocus`: no floating question between the stop and its answer.
        controller.inlineReviewSessionID = session.id
        do {
            try controller.stopSession(outcome: .done, surveillanceConfirmed: true)
            if let item = session.planItemId {
                if let slot = controller.plan.agenda?.slots.first(where: { $0.itemID == item && !$0.state.isFinished }) {
                    try controller.finishAgendaSlot(slot.id)
                } else if controller.openPlanItemID(item) != nil {
                    try controller.setItemStatus(item, day: controller.plan.day, status: .done)
                }
            }
        } catch { controller.error = String(describing: error); onOpenSection(.concentration) }
        if controller.panel?.kind == .sessionReview { controller.dismissPanel() }
        controller.inlineReviewSessionID = nil
        refreshFocus(); refreshBlocking()
    }
    func openTraining() { onOpenSection(.training) }

    // MARK: The session's pause and « + 15 min » (T-portage D2), the question of Otto

    private func refreshSessionControls(_ controller: ConcentrationController?) {
        guard GoalongNewInterface.current else { return }
        let next = FocusSessionControls.make(controller, blocking())
        if sessionControls != next { sessionControls = next }
        if let answer = sessionAnswer, !answer.holds(session: next?.session, now: clock()) { sessionAnswer = nil }
        OttoQuestions.current.update(controller, notes: .current, now: clock())
    }
    func pauseSession() { control { FocusSessionControls.takePause($0, $1) } }
    func resumeSession() { control { FocusSessionControls.resume($0, $1) } }
    func extendFocus() { control { controller, _ in FocusSessionControls.extend(controller) } }
    private func control(_ action: (ConcentrationController, BlockingController?) -> String?) {
        guard modules.isEnabled(.concentration), let controller = concentration() else { return }
        let session = controller.currentSession?.id
        sessionAnswer = action(controller, blocking()).map { FocusSessionAnswer(text: $0, session: session, at: clock()) }
        refreshFocus(); refreshBlocking()
    }
    func answerYes() {
        OttoQuestions.current.yes(notes: .current, now: clock()) { openNotes() }
        refreshFocus()
    }
    func refreshAfterAnswer() { refreshFocus() }
    /// « Pour ce soir » opens over Accueil.
    func openNotes() { QuickNotes.current.sheetIsOpen = true; onOpenSection(.home) }

    /// Follows the controller: the question shows while it is pending for the claimed session, and goes once it is
    /// answered, closed or replaced (also from the CLI or another panel).
    private func syncReview(_ controller: ConcentrationController?) {
        guard let controller, let panel = controller.panel, panel.kind == .sessionReview, let id = panel.sessionID,
              id == controller.inlineReviewSessionID else {
            if review != nil { review = nil }
            return
        }
        guard review?.sessionID != id else { return }
        // The finished session may sit in yesterday's file after midnight: keep the value `finish` saw.
        let session = controller.reviewedSession.flatMap { $0.id == id ? $0 : nil } ?? controller.sessions.first { $0.id == id }
        review = InlineReview(sessionID: id, intent: session?.intent ?? "",
                              seconds: session.map { FocusPanelMath.workSeconds($0) } ?? 0,
                              facts: controller.sessionFacts, note: session?.note)
    }

    /// « Pas fait », « En partie », « Fait »: the floating panel's own call. A refused write keeps the question and
    /// opens the Concentration page, where the error shows.
    func answerReview(_ outcome: FocusSession.Outcome?, note: String?) {
        guard let review, let controller = concentration() else { self.review = nil; return }
        do { try controller.recordOutcome(sessionID: review.sessionID, outcome: outcome, note: note) }
        catch { controller.error = FocusUIError.message(error); onOpenSection(.concentration) }
        syncReview(controller)
    }

    /// « Fermer sans répondre »: as the floating panel's cross.
    func closeReview() {
        guard let review, let controller = concentration() else { self.review = nil; return }
        if controller.panel?.sessionID == review.sessionID { controller.dismissPanel() }
        syncReview(controller)
    }

    private func refreshAmbiance() {
        ambianceEnabled = modules.isEnabled(.ambiance) && ambianceModule.settings.isEnabled
        guard ambianceEnabled, let controller = ambianceModule.controller else {
            ambianceSources = []; ambianceCurrent = nil
            ambiancePlaying = false; ambianceLoading = false; ambianceError = nil
            return
        }
        ambianceSources = controller.sources
        // The controller omits uninstalled textures; the panel's contract includes unavailable sources.
        for (id, title) in [("rain", "Pluie douce"), ("ocean", "Marée"), ("brown", "Velours brun"),
                            ("pink", "Air rose"), ("aube", "Aube")] where !ambianceSources.contains(where: { $0.id == id && $0.kind == .texture }) {
            ambianceSources.append(AmbianceSource(id: id, title: title, kind: .texture, isAvailable: false))
        }
        ambiancePlaying = false; ambianceLoading = false; ambianceError = nil
        ambianceCurrent = ambianceSources.first { $0.id == ambianceModule.settings.lastSource }
        switch controller.state {
        case .playing(let source): ambianceCurrent = source; ambiancePlaying = true
        case .loading: ambianceLoading = true
        case .error(let message): ambianceError = message
        case .idle: break
        }
        synchronizingVolume = true; ambianceVolume = controller.volume; synchronizingVolume = false
    }

    func togglePlay() {
        refreshAmbiance()
        guard ambianceEnabled, let controller = ambianceModule.controller else { enableAmbiance(); return }
        if ambiancePlaying || ambianceLoading { controller.stop() }
        else if let source = ambianceCurrent ?? ambianceSources.first(where: { $0.isAvailable }) { playAmbiance(controller, source) }
        else { onOpenSection(.ambiance) }
        refreshAmbiance()
    }

    func playNext() {
        refreshAmbiance()
        guard ambianceEnabled else { enableAmbiance(); return }
        if let source = Self.nextSource(in: ambianceSources, after: ambianceCurrent) { play(source) }
    }

    static func nextSource(in sources: [AmbianceSource], after current: AmbianceSource?) -> AmbianceSource? {
        let kind = current?.kind ?? .focus
        let choices = sources.filter { $0.kind == kind && $0.isAvailable }
        guard !choices.isEmpty else { return nil }
        guard let index = choices.firstIndex(where: { $0.id == current?.id }) else { return choices[0] }
        return choices[(index + 1) % choices.count]
    }

    func play(_ source: AmbianceSource) {
        guard modules.isEnabled(.ambiance), let controller = ambianceModule.controller else { enableAmbiance(); return }
        playAmbiance(controller, source); refreshAmbiance()
    }

    /// Modules are switched on by the member in Réglages › Modules: enabling one can start a runtime or ask for a permission.
    func openModulesSettings() { onOpenSettingsPane(.modules) }

    func enableAmbiance() {
        if modules.isEnabled(.ambiance) { onOpenSection(.ambiance) } else { openModulesSettings() }
    }

    private func refreshBlocking() {
        blockingEnabled = modules.isEnabled(.blocking)
        let controller = blockingEnabled ? blocking() : nil
        controller?.refresh(enforceLast: false)
        let screen = braise(), now = clock()
        sessionBlocks = nil
        guard controller != nil || screen != nil else { live = []; liveRules = [:]; return }
        let rules = BlockRules.current(blocking: controller, braise: screen, jev: surveillanceRanges(), now: now, calendar: calendar)
            .filter { if case .running = $0.state { return true }; return false }
        liveRules = Dictionary(rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        live = rules.map { rule in
            let stop: LiveItem.Stop
            switch BlockRuleSwitch.of(rule, canVerifyPassword: controller != nil) {
            case .on(stop: .free): stop = .now
            default: stop = rule.lock == .locked ? .none : .page
            }
            var item = LiveItem(id: rule.id, title: rule.summary, detail: rule.stateText(now: now), lock: rule.lock, stop: stop,
                                pauses: rule.pauseBudget(blocking: controller), blocks: !rule.lists.isEmpty)
            if case .running(let end) = rule.state { item.end = end }
            if let part = rule.jev {
                item.jevWatch = Self.jevWatchText(part.settings)
                if rule.lists.isEmpty && rule.red == nil { item.title = "Jev surveille" }
            }
            if let controller {
                let ranges = Set(rule.lists.flatMap(\.rangeIDs))
                let blocks = controller.activeBlocks.filter { if case .program(let id) = $0.origin { return ranges.contains(id) }; return false }
                Self.offerPause(&item, blocks: blocks, controller: controller)
            }
            return item
        }
        // Blocks started outside a rule (a prepared session, a commitment…). A session's own blocks show with the session.
        guard let controller else { return }
        let names = Dictionary(controller.lists.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var inSession: [String] = []
        for block in controller.activeBlocks where block.end > now {
            switch block.origin {
            case .program: continue
            case .focus: inSession += block.listIDs.compactMap { names[$0] }.filter { !inSession.contains($0) }; continue
            case .manual, .commitment, .trigger, .routine, .until: break
            }
            let what = BlockRule.joined(block.listIDs.compactMap { names[$0] })
            var item = LiveItem(id: block.id.uuidString, title: what.isEmpty ? "Blocage" : "Bloque \(what)",
                                detail: "En cours jusqu’à \(BlockingFormat.endTime(block.end))", lock: block.lock,
                                stop: block.lock == .locked ? .none : .page, extendable: controller.canExtend(block.id), end: controller.wallFrame(block.end))
            if case .routine(let id) = block.origin {
                item.detail = Self.routineDetail(controller.routineTitle(id), end: controller.wallFrame(block.end))
            }
            if case .until(let id) = block.origin {
                let limited = controller.untilRule(id)?.limitMinute != nil
                item.detail = Self.untilDetail(controller.untilTitle(id), limit: limited ? controller.wallFrame(block.end) : nil)
                if !limited { item.end = nil }
            }
            item.pauses = block.listIDs.lazy.compactMap { controller.pauseBudget(listID: $0) }.first
            Self.offerPause(&item, blocks: [block], controller: controller)
            live.append(item)
        }
        if !inSession.isEmpty { sessionBlocks = "Bloque \(BlockRule.joined(inSession))" }
    }

    /// Without a limit hour nothing opens by itself: no hour is said.
    static func untilDetail(_ title: String, limit: Date?) -> String { limit.map { routineDetail(title, end: $0) } ?? "\(title) d’abord" }
    static func routineDetail(_ title: String, end: Date) -> String { "\(title) d’abord · au plus tard à \(BlockingFormat.endTime(end))" }

    /// What a running Jev watch does, in the member's words: « Rappel après 2 min hors travail, écran rouge après 5 min ».
    static func jevWatchText(_ settings: JevInterventionSettings) -> String {
        let reminder = settings.stages.first.map { "Rappel après \($0.afterMinutes) min hors travail" } ?? "Rappels hors travail"
        guard settings.effectsEnabled, let last = settings.stages.last else { return reminder }
        return "\(reminder), écran rouge après \(last.afterMinutes) min"
    }

    /// The first list of `blocks` with a pause to take now, as on the page (budget left, no pause running).
    private static func offerPause(_ item: inout LiveItem, blocks: [BlockingActiveBlock], controller: BlockingController) {
        for block in blocks {
            for id in block.listIDs where (block.breaksLeft[id] ?? 0) > 0 && block.breakEnds[id] == nil && block.pauses[id] != nil {
                guard let minutes = controller.pauseMinutes(listID: id), minutes > 0 else { continue }
                item.pauseList = id; item.pauseMinutes = minutes
                if Set(blocks.flatMap(\.listIDs)).count > 1 { item.pauseListName = controller.lists.first { $0.id == id }?.name }
                return
            }
        }
    }

    /// « Pause » of a line: the page's own call (a pause behind a text or a password opens its sheet in Goalong).
    func takeLivePause(_ id: String) {
        refreshBlocking()
        guard let list = live.first(where: { $0.id == id })?.pauseList, let controller = blocking() else { return }
        controller.breakFromVeil(listID: list)
        refreshBlocking()
    }

    /// « + 15 min » of a session line: stricter, at once (P3).
    func extendLive(_ id: String) {
        refreshBlocking()
        guard let item = live.first(where: { $0.id == id }), item.extendable, let uuid = UUID(uuidString: id),
              let controller = blocking() else { return }
        controller.extendSession(uuid)
        refreshBlocking()
    }

    /// « Arrêter » of a line of « En ce moment ». A « Libre » rule stops with the page switch's own call, which checks the
    /// rule's stop again and refuses without its proof. Anything else opens « Blocages », where its stop is asked.
    func stopLive(_ id: String) {
        refreshBlocking()
        guard let item = live.first(where: { $0.id == id }), item.stop != .none else { return }
        guard item.stop == .now, let rule = liveRules[id] else { onOpenSection(.blocking); return }
        let controller = blocking()
        if let refusal = BlockRuleSwitchAction.turnOff(rule, proof: .none, blocking: controller, braise: braise()) {
            controller?.error = refusal
            onOpenSection(.blocking)
        }
        refreshBlocking()
    }

    func openDay() { onOpenDay() }
    func openApp() { onOpenSection(GoalongNewInterface.startSection(on: GoalongNewInterface.current)) }
    func openSounds() { onOpenSection(.ambiance) }
    func openHabits() { onOpenSection(.habits) }
    func openSettings() { onOpenSection(.settings) }
    func showClassicMenu() { onShowClassicMenu() }
}
#endif
