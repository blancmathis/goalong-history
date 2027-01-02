import AppleScreenTime
#if os(macOS)
    import AgentActivity
    import AppKit
    import Carbon
    import AppleSystemScreenTime
    import Foundation
    import GoalongGuardCore
    import GoalongMenuBarRelay
    import LocalHistoryCore
    import LocalHistoryQueryCLI

    struct DailyMaintenanceGate {
        private let calendar: Calendar
        private var lastRunDay: Date?

        init(calendar: Calendar = .autoupdatingCurrent) {
            self.calendar = calendar
        }

        mutating func admit(now: Date = Date()) -> Bool {
            let day = calendar.startOfDay(for: now)
            guard lastRunDay != day else { return false }
            lastRunDay = day
            return true
        }
    }

    /// When to capture the tail of the active Screen Time day. Completed days are never re-read,
    /// so the last refresh must happen while the day is still the active one.
    enum ScreenTimeMidnightSchedule {
        static let lead: TimeInterval = 15

        /// A moment just before the next local midnight. Inside the last `lead` seconds it targets the following midnight.
        static func fireDate(after now: Date, calendar: Calendar = .autoupdatingCurrent, lead: TimeInterval = lead) -> Date? {
            let components = DateComponents(hour: 0, minute: 0, second: 0)
            guard var midnight = calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime) else { return nil }
            if midnight.addingTimeInterval(-lead) <= now {
                guard let following = calendar.nextDate(after: midnight, matching: components, matchingPolicy: .nextTime) else { return nil }
                midnight = following
            }
            return midnight.addingTimeInterval(-lead)
        }
    }

    final class AppDelegate: NSObject, NSApplicationDelegate {
        @MainActor private lazy var websitePairing = GoalongWebsitePairingCoordinator()
        @MainActor private var pendingWebsiteURL: URL?
        @MainActor private var activeWebsiteURL: URL?
        @MainActor private var websitePairingTask: Task<Void, Never>?

        func application(_ application: NSApplication, open urls: [URL]) {
            guard urls.count == 1, let url = urls.first, url.scheme == "goalong-history" else { return }
            Task { @MainActor in
                // Reopening the same link brings its existing confirmation forward.
                // A newer link replaces an unanswered prompt, never an in-flight send.
                if activeWebsiteURL != url { pendingWebsiteURL = url }
                presentWebsitePairingIfReady()
            }
        }

        @MainActor private func presentWebsitePairingIfReady() {
            guard pendingWebsiteURL != nil || activeWebsiteURL != nil,
                  let controller = dashboardWindowController else { return }
            controller.showForWebsitePairing()
            guard websitePairingTask == nil else {
                if pendingWebsiteURL != nil { websitePairing.cancelPendingPrompt() }
                return
            }
            websitePairingTask = Task { @MainActor in
                defer { activeWebsiteURL = nil; websitePairingTask = nil }
                while let url = pendingWebsiteURL {
                    pendingWebsiteURL = nil
                    activeWebsiteURL = url
                    guard let window = controller.window else { return }
                    let connected = await websitePairing.connect(url: url, window: window)
                    if connected && pendingWebsiteURL == nil {
                        GoalongDefaults.standard.set(true, forKey: "goalong.website.openAfterPairing")
                        controller.show(section: .settings)
                        self.dashboardViewModel.navigationStore.settingsPane = .website
                        // A share link only reveals the picker: the credential did not change, so a
                        // plan running in an open sheet must not be paused.
                        NotificationCenter.default.post(name: url.host == "share" ? .goalongWebsiteShareRequested : .goalongWebsiteConnected, object: nil)
                    }
                }
            }
        }
        private var configManager: ConfigManager!
        private var permissions: PermissionManager!
        private var captureHealthStore: CaptureHealthStore!
        private var semanticContextStore: SemanticContextStore!
        private var memoryStore: LocalActivityMemoryStore!
        private var retentionStore: HistoryRetentionStore!
        private var retentionPolicyObserver: NSObjectProtocol?
        private var captureState: CaptureState!
        private var store: JSONLStore!
        private var integrityStateStore: IntegrityStateStore!
        private var deviceIdentityStartup: DeviceIdentityStartup!
        private var integrityJournal: IntegrityJournal!
        private var minuteSealer: MinuteSealer!
        private var clearingCallPresence = false
        private var recorder: EventRecorder!
        private var contextProvider: ContextProvider!
        private var contextMonitor: ContextMonitor!
        private var eventTapMonitor: EventTapMonitor!
        private var dashboardViewModel: DashboardViewModel!
        private var sharingRulesStore: SharingRulesStore!
        private var agentActivityRuntime: AgentActivityRuntime!
        private var developerActivityRuntime: GoalongDeveloperRuntime?
        // Written on main (launch, keychain retry); read on the query broker's appleQueue.
        private let screenTimeRepositoryLock = NSLock()
        private var lockedScreenTimeRepository: AppleSystemScreenTimeRepository?
        private var screenTimeRepository: AppleSystemScreenTimeRepository? {
            get {
                screenTimeRepositoryLock.lock()
                defer { screenTimeRepositoryLock.unlock() }
                return lockedScreenTimeRepository
            }
            set {
                screenTimeRepositoryLock.lock()
                lockedScreenTimeRepository = newValue
                screenTimeRepositoryLock.unlock()
            }
        }
        private var screenTimeArchiveTimer: Timer?
        private var screenTimeMidnightTimer: Timer?
        private var screenTimeClockObservers: [NSObjectProtocol] = []
        private var screenTimeArchiveRefreshInFlight = false
        private var readOnlyQueryServer: GoalongReadOnlyQueryServer?
        private var dashboardWindowController: DashboardWindowController!
        private var applicationMenuController: ApplicationMenuController!
        private var menuBarController: MenuBarController!
        private var capabilityConsents: GoalongCapabilityConsentStore!

        private var permissionTimer: Timer?
        /// Start of the current recovery back-off; reset when the user returns to Goalong or opens the guide.
        private var permissionRecoverySince: Date?
        private var permissionAttentionObservers: [NSObjectProtocol] = []
        private var lastPermissionStatus: PermissionStatus?
        private var lastRecordedHealthState: CaptureHealthState?
        private var workspaceObservers: [NSObjectProtocol] = []
        private var screenLockObservers: [NSObjectProtocol] = []
        private var capabilityConsentObserver: NSObjectProtocol?
        private var globalPauseObserver: NSObjectProtocol?
        private var resumingGlobalPause = false
        private var retentionCleanupGate = DailyMaintenanceGate()
        private var localCaptureRuntimeActive = false

        private var runtimeStarted = false
        private var userQuitConfirmed = false
        /// Set when an installer or uninstaller asked us to stop with SIGTERM.
        private var terminatingForSignal = false
        /// Sender of the quit that was accepted (set only on the paths that really terminate).
        private var acceptedQuitSenderID: String?
        /// When macOS last announced a power off. Counts only for `powerOffWindow`: a logout cancelled by
        /// another app must not leave SIGTERM honoured for the rest of the block.
        private var powerOffAt: Date?
        private var powerOffObserver: NSObjectProtocol?
        /// The blocking confirmation (password) approved this quit: the guard does not reopen Goalong.
        private var blockingQuitApproved = false
        private var terminationSignalSource: DispatchSourceSignal?
        private var quitAlertIsVisible = false
        /// T-050 B1: the menu's quit passed the stop of a protected « Surveillance »; the terminate call consumes it.
        private var jevQuitAuthorized = false
        private var ruleQuitAuthorized = false
        /// An installer's SIGTERM was refused by a protection the member can pass: its prompt is open (Mathis, 2026-11-21).
        private var quitForInstall = false
        private var launchedAsLoginItem = false
        /// `open -j` (installer, scripts): macOS starts the app hidden.
        private var launchedHidden = false
        private var quitAction: String { quitForInstall ? "Quitter Goalong pour l’installation" : "Quitter Goalong" }
        private var protectedSurveillanceObserver: NSObjectProtocol?
        private let continuityPreferences = BackgroundContinuityPreferences()

        /// Local recording is stopped by the privacy stop or by an unreadable config.json
        /// (its exclusions are unknown, so nothing may be captured with defaults).
        private var localRecordingHalted: Bool {
            GoalongGlobalPause.isPaused() || configManager?.isFailClosed == true
        }

        private var hasEnabledBackgroundSources: Bool {
            guard let capabilityConsents else { return false }
            return [GoalongCapability.localComputerHistory, .appleScreenTime, .aiConversations, .developerActivity].contains {
                capabilityConsents.isEnabled($0)
            }
        }

        func applicationDidFinishLaunching(_ notification: Notification) {
            // No field of Goalong asks a saved password or a code: macOS 26 guessed some, and its list covered our buttons (D75).
            GoalongDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false, "NSAutoFillHeuristicControllerEnabled": false])
            launchedAsLoginItem = Self.isLoginItemLaunch(NSAppleEventManager.shared().currentAppleEvent)
            launchedHidden = NSApplication.shared.isHidden
            PermissionRecovery.launchWhenParentHasExited { [weak self] in self?.startApplication() }
        }

        @MainActor private func startApplication() {
            guard !anotherInstanceIsRunning() else {
                // Single-instance rule: this copy never opens the stores. Bring the running one forward.
                NSRunningApplication.runningApplications(withBundleIdentifier: ProductIdentity.bundleIdentifier)
                    .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }?
                    .activate()
                NSApplication.shared.terminate(nil)
                return
            }

            AppAppearance.apply()
            // Before anything creates the data folder: a Mac where Goalong never ran opens on the new interface.
            WelcomeInstall.prepare()
            // T-050 lot C2: an old state with only one part of « Garde-fous » on gets the missing part, once. Never an off.
            GoalongModuleStore.shared.alignGuardrailParts()

            // Goalong Dev never runs on a LocalHistory-Dev cloned by the old make dev (real device key and tokens).
            if case .legacy(let found) = GoalongDevDataGuard.check(channel: .current, root: AppPaths.applicationSupportDirectory) {
                NSApplication.shared.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = GoalongDevDataGuard.refusalTitle
                alert.informativeText = GoalongDevDataGuard.refusalMessage(found)
                alert.runInSight()
                NSApplication.shared.terminate(nil)
                return
            }

            runtimeStarted = true
            // A guard token always belongs to the process that wrote it (spec K), except a perso swap's
            // lease: its relauncher ends it after health or rollback (installation-05).
            GoalongGuardFiles.standard.clearTokensAtLaunch()
            installTerminationSignalHandler()
            let buildIdentity = BuildIdentityReader.current()
            LegacyInstallationMigrator.run()
            // The journal lives under the data root: create it first, or a fresh install's first writes fail
            // and mark every report incomplete. A failure here is reported again by the prepare below.
            _ = try? AppPaths.prepare()
            SupportDiagnostics.shared.start(version: buildIdentity.displayVersion, build: buildIdentity.buildNumber)
            NSApplication.shared.setActivationPolicy(.accessory)
            // Goalong Dev: no daily send unless make dev SERVER=on.
            if GoalongBuildChannel.current.allowsServerTraffic { GoalongWebsiteAutoSender.shared.start() }
            SoftwareUpdateManager.shared.start()
            // Perso builds: `make perso` hands its signed build to this instance (installs during a locked block).
            PersoSelfUpdate.start()
            // Checked every 15 minutes; calls the agent only with the background consent, 2 times a day at most.
            GoalongWorkAgent.shared.startBackgroundSchedule()

            do {
                try AppPaths.prepare()
                GoalongLegacyDayFiles.migrate(root: AppPaths.applicationSupportDirectory)
                GoalongActivitySummaryBackfill.shared.start()
                let retentionDirectories = ComputerHistoryStore.retentionDirectories(
                    rootDirectory: AppPaths.applicationSupportDirectory
                )
                let scavengingReport = AbandonedTemporaryScavenger(
                    rootDirectory: AppPaths.applicationSupportDirectory,
                    codexMemoryDirectory: retentionDirectories.last
                ).scavenge()
                if scavengingReport.deletedFiles > 0 {
                    Diagnostics.write(
                        "Recovered abandoned temporary files: "
                            + "count=\(scavengingReport.deletedFiles) "
                            + "bytes=\(scavengingReport.deletedBytes)"
                    )
                }
                for diagnostic in scavengingReport.diagnostics {
                    Diagnostics.write(diagnostic)
                }
                configManager = ConfigManager()
                capabilityConsents = GoalongCapabilityConsentStore.shared
                if !configManager.isFailClosed { developerActivityRuntime = GoalongDeveloperRuntime() }
                permissions = PermissionManager.shared
                captureHealthStore = CaptureHealthStore(permissions: permissions)
                semanticContextStore = SemanticContextStore()
                memoryStore = LocalActivityMemoryStore()
                retentionStore = HistoryRetentionStore(
                    legacyRetentionDays: configManager.config.retentionDays
                )
                let launchConfig: ConfigManager = configManager
                captureState = CaptureState(isGloballyPaused: {
                    GoalongGlobalPause.isPaused() || launchConfig.isFailClosed
                })
                store = try JSONLStore(retentionDays: configManager.config.retentionDays)
                integrityStateStore = IntegrityStateStore()
                // An unreadable keychain key never stops the app: it records without sealing.
                deviceIdentityStartup = DeviceIdentityStartup.resolve()
                if let status = deviceIdentityStartup.unavailableStatus {
                    if let error = deviceIdentityStartup.unavailableError {
                        SupportDiagnostics.shared.failure(error, component: .app)
                    }
                    DeviceTrustState.shared.setSealingSuspended(status: status)
                }
                if let screenTimeDeviceID = knownDeviceID {
                    screenTimeRepository = try GoalongScreenTimeRepositoryProvider.repository(
                        rootDirectory: AppPaths.screenTimeDirectory,
                        deviceID: screenTimeDeviceID
                    )
                }
                integrityJournal = IntegrityJournal(stateStore: integrityStateStore)
                minuteSealer = MinuteSealer(
                    stateStore: integrityStateStore, identity: deviceIdentityStartup.identity)
                if deviceIdentityStartup.isDegraded {
                    minuteSealer.suspendSigning(reason: "Signing identity unavailable (Keychain)")
                }
                minuteSealer.setUploader(nil)
                // A sealing pause is shown in the menu bar and Privacy page (T-057 d4-01).
                minuteSealer.setSuspensionObserver { reason in
                    DispatchQueue.main.async {
                        DeviceTrustState.shared.setSealJournalPaused(reason != nil)
                    }
                }
                recorder = EventRecorder(
                    store: store,
                    integrityJournal: integrityJournal,
                    minuteSealer: minuteSealer,
                    captureHealth: captureHealthStore
                )
                contextProvider = ContextProvider(configManager: configManager, permissions: permissions)
                contextMonitor = ContextMonitor(
                    provider: contextProvider,
                    recorder: recorder,
                    state: captureState,
                    configManager: configManager,
                    permissions: permissions,
                    captureHealth: captureHealthStore,
                    semanticContextStore: semanticContextStore,
                    memoryStore: memoryStore
                )
                eventTapMonitor = EventTapMonitor(
                    recorder: recorder,
                    contextMonitor: contextMonitor,
                    contextProvider: contextProvider,
                    state: captureState,
                    configManager: configManager,
                    captureHealth: captureHealthStore
                )
                sharingRulesStore = SharingRulesStore()
                let executableURL =
                    Bundle.main.executableURL
                    ?? URL(
                        fileURLWithPath: CommandLine.arguments.first
                            ?? "/Applications/Goalong History.app/Contents/MacOS/Goalong History")
                agentActivityRuntime = try AgentActivityRuntime(
                    rootDirectory: AppPaths.agentActivityDirectory,
                    executableURL: executableURL,
                    performInitialDiscovery: capabilityConsents.isEnabled(.aiConversations) && !localRecordingHalted,
                    onCaptured: { _ in }
                )

                dashboardViewModel = DashboardViewModel(
                    state: captureState,
                    permissions: permissions,
                    configManager: configManager,
                    sharingRulesStore: sharingRulesStore,
                    agentActivityRuntime: agentActivityRuntime,
                    deviceInfo: deviceIdentityStartup.info,
                    onRetryKeychain: { [weak self] in self?.retryDeviceIdentity() },
                    eventTapStatus: { [weak self] in self?.eventTapMonitor.isRunning ?? false },
                    currentSuppression: { [weak self] in self?.contextMonitor.latestSnapshot?.suppressionReason },
                    secureInputStuck: { [weak self] in self?.contextMonitor.secureInputIsStuck() ?? false },
                    captureHealthSnapshot: { [unowned self] in self.captureHealthStore.snapshot },
                    onBeginCaptureValidation: { [weak self] in
                        self?.captureHealthStore.beginControlledInputValidation()
                    },
                    onTogglePause: { [weak self] in self?.toggleManualPause() },
                    onRequestPermissions: { [weak self] in self?.requestPermissionsAndExplain() },
                    onSaveConfiguration: { [weak self] config in
                        guard let self else { return config }
                        return try self.applyConfiguration(config)
                    },
                    onDeleteDetails: { [weak self] cutoff, completion in
                        self?.deleteDetails(since: cutoff, completion: completion)
                    },
                    onDeleteTargetedDetails: { [weak self] request, completion in
                        self?.deleteTargetedDetails(request, completion: completion)
                    },
                    onReloadConfiguration: { [weak self] in self?.reloadConfiguration() ?? false },
                    onResetConfiguration: { [weak self] in try self?.resetConfiguration() }
                )
                dashboardWindowController = DashboardWindowController(viewModel: dashboardViewModel)
                // The share sheet lives on the dashboard: bring it back when the member sends with it closed.
                dashboardViewModel.profileStudio.onNeedsPresentation = { [weak self] in
                    guard let controller = self?.dashboardWindowController else { return }
                    controller.show(section: controller.viewModel.navigationStore.selectedSection)
                }

                applicationMenuController = ApplicationMenuController(
                    onOpenSettings: { [weak self] in
                        self?.dashboardWindowController.show(section: .settings)
                    },
                    onNavigate: { [weak self] section in
                        self?.dashboardWindowController.show(section: section)
                    },
                    onCheckForUpdates: {
                        SoftwareUpdateManager.shared.checkForUpdates()
                    },
                    canCheckForUpdates: {
                        SoftwareUpdateManager.shared.canCheckForUpdates
                    },
                    onQuit: { [weak self] in self?.requestUserQuit() },
                    onNewWelcome: { [weak self] in
                        guard let self else { return }
                        let people = WelcomePeople.current, navigation = dashboardViewModel.navigationStore
                        people.answer(nil)
                        // Refused by the disk: the list says why.
                        if people.seat != nil { navigation.showWelcome = true } else { people.sheet = .init() }
                        dashboardWindowController.show(section: navigation.selectedSection)
                    },
                    onWelcomeFiles: { [weak self] in
                        guard let self else { return }
                        WelcomePeople.current.sheet = .init()
                        dashboardWindowController.show(section: dashboardViewModel.navigationStore.selectedSection)
                    },
                    onWelcomeSetup: { [weak self] in
                        guard let self else { return }
                        dashboardWindowController.show(section: dashboardViewModel.navigationStore.selectedSection)
                        // Once the window is there: the panel hangs from it.
                        DispatchQueue.main.async { WelcomePeople.current.pickSetup() }
                    },
                    onFindInPage: { [weak self] in self?.dashboardWindowController.focusSearch() },
                    canFindInPage: { [weak self] in self?.dashboardWindowController.canFocusSearch ?? false }
                )
                applicationMenuController.install(in: NSApplication.shared)

                menuBarController = MenuBarController(
                    state: captureState,
                    permissions: permissions,
                    store: store,
                    recorder: recorder,
                    configManager: configManager,
                    eventTapStatus: { [weak self] in self?.eventTapMonitor.isRunning ?? false },
                    currentSuppression: { [weak self] in self?.contextMonitor.latestSnapshot?.suppressionReason },
                    secureInputStuck: { [weak self] in self?.contextMonitor.secureInputIsStuck() ?? false },
                    captureHealth: { [unowned self] in self.captureHealthStore.assessment },
                    onDeleteDetails: { [weak self] cutoff, completion in
                        self?.deleteDetails(since: cutoff, completion: completion)
                    },
                    onOpenDashboard: { [weak self] in self?.dashboardWindowController.show(section: nil) },
                    onOpenMonitoring: { [weak self] in self?.dashboardWindowController.show(section: .monitoring) },
                    onOpenShare: { [weak self] in self?.dashboardWindowController.show(section: .share) },
                    onTogglePause: { [weak self] in self?.toggleManualPause() },
                    onPause: { [weak self] in self?.pauseRecording($0) },
                    onRequestPermissions: { [weak self] in self?.requestPermissionsAndExplain() },
                    onReloadConfig: { [weak self] in self?.reloadConfiguration() ?? false },
                    onRetryKeychain: { [weak self] in self?.retryDeviceIdentity() },
                    onQuit: { [weak self] in self?.requestUserQuit() }
                )
            } catch {
                // Never report perso health after this, even if the run loop goes on behind the report window.
                PersoSelfUpdate.startupFailed()
                SupportDiagnostics.shared.failure(error, component: .app)
                presentFatalError(error)
                return
            }

            SupportDiagnosticsRuntime.shared.previousWorkingBuildProvider = { [weak self] in
                self?.captureHealthStore?.snapshot.lastKnownWorkingBuild
            }
            SupportDiagnosticsRuntime.shared.start { [weak self] in self?.supportSnapshot() ?? [:] }
            applyDailyRetentionCleanupIfNeeded()
            MainActor.assumeIsolated {
                BlockingRuntime.shared.onOpen = { [weak self] in self?.dashboardWindowController.show(section: .blocking) }
                BlockingRuntime.shared.onRoutine = { [weak self] id in
                    guard let self else { return }
                    self.dashboardWindowController.show(section: .habits)
                    MomentStage.shared.play(id, go: self.dashboardViewModel.openPage)
                }
                BlockingRuntime.shared.start(monitor: contextMonitor)
                askContinuityConsentIfNeeded()
                ConcentrationRuntime.shared.onOpen = { [weak self] in self?.dashboardWindowController.show(section: .concentration) }
                ConcentrationRuntime.shared.onMenuBarText = { [weak self] text in self?.menuBarController?.setFocusTitle(text) }
                let ambiance = dashboardViewModel.ambianceModule
                ConcentrationRuntime.shared.audio = AmbianceFocusSessionAudio(
                    controller: { GoalongModuleStore.shared.isEnabled(.ambiance) ? ambiance.controller : nil },
                    lastSource: { ambiance.settings.lastSource })
                ConcentrationRuntime.shared.start(monitor: contextMonitor)
                BraiseRuntime.shared.onOpen = { [weak self] in self?.dashboardWindowController.show(section: .braise) }
                // A protected red-screen range arms the guard like a severe block (T-048 B4).
                BraiseRuntime.shared.guardSink = { BlockingRuntime.shared.setRedScreenGuard(until: $0, lock: $1) }
                BraiseRuntime.shared.start()
                // T-c1: listens only when « Liaison téléphone » is on (off by default).
                PhoneLinkRuntime.shared.recordingPaused = { [captureState] in captureState?.isManuallyPaused == true || GoalongGlobalPause.isPaused() }
                PhoneLinkRuntime.shared.start()
                KeyboardBacklightLimiter.shared.start()
                BreatheRuntime.shared.start()
                MomentNoticeCenter.shared.start(presenter: MomentNoticePanel()) { [weak self] what in
                    guard let self else { return }
                    let open = self.dashboardViewModel.openPage
                    switch what {
                    case .routine(let id): self.dashboardWindowController.show(section: .habits); MomentStage.shared.play(id, go: open)
                    case .questions(let kind): self.dashboardWindowController.show(section: .home); MomentStage.shared.ask(kind, go: open)
                    case .set(let id): self.dashboardWindowController.show(section: .home); MomentStage.shared.ask(id, go: open)
                    case .closing, .less: break // Its banner only has « OK ».
                    }
                }
                let panel = MenuBarPanelModel(
                    state: captureState, modules: .shared, concentration: { ConcentrationRuntime.shared.controller },
                    ambianceModule: dashboardViewModel.ambianceModule,
                    blocking: { BlockingRuntime.shared.controller },
                    health: { [weak self] in self?.captureHealthStore.assessment.state ?? .paused },
                    suppression: { [weak self] in self?.contextMonitor.latestSnapshot?.suppressionReason },
                    secureInputStuck: { [weak self] in self?.contextMonitor.secureInputIsStuck() ?? false },
                    localHistoryEnabled: { [weak self] in self?.capabilityConsents.isEnabled(.localComputerHistory) == true },
                    configUnreadable: { [weak self] in self?.configManager.isFailClosed == true },
                    loadDay: { now in
                        let verdicts = GoalongWorkStore.shared.verdicts
                        return try await GoalongAnalyticsReader.shared.readToday(
                            Calendar.current.startOfDay(for: now), now: now, calendar: .current
                        ).applying(verdicts)
                    },
                    onTogglePause: { [weak self] in self?.menuBarController.togglePauseFromPanel() },
                    onPause: { [weak self] in self?.pauseRecording($0) },
                    onOpenSection: { [weak self] section in
                        self?.menuBarController.closePanel()
                        self?.dashboardWindowController.show(section: section)
                    },
                    onOpenSettingsPane: { [weak self] pane in
                        self?.menuBarController.closePanel()
                        self?.dashboardViewModel.openSettingsPane(pane)
                        self?.dashboardWindowController.show(section: .settings)
                    },
                    onOpenDay: { [weak self] in
                        self?.menuBarController.closePanel()
                        self?.dashboardViewModel.selectDay(Date())
                        // New interface: the day itself is Journal › Jour.
                        self?.dashboardWindowController.show(section: GoalongNewInterface.current ? .history : .overview)
                    },
                    onOpenDayPlan: { [weak self] in
                        self?.menuBarController.closePanel()
                        self?.dashboardViewModel.selectDay(Date())
                        DayPlanPresentation.shared.shown = true
                        self?.dashboardWindowController.show(section: .overview)
                    },
                    onOpenRecap: { [weak self] in
                        self?.menuBarController.closePanel()
                        self?.dashboardViewModel.selectDay(Date())
                        self?.dashboardWindowController.show(section: .chatGPTRecap)
                    },
                    onShowClassicMenu: { [weak self] in self?.menuBarController.showClassicMenu() },
                    redScreen: BraiseRuntime.shared
                )
                panel.light = MenuBarLight()
                panel.readyUpdate = { SoftwareUpdateManager.shared.availableVersion }
                panel.onShowUpdate = { [weak self] in
                    self?.menuBarController.closePanel()
                    SoftwareUpdateManager.shared.showAvailableUpdate()
                }
                panel.onReport = { [weak self] in
                    self?.menuBarController.closePanel()
                    SupportRequestController.shared.present()
                }
                panel.onQuit = { [weak self] in
                    self?.menuBarController.closePanel()
                    self?.requestUserQuit()
                }
                menuBarController.configurePanel(model: panel)
                // « Relancer la dernière séance » from anywhere (T-050 B2): one click, or the window when the stop asks it.
                RelaunchHotKey.shared.install { [weak panel] in
                    if let last = PreparedSessionStore.shared.document.last { panel?.launchPrepared(last) }
                }
                menuBarController.configureRedScreen(control: BraiseRuntime.shared, onOpenSettings: { [weak self] in
                    self?.dashboardWindowController.show(section: .braise)
                })
                // T-048: tell the member when macOS hides the icon (frame only, nothing else read).
                // T-048 C4: while Control Centre keeps our item parked, a nested helper app carries the icon.
                let helperHost = MenuBarHelperHost.shared
                helperHost.itemName = menuBarController.statusItemName()
                helperHost.stateProvider = { [weak self] in
                    self?.menuBarController.helperState()
                        ?? MenuBarRelay.State(image: Data(), title: "", toolTip: "", help: "", development: false)
                }
                helperHost.onClick = { [weak self] menu, frame in self?.menuBarController.showFromHelper(menu: menu, frame: frame) }
                helperHost.onHosting = { MenuBarVisibilityWatch.shared.helperShowsIcon = $0 }
                MenuBarVisibilityWatch.shared.onConfirmed = { helperHost.appItemConfirmed($0) }
                MenuBarVisibilityWatch.shared.start(itemName: menuBarController.statusItemName()) { [weak self] in
                    (self?.menuBarController.statusItemFrame() ?? .zero, NSScreen.screens.map(MenuBarItemVisibility.Screen.init))
                }
            }
            eventTapMonitor.concentrationInputSink = { date, count in MainActor.assumeIsolated { ConcentrationRuntime.shared.noteInput(at: date, count: count) } }
            applyCapabilityConsents(recordTransition: false)
            BackgroundContinuityController.shared.start(hasEnabledSources: hasEnabledBackgroundSources)
            ChatGPTRecapRuntime.shared.configure(deviceID: knownDeviceID ?? "")
            installCapabilityConsentObserver()

            retentionPolicyObserver = NotificationCenter.default.addObserver(
                forName: .goalongRetentionPolicyDidChange, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.retentionStore = HistoryRetentionStore(legacyRetentionDays: self.configManager.config.retentionDays)
                self.retentionStore.applyCleanupAfterDrainingDerivedWriters { [weak self] in
                    self?.dashboardViewModel.refreshEverything()
                }
            }

            installWorkspaceObservers()
            installPermissionAttentionObservers()
            endPausesThatAreOver()
            let resumedSetup = PermissionRecovery.consumeSetupReturn()
            if GoalongGuardFiles.isGuardRelaunch {
                // Reopened by the blocking guard after a kill: quiet, no window (spec K §6).
                Diagnostics.write("Goalong reopened by its blocking guard")
            } else if !resumedSetup || dashboardViewModel.navigationStore.showWelcome { showDashboardOnFirstConsentLaunch() }
            if GoalongGuardFiles.isGuardRelaunch {
                GoalongDefaults.standard.removeObject(forKey: "goalong.restoreVisibleUntil")
            } else if resumedSetup, dashboardViewModel.navigationStore.showWelcome {
                // Opened again by macOS in the middle of the first launch: it goes on at its own step.
                PermissionRecovery.resumedCapability = nil
            } else if resumedSetup {
                // The activation toggles live in the Recording pane, not on the Settings home.
                if let capability = PermissionRecovery.resumedCapability,
                   PermissionRecovery.resumeDestination(for: capability) != nil {
                    dashboardViewModel.openRecordingSettings()
                }
                dashboardWindowController?.show(section: .settings)
                PermissionRecovery.expireResumedCapability(after: 30)
            } else if CommandLine.arguments.contains(PermissionRecovery.parentArgument) {
                dashboardWindowController?.show(section: .settings)
            } else if CommandLine.arguments.contains(PermissionRecovery.completedArgument) || GoalongDefaults.standard.double(forKey: "goalong.restoreVisibleUntil") > Date().timeIntervalSince1970 {
                GoalongDefaults.standard.removeObject(forKey: "goalong.restoreVisibleUntil")
                let previousSection = GoalongDefaults.standard.string(forKey: "goalong.restoreVisibleSection")
                    .flatMap(DashboardSection.init(rawValue:)) ?? dashboardViewModel.navigationStore.selectedSection
                dashboardWindowController?.show(section: previousSection)
            } else { showDashboardWhenOpenedByTheMember() }
            // A URL can arrive before the dashboard exists on a cold launch.
            Task { @MainActor in presentWebsitePairingIfReady() }
            // Launch complete: a perso relauncher may now keep this build (installation-03).
            PersoSelfUpdate.startupSucceeded()
        }

        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
            !continuityPreferences.keepRunning
        }

        private func requestUserQuit() {
            guard confirmUserQuitIfNeeded() else { return }
            userQuitConfirmed = true
            NSApplication.shared.terminate(nil)
        }

        /// Every window of a quit: in front with the keyboard when the member asks, without it when a program does (D34).
        private func show(_ alert: NSAlert) -> NSApplication.ModalResponse { MainActor.assumeIsolated { ProofWindow.show(alert) } }

        private func confirmUserQuitIfNeeded() -> Bool {
            var approved = false
            defer {
                if !approved {
                    jevQuitAuthorized = false; ruleQuitAuthorized = false
                    MainActor.assumeIsolated { BlockingRuntime.shared.controller?.revokeQuitAuthorization() }
                }
            }
            guard confirmBlockingQuitIfNeeded(consumeAuthorization: false) else { return false }
            guard !userQuitConfirmed,
                  BackgroundContinuityPreferences.shouldConfirmQuit(
                    keepRunning: continuityPreferences.keepRunning,
                    hasEnabledSources: hasEnabledBackgroundSources
                  ) else { approved = true; return true }
            guard !quitAlertIsVisible else { return false }
            quitAlertIsVisible = true
            defer { quitAlertIsVisible = false }
            let alert = NSAlert()
            alert.messageText = "Quitter Goalong et arrêter l’enregistrement ?"
            alert.informativeText = "Vos sources activées s’arrêteront jusqu’à la prochaine ouverture de Goalong. Pour continuer l’enregistrement, fermez plutôt la fenêtre : Goalong reste actif en arrière-plan. L’activité pendant la fermeture ne pourra pas être récupérée."
            alert.addButton(withTitle: "Continuer en arrière-plan")
            alert.addButton(withTitle: "Quitter et arrêter")
            approved = show(alert) == .alertSecondButtonReturn
            return approved
        }

        /// What « Quitter » shows, pure (T-048 B6): one rule for a block and a protected red-screen range
        /// (`GoalongProtection.quit`, T-048 B5), read from the runtime, module Blocage on or off.
        enum QuitPrompt: Equatable { case quit, locked(redScreen: Bool), redScreenPage, password }
        @MainActor static func quitPrompt(runtime: BlockingRuntime) -> QuitPrompt {
            switch runtime.quitRule() {
            case .allowed: return .quit
            case .locked(let redScreen): return .locked(redScreen: redScreen)
            case .redScreenPage: return .redScreenPage
            case .password: return runtime.controller?.quitRequiresPassword == true ? .password : .quit
            }
        }

        /// The lists and red-screen ranges first, then a protected « Surveillance » (T-050 B1): quitting stops Jev too.
        private func confirmBlockingQuitIfNeeded(consumeAuthorization: Bool) -> Bool {
            var passwordGiven = false
            return confirmListsQuitIfNeeded(consumeAuthorization: consumeAuthorization, passwordGiven: &passwordGiven)
                && confirmJevQuitIfNeeded(consumeAuthorization: consumeAuthorization, passwordGiven: passwordGiven)
                && confirmRulesQuitIfNeeded(consumeAuthorization: consumeAuthorization, passwordGiven: passwordGiven)
        }

        /// T-059 lot 2: quitting stops every protected rule until the next launch, a range that has not begun included
        /// (lists, sessions, red-screen ranges): their strongest stop, unless the lists' prompt already proved as much.
        /// « Verrouillé » keeps Goalong open and offers to close the window.
        private func confirmRulesQuitIfNeeded(consumeAuthorization: Bool, passwordGiven: Bool) -> Bool {
            MainActor.assumeIsolated {
                if consumeAuthorization, ruleQuitAuthorized { ruleQuitAuthorized = false; return true }
                guard let lock = BlockingRuntime.shared.protectedRuleStop() else { return true }
                // T-060 L2: the lists' prompt proved only the passwords of the running blocks.
                let given = passwordGiven ? Set(BlockingRuntime.shared.controller?.quitPasswordKeys ?? [nil]) : []
                let missing = BlockingRuntime.shared.protectedRuleKeys().subtracting(given)
                guard Self.ruleQuitNeedsStop(lock, passwordGiven: passwordGiven) || (lock == .password && !missing.isEmpty) else { return true }
                if lock == .locked {
                    let alert = NSAlert()
                    alert.messageText = "Une règle est verrouillée"
                    alert.informativeText = RuleStopGrant.lockedText + " Goalong reste ouvert. Vous pouvez fermer la fenêtre."
                    alert.addButton(withTitle: "Fermer la fenêtre")
                    alert.addButton(withTitle: "Annuler")
                    if show(alert) == .alertFirstButtonReturn { dashboardWindowController?.window?.close() }
                    return false
                }
                guard !quitAlertIsVisible else { return false }
                quitAlertIsVisible = true
                defer { quitAlertIsVisible = false }
                guard RuleStopGrant.confirm(lock, keys: missing.isEmpty ? [nil] : missing, action: quitAction) else { return false }
                RuleStopGrant.shared.revoke()
                ruleQuitAuthorized = !consumeAuthorization
                return true
            }
        }

        /// The rules' stop still to ask after the lists' prompt. Pure.
        static func ruleQuitNeedsStop(_ lock: BlockLock, passwordGiven: Bool) -> Bool {
            lock == .locked || lock.strength > (passwordGiven ? BlockLock.password.strength : BlockLock.free.strength)
        }

        /// Same conduct as the lists: « Verrouillé » refuses and offers to close the window, « Taper » and « Mot de passe »
        /// ask once (`JevStopGate.quitStep`); the terminate call after the menu's quit only consumes that answer.
        private func confirmJevQuitIfNeeded(consumeAuthorization: Bool, passwordGiven: Bool) -> Bool {
            MainActor.assumeIsolated {
                if consumeAuthorization, jevQuitAuthorized { jevQuitAuthorized = false; return true }
                let step = JevStopGate.quitStep(JevStopGate.protectedStep(), passwordGiven: passwordGiven)
                guard JevStopGate.needsAsking(step) else { return true }
                if case .refused(let reason) = step {
                    let alert = NSAlert()
                    alert.messageText = "Une surveillance est verrouillée"
                    alert.informativeText = reason
                    alert.addButton(withTitle: "Fermer la fenêtre")
                    alert.addButton(withTitle: "Annuler")
                    if show(alert) == .alertFirstButtonReturn { dashboardWindowController?.window?.close() }
                    return false
                }
                guard !quitAlertIsVisible else { return false }
                quitAlertIsVisible = true
                defer { quitAlertIsVisible = false }
                guard JevStopGate.confirm(action: quitAction, step: step) else { return false }
                jevQuitAuthorized = !consumeAuthorization
                return true
            }
        }

        /// `passwordGiven` turns true when the blocking password was typed (now, or for the authorization consumed here).
        private func confirmListsQuitIfNeeded(consumeAuthorization: Bool, passwordGiven: inout Bool) -> Bool {
            MainActor.assumeIsolated {
            switch Self.quitPrompt(runtime: BlockingRuntime.shared) {
            case .quit: return true
            case .locked(let redScreen):
                let alert = NSAlert()
                alert.messageText = redScreen ? "Une plage d’écran rouge ou le verrou de luminosité est verrouillé" : "Un blocage est verrouillé"
                alert.informativeText = "Goalong reste ouvert jusqu’à la fin du verrou. Vous pouvez fermer la fenêtre."
                alert.addButton(withTitle: "Fermer la fenêtre")
                alert.addButton(withTitle: "Annuler")
                if show(alert) == .alertFirstButtonReturn { dashboardWindowController?.window?.close() }
                return false
            case .redScreenPage:
                let alert = NSAlert()
                alert.messageText = "Une plage d’écran rouge ou le verrou de luminosité est protégé"
                alert.informativeText = "Pour quitter Goalong, arrêtez d’abord la plage ou le verrou de luminosité dans \(GoalongPageName.blocking), « En cours »."
                alert.addButton(withTitle: "Ouvrir \(GoalongPageName.screen)")
                alert.addButton(withTitle: "Annuler")
                if show(alert) == .alertFirstButtonReturn { BraiseRuntime.shared.onOpen?() }
                return false
            case .password: break
            }
            guard let controller = BlockingRuntime.shared.controller else { return true }
            if consumeAuthorization, controller.consumeQuitAuthorization() { passwordGiven = true; return true }
            guard !quitAlertIsVisible else { return false }
            quitAlertIsVisible = true
            defer { quitAlertIsVisible = false }
            // T-060 L2: one prompt per password the running blocks need, the global password first.
            while true {
            let key = controller.quitPasswordKeysMissing.first ?? nil
            let alert = NSAlert()
            alert.messageText = quitForInstall ? "Une installation demande de quitter Goalong" : "Mot de passe de blocage exigé"
            alert.informativeText = (quitForInstall ? "Goalong se rouvre à la fin de l’installation. " : "")
                + (key == nil ? "Quitter Goalong suspend le blocage jusqu’au prochain lancement. Le mot de passe choisi pour le blocage est nécessaire."
                   : "Quitter Goalong suspend le blocage jusqu’au prochain lancement. Entrez \(RuleStopGrant.passwordWords(key)).")
            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.placeholderString = key.flatMap { controller.passwordProfileName($0) } ?? "Mot de passe de blocage"
            alert.accessoryView = BlockingPasswordHelp.accessory(field)
            alert.addButton(withTitle: "Quitter")
            alert.addButton(withTitle: "Annuler")
            // Mathis (2026-11-21): the password ends a block « Mot de passe », not only this quit.
            let braise = BraiseRuntime.shared.controller
            let offersEnd = PasswordDisengagement.hasSomething(blocking: controller, braise: braise)
            if offersEnd { alert.addButton(withTitle: "Arrêter le blocage") }
            alert.window.initialFirstResponder = field
            let answer = show(alert)
            if offersEnd, answer == .alertThirdButtonReturn {
                let refusal = PasswordDisengagement.end(password: field.stringValue, key: key, blocking: controller, braise: braise)
                field.stringValue = ""
                let done = NSAlert()
                done.messageText = refusal == nil ? "Blocage arrêté" : "Le blocage continue"
                done.informativeText = refusal ?? "Les blocages protégés par mot de passe sont arrêtés. Goalong reste ouvert."
                done.addButton(withTitle: "OK"); _ = show(done)
                return false
            }
            guard answer == .alertFirstButtonReturn else { field.stringValue = ""; return false }
            let result = controller.authorizeQuit(password: field.stringValue, profile: key)
            field.stringValue = ""
            guard result == .ok else {
                let failure = NSAlert(); failure.messageText = "Goalong reste ouvert"
                switch result {
                case .wrong(let remaining): failure.informativeText = BlockingPasswordHelp.wrongMessage(remaining: remaining)
                case .wait(let until): failure.informativeText = "Réessayez \(BlockingFormat.moment(until))."
                case .refused(let reason): failure.informativeText = reason
                case .ok: break
                }
                failure.addButton(withTitle: "OK"); _ = show(failure); return false
            }
            if !controller.quitPasswordKeysMissing.isEmpty { continue }
            passwordGiven = true
            return !consumeAuthorization || controller.consumeQuitAuthorization()
            }
            }
        }

        /// Turns SIGTERM (installer, uninstaller) into a normal quit so the full shutdown sequence runs:
        /// flush, seal the minute, close the journal. During a severe block SIGTERM is ignored unless the
        /// session ends; a kill -9 is answered by the blocking guard (spec K), which reopens Goalong.
        private func installTerminationSignalHandler() {
            guard terminationSignalSource == nil else { return }
            signal(SIGTERM, SIG_IGN)
            powerOffObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.powerOffAt = Date() }
            TerminationSignalSender.install()
            let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
            source.setEventHandler { [weak self] in
                // Let the SA_SIGINFO handler record the sender first (it runs on signal delivery).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    guard let self else { return }
                    let honoured = MainActor.assumeIsolated {
                        Self.honoursTerminationSignal(
                            runtime: BlockingRuntime.shared,
                            sessionEnding: Self.isPowerOffRecent(self.powerOffAt, now: Date()),
                            senderPID: TerminationSignalSender.take(),
                            installOverride: GoalongGuardFiles.overrideActive())
                    }
                    guard honoured else {
                        Diagnostics.write("SIGTERM ignored during a severe block or a protected red-screen range")
                        // Out of this main-queue block: the window it opens needs the main queue (see `onMainRunLoop`).
                        Self.onMainRunLoop { [weak self] in self?.askQuitForInstall() }
                        return
                    }
                    self.terminatingForSignal = true
                    Self.terminateFromRunLoop()
                }
            }
            source.resume()
            terminationSignalSource = source
        }

        /// Mathis (2026-11-21): `make perso` / `make local` stop Goalong with SIGTERM, refused while a protection runs (a
        /// « Mot de passe » rule, even idle). Sparkle is never refused because Goalong quits itself for it. A source
        /// install gets the same prompt as « Quitter »: the member's password (or stop) quits, exactly like the menu;
        /// nothing quits without it, and a « Verrouillé » protection keeps ignoring the signal without a window.
        private func askQuitForInstall() {
            let asks = MainActor.assumeIsolated {
                Self.signalQuitAsks(prompt: Self.quitPrompt(runtime: BlockingRuntime.shared),
                                    ruleStop: BlockingRuntime.shared.protectedRuleStop(),
                                    jevStep: JevStopGate.quitStep(JevStopGate.protectedStep()))
            }
            guard asks, !quitForInstall, !quitAlertIsVisible else { return }
            quitForInstall = true
            MainActor.assumeIsolated { ProofWindow.askedByAnotherProgram = true }
            defer { quitForInstall = false; MainActor.assumeIsolated { ProofWindow.askedByAnotherProgram = false } }
            guard confirmBlockingQuitIfNeeded(consumeAuthorization: false) else {
                jevQuitAuthorized = false; ruleQuitAuthorized = false
                MainActor.assumeIsolated { BlockingRuntime.shared.controller?.revokeQuitAuthorization() }
                Diagnostics.write("SIGTERM: the install quit was not confirmed")
                return
            }
            userQuitConfirmed = true
            Self.terminateFromRunLoop()
        }

        /// AppKit's `.terminateLater` waits for its reply in a nested run loop. Started from inside a main-queue block (the
        /// SIGTERM source, a `DispatchQueue.main.async`), that loop can never drain the main queue: a reply sent through it
        /// never comes and Goalong hangs in `terminate` with no window (seen 2026-11-22 with `make perso`). So programmatic
        /// quits and the replies go through the main run loop, never through the main queue.
        nonisolated static func onMainRunLoop(_ block: @escaping () -> Void) {
            let modes = [CFRunLoopMode.commonModes.rawValue, RunLoop.Mode.modalPanel.rawValue as CFString] as CFArray
            CFRunLoopPerformBlock(CFRunLoopGetMain(), modes, block)
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        nonisolated static func terminateFromRunLoop() {
            onMainRunLoop { NSApplication.shared.terminate(nil) }
        }

        /// True when an installer's refused SIGTERM may open the quit prompt: something the member can pass is asked
        /// (password or retyped text), and nothing « Verrouillé » refuses. Otherwise the signal stays ignored. Pure.
        static func signalQuitAsks(prompt: QuitPrompt, ruleStop: BlockLock?, jevStep: JevStopGate.Step) -> Bool {
            if case .refused = jevStep { return false }
            if ruleStop == .locked { return false }
            switch prompt {
            case .locked, .redScreenPage: return false
            case .password: return true
            case .quit:
                if ruleStop == .password || ruleStop == .typing { return true }
                if case .allow = jevStep { return false }
                return true
            }
        }

        /// The blocking-quit confirmation protects the user's own Quit. It never applies to logout,
        /// restarts, updates, or an external SIGTERM (the process is being replaced).
        static func shouldConfirmBlockingQuit(systemQuit: Bool, restarting: Bool, relaunchingForUpdate: Bool,
                                              externalSignal: Bool) -> Bool {
            !systemQuit && !restarting && !relaunchingForUpdate && !externalSignal
        }

        static func exitReason(relaunchingForUpdate: Bool, restarting: Bool, externalSignal: Bool, userQuit: Bool,
                               sessionEnd: Bool = false) -> String {
            relaunchingForUpdate ? "update" : restarting ? "permission_restart" : sessionEnd ? "session_end"
                : externalSignal ? "signal_terminate" : userQuit ? "user_quit" : "system_or_application_exit"
        }

        /// SIGTERM ends Goalong except during a protection (a severe block or a protected red-screen range, the one
        /// `GoalongProtection` predicate). There it is honoured only when the session
        /// ends (a recent power-off notice), when launchd sends it (pid 1: system shutdown, `sudo reboot`),
        /// or when an installer runs with the documented override. Otherwise the kill -9 path answers.
        static func honoursTerminationSignal(severeBlock: Bool, sessionEnding: Bool, senderPID: Int32? = nil,
                                             installOverride: Bool = false) -> Bool {
            !severeBlock || sessionEnding || senderPID == 1 || installOverride
        }

        /// The SIGTERM decision with the live state: the runtime refreshes its controller first, so a block that
        /// started since the last sample counts, then reads the « protégé » predicate (module Blocage on or off).
        @MainActor static func honoursTerminationSignal(runtime: BlockingRuntime, sessionEnding: Bool,
                                                        senderPID: Int32?, installOverride: Bool) -> Bool {
            honoursTerminationSignal(severeBlock: runtime.protectedUntil() != nil || runtime.protectedRuleStop() != nil
                                         || JevStopGate.protectedStep() != .allow, sessionEnding: sessionEnding,
                                     senderPID: senderPID, installOverride: installOverride)
        }

        /// A power-off notice counts this long: a cancelled logout or shutdown must not open a lasting hole.
        static let powerOffWindow: TimeInterval = 120
        static func isPowerOffRecent(_ at: Date?, now: Date) -> Bool {
            guard let at else { return false }
            return now >= at && now.throttleElapsed(since: at) <= powerOffWindow
        }

        /// The token that tells the guard not to reopen Goalong. Only loginwindow (or a recent power-off
        /// notice) means a session end; System Settings, the Dock or an unknown sender never do. A user quit
        /// counts when the member confirmed it, including a password-approved external quit.
        static func guardReleaseReason(senderBundleID: String?, userQuit: Bool, blockingQuitApproved: Bool,
                                       powerOffRecent: Bool) -> String? {
            let sessionEnd = senderBundleID == "com.apple.loginwindow" || powerOffRecent
            return sessionEnd ? GuardRelease.sessionEnd : (userQuit || blockingQuitApproved) ? GuardRelease.userQuit : nil
        }

        /// A script or an installer asks to quit, not the member: Goalong's own menus send no event or their own, and the
        /// Dock sends its menu's and the app switcher's. Pure.
        static func quitComesFromAnotherProgram(senderPID: Int32?, senderID: String?,
                                                ownPID: Int32 = ProcessInfo.processInfo.processIdentifier) -> Bool {
            guard let senderPID else { return false }
            return senderPID != ownPID && senderID != "com.apple.dock"
        }

        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            let event = NSAppleEventManager.shared().currentAppleEvent
            let senderPID = event?.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value
            let senderID = senderPID.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
            let systemQuit = ["com.apple.loginwindow", "com.apple.systempreferences", "com.apple.SystemSettings"].contains(senderID ?? "")
            MainActor.assumeIsolated { ProofWindow.askedByAnotherProgram = Self.quitComesFromAnotherProgram(senderPID: senderPID, senderID: senderID) }
            defer { MainActor.assumeIsolated { ProofWindow.askedByAnotherProgram = false } }
            // Our menu and Command-Q use requestUserQuit(). Cover a direct Dock Quit
            // as well, but never intercept logout/shutdown, installers, or a restart.
            if senderID == "com.apple.dock", !userQuitConfirmed, !PermissionRecovery.isRestarting,
               !SoftwareUpdateManager.shared.isRelaunchingForUpdate {
                guard confirmUserQuitIfNeeded() else { return .terminateCancel }
                userQuitConfirmed = true
            }
            if Self.shouldConfirmBlockingQuit(
                systemQuit: systemQuit, restarting: PermissionRecovery.isRestarting,
                relaunchingForUpdate: SoftwareUpdateManager.shared.isRelaunchingForUpdate,
                externalSignal: terminatingForSignal) {
                guard confirmBlockingQuitIfNeeded(consumeAuthorization: true) else { return .terminateCancel }
                blockingQuitApproved = true
            }
            // Every path below terminates (or replies later for the same quit): remember who asked.
            acceptedQuitSenderID = senderID
            guard event?.eventClass == AEEventClass(kCoreEventClass), event?.eventID == AEEventID(kAEQuitApplication),
                  PermissionRecovery.shouldAssistSettingsQuit(senderBundleID: senderID,
                    pendingSetup: PermissionRecovery.pendingSetup() != nil, alreadyRestarting: PermissionRecovery.isRestarting) else {
                guard runtimeStarted, let eventTapMonitor else { return .terminateNow }
                eventTapMonitor.stop {
                    Self.onMainRunLoop { sender.reply(toApplicationShouldTerminate: true) }
                }
                return .terminateLater
            }
            // Assist only a fresh permission-session quit sent by Apple's System Settings.
            // Ordinary Quit, shutdown, logout and updater quits never arm this path.
            PermissionRecovery.prepareRelaunch { error in
                if let error { Diagnostics.write("Permission relaunch preparation failed: \(error)") }
                if error == nil, self.runtimeStarted, let eventTapMonitor = self.eventTapMonitor {
                    eventTapMonitor.stop { Self.onMainRunLoop { sender.reply(toApplicationShouldTerminate: true) } }
                } else { sender.reply(toApplicationShouldTerminate: error == nil) }
            }
            return .terminateLater
        }

        func applicationWillTerminate(_ notification: Notification) {
            guard runtimeStarted else { return }
            if dashboardWindowController?.window?.isVisible == true {
                GoalongDefaults.standard.set(Date().addingTimeInterval(90).timeIntervalSince1970, forKey: "goalong.restoreVisibleUntil")
                GoalongDefaults.standard.set(dashboardViewModel.navigationStore.selectedSection.rawValue, forKey: "goalong.restoreVisibleSection")
            } else if !userQuitConfirmed {
                // Closed by an update or an installer: it comes back as it was, without its window.
                GoalongDefaults.standard.set(Date().addingTimeInterval(90).timeIntervalSince1970, forKey: Self.quietRelaunchKey)
            }
            MainActor.assumeIsolated {
                ConcentrationRuntime.shared.flushForTermination(); BraiseRuntime.shared.shutdown(); KeyboardBacklightLimiter.shared.stop()
                MenuBarHelperHost.shared.stop()
                PhoneLinkRuntime.shared.shutdown()
            }
            SoftwareUpdateManager.shared.stop()
            permissionTimer?.invalidate()
            flushCurrentScreenTimeDay()
            screenTimeArchiveTimer?.invalidate()
            screenTimeArchiveTimer = nil
            screenTimeMidnightTimer?.invalidate()
            screenTimeMidnightTimer = nil
            for observer in screenTimeClockObservers { NotificationCenter.default.removeObserver(observer) }
            screenTimeClockObservers = []
            if let capabilityConsentObserver {
                NotificationCenter.default.removeObserver(capabilityConsentObserver)
            }
            capabilityConsentObserver = nil
            if let globalPauseObserver { NotificationCenter.default.removeObserver(globalPauseObserver) }
            globalPauseObserver = nil
            if let protectedSurveillanceObserver { NotificationCenter.default.removeObserver(protectedSurveillanceObserver) }
            protectedSurveillanceObserver = nil
            if let retentionPolicyObserver { NotificationCenter.default.removeObserver(retentionPolicyObserver) }
            retentionPolicyObserver = nil
            readOnlyQueryServer?.stop()
            readOnlyQueryServer = nil
            agentActivityRuntime?.stop()
            developerActivityRuntime?.stop()
            if GoalongBuildCapabilities.permitsRemoteAnalysis {
                ChatGPTRecapRuntime.shared.stop()
            }
            GoalongCallPresenceMonitor.shared.stopForTermination()
            contextMonitor?.stop()
            eventTapMonitor?.stop()
            if capabilityConsents?.isEnabled(.localComputerHistory) == true {
                recorder?.record(kind: .recorderStopped, message: "Goalong History stopped")
            }
            recorder?.flush()
            captureHealthStore?.flush()
            if capabilityConsents?.isEnabled(.localComputerHistory) == true {
                minuteSealer?.stopAndSeal()
            }
            recorder?.close()
            let powerOffRecent = Self.isPowerOffRecent(powerOffAt, now: Date())
            let release = Self.guardReleaseReason(senderBundleID: acceptedQuitSenderID, userQuit: userQuitConfirmed,
                                                  blockingQuitApproved: blockingQuitApproved, powerOffRecent: powerOffRecent)
            let sessionEnd = release == GuardRelease.sessionEnd
            let reason = Self.exitReason(
                relaunchingForUpdate: SoftwareUpdateManager.shared.isRelaunchingForUpdate,
                restarting: PermissionRecovery.isRestarting, externalSignal: terminatingForSignal, userQuit: userQuitConfirmed,
                sessionEnd: sessionEnd)
            if let release {
                let files = GoalongGuardFiles.standard
                // Only while a guard may be armed: nothing to write for a member without a severe block.
                if GoalongGuardFiles.guardMayBeArmed(files) {
                    files.writeRelease(GuardRelease(pid: getpid(), reason: release, writtenAt: Date().timeIntervalSince1970,
                                                    bootTime: GuardSystem.bootTime(), bootSession: GuardSystem.bootSession()))
                }
                // T-059 lot 5: an allowed « Quitter » ends the reopening too, after its token (no relaunch loop). So does
                // a session end: a guard started at the next login of this boot must not open Goalong on its own.
                files.removeContinuity()
            }
            BackgroundContinuityController.shared.stop(reason: reason)

            let center = NSWorkspace.shared.notificationCenter
            for observer in workspaceObservers {
                center.removeObserver(observer)
            }
            workspaceObservers.removeAll()
            for observer in screenLockObservers { DistributedNotificationCenter.default().removeObserver(observer) }
            screenLockObservers.removeAll()
            SupportDiagnosticsRuntime.shared.stop()
        }

        func applicationShouldHandleReopen(
            _ sender: NSApplication,
            hasVisibleWindows flag: Bool
        ) -> Bool {
            dashboardWindowController?.show(section: nil)
            return false
        }

        private func toggleManualPause() {
            guard !localRecordingHalted else { dashboardWindowController.show(section: .settings); return }
            if !capabilityConsents.isEnabled(.localComputerHistory) {
                // A menu action must not broaden capture or bypass the guided source choice.
                dashboardWindowController.show(section: .settings)
                return
            }
            if captureState.isManuallyPaused {
                resumeManualPause(message: "Recording resumed from the Goalong History interface")
                configureCallPresence()
                menuBarController.updateStatus()
            } else {
                pauseRecording(.open)
            }
        }

        /// T-050 B1 correction 1: the menu, the menu bar panel, the dashboard and ⌘P all land here. On a recording paused
        /// already, only the end changes: nothing is measured in between.
        private func pauseRecording(_ length: RecordingPauseLength) {
            guard !localRecordingHalted, capabilityConsents.isEnabled(.localComputerHistory) else { return }
            let now = Date(), wasPaused = captureState.isManuallyPaused
            if !wasPaused {
                guard MainActor.assumeIsolated({ JevStopGate.confirm(action: "Suspendre l’enregistrement") }) else { return }
                recorder.record(kind: .recordingPaused, message: "Recording paused from the Goalong History interface")
                recorder.flush()
            }
            let window = RecordingPauseWindow(start: wasPaused ? continuityPreferences.manualPause.start : now, end: length.end(from: now))
            continuityPreferences.manuallyPaused = true
            continuityPreferences.manualPause = window
            captureState.setManualPaused(true, window: window)
            if !wasPaused {
                captureHealthStore.setPaused(true)
                _ = minuteSealer.stopAndSeal()
            }
            configureCallPresence()
            menuBarController.updateStatus()
            dashboardViewModel.recordingPauseDidChange()
            endPausesThatAreOver()
        }

        private var pauseEndTimer: Timer?

        /// Ends the pauses whose end has come, then waits for the next end. Asked at launch, on waking, when the clock
        /// changes and by its own timer (a timer does not count the time asleep). A pause without an end stays.
        private func endPausesThatAreOver(now: Date = Date()) {
            pauseEndTimer?.invalidate(); pauseEndTimer = nil
            let canResume = !localRecordingHalted && capabilityConsents.isEnabled(.localComputerHistory)
            let byHand = continuityPreferences.manuallyPaused && canResume ? continuityPreferences.manualPause : nil
            var next: Date?
            switch RecordingPauseStep.next(global: .load(), byHand: byHand, now: now) {
            case .endEverything:
                // The observer of the pause applies the consents again, then asks again for the pause made by hand.
                do { try GoalongGlobalPause.setPaused(false) }
                catch {
                    Diagnostics.write("The end of the pause could not be applied: \(error.localizedDescription)")
                    // A full disk, for example: asked again, or nothing would record until the Mac wakes.
                    next = now.addingTimeInterval(60)
                }
            case .moveEverything(let end):
                do { try GoalongGlobalPause.setPaused(true, endsAt: end, now: now) }
                catch {
                    Diagnostics.write("The end of the pause could not follow the clock: \(error.localizedDescription)")
                    next = now.addingTimeInterval(60)
                }
            case .endByHand:
                resumeManualPause(message: "Recording resumed: the pause reached its end")
                configureCallPresence()
                menuBarController.updateStatus()
                dashboardViewModel.recordingPauseDidChange()
            case .wait(let moved, let end):
                if let moved {
                    continuityPreferences.manualPause = moved
                    captureState.setManualPaused(true, window: moved)
                }
                next = end
            }
            guard let next else { return }
            let timer = Timer(fire: max(next, now.addingTimeInterval(1)), interval: 0, repeats: false) { [weak self] _ in self?.endPausesThatAreOver() }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            pauseEndTimer = timer
        }

        private func resumeManualPause(message: String) {
            continuityPreferences.manuallyPaused = false
            captureState.setManualPaused(false)
            captureHealthStore.setPaused(false)
            minuteSealer.start()
            recorder.record(kind: .recordingResumed, message: message)
            contextMonitor.resetAndSample()
            // After a launch-restored pause the tap is not running: start it now, not at the next watchdog tick.
            checkPermissionsAndStartTap()
        }

        /// T-050 B1, question 2: a recording pause set before a protected « Surveillance » began ends when it begins
        /// (`JevMonitor` posts it, `JevStopGate.liftsManualPause`). « Tout suspendre » and the consents do not change.
        private func resumeManualPauseForProtectedSurveillance() {
            guard captureState.isManuallyPaused, !localRecordingHalted,
                  capabilityConsents.isEnabled(.localComputerHistory) else { return }
            resumeManualPause(message: "Recording resumed: a protected surveillance started")
            configureCallPresence()
            menuBarController.updateStatus()
        }

        private func applyConfiguration(_ config: RecorderConfig) throws -> RecorderConfig {
            let applied = try configManager.save(config)
            configureCallPresence()
            // Retention is an independent, explicitly confirmed policy. Saving a
            // recording switch must never authorize deletion of existing history.
            contextMonitor.resetAndSample()
            configureUploader(for: applied)
            menuBarController.updateStatus()
            return applied
        }

        /// Returns false when config.json could not be read; the previous state stays.
        private func reloadConfiguration() -> Bool {
            let wasFailClosed = configManager.isFailClosed
            let succeeded = (try? configManager.reload()) != nil
            if succeeded { configurationDidRecover(wasFailClosed: wasFailClosed) }
            menuBarController?.updateStatus()
            return succeeded
        }

        /// Keeps the unreadable config.json aside, writes defaults and restarts recording.
        private func resetConfiguration() throws -> String? {
            let wasFailClosed = configManager.isFailClosed
            let backup = try configManager.resetToDefaults()
            configurationDidRecover(wasFailClosed: wasFailClosed)
            menuBarController?.updateStatus()
            return backup
        }

        private func configurationDidRecover(wasFailClosed: Bool) {
            if wasFailClosed {
                // Restore the runtime the user had (consents, manual pause), as at launch.
                if developerActivityRuntime == nil { developerActivityRuntime = GoalongDeveloperRuntime() }
                applyCapabilityConsents(recordTransition: false)
                endPausesThatAreOver()
            }
            configureCallPresence()
            contextMonitor.resetAndSample()
            configureUploader(for: configManager.config)
            dashboardViewModel?.configurationDidChange()
        }

        private func configureUploader(for config: RecorderConfig) {
            _ = config
            minuteSealer.setUploader(nil)
        }

        private func deleteDetails(
            since cutoff: Date?,
            completion: @escaping (Result<Int, Error>) -> Void
        ) {
            let barrier = DerivedHistoryWriteBarrier.shared
            let suspension = barrier.suspend()
            Task { @MainActor in GoalongActivitySummaryBackfill.shared.cancel() }
            clearingCallPresence = true
            GoalongCallPresenceMonitor.shared.stop()
            ActivityAnalysisRuntime.shared.prepareForHistoryClear()
            ChatGPTRecapRuntime.shared.prepareForHistoryClear()
            barrier.notifyWhenDrained(suspension) { [self] in
                deleteDetailsAfterDerivedWritersDrain(
                    since: cutoff,
                    suspension: suspension,
                    completion: completion
                )
            }
        }

        private func deleteTargetedDetails(
            _ request: TargetedHistoryDeletionRequest,
            completion: @escaping (Result<Int, Error>) -> Void
        ) {
            let barrier = DerivedHistoryWriteBarrier.shared
            let suspension = barrier.suspend()
            Task { @MainActor in GoalongActivitySummaryBackfill.shared.cancel() }
            clearingCallPresence = true
            GoalongCallPresenceMonitor.shared.stop()
            ActivityAnalysisRuntime.shared.prepareForHistoryClear()
            ChatGPTRecapRuntime.shared.prepareForHistoryClear()
            barrier.notifyWhenDrained(suspension) { [self] in
                TargetedHistoryDeletionCommitter(
                    rawStore: store,
                    semanticStore: semanticContextStore,
                    derivedCleaner: DerivedHistoryCleaner()
                ).commit(request) { [self] result in
                    if case .success(let outcome) = result {
                        recorder.record(
                            kind: .historyCleared,
                            message:
                                "Selected local activity, semantic snapshots, and derived memories deleted",
                            metadata: [
                                "scope": "targeted_item",
                                "deleted_events": String(outcome.rawCount),
                                "deleted_semantic_snapshots": String(outcome.semanticCount),
                                "deleted_activity_analysis_files": String(
                                    outcome.derived.activityAnalysisFiles
                                ),
                                "deleted_activity_memory_files": String(
                                    outcome.derived.activityMemoryFiles
                                ),
                                "deleted_computer_history_files": String(
                                    outcome.derived.computerHistoryFiles
                                ),
                            ]
                        )
                    }
                    completeHistoryClear(
                        result.map(\.total),
                        suspension: suspension,
                        completion: completion
                    )
                }
            }
        }

        /// The device ID known at this launch: the resolved one, else the last persisted one.
        private var knownDeviceID: String? {
            deviceIdentityStartup.isDegraded
                ? DeviceIdentity.lastPersistedDeviceID() : deviceIdentityStartup.info.deviceID
        }

        /// Retries the keychain load off the main thread; resumes sealing on success.
        private func retryDeviceIdentity() {
            // « Réessayer » also re-checks a paused seal journal (no-op when none is paused).
            minuteSealer.retryJournalRecovery()
            guard deviceIdentityStartup.isDegraded, DeviceTrustState.shared.beginRetry() else { return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = Result { try DeviceIdentity.shared(attempts: 1) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch result {
                    case .success(let identity):
                        self.deviceIdentityStartup = DeviceIdentityStartup(
                            identity: identity, info: identity.info, unavailableStatus: nil)
                        if self.screenTimeRepository == nil {
                            do {
                                self.screenTimeRepository = try GoalongScreenTimeRepositoryProvider.repository(
                                    rootDirectory: AppPaths.screenTimeDirectory,
                                    deviceID: identity.info.deviceID)
                            } catch {
                                Diagnostics.write("Screen Time repository unavailable after keychain retry: \(error)")
                            }
                        }
                        self.minuteSealer.resumeSigning(with: identity)
                        self.dashboardViewModel.updateDeviceInfo(identity.info)
                        ChatGPTRecapRuntime.shared.configure(deviceID: identity.info.deviceID)
                        DeviceTrustState.shared.setSealingSuspended(status: nil)
                    case .failure(let error):
                        Diagnostics.write("Keychain identity retry failed: \(error)")
                        DeviceTrustState.shared.markRetryFailed()
                    }
                }
            }
        }

        private func deleteDetailsAfterDerivedWritersDrain(
            since cutoff: Date?,
            suspension: DerivedHistoryWriteBarrier.Suspension,
            completion: @escaping (Result<Int, Error>) -> Void
        ) {
            let derivedPlan: DerivedHistoryDeletionPlan
            do {
                // Preflight every derived target before the irreversible raw and
                // semantic deletions begin. The write barrier remains suspended while
                // the resulting plan is held and later executed.
                derivedPlan = try DerivedHistoryCleaner().prepareDeletion(since: cutoff)
            } catch {
                // No source or derived file has been modified yet. Resume without
                // invalidating caches or starting a forced rewrite against the unsafe
                // target that caused preflight to fail.
                DerivedHistoryWriteBarrier.shared.resume(suspension)
                clearingCallPresence = false
                configureCallPresence()
                completion(.failure(error))
                return
            }

            if let cutoff {
                store.deleteEvents(since: cutoff) { [self] rawResult in
                    switch rawResult {
                    case .failure(let error):
                        completeHistoryClear(
                            .failure(error),
                            suspension: suspension,
                            completion: completion
                        )
                    case .success(let rawCount):
                        semanticContextStore.deleteEvents(since: cutoff) { [self] semanticResult in
                            switch semanticResult {
                            case .failure(let error):
                                // Raw events are gone: still remove the derived views of the
                                // period, then report the semantic failure (a retry is idempotent).
                                derivedPlan.executeAfterSemanticFailure()
                                completeHistoryClear(
                                    .failure(error),
                                    suspension: suspension,
                                    completion: completion
                                )
                            case .success(let semanticCount):
                                finishHistoryDeletion(
                                    rawCount: rawCount,
                                    semanticCount: semanticCount,
                                    since: cutoff,
                                    derivedPlan: derivedPlan,
                                    suspension: suspension,
                                    completion: completion
                                )
                            }
                        }
                    }
                }
            } else {
                store.deleteAll { [self] rawResult in
                    switch rawResult {
                    case .failure(let error):
                        completeHistoryClear(
                            .failure(error),
                            suspension: suspension,
                            completion: completion
                        )
                    case .success(let rawCount):
                        semanticContextStore.deleteAll { [self] semanticResult in
                            switch semanticResult {
                            case .failure(let error):
                                derivedPlan.executeAfterSemanticFailure()
                                MainActor.assumeIsolated {
                                    GoalongWorkAgent.shared.cancel()
                                    GoalongWorkStore.shared.removeAll()
                                }
                                completeHistoryClear(
                                    .failure(error),
                                    suspension: suspension,
                                    completion: completion
                                )
                            case .success(let semanticCount):
                                finishHistoryDeletion(
                                    rawCount: rawCount,
                                    semanticCount: semanticCount,
                                    since: nil,
                                    derivedPlan: derivedPlan,
                                    suspension: suspension,
                                    completion: completion
                                )
                            }
                        }
                    }
                }
            }
        }

        private func finishHistoryDeletion(
            rawCount: Int,
            semanticCount: Int,
            since cutoff: Date?,
            derivedPlan: DerivedHistoryDeletionPlan,
            suspension: DerivedHistoryWriteBarrier.Suspension,
            completion: @escaping (Result<Int, Error>) -> Void
        ) {
            do {
                let derived = try derivedPlan.execute()
                if cutoff == nil {
                    // Work corrections keep window titles and carry no date: a full clear erases them too.
                    MainActor.assumeIsolated {
                        GoalongWorkAgent.shared.cancel()
                        GoalongWorkStore.shared.removeAll()
                    }
                }
                recorder.record(
                    kind: .historyCleared,
                    message: cutoff == nil
                        ? "All detailed local activity, semantic snapshots, and derived memories deleted"
                        : "Detailed local activity, semantic snapshots, and derived memories deleted",
                    metadata: [
                        "deleted_events": String(rawCount),
                        "deleted_semantic_snapshots": String(semanticCount),
                        "deleted_activity_analysis_files": String(derived.activityAnalysisFiles),
                        "deleted_activity_memory_files": String(derived.activityMemoryFiles),
                        "deleted_computer_history_files": String(derived.computerHistoryFiles),
                    ]
                )
                completeHistoryClear(
                    .success(rawCount + semanticCount + derived.total),
                    suspension: suspension,
                    completion: completion
                )
            } catch {
                completeHistoryClear(
                    .failure(error),
                    suspension: suspension,
                    completion: completion
                )
            }
        }

        private func completeHistoryClear(
            _ result: Result<Int, Error>,
            suspension: DerivedHistoryWriteBarrier.Suspension,
            completion: @escaping (Result<Int, Error>) -> Void
        ) {
            var completedResult = result
            do {
                try ActivityAnalysisRuntime.shared.invalidateRevisionCacheForHistoryClear()
            } catch {
                switch result {
                case .success:
                    completedResult = .failure(error)
                case .failure:
                    Diagnostics.write(
                        "Could not invalidate activity-analysis revisions after a failed history clear: \(error)"
                    )
                }
            }

            DerivedHistoryWriteBarrier.shared.resume(suspension)
            clearingCallPresence = false
            configureCallPresence()
            ActivityAnalysisRuntime.shared.refreshAfterHistoryClear()
            ChatGPTRecapRuntime.shared.refreshAfterHistoryClear()
            Task { @MainActor in GoalongActivitySummaryBackfill.shared.start() }
            completion(completedResult)
        }

        private func requestPermissionsAndExplain() {
            permissions.requestAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self else { return }
                self.checkPermissionsAndStartTap(forceRefresh: true)
                let status = self.permissions.snapshot
                if !status.accessibility {
                    self.permissions.openAccessibilitySettings()
                } else if !status.inputMonitoring {
                    self.permissions.openInputMonitoringSettings()
                }
            }
        }

        /// D1: the member opened Goalong (Dock, Finder, Spotlight): its window shows, in front. macOS never activates an app
        /// of the menu bar at its launch, so being active says nothing here (measured 2026-12-30). A start at login, by the
        /// guard, by an update or by an installer (`open -g -j`, hidden) stays in the menu bar.
        private func showDashboardWhenOpenedByTheMember() {
            let quietUntil = GoalongDefaults.standard.double(forKey: Self.quietRelaunchKey)
            GoalongDefaults.standard.removeObject(forKey: Self.quietRelaunchKey)
            let session = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.launchDate
            guard Self.mayShowWindowAtLaunch(loginItem: launchedAsLoginItem, guardRelaunch: GoalongGuardFiles.isGuardRelaunch, hidden: launchedHidden,
                                             sessionAge: session.map { Date().timeIntervalSince($0) } ?? .infinity,
                                             quietUntil: quietUntil, now: Date().timeIntervalSince1970) else { return } // wall: a date kept across two runs
            guard dashboardWindowController?.window?.isVisible != true else { return }
            dashboardWindowController?.show(section: nil)
        }
        static let quietRelaunchKey = "goalong.quietRelaunchUntil"
        /// The first minute of a session belongs to the login items, even one macOS does not name as such.
        static func mayShowWindowAtLaunch(loginItem: Bool, guardRelaunch: Bool, hidden: Bool = false, sessionAge: TimeInterval = .infinity,
                                          quietUntil: TimeInterval, now: TimeInterval) -> Bool {
            !loginItem && !guardRelaunch && !hidden && sessionAge > 60 && quietUntil <= now
        }
        static func isLoginItemLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
            guard let event, event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEOpenApplication) else { return false }
            return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        }

        private func showDashboardOnFirstConsentLaunch() {
            guard dashboardViewModel.navigationStore.showWelcome else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                self?.dashboardWindowController.show(section: .overview)
            }
        }

        private func supportSnapshot() -> [SupportKey: SupportValue] {
            guard let permissions, let health = captureHealthStore?.snapshot else { return [:] }
            let status = permissions.snapshot
            var values: [SupportKey: SupportValue] = [
                .accessibilityPreflight: .flag(status.accessibilityPreflight),
                .accessibilityFunctional: .flag(status.accessibilityFunctionalProbe),
                .accessibilityCrossProcess: .flag(status.accessibilityCrossProcessProbe),
                .permissionObservationPending: .flag(status.observationPending),
                .axEvidenceThisLaunch: .flag(health.lastAXContextSuccessAt.map { $0 >= health.launchedAt } ?? false),
                .inputTapState: .state(SupportState(rawValue: health.eventTapLifecycle.rawValue) ?? .unknown),
                .previousWorkingIdentityAvailable: .flag(health.lastKnownWorkingBuild != nil),
                .inputPreflight: .flag(status.inputMonitoringDirectlyGranted),
                .tapRunning: .flag(eventTapMonitor?.isRunning ?? false),
                .callbackObserved: .flag(health.inputCallbackObservedThisLaunch == true),
                .permissionIdentityChanged: .flag(health.lastKnownWorkingBuild.map { !$0.hasSamePermissionIdentity(as: health.build) } ?? false),
                .state: .state(SupportState(rawValue: CaptureHealthEvaluator.assess(health).state.rawValue) ?? .unknown),
                .paused: .flag(health.isManuallyPaused),
                .globalPause: .flag(GoalongGlobalPause.isPaused()),
                .localSource: .flag(capabilityConsents?.isEnabled(.localComputerHistory) ?? false),
                .appleSource: .flag(capabilityConsents?.isEnabled(.appleScreenTime) ?? false),
                .conversationSource: .flag(capabilityConsents?.isEnabled(.aiConversations) ?? false)
            ]
            if let error = status.accessibilityProbeError { values[.axError] = .count(Int(error)) }
            if let persistence = recorder?.persistenceSnapshot {
                values[.storageInterrupted] = .flag(persistence.storageInterruptedSince != nil)
                if let kind = persistence.storageFailureKind {
                    values[.storageFailure] = .state(SupportState(rawValue: kind.rawValue) ?? .unavailable)
                }
                values[.lostEvents] = .count(Int(clamping: persistence.storageLostEventCount))
            }
            if let metrics = eventTapMonitor?.ingressMetrics {
                values[.pendingEvents] = .count(metrics.currentDepth)
                values[.droppedEvents] = .count(metrics.droppedCount)
            }
            if !GoalongGlobalPause.isPaused() {
                values[.inputCount] = .count(health.recentCounters.inputEventCount)
                if let date = health.lastAXContextSuccessAt { values[.axSuccessAgeSeconds] = .number(max(0, Date().timeIntervalSince(date))) }
                if let date = health.lastInputEventAt { values[.callbackAgeSeconds] = .number(max(0, Date().timeIntervalSince(date))) }
            }
            return values
        }

        private func schedulePermissionWatchdog() {
            permissionTimer?.invalidate()
            let status = permissions.snapshot
            let now = Date()
            if PermissionWatchdogPolicy.needsRecovery(status: status, eventTapRunning: eventTapMonitor.isRunning,
                                                      captureIntended: captureState.isCapturing) {
                if permissionRecoverySince == nil { permissionRecoverySince = now }
            } else {
                permissionRecoverySince = nil
            }
            let interval = PermissionWatchdogPolicy.interval(
                status: status,
                eventTapRunning: eventTapMonitor.isRunning,
                captureIntended: captureState.isCapturing,
                degradedFor: permissionRecoverySince.map { now.timeIntervalSince($0) } ?? 0
            )
            let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
                self?.checkPermissionsAndStartTap(forceRefresh: true)
            }
            timer.tolerance = interval * 0.1
            RunLoop.main.add(timer, forMode: .common)
            permissionTimer = timer
        }

        private var permissionRefreshPending = false

        private func checkPermissionsAndStartTap(forceRefresh: Bool = false) {
            guard capabilityConsents.isEnabled(.localComputerHistory), !localRecordingHalted else {
                permissionTimer?.invalidate()
                permissionTimer = nil
                eventTapMonitor.stop()
                contextMonitor.stop()
                captureState.setManualPaused(true)
                captureHealthStore.setPaused(true)
                configureCallPresence()
                menuBarController.updateStatus()
                return
            }
            applyDailyRetentionCleanupIfNeeded()
            if forceRefresh {
                guard !permissionRefreshPending else { return }
                permissionRefreshPending = true
                permissions.refreshAsync { [weak self] _ in
                    guard let self else { return }
                    self.permissionRefreshPending = false
                    self.checkPermissionsAndStartTap()
                }
                return
            }
            let status = permissions.snapshot
            captureHealthStore.updatePermissions(status)

            if status != lastPermissionStatus {
                recorder.record(
                    kind: .permissionStatus,
                    message: "macOS permission status changed",
                    metadata: [
                        "accessibility": String(status.accessibility),
                        "input_monitoring": String(status.inputMonitoring),
                        "accessibility_preflight": String(status.accessibilityPreflight),
                        "accessibility_functional": String(status.accessibilityFunctionalProbe),
                        "input_monitoring_preflight": String(status.inputMonitoringDirectlyGranted),
                    ]
                )
                if status.accessibility {
                    contextMonitor.resetAndSample()
                }
                lastPermissionStatus = status
            }

            if continuityPreferences.keepRunning && captureState.isCapturing {
                contextMonitor.ensureRunning()
            }
            if status.canAttemptInputTap, !eventTapMonitor.isRunning, captureState.isCapturing {
                _ = eventTapMonitor.start()
            } else if !status.canAttemptInputTap,
                eventTapMonitor.isRunning || eventTapMonitor.hasPendingUnexpectedRestart
            {
                eventTapMonitor.stop()
            }

            permissions.recordInputTapCreationFailure(captureHealthStore.snapshot.eventTapLifecycle == .creationFailed)
            let assessment = captureHealthStore.assessment
            if assessment.state != lastRecordedHealthState {
                SupportDiagnostics.shared.record(.captureHealthChanged, component: .capture,
                    values: [.state: .state(SupportState(rawValue: assessment.state.rawValue) ?? .unknown),
                             .captureProven: .flag(assessment.captureProven)])
                recorder.record(
                    kind: .recorderHealth,
                    message: assessment.detail,
                    metadata: [
                        "state": assessment.state.rawValue,
                        "capture_proven": String(assessment.captureProven),
                    ]
                )
                lastRecordedHealthState = assessment.state
            }
            menuBarController.updateStatus()
            schedulePermissionWatchdog()
        }

        private func configureCallPresence() {
            GoalongCallPresenceMonitor.shared.configure(enabled: !clearingCallPresence && capabilityConsents.isEnabled(.localComputerHistory) && !captureState.isManuallyPaused && !configManager.isFailClosed, config: configManager.config)
        }

        /// The user is likely granting access right now: go back to the 3 s recovery cadence.
        private func installPermissionAttentionObservers() {
            for name in [NSApplication.didBecomeActiveNotification, .goalongPermissionGuideDidOpen] {
                permissionAttentionObservers.append(NotificationCenter.default.addObserver(
                    forName: name, object: nil, queue: .main
                ) { [weak self] _ in
                    guard let self, self.permissionRecoverySince != nil else { return }
                    self.permissionRecoverySince = Date()
                    self.checkPermissionsAndStartTap(forceRefresh: true)
                })
            }
        }

        private func installCapabilityConsentObserver() {
            globalPauseObserver = NotificationCenter.default.addObserver(forName: .goalongGlobalPauseDidChange,
                object: nil, queue: .main) { [weak self] notice in
                guard let self, notice.object as? String == AppPaths.applicationSupportDirectory.standardizedFileURL.path else { return }
                self.resumingGlobalPause = !GoalongGlobalPause.isPaused()
                self.applyCapabilityConsents(recordTransition: true)
                if GoalongGlobalPause.isPaused() { self.screenTimeRepository?.waitForPendingCollection() }
                self.resumingGlobalPause = false
                self.menuBarController.updateStatus()
                self.endPausesThatAreOver()
            }
            protectedSurveillanceObserver = NotificationCenter.default.addObserver(
                forName: .goalongProtectedSurveillanceStarted, object: nil, queue: .main) { [weak self] _ in
                self?.resumeManualPauseForProtectedSurveillance()
            }
            capabilityConsentObserver = NotificationCenter.default.addObserver(
                forName: .goalongCapabilityConsentDidChange,
                object: capabilityConsents,
                queue: .main
            ) { [weak self] _ in
                self?.applyCapabilityConsents(recordTransition: true)
            }
        }

        private func applyCapabilityConsents(recordTransition: Bool) {
            let localCaptureEnabled = capabilityConsents.isEnabled(.localComputerHistory) && !localRecordingHalted
            if localCaptureEnabled && !localCaptureRuntimeActive {
                let wasActive = localCaptureRuntimeActive
                localCaptureRuntimeActive = true
                // Preserve a manual pause across both global-pause recovery and updates.
                let retainManualPause = resumingGlobalPause && GoalongGlobalPause.load().recordingWasPaused
                if resumingGlobalPause {
                    continuityPreferences.manuallyPaused = retainManualPause
                } else if recordTransition {
                    continuityPreferences.manuallyPaused = false
                }
                let paused = continuityPreferences.manuallyPaused
                captureState.setManualPaused(paused, window: continuityPreferences.manualPause)
                captureHealthStore.setPaused(paused)
                if !paused { minuteSealer.start() }
                contextMonitor.start()
                checkPermissionsAndStartTap(forceRefresh: true)
                if recordTransition && !wasActive {
                    recorder.record(
                        kind: .recordingResumed,
                        message: "Computer History enabled by explicit consent"
                    )
                } else {
                    recorder.record(
                        kind: .recorderStarted,
                        message: "Goalong History started",
                        metadata: [
                            "storage": AppPaths.eventsDirectory.path,
                            "build_edition": GoalongBuildCapabilities.edition.rawValue,
                            "network_upload": GoalongBuildCapabilities.permitsRemoteVerification
                                && capabilityConsents.isEnabled(.remoteVerification)
                                && configManager.config.verificationEnabled == true
                                ? "opaque_commitments_only" : "disabled",
                            "verification_server": GoalongBuildCapabilities.permitsRemoteVerification
                                && capabilityConsents.isEnabled(.remoteVerification)
                                ? (configManager.config.verificationServerURL ?? "none")
                                : "disabled",
                            "device_trust_tier": deviceIdentityStartup.info.trustTier,
                            "raw_text_capture": "disabled",
                            "interface_version":
                                (Bundle.main.object(
                                    forInfoDictionaryKey: "CFBundleShortVersionString"
                                ) as? String) ?? "0.6.0-dev",
                        ]
                    )
                }
            } else if !localCaptureEnabled {
                let wasActive = localCaptureRuntimeActive
                localCaptureRuntimeActive = false
                permissionTimer?.invalidate()
                permissionTimer = nil
                eventTapMonitor.stop()
                contextMonitor.stop()
                captureState.setManualPaused(true)
                captureHealthStore.setPaused(true)
                if wasActive {
                    _ = minuteSealer.stopAndSeal()
                }
                if recordTransition && wasActive {
                    recorder.record(
                        kind: .recordingPaused,
                        message: "Computer History disabled by explicit consent"
                    )
                    recorder.flush()
                }
            }

            if capabilityConsents.isEnabled(.aiConversations) && !localRecordingHalted {
                agentActivityRuntime.start()
            } else {
                agentActivityRuntime.stop()
            }

            configureCallPresence()
            if !capabilityConsents.isEnabled(.calendar) { Task { await GoalongCalendarSource.shared.disable() } }
            configureScreenTimeDailyArchive()
            configureReadOnlyQueryServer()

            let analysisEnabled = GoalongBuildCapabilities.permitsRemoteAnalysis
                && capabilityConsents.isEnabled(.chatGPTAnalysis) && !localRecordingHalted
            if analysisEnabled {
                ChatGPTRecapRuntime.shared.start()
            } else {
                ChatGPTRecapRuntime.shared.stop()
            }

            configureUploader(for: configManager.config)
            let backgroundSourcesEnabled = hasEnabledBackgroundSources
            DispatchQueue.main.async {
                BackgroundContinuityController.shared.update(hasEnabledSources: backgroundSourcesEnabled)
            }
            dashboardViewModel.refreshEverything()
        }

        private func configureReadOnlyQueryServer() {
            guard readOnlyQueryServer == nil else { return }
            let server = GoalongReadOnlyQueryServer(
                rootDirectory: AppPaths.applicationSupportDirectory,
                screenTimeHandler: { [weak self] day, macOnly, selectedDeviceIDs in
                    guard let self, self.capabilityConsents.isEnabled(.appleScreenTime), !GoalongGlobalPause.isPaused(), let screenTimeRepository = self.screenTimeRepository else { throw FocusFailure.moduleDisabled }
                    return try GoalongQueryCLI.screenTimePayload(
                        day: day,
                        macOnly: macOnly,
                        selectedDeviceIDs: selectedDeviceIDs,
                        collectionProvider: { screenTimeRepository.collect(for: $0) },
                        currentMacProvider: { screenTimeRepository.currentMacDevice }
                    )
                },
                screenTimeRangeHandler: { [weak self] days in
                    guard let self, self.capabilityConsents.isEnabled(.appleScreenTime), !GoalongGlobalPause.isPaused(), let screenTimeRepository = self.screenTimeRepository else { throw FocusFailure.moduleDisabled }
                    return try GoalongQueryCLI.screenTimeRangePayload(
                        days: days,
                        dailyCollectionProvider: { screenTimeRepository.collect(for: $0) },
                        currentMacProvider: { screenTimeRepository.currentMacDevice }
                    )
                },
                focusHandler: { request in
                    if request.command == "focus watch" || request.command == "focus unwatch" {
                        let hub = try DispatchQueue.main.sync { () throws -> GoalongFocusStatusHub in
                            guard GoalongModuleStore.shared.isEnabled(.concentration) else { throw GoalongFocusError.moduleDisabled }
                            return try MainActor.assumeIsolated {
                                guard ConcentrationRuntime.shared.controller != nil else { throw GoalongFocusError.storageFailed }
                                return ConcentrationRuntime.shared.statusHub
                            }
                        }
                        guard let id = request.options["id"], UUID(uuidString: id) != nil, request.options.count <= 2,
                              request.body == nil, request.flags.isEmpty, request.options["cursor"].map({ $0.count <= 128 }) ?? true else { throw GoalongFocusError.invalidArgument }
                        if request.command == "focus unwatch" { hub.remove(id); return Data("{}".utf8) }
                        return try JSONEncoder().encode(hub.poll(id: id, cursor: request.options["cursor"]))
                    }
                    return try DispatchQueue.main.sync { try MainActor.assumeIsolated {
                        if request.command.hasPrefix("braise ") { return try BraiseRuntime.shared.handle(request) }
                        return try ConcentrationRuntime.shared.handle(request)
                    } }
                }
            )
            do {
                try server.start()
                readOnlyQueryServer = server
            } catch {
                server.stop()
                // The CLI broker stayed off: record a structured, shareable failure.
                SupportDiagnostics.shared.failure(error, component: .app)
            }
        }

        /// Uses the existing Goalong process to maintain one local file for the active day.
        /// Historical Apple stores are never opened by this timer or by subsequent readers.
        private func configureScreenTimeDailyArchive() {
            screenTimeArchiveTimer?.invalidate()
            screenTimeArchiveTimer = nil
            screenTimeMidnightTimer?.invalidate()
            screenTimeMidnightTimer = nil
            guard capabilityConsents.isEnabled(.appleScreenTime), !localRecordingHalted, screenTimeRepository != nil else {
                return
            }

            refreshCurrentScreenTimeDay()
            let interval: TimeInterval = 10 * 60
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                self?.refreshCurrentScreenTimeDay()
            }
            timer.tolerance = 60
            RunLoop.main.add(timer, forMode: .common)
            screenTimeArchiveTimer = timer
            installScreenTimeClockObservers()
            scheduleScreenTimeMidnightRefresh()
        }

        /// One last refresh just before midnight, re-armed after it fires, after a day or time zone change and after wake.
        private func scheduleScreenTimeMidnightRefresh() {
            screenTimeMidnightTimer?.invalidate()
            screenTimeMidnightTimer = nil
            guard screenTimeArchiveTimer != nil, let fireDate = ScreenTimeMidnightSchedule.fireDate(after: Date()) else { return }
            let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
                self?.refreshCurrentScreenTimeDay()
                self?.scheduleScreenTimeMidnightRefresh()
            }
            timer.tolerance = 0
            RunLoop.main.add(timer, forMode: .common)
            screenTimeMidnightTimer = timer
        }

        private func installScreenTimeClockObservers() {
            guard screenTimeClockObservers.isEmpty else { return }
            for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
                screenTimeClockObservers.append(NotificationCenter.default.addObserver(
                    forName: name, object: nil, queue: .main
                ) { [weak self] _ in
                    self?.scheduleScreenTimeMidnightRefresh()
                    self?.endPausesThatAreOver()
                })
            }
        }

        /// Sleep and quit can end the day's last refresh window: collect the active day now, bounded to a few seconds.
        private func flushCurrentScreenTimeDay(timeout: TimeInterval = 2.5) {
            guard capabilityConsents?.isEnabled(.appleScreenTime) == true, !localRecordingHalted,
                  let screenTimeRepository else { return }
            let finished = DispatchGroup()
            finished.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                _ = screenTimeRepository.collect(for: Date())
                finished.leave()
            }
            _ = finished.wait(timeout: .now() + timeout)
        }

        private func refreshCurrentScreenTimeDay() {
            guard capabilityConsents.isEnabled(.appleScreenTime), !localRecordingHalted,
                  let screenTimeRepository,
                  !screenTimeArchiveRefreshInFlight
            else { return }
            screenTimeArchiveRefreshInFlight = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                _ = screenTimeRepository.collect(for: Date())
                DispatchQueue.main.async {
                    self?.screenTimeArchiveRefreshInFlight = false
                }
            }
        }

        private func applyDailyRetentionCleanupIfNeeded(now: Date = Date()) {
            guard retentionCleanupGate.admit(now: now) else { return }
            retentionStore.applyCleanupAfterDrainingDerivedWriters(now: now)
        }

        private func installWorkspaceObservers() {
            let center = NSWorkspace.shared.notificationCenter
            // Session switching is not screen locking. Keep an independent gate
            // and still re-check WindowServer before each foreground observation.
            let distributed = DistributedNotificationCenter.default()
            for (name, unlocked) in [("com.apple.screenIsLocked", false), ("com.apple.screenIsUnlocked", true)] {
                screenLockObservers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    guard let self else { return }
                    if self.captureState.setScreenUnlocked(unlocked) {
                        self.recorder.record(kind: unlocked ? .sessionUnlocked : .sessionLocked,
                            message: unlocked ? "Screen unlocked" : "Screen locked")
                        self.contextMonitor.invalidatePresence()
                        self.recorder.flush()
                        if unlocked {
                            self.contextMonitor.resetAndSample()
                            self.checkPermissionsAndStartTap(forceRefresh: true)
                        }
                    }
                })
            }

            workspaceObservers.append(
                center.addObserver(
                    forName: NSWorkspace.didActivateApplicationNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    self?.contextMonitor.sampleNow()
                }
            )

            workspaceObservers.append(
                center.addObserver(
                    forName: NSWorkspace.sessionDidResignActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    guard let self else { return }
                    self.recorder.record(kind: .sessionLocked, message: "macOS user session became inactive")
                    self.captureState.setUserSessionActive(false)
                    self.contextMonitor.invalidatePresence()
                    self.recorder.flush()
                    self.menuBarController.updateStatus()
                }
            )

            workspaceObservers.append(
                center.addObserver(
                    forName: NSWorkspace.sessionDidBecomeActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    guard let self else { return }
                    self.captureState.setUserSessionActive(true)
                    self.recorder.record(kind: .sessionUnlocked, message: "macOS user session became active")
                    self.contextMonitor.resetAndSample()
                    self.checkPermissionsAndStartTap(forceRefresh: true)
                    self.refreshCurrentScreenTimeDay()
                }
            )

            workspaceObservers.append(
                center.addObserver(
                    forName: NSWorkspace.willSleepNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    guard let self else { return }
                    self.recorder.record(kind: .systemSleep, message: "Mac is going to sleep")
                    self.captureState.setSystemAwake(false)
                    self.contextMonitor.invalidatePresence()
                    self.recorder.flush()
                    self.flushCurrentScreenTimeDay()
                }
            )

            workspaceObservers.append(
                center.addObserver(
                    forName: NSWorkspace.didWakeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    guard let self else { return }
                    self.captureState.setSystemAwake(true)
                    self.recorder.record(kind: .systemWake, message: "Mac woke from sleep")
                    self.endPausesThatAreOver()
                    self.contextMonitor.resetAndSample()
                    self.checkPermissionsAndStartTap(forceRefresh: true)
                    self.refreshCurrentScreenTimeDay()
                    self.scheduleScreenTimeMidnightRefresh()
                }
            )

            workspaceObservers.append(
                center.addObserver(
                    forName: NSWorkspace.screensDidSleepNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    guard let self else { return }
                    if self.captureState.setDisplaysAwake(false) {
                        self.recorder.record(kind: .systemSleep, message: "Displays went to sleep")
                        self.contextMonitor.invalidatePresence()
                        self.recorder.flush()
                    }
                }
            )

            workspaceObservers.append(
                center.addObserver(
                    forName: NSWorkspace.screensDidWakeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    guard let self else { return }
                    if self.captureState.setDisplaysAwake(true) {
                        self.recorder.record(kind: .systemWake, message: "Displays woke")
                        self.contextMonitor.resetAndSample()
                        self.checkPermissionsAndStartTap(forceRefresh: true)
                    }
                }
            )
        }

        private func anotherInstanceIsRunning() -> Bool {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            return
                NSRunningApplication
                .runningApplications(withBundleIdentifier: ProductIdentity.bundleIdentifier)
                .contains { $0.processIdentifier != currentPID && !$0.isTerminated }
        }

        /// T-059 lot 5: asks once, installed Goalong only, whether Goalong may reopen after a forced quit. Only « OK »
        /// lets the client register the service for it; a refusal is remembered and nothing reopens Goalong.
        @MainActor private func askContinuityConsentIfNeeded() {
            guard !GoalongGuardFiles.isGuardRelaunch,
                  GuardContinuityConsent.shouldAsk(allowed: GoalongGuardGate.continuityAllowed,
                                                   defaults: GuardConsent.standardDefaults) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated {
                    let defaults = GuardConsent.standardDefaults
                    guard !GuardContinuityConsent.isAnswered(defaults) else { return }
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    let alert = NSAlert()
                    alert.messageText = GuardContinuityConsent.title
                    alert.informativeText = GuardContinuityConsent.text
                    alert.addButton(withTitle: GuardContinuityConsent.accept)
                    alert.addButton(withTitle: GuardContinuityConsent.decline)
                    GuardContinuityConsent.record(defaults, accepted: alert.runInSight() == .alertFirstButtonReturn)
                    BlockingRuntime.shared.syncContinuity()
                }
            }
        }

        private func presentFatalError(_ error: Error) {
            // T-059 lot 5: « Quitter » here is the member's own quit. Outside a severe block it leaves `user_quit`
            // (and removes `guard-continuity` after it), so the guard does not reopen a launch that cannot start.
            // During a severe block nothing changes: the guard keeps reopening Goalong until the block ends.
            if !GoalongGuardFiles.standard.markerExists() { userQuitConfirmed = true }
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = NSAlert(error: error)
            alert.messageText = "Goalong n’a pas pu démarrer"
            alert.informativeText = StorageHealth.failureKind(for: error) == .diskFull
                ? "Le disque est plein. Libérez de l’espace puis relancez Goalong : votre historique n’a pas été modifié."
                : "Votre historique n’a pas été modifié. Envoyez un rapport pour qu’on puisse corriger le problème, puis relancez Goalong."
            alert.addButton(withTitle: "Signaler le problème…")
            alert.addButton(withTitle: "Quitter")
            if alert.runInSight() == .alertFirstButtonReturn {
                Task { @MainActor in
                    SupportRequestController.shared.present { NSApplication.shared.terminate(nil) }
                }
            } else { NSApplication.shared.terminate(nil) }
        }
    }
#endif
