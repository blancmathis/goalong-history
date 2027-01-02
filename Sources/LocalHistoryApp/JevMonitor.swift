#if os(macOS)
import AppKit
import Combine
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI
import AppleScreenTime

struct JevRecentCheck: Identifiable {
    let id = UUID()
    let start: Date
    let end: Date
    let verdict: JevVerdict
    let inputTokens: Int
}

@MainActor final class JevMonitor: ObservableObject {
    static let shared = JevMonitor()
    static let excerptKey = "goalong.jev.visibleExcerpt.v1"
    @Published private(set) var status = "Jev désactivé"
    @Published private(set) var hasKey = false
    @Published private(set) var timedBreak: JevTimedBreak?
    @Published private(set) var remainingSeconds = 0
    @Published private(set) var procrastinationSeconds = 0
    @Published private(set) var lastInputTokens: Int?
    @Published private(set) var lastRequestBytes = 0
    @Published private(set) var lastPayload = ""
    @Published private(set) var planActionNotice: String?
    @Published private(set) var recentChecks: [JevRecentCheck] = []
    @Published private(set) var error: String?
    /// The settings of the strongest rule or session that carries « Surveillance » now (T-050 B1 point 3).
    @Published private(set) var activeSettings: JevInterventionSettings?
    private let scopePreferences: JevMonitoringPreferences
    private let surveillance: JevSurveillanceStore
    private let consents: GoalongCapabilityConsentStore
    private let sessionProvider: () -> UUID?
    private let planActionProvider: () -> String?
    private let blocksProvider: () -> Set<UUID>
    private let legacySettings: () -> JevInterventionSettings
    private var apiKey = ""
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var request: Task<Void, Never>?
    private var epoch = UUID()
    private var streak = JevStreak()
    private var boundary = Date()
    private var previousUptime = ProcessInfo.processInfo.systemUptime
    private var previousWall = Date()
    private var circuitOpen = false
    /// Why monitoring stopped calling the service; shown instead of a generic message.
    private var circuitReason: JevError?
    private var consecutiveFailures = 0
    @Published private(set) var breakStorageInvalid = false
    /// The api-key file exists but could not be read; monitoring stays closed until it is saved again.
    @Published private(set) var keyStorageInvalid = false
    /// True only while `error` holds a transient transport failure that the next success may clear.
    private var errorIsTransient = false
    private let localRoot: URL
    private var sessionAvailable = true
    private var retryAfter = Date.distantPast { didSet { nextRetryAt = retryAfter > Date() ? retryAfter : nil } }
    /// When the next automatic try happens after a failed send, for the page to show. Nil when no retry is waiting.
    @Published private(set) var nextRetryAt: Date?
    private var settingsSignature = ""
    private var started = false
    private let inbox: JevIngress

    var enabled: Bool { consents.isEnabled(.jevMonitoring) }
    var includeText: Bool {
        GoalongDefaults.standard.bool(forKey: Self.excerptKey)
            && GoalongDefaults.standard.bool(forKey: ActivityAnalysisPreferences.richContextEnabledKey)
    }
    /// One name for an unreadable break.json, in the monitor error and in the pause controls.
    static let unreadableBreakNotice = "Minuterie illisible : Jev suspendu, historique inchangé."
    /// `scopePreferences` and `legacySettings` are read once, by the migration (point 4).
    init(scopePreferences: JevMonitoringPreferences? = nil, surveillance: JevSurveillanceStore? = nil,
         consents: GoalongCapabilityConsentStore? = nil,
         sessionProvider: (() -> UUID?)? = nil, blocksProvider: (() -> Set<UUID>)? = nil,
         legacySettings: (() -> JevInterventionSettings)? = nil, inbox: JevIngress? = nil, loadLocalSettings: Bool = true,
         localRoot: URL? = nil, planActionProvider: (() -> String?)? = nil) {
        self.scopePreferences = scopePreferences ?? .shared
        self.surveillance = surveillance ?? .shared
        self.consents = consents ?? .shared
        self.sessionProvider = sessionProvider ?? { ConcentrationRuntime.shared.controller?.jevSessionID }
        self.planActionProvider = planActionProvider ?? { ConcentrationRuntime.shared.controller?.currentJevPlanAction }
        self.blocksProvider = blocksProvider ?? {
            Self.runningBlockIDs(BlockingRuntime.shared.controller?.activeBlocks ?? [], now: Date()) // wall: the controller's block dates
        }
        self.legacySettings = legacySettings ?? { JevInterventionPreferences.shared.settings }
        self.inbox = inbox ?? .shared
        self.localRoot = localRoot ?? AppPaths.applicationSupportDirectory
        guard loadLocalSettings else { return }
        loadLocalFiles()
    }
    /// Reads the key and the break separately, so one unreadable file never hides the other.
    /// Each read resets its own state first; a failed read keeps monitoring closed.
    private func loadLocalFiles() {
        var messages: [String] = []
        apiKey = ""; hasKey = false; keyStorageInvalid = false
        do {
            if let data = try JevLocalFiles.read("api-key", root: localRoot), let key = String(data: data, encoding: .utf8) {
                apiKey = key; hasKey = Self.validKey(key)
            }
        } catch {
            SupportDiagnostics.shared.failure(error, component: .monitoring)
            keyStorageInvalid = true
            messages.append(tu("Clé d’accès Jev illisible : Jev suspendu. Enregistrez-la à nouveau dans Gérer la connexion."))
        }
        do {
            if let data = try JevLocalFiles.read("break.json", root: localRoot) {
                let value = try JSONDecoder().decode(JevTimedBreak.self, from: data)
                guard value.isValid else { throw JevError.invalidResponse }
                timedBreak = value; remainingSeconds = Self.remaining(value, at: Date())
            }
            // No file: keep a break that is running in memory (its save may have failed);
            // the countdown still ends it through endBreak().
            breakStorageInvalid = false
        } catch {
            SupportDiagnostics.shared.failure(error, component: .monitoring)
            breakStorageInvalid = true
            messages.append(Self.unreadableBreakNotice)
        }
        if !messages.isEmpty { error = messages.joined(separator: " "); errorIsTransient = false }
    }
    func start() {
        guard !started else { return }; started = true
        migrateSurveillance()
        let center = NotificationCenter.default
        // These notifications are posted on the main actor. End/disable cancels synchronously.
        for name in [Notification.Name.goalongFocusSessionDidChange, .jevSurveillanceDidChange,
                     Notification.Name("goalongFocusPlanContextDidChange")] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reconfigure() }
            })
        }
        for name in [Notification.Name.goalongGlobalPauseDidChange, .goalongCapabilityConsentDidChange,
                     .goalongExclusionsDidChange, .jevInterventionsDidChange, .jevWorkContextDidChange,
                     NSApplication.didChangeScreenParametersNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reconfigure() }
            })
        }
        observers.append(center.addObserver(forName: .jevBoundaryChanged, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor in
                self?.cancelPending(); self?.status = "Contexte protégé : Jev suspendu"
            }
        })
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.settingsSignature != self.signature else { return }
                self.reconfigure()
            }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.sessionAvailable = false; self?.reconfigure() }
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.sessionAvailable = true; self?.reconfigure() }
            })
        }
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        })
        reconfigure()
    }
    private var signature: String {
        "\(enabled)|\(consents.isEnabled(.localComputerHistory))|\(BackgroundContinuityPreferences().manuallyPaused)|\(includeText)"
    }
    private var focusSessionID: UUID? { sessionProvider() }
    /// A block programmed later is not running yet. Pure.
    static func runningBlockIDs(_ blocks: [BlockingActiveBlock], now: Date) -> Set<UUID> {
        Set(blocks.filter { $0.start <= now }.map(\.id))
    }
    /// The sessions that still exist, a later block included: their « Surveillance » marks are kept (correction 4).
    static func aliveSessions() -> JevRunningSessions {
        JevRunningSessions(focus: ConcentrationRuntime.shared.controller?.currentSession?.id,
                           blocks: Set(BlockingRuntime.shared.controller?.activeBlocks.map(\.id) ?? []))
    }
    static let waitingText = "En attente : aucune règle ni séance avec Surveillance en cours"
    /// Once per Mac, before the first gate: the old scope becomes a rule or the session default. Nothing starts or stops.
    @discardableResult func migrateSurveillance() -> JevSurveillanceStore.Migration {
        surveillance.migrateIfNeeded(consent: enabled, scope: scopePreferences, settings: legacySettings())
    }
    /// The rules and sessions that carry « Surveillance » now.
    func currentActivity(now: Date = Date()) -> [JevSurveillanceActivity] {
        let blocking = BlockingRuntime.shared.controller
        var paused = blocking?.pausedSessionIDs ?? []
        // The focus session rests while its phase's block is on its own pause.
        if let focus = focusSessionID, let phase = ConcentrationRuntime.shared.controller?.ownedPhaseBlockID, paused.contains(phase) {
            paused.insert(focus)
        }
        return surveillance.active(sessions: JevRunningSessions(focus: focusSessionID, blocks: blocksProvider(),
                                                                pausedPools: blocking?.runningPausePools ?? [],
                                                                pausedSessions: paused), now: now)
    }
    private var gate: String? {
        if timedBreak != nil || breakStorageInvalid { return "Jev suspendu : aucun appel ni rappel" }
        if !enabled { return "Jev désactivé" }
        if let issue = surveillance.error { return issue }
        if activeSettings == nil { return Self.waitingText }
        if let issue = JevWorkContextStore.shared.error { return issue }
        if keyStorageInvalid { return "Clé d’accès Jev illisible : Jev suspendu" }
        if !hasKey { return GoalongNewInterface.current ? "En attente : Jev n’est pas connecté" : "Configurez la connexion à Jev pour l’activer" }
        if circuitOpen { return circuitReason?.errorDescription.map(GoalongPageName.renamed) ?? tu("Jev suspendu après erreur : vérifiez la connexion") }
        if GoalongGlobalPause.isPaused() { return "Tout l’enregistrement suspendu : enregistrement et Jev suspendus" }
        if !consents.isEnabled(.localComputerHistory) { return tu("Activez l’enregistrement pour utiliser Jev") }
        if BackgroundContinuityPreferences().manuallyPaused { return "Enregistrement suspendu : aucune analyse temps réel" }
        if !sessionAvailable { return "Mac inactif ou verrouillé : aucune analyse temps réel" }
        if GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory).blocked { return "Exclusions illisibles : aucune analyse temps réel" }
        return nil
    }
    func setEnabled(_ value: Bool) {
        if !value { JevWarningPanel.shared.hide(resetPosition: true) }
        if !consents.set(.jevMonitoring, enabled: value, surface: .settings) {
            error = "Le réglage de Jev n’a pas pu être enregistré. Vérifie l’espace libre de ton Mac, puis réessaie."; errorIsTransient = false
        }
        reconfigure()
    }
    func setIncludeText(_ value: Bool) {
        GoalongDefaults.standard.set(value, forKey: Self.excerptKey)
        reconfigure()
    }
    func saveKey(_ value: String) {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.validKey(key) else {
            error = "La clé d’accès Jev doit être une valeur ASCII sans espace (8 à 1 024 caractères)."; errorIsTransient = false; return
        }
        do {
            try JevLocalFiles.write(Data(key.utf8), name: "api-key", root: localRoot)
            apiKey = key; hasKey = true; keyStorageInvalid = false; circuitOpen = false; circuitReason = nil; consecutiveFailures = 0; error = nil
            reconfigure()
        } catch {
            SupportDiagnostics.shared.failure(error, component: .monitoring)
                self.error = goalongUserMessage(error); errorIsTransient = false }
    }
    func removeKey() {
        cancelPending(); inbox.configure(enabled: false)
        do {
            try JevLocalFiles.write(nil, name: "api-key", root: localRoot)
            apiKey = ""; hasKey = false; keyStorageInvalid = false; circuitOpen = false; error = nil
        } catch {
            SupportDiagnostics.shared.failure(error, component: .monitoring)
                self.error = goalongUserMessage(error); errorIsTransient = false; circuitOpen = true }
        reconfigure()
    }
    private static func validKey(_ value: String) -> Bool {
        (8...1024).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }
    /// The pause's remaining seconds on the wall clock and, in its boot, on continuous time (T-057 F2, bugs-temps-01).
    static func remaining(_ pause: JevTimedBreak, at now: Date) -> Int {
        let live = JevSurveillanceStore.liveClock()
        return pause.remaining(at: now, continuous: live.continuous, boot: live.boot)
    }
    func startBreak(minutes: Int) {
        // A break pauses running reminders; with monitoring off there is nothing to pause,
        // and ending such a break must never switch monitoring on.
        guard enabled, let value = JevTimedBreak(minutes: minutes, now: Date(), continuous: BlockingClock.continuous(),
                                                    boot: BlockingClock.bootID()) else { return }
        JevWarningPanel.shared.hide(resetPosition: true)
        // Suspend before touching disk: a failed save must never leave monitoring on.
        cancelPending(); inbox.configure(enabled: false)
        timedBreak = value; remainingSeconds = Self.remaining(value, at: Date())
        do {
            try JevLocalFiles.write(try JSONEncoder().encode(value), name: "break.json", root: localRoot)
            breakStorageInvalid = false; error = nil
        } catch {
            SupportDiagnostics.shared.failure(error, component: .monitoring)
                breakStorageInvalid = true; self.error = goalongUserMessage(error); errorIsTransient = false }
        reconfigure()
    }
    func endBreak() {
        do {
            try JevLocalFiles.write(nil, name: "break.json", root: localRoot)
            timedBreak = nil; remainingSeconds = 0; breakStorageInvalid = false; error = nil
        } catch {
            SupportDiagnostics.shared.failure(error, component: .monitoring)
                breakStorageInvalid = true; self.error = goalongUserMessage(error); errorIsTransient = false }
        reconfigure()
    }
    func retry() {
        circuitOpen = false; circuitReason = nil; consecutiveFailures = 0
        retryAfter = .distantPast; error = nil; errorIsTransient = false
        // Re-read both files so a repaired key or break file recovers without a restart.
        loadLocalFiles()
        reconfigure()
    }
    func dismissWarning() {
        streak.dismissWarning()
        JevWarningPanel.shared.dismissPopup()
    }
    private func resetInterventions() {
        streak.reset(); procrastinationSeconds = 0
        JevWarningPanel.shared.hide()
    }
    private func cancelPending() {
        epoch = UUID(); request?.cancel(); request = nil; resetInterventions()
        lastPayload = ""; planActionNotice = nil; JevWarningPanel.shared.hide()
    }
    /// Whether a protected surveillance ran at the last look; nil until the first one (T-050 B1, question 2).
    private var wasProtected: Bool?
    /// A recording pause set before a protected surveillance began: the app resumes the recording (`AppDelegate`).
    private func liftPauseIfProtectionBegins(now: Date) {
        let step = JevStopGate.step(currentActivity(now: now), jevEnabled: enabled, challenge: { "" })
        let lifts = JevStopGate.liftsManualPause(paused: BackgroundContinuityPreferences().manuallyPaused, step: step,
                                                 wasProtected: wasProtected)
        wasProtected = step != .allow
        guard lifts else { return }
        DispatchQueue.main.async { NotificationCenter.default.post(name: .goalongProtectedSurveillanceStarted, object: nil) }
    }
    func reconfigure() {
        liftPauseIfProtectionBegins(now: Date())
        cancelPending(); timer?.invalidate(); timer = nil
        settingsSignature = signature
        activeSettings = JevSurveillanceStore.strongest(currentActivity().map(\.settings))
        boundary = Date(); previousWall = boundary; previousUptime = ProcessInfo.processInfo.systemUptime
        let available = gate == nil
        inbox.configure(enabled: available, includeText: includeText, collectDistractions: focusSessionID != nil)
        status = gate ?? "En attente d’activité, vérification toutes les 15 s"
        if timedBreak != nil && !breakStorageInvalid {
            scheduleTimer(seconds: 1)
        } else if available { scheduleTimer(seconds: 15) }
        // The recording pause too: a protected surveillance that begins lifts it (T-050 B1, question 2).
        else if gate == Self.waitingText || BackgroundContinuityPreferences().manuallyPaused { scheduleTimer(seconds: 30) }
    }
    private func scheduleTimer(seconds: TimeInterval) {
        let timer = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = seconds >= 15 ? 1.5 : 0.2
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    private func tick() {
        let now = Date()
        if let timedBreak {
            remainingSeconds = Self.remaining(timedBreak, at: now)
            if remainingSeconds == 0, !breakStorageInvalid { endBreak() }
            return
        }
        if JevSurveillanceStore.strongest(currentActivity(now: now).map(\.settings)) != activeSettings { reconfigure(); return }
        guard gate == nil else { reconfigure(); return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let clockJump = abs(now.timeIntervalSince(previousWall) - (uptime - previousUptime)) > 2
        previousWall = now; previousUptime = uptime
        let end = boundary.addingTimeInterval(15)
        guard !clockJump, now >= end, now.throttleElapsed(since: end) < 3 else { reconfigure(); return }
        let start = boundary; boundary = end
        guard request == nil else { SupportDiagnostics.shared.record(.monitorCycle, component: .monitoring, level: .warning, values: [.state: .state(.timedOut)]); cancelPending(); status = "Analyse trop lente : série remise à zéro"; return }
        guard let window = inbox.take(start: start, end: end), window.hasActivity else {
            SupportDiagnostics.shared.recordIfChanged(.monitorCycle, component: .monitoring, values: [.state: .state(.skipped)]); resetInterventions(); status = "Aucune nouvelle activité observable, aucun appel"; return
        }
        guard now >= retryAfter else { resetInterventions(); return }
        let payload: JevPlannedActionPayload
        let workStore = JevWorkContextStore.shared
        let workRevision = workStore.revision
        let plannedAction = planActionProvider()
        do { payload = try JevPlannedActionPayload.build(window, work: workStore.context, action: plannedAction) }
        catch {
            SupportDiagnostics.shared.failure(error, component: .monitoring)
                resetInterventions(); status = "Fenêtre trop complexe : classement indéterminé"; return }
        let policy = GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory)
        let pause = GoalongGlobalPause.load()
        guard !policy.blocked, !pause.blocksActivity, gate == nil else { reconfigure(); return }
        let token = epoch, generation = inbox.generation, key = apiKey, focusID = focusSessionID
        let body = payload.body
        planActionNotice = payload.inclusion.omissionNotice
        lastRequestBytes = body.count; lastPayload = String(data: body, encoding: .utf8) ?? ""
        status = "Classification des 15 dernières secondes…"
        request = Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.gate == nil, self.epoch == token,
                  self.focusSessionID == focusID, self.planActionProvider() == plannedAction,
                  self.inbox.generation == generation, workStore.revision == workRevision,
                  GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory).revision == policy.revision,
                  GoalongGlobalPause.load().revision == pause.revision else {
                if self.epoch == token {
                    self.request = nil; self.planActionNotice = nil; self.resetInterventions()
                }
                return
            }
            do {
                let decision = try await JevTransport().classify(body: body, key: key)
                guard !Task.isCancelled, self.epoch == token else { return }
                self.request = nil
                guard self.gate == nil, self.inbox.generation == generation, workStore.revision == workRevision,
                      self.focusSessionID == focusID,
                      Date().throttleElapsed(since: end) < 15,
                      GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory).revision == policy.revision,
                      GoalongGlobalPause.load().revision == pause.revision else {
                    self.planActionNotice = nil; self.resetInterventions(); return
                }
                let verdict = JevWorkContextStore.reviewedVerdict(decision.verdict, work: payload.work, window: window)
                if verdict == .procrastination, let focusID {
                    do {
                        try ConcentrationRuntime.shared.controller?.recordJevDistraction(window: window, verdict: verdict, sessionID: focusID)
                    } catch {
                        SupportDiagnostics.shared.failure(error, component: .monitoring)
                        ConcentrationRuntime.shared.controller?.error = "Les suggestions de cette séance n’ont pas pu être enregistrées."
                    }
                }
                self.consecutiveFailures = 0; self.nextRetryAt = nil
                // A later success proves a 5xx/429/network failure is over; other errors stay.
                if self.errorIsTransient { self.error = nil; self.errorIsTransient = false }
                SupportDiagnostics.shared.recordIfChanged(.monitorCycle, component: .monitoring, values: [
                    .state: .state(.ready), .success: .flag(true)])
                self.lastInputTokens = decision.inputTokens
                self.recentChecks.insert(JevRecentCheck(start: start, end: end, verdict: verdict,
                                                      inputTokens: decision.inputTokens), at: 0)
                self.recentChecks = Array(self.recentChecks.prefix(120))
                let warn = self.streak.accept(verdict, start: start, end: end)
                switch verdict {
                case .productive: self.status = "Activité classée productive"; self.resetInterventions()
                case .unknown: self.status = "Activité indéterminée, aucune alerte"; self.resetInterventions()
                case .procrastination:
                    self.status = JevReminderPresentation.status(after: self.streak.observedSeconds)
                }
                self.procrastinationSeconds = self.streak.observedSeconds
                if verdict == .procrastination {
                    JevWarningPanel.shared.update(seconds: self.streak.observedSeconds,
                        appearance: self.streak.appearanceCount, present: warn,
                        settings: self.activeSettings ?? self.legacySettings())
                }
            } catch {
                SupportDiagnostics.shared.failure(error, component: .monitoring)
                guard self.epoch == token, !Task.isCancelled else { return }
                self.request = nil; self.resetInterventions()
                self.error = (error as? JevError)?.errorDescription.map(GoalongPageName.renamed) ?? "Connexion à Jev indisponible. Aucun classement inventé."
                self.status = self.error ?? "Service Jev indisponible"
                self.consecutiveFailures += 1
                self.errorIsTransient = true
                // 30 s, 1 min, 2 min… up to 10 min: a failing service is not called every cycle.
                let backoff = min(600, 30 * pow(2, Double(min(self.consecutiveFailures - 1, 5))))
                if let error = error as? JevError {
                    switch error {
                    case .authentication, .budget, .paymentRequired:
                        self.circuitOpen = true; self.circuitReason = error; self.errorIsTransient = false
                        SupportDiagnostics.shared.record(.monitorPaused, component: .monitoring, level: .warning,
                            values: [.state: .state(error == .paymentRequired ? .paymentRequired : error == .authentication ? .authentication : .blocked)])
                        self.reconfigure()
                    case .rateLimited(let seconds): self.retryAfter = Date().addingTimeInterval(max(Double(seconds), backoff))
                    default: self.retryAfter = Date().addingTimeInterval(backoff)
                    }
                } else { self.retryAfter = Date().addingTimeInterval(backoff) }
            }
        }
    }
    private func stop() {
        JevWarningPanel.shared.hide(resetPosition: true)
        cancelPending(); timer?.invalidate(); timer = nil; inbox.configure(enabled: false)
    }
}
extension Notification.Name {
    /// A protected « Surveillance » began while the recording was paused by hand (T-050 B1, question 2).
    static let goalongProtectedSurveillanceStarted = Notification.Name("ai.goalong.jev.protectedSurveillanceStarted")
}
#endif
