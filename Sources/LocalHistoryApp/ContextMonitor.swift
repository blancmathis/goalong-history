#if os(macOS)
    import AppKit
    import ApplicationServices
    import Carbon
    import CoreGraphics
    import Foundation
    import LocalHistoryCore

    final class ContextMonitor {
        struct ContextTransition {
            let kind: LocalHistoryCore.EventKind
            let changedFields: [String]
        }

        private let provider: ContextProvider
        private let recorder: EventRecorder
        private let state: CaptureState
        private let configManager: ConfigManager
        private let captureHealth: CaptureHealthStore
        private let semanticContextStore: SemanticContextStore
        private let memoryStore: LocalActivityMemoryStore

        var concentrationSink: ((FocusObservation) -> Void)?
        var blockingSink: ((BlockingObservation) -> Void)?
        var blockingKeywords: (() -> [String])? {
            get { provider.blockingKeywords }
            set { provider.blockingKeywords = newValue }
        }
        var blockingWindowTitleFilters: (() -> [String: [BlockWindowTitleFilter]])? {
            get { provider.blockingWindowTitleFilters }
            set { provider.blockingWindowTitleFilters = newValue }
        }
        private(set) var blockingObservationEnabled = false
        private var historyRequested = false
        func setBlockingObservationEnabled(_ enabled: Bool) {
            guard enabled != blockingObservationEnabled else { return }
            provider.invalidateBlocking()
            provider.invalidateHistory()
            sampleGeneration = UUID(); sampleJobs.removeAll()
            blockingRequestID = nil
            mixedBlockingJobs.removeAll()
            blockingObservationEnabled = enabled
            accessibilityEventMonitor?.observesApplicationLaunches = enabled
            if enabled {
                pollingIsActive = true
                accessibilityEventMonitor?.start()
                sampleNow()
            } else if !historyRequested {
                pollingIsActive = false; timer?.invalidate(); timer = nil
                accessibilityEventMonitor?.stop()
            } else { accessibilityEventMonitor?.start(); scheduleNextPoll() }
        }
        static func usesBlockingOnlyLane(capturing: Bool, blockingEnabled: Bool) -> Bool { blockingEnabled && !capturing }
        private var timer: Timer?
        private var accessibilityEventMonitor: AccessibilityEventMonitor?
        private var previous: ContextSnapshot?
        /// Secure Input already written to history; independent of `latestSnapshot`, which may be nil.
        private var secureInputReported = false
        /// Since when Secure Input stops the history without a break. macOS holds it for the whole Mac while one password field is open.
        private var secureInputSince: Date?
        private var lastHeartbeat = Date.distantPast
        private var sampleGeneration = UUID()
        private var sampleJobs = Set<UUID>()
        private let jevVisibleContext = JevVisibleContextSampler()
        private var lastForegroundEvidence: ForegroundActivityEvidence?
        private var lastPresenceActive: Bool?
        private var lastIdleLimit: Int?
        private var observationUnavailable = false
        private var pollingIsActive = false
        private var scheduledPollInProgress = false
        private var blockingRequestID: UUID?
        private var mixedBlockingJobs = Set<UUID>()
        private var consecutiveCaptureFailures = 0
        /// Uptime of the last complete history sample. Nil = the next poll takes one.
        private var lastHistorySample: TimeInterval?
        private var lastForegroundKey: ForegroundKey?

        private let hostGate: HostCaptureGate
        private var sessionObserver: NSObjectProtocol?
        private let snapshotLock = NSLock()
        private var _latestSnapshot: ContextSnapshot?

        var latestSnapshot: ContextSnapshot? {
            snapshotLock.lock()
            defer { snapshotLock.unlock() }
            return _latestSnapshot
        }

        init(
            provider: ContextProvider,
            recorder: EventRecorder,
            state: CaptureState,
            configManager: ConfigManager,
            permissions: PermissionManager,
            captureHealth: CaptureHealthStore,
            semanticContextStore: SemanticContextStore,
            memoryStore: LocalActivityMemoryStore,
            hostGate: HostCaptureGate = .live
        ) {
            self.hostGate = hostGate
            self.provider = provider
            self.recorder = recorder
            self.state = state
            self.configManager = configManager
            self.captureHealth = captureHealth
            self.semanticContextStore = semanticContextStore
            self.memoryStore = memoryStore
            accessibilityEventMonitor = AccessibilityEventMonitor(
                isAccessibilityAvailable: { [weak self, weak permissions] in
                    permissions?.currentStatus.accessibilityUsable == true || (self?.blockingObservationEnabled == true && GoalongAccessibilityTrust.isTrusted)
                },
                onChange: { [weak self] trigger in
                    self?.sampleNow { snapshot in
                        guard let snapshot else { return }
                        ActivityAnalysisRuntime.shared.captureObservedContext(trigger: trigger, context: snapshot)
                    }
                }
            )
            accessibilityEventMonitor?.onApplication = { [weak self] app in
                guard let self, self.blockingObservationEnabled else { return }
                // Launches may be background launches: enforce app rules immediately, without reading a URL.
                self.blockingSink?(BlockingObservation(bundleIdentifier: app.bundleIdentifier ?? "", pid: app.processIdentifier,
                    windowFrame: nil, isBrowser: BlockingRules.isKnownBrowser(app.bundleIdentifier, configured: self.configManager.config.browserBundleIdentifiers), url: nil, privateWindow: false, at: Date(),
                    regular: app.activationPolicy == .regular, sessionAvailable: ForegroundSessionAvailability.isAvailable(), idleSeconds: 121,
                    isForeground: app.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier, isActivation: true))
            }
            // A lock that no notification told: the gap is marked now, not at the next poll.
            sessionObserver = NotificationCenter.default.addObserver(forName: .goalongSessionFoundClosed, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.pollingIsActive else { return }
                self.resetAndSample()
            }
        }

        deinit { if let sessionObserver { NotificationCenter.default.removeObserver(sessionObserver) } }

        func start() {
            stop()
            historyRequested = true
            pollingIsActive = true
            sampleNow()
            ActivityAnalysisRuntime.shared.start(
                recorder: recorder,
                state: state,
                configManager: configManager,
                currentContext: { [weak self] completion in
                    guard let self else { completion(nil); return }
                    // Semantic text capture is privacy-sensitive. A failed fresh probe
                    // must not fall back to a previously safe window or URL.
                    self.requestEvidence(completion: completion)
                },
                semanticContextStore: semanticContextStore,
                memoryStore: memoryStore
            )
            accessibilityEventMonitor?.start()
        }

        /// Recover only the existing in-process monitor. The caller must check
        /// source consent, pause, and session state before requesting recovery.
        func ensureRunning() {
            if !pollingIsActive {
                Diagnostics.write("Recovering the in-process context monitor")
                start()
            } else if timer?.isValid != true && !scheduledPollInProgress {
                scheduleNextPoll()
            }
        }

        func stop() {
            historyRequested = false
            secureInputSince = nil
            pollingIsActive = blockingObservationEnabled
            invalidatePresence()
            if !blockingObservationEnabled { accessibilityEventMonitor?.stop() }
            timer?.invalidate()
            timer = nil
            ActivityAnalysisRuntime.shared.stop()
            if blockingObservationEnabled { scheduleNextPoll() }
        }

        func invalidatePresence() {
            sampleGeneration = UUID()
            sampleJobs.removeAll()
            provider.invalidateHistory()
            concentrationSink?(FocusObservation(at: Date(), observing: false))
            previous = nil
            secureInputReported = false
            setLatest(nil)
            jevVisibleContext.invalidate()
            lastForegroundEvidence = nil
            lastPresenceActive = nil
            lastIdleLimit = nil
            lastHeartbeat = .distantPast
            lastHistorySample = nil
            JevIngress.shared.boundary()
        }

        func resetAndSample() {
            invalidatePresence()
            sampleNow()
        }

        private func markObservationUnavailable() {
            invalidatePresence()
            if !observationUnavailable {
                recorder.record(kind: .recorderHealth, metadata: ["observation_gap": "true"])
            }
            observationUnavailable = true
        }

        private func scheduleNextPoll() {
            // Preserve the one-shot cadence: a slow blocking read cannot build
            // an unbounded queue of missed polls behind the reserved reader.
            guard blockingRequestID == nil, mixedBlockingJobs.isEmpty,
                  blockingObservationEnabled || sampleJobs.isEmpty else { return }
            timer?.invalidate()
            let configuredInterval = Double(configManager.config.pollIntervalMilliseconds) / 1_000.0
            let eventDrivenCoverageAvailable = accessibilityEventMonitor?.hasReliableEventCoverage == true
                && consecutiveCaptureFailures == 0
            let blockingSessionAvailable = !blockingObservationEnabled || hostGate.sessionAvailable()
            guard pollingIsActive,
                  let interval = blockingObservationEnabled ? Self.blockingPollInterval(
                idleSeconds: idleSeconds(),
                sessionAvailable: blockingSessionAvailable
            ) : Self.nextPollInterval(
                configuredInterval: configuredInterval,
                idleSeconds: idleSeconds(),
                isCapturing: historyRequested && state.isCapturing,
                // Secure Input without a prior snapshot leaves no snapshot to carry the reason.
                suppressionReason: latestSnapshot?.suppressionReason ?? (secureInputReported ? .secureInput : nil),
                eventDrivenCoverageAvailable: eventDrivenCoverageAvailable
            ) else {
                timer = nil
                return
            }
            // A locked session or sleeping displays have no foreground to heartbeat.
            let boundedInterval = !blockingSessionAvailable ? interval : min(ForegroundUsageObservation.heartbeatInterval,
                (JevIngress.shared.isEnabled || lastForegroundEvidence != nil)
                    ? min(interval, JevIngress.shared.isEnabled ? JevIngress.foregroundSampleInterval : ForegroundActivityProbe.interval) : interval)
            let timer = Timer(timeInterval: boundedInterval, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.timer = nil
                if self.blockingObservationEnabled {
                    // History may still own its one pending sample. The fallback
                    // blocking poll only depends on its reserved reader finishing.
                    // Between two history samples it reads only what blocking needs.
                    if self.sampleJobs.isEmpty, self.historySampleIsDue() { self.sampleNow() }
                    else { self.requestBlockingPoll() }
                } else {
                    self.scheduledPollInProgress = true
                    self.sampleNow { _ in
                        self.scheduledPollInProgress = false
                        self.scheduleNextPoll()
                    }
                }
            }
            // Give macOS a small coalescing window while keeping the fallback refresh
            // comfortably below one minute even after timer tolerance.
            timer.tolerance = min(1.0, interval * 0.1)
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        private func requestBlockingPoll() {
            guard blockingObservationEnabled, blockingRequestID == nil, mixedBlockingJobs.isEmpty else { return }
            let requestID = UUID()
            blockingRequestID = requestID
            provider.requestBlocking { [weak self] observation in
                guard let self, self.blockingRequestID == requestID else { return }
                self.blockingRequestID = nil
                if self.blockingObservationEnabled, let observation {
                    self.blockingSink?(observation)
                    // Another app, window or address: history reads it now, not at its next turn.
                    if self.foregroundChanged(observation), self.historyRequested, self.sampleJobs.isEmpty { self.sampleNow(); return }
                }
                self.scheduleNextPoll()
            }
        }

        private struct ForegroundKey: Equatable { let pid: Int32, window: Int, url: String?, privateWindow: Bool }
        private func foregroundChanged(_ observation: BlockingObservation) -> Bool {
            let key = ForegroundKey(pid: observation.pid, window: observation.windowIdentity, url: observation.url,
                                    privateWindow: observation.privateWindow)
            defer { lastForegroundKey = key }
            guard let last = lastForegroundKey, last != key else { return false }
            lastHistorySample = nil
            return true
        }

        /// The blocking poll (0.75 s) used to read the whole history context each time. History keeps its own cadence,
        /// the one it has without blocking; AX events and a changed foreground still sample at once. Any state other
        /// than a plain running capture is due: `sampleNow` handles pauses, locks, secure input and failures.
        private func historySampleIsDue() -> Bool {
            guard let last = lastHistorySample, historyRequested, state.isCapturing, !provider.historyPrivacyStopped,
                  !observationUnavailable, let current = latestSnapshot, current.suppressionReason == nil,
                  hostGate.sessionAvailable(), !hostGate.secureInput(),
                  let interval = Self.nextPollInterval(
                      configuredInterval: Double(configManager.config.pollIntervalMilliseconds) / 1_000,
                      idleSeconds: idleSeconds(), isCapturing: true, suppressionReason: nil,
                      eventDrivenCoverageAvailable: accessibilityEventMonitor?.hasReliableEventCoverage == true && consecutiveCaptureFailures == 0)
            else { return true }
            return Self.historySampleIsDue(elapsed: ProcessInfo.processInfo.systemUptime - last, interval: interval,
                                           jevEnabled: JevIngress.shared.isEnabled)
        }

        static func historySampleIsDue(elapsed: TimeInterval, interval: TimeInterval, jevEnabled: Bool) -> Bool {
            elapsed < 0 || elapsed >= min(interval, jevEnabled ? JevIngress.foregroundSampleInterval : ForegroundActivityProbe.interval)
        }

        static let blockingActivePollInterval: TimeInterval = 0.75
        /// Safety net only: unlock, session and display wake call `resetAndSample()`,
        /// which samples at once and restarts the fast cadence.
        static let blockingSuspendedPollInterval: TimeInterval = 60

        /// Fallback poll while blocking observation is on. App activation, launches and AX
        /// title/focus events stay immediate, so the poll only covers missed events: it keeps
        /// 0.75 s after input in the last 15 s, backs off when the user is idle (with or without
        /// AX coverage: an idle user starts nothing new to block), and nearly stops while the
        /// session is locked or every display sleeps.
        static func blockingPollInterval(
            idleSeconds: TimeInterval,
            sessionAvailable: Bool
        ) -> TimeInterval {
            guard sessionAvailable else { return blockingSuspendedPollInterval }
            let idle = max(0, idleSeconds)
            if idle < 15 { return blockingActivePollInterval }
            if idle < 60 { return 2 }
            return 5
        }

        /// The event tap, workspace notifications and AX observers remain immediate.
        /// This timer is only their fallback, so it backs off when the user is idle. During
        /// active input it keeps the configured cadence only without reliable AX coverage;
        /// with coverage, AX events report the changes and the poll stays at 2 s or slower.
        static func nextPollInterval(
            configuredInterval: TimeInterval,
            idleSeconds: TimeInterval,
            isCapturing: Bool,
            suppressionReason: SuppressionReason?,
            eventDrivenCoverageAvailable: Bool
        ) -> TimeInterval? {
            let base = min(45.0, max(0.25, configuredInterval))
            guard isCapturing else { return nil }

            switch suppressionReason {
            case .accessibilityUnavailable, .sessionUnavailable:
                // The permission watchdog already performs a cached-status recovery
                // check every three seconds. Sampling foreground context faster cannot
                // succeed while AX/session access is absent and only creates wakeups.
                return min(5.0, max(base, 3.0))
            case .secureInput:
                return min(5.0, max(base, 1.0))
            default:
                break
            }
            let idle = max(0, idleSeconds)
            guard eventDrivenCoverageAvailable else {
                if idle < 15 { return base }
                if idle < 60 { return min(45.0, max(base, 2.0)) }
                return min(45.0, max(base, 5.0))
            }

            if idle < 15 { return min(45.0, max(base, 2.0)) }
            if idle < 60 { return min(45.0, max(base, 5.0)) }
            if idle < 300 { return min(45.0, max(base, 15.0)) }
            return min(45.0, max(base, 30.0))
        }

        func sampleNow(completion: @escaping (ContextSnapshot?) -> Void = { _ in }) {
            let generation = sampleGeneration, jobID = UUID()
            sampleJobs.insert(jobID)
            var completed = false
            let finish: (ContextSnapshot?) -> Void = { snapshot in
                guard !completed else { return }; completed = true
                self.sampleJobs.remove(jobID)
                completion(snapshot)
                if self.pollingIsActive, !self.scheduledPollInProgress { self.scheduleNextPoll() }
            }
            var focusSample = FocusObservation(at: Date(), observing: false)
            if blockingObservationEnabled && (!historyRequested || !state.isCapturing || provider.historyPrivacyStopped || !hostGate.sessionAvailable() || hostGate.secureInput()) {
                reportHistoryGapBesideBlocking()
                guard blockingRequestID == nil else { finish(nil); return }
                let requestID = UUID()
                blockingRequestID = requestID
                provider.requestBlocking { [weak self] observation in
                    guard let self, self.blockingRequestID == requestID else { finish(nil); return }
                    self.blockingRequestID = nil
                    if self.blockingObservationEnabled, let observation { self.blockingSink?(observation) }
                    finish(nil)
                }
                // Blocking-only retains no history snapshot and never calls a history consumer.
                concentrationSink?(focusSample)
                return
            }
            var publishesFocusSynchronously = true
            defer { if publishesFocusSynchronously { concentrationSink?(focusSample) } }
            guard historyRequested, state.isCapturing else {
                invalidatePresence(); finish(nil); return
            }
            guard hostGate.sessionAvailable() else {
                focusSample.observing = true; focusSample.available = false
                markObservationUnavailable(); finish(nil); return
            }
            if hostGate.secureInput() { finish(noteSecureInput()); return }
            publishesFocusSynchronously = false
            secureInputReported = false; secureInputSince = nil
            let blockingID = blockingObservationEnabled ? UUID() : nil
            if let blockingID { mixedBlockingJobs.insert(blockingID) }
            provider.requestCaptureOutcome(blockingSink: blockingObservationEnabled ? { [weak self] observation in
                guard let self, self.blockingObservationEnabled, let blockingID, self.mixedBlockingJobs.contains(blockingID) else { return }
                _ = self.foregroundChanged(observation)
                self.blockingSink?(observation)
            } : nil, includePresence: true, blockingCompletion: { [weak self] in
                guard let self, let blockingID, self.mixedBlockingJobs.remove(blockingID) != nil else { return }
                self.scheduleNextPoll()
            }) { [weak self] outcome in
                guard let self, self.sampleGeneration == generation else { finish(nil); return }
                guard let captured = outcome.snapshot else {
                    // Obsolescence/admission refusal is terminal for this ticket,
                    // not evidence that the newer foreground authority is broken.
                    guard case .unavailable = outcome else { finish(nil); return }
                    self.markObservationUnavailable()
                    self.consecutiveCaptureFailures = min(self.consecutiveCaptureFailures + 1, 1_000)
                    self.captureHealth.markAXFailure()
                    JevIngress.shared.boundary()
                    finish(nil); return
                }
                finish(self.publish(captured))
            }
        }

        /// Secure Input is on: keeps the application only, and writes one line for the whole time it lasts.
        private func noteSecureInput() -> ContextSnapshot? {
            sampleGeneration = UUID(); sampleJobs.removeAll()
            provider.invalidateHistory(); lastForegroundEvidence = nil
            let safeContext = latestSnapshot.map { current in
                ContextSnapshot(
                    app: current.app,
                    window: nil,
                    focusedElement: nil,
                    url: nil,
                    suppressionReason: .secureInput,
                    privacyRevision: current.privacyRevision, globalPauseRevision: current.globalPauseRevision
                )
            }
            if previous?.suppressionReason != .secureInput, !secureInputReported {
                recorder.record(kind: .captureSuppressed, context: safeContext, suppressionReason: .secureInput)
            }
            secureInputReported = true
            if secureInputSince == nil { secureInputSince = Date() }
            setLatest(safeContext)
            lastPresenceActive = nil
            JevIngress.shared.boundary()
            previous = safeContext
            consecutiveCaptureFailures = 0
            captureHealth.setSuppression(.secureInput)
            return safeContext
        }

        /// With blocking on, the sample ends in the blocking lane: a locked session or Secure Input must still
        /// leave its mark in the history, else the hole has no cause and the app keeps saying it records.
        private func reportHistoryGapBesideBlocking() {
            guard state.isCapturing, historyRequested, !provider.historyPrivacyStopped else { secureInputSince = nil; return }
            guard hostGate.sessionAvailable() else {
                if !observationUnavailable || secureInputReported { markObservationUnavailable() }
                secureInputSince = nil
                return
            }
            if hostGate.secureInput(), !secureInputReported || secureInputSince == nil { _ = noteSecureInput() }
        }

        /// A password typed takes seconds. After two minutes, a forgotten prompt silently stops the history: the app says so.
        static let secureInputStuckSeconds: TimeInterval = 120
        func secureInputIsStuck(now: Date = Date()) -> Bool {
            guard state.isCapturing, let since = secureInputSince else { return false }
            return now.throttleElapsed(since: since) >= Self.secureInputStuckSeconds
        }

        private func publish(_ captured: ContextSnapshot) -> ContextSnapshot? {
            var focusSample = FocusObservation(at: Date(), observing: false)
            defer { concentrationSink?(focusSample) }
            consecutiveCaptureFailures = 0
            observationUnavailable = false
            guard let presence = captured.foregroundUsage else { return nil }
            let observedAt = presence.observedAt
            let observedIdleSeconds = presence.idleSeconds
            guard state.isCapturing, hostGate.sessionAvailable(),
                  !hostGate.secureInput() else {
                markObservationUnavailable(); return nil
            }
            let current = captured.withForegroundUsage(presence)
            setLatest(current)
            let evidence = presence.evidence
            JevIngress.shared.observeContext(current, foregroundEvidence: evidence, presence: presence)
            jevVisibleContext.observe(current, presence: presence) { [weak self] completion in
                guard let self else { completion(nil); return }
                self.requestEvidence(completion: completion)
            }
            captureHealth.setSuppression(current.suppressionReason)
            if current.suppressionReason == .accessibilityUnavailable {
                captureHealth.markAXFailure()
            } else if current.suppressionReason == nil, provider.lastCaptureProvedExternalAX {
                captureHealth.markAXSuccess(urlAvailable: current.url != nil)
            }

            if let reason = current.suppressionReason {
                lastForegroundEvidence = nil
                if previous?.suppressionReason != reason || previous?.app != current.app {
                    recorder.record(
                        kind: .captureSuppressed,
                        context: current,
                        suppressionReason: reason,
                        message: suppressionMessage(for: reason)
                    )
                }
                previous = current
                return current
            }

            if let previousReason = previous?.suppressionReason {
                recorder.record(
                    kind: .captureResumed,
                    context: current,
                    message: "Capture resumed after \(previousReason.rawValue)"
                )
            }

            if concentrationSink != nil {
                let label = GoalongWorkContext.Label(application: current.app.name, bundleIdentifier: current.app.bundleIdentifier,
                    host: current.url?.host, title: GoalongWorkContext.displayTitle(current.window?.title))
                let assignment = MainActor.assumeIsolated { GoalongWorkStore.shared.verdicts.assignment(for: label.key) }
                focusSample = FocusObservation(at: observedAt, observing: true, available: true, idleSeconds: observedIdleSeconds, context: label.key, verdict: assignment?.verdict, task: assignment?.task)
            }
            let activityMetadata = presence.metadata(at: observedAt)
            if let transition = Self.contextTransition(from: previous, to: current) {
                recorder.record(
                    kind: transition.kind,
                    context: current,
                    metadata: activityMetadata.merging([
                        "computer_history.context_changes": transition.changedFields.joined(separator: ","),
                    ]) { _, new in new },
                    timestamp: observedAt
                )
            }

            // A configurable diagnostic heartbeat must never create holes in time
            // accounting. One fresh sample every <=30s also covers quiet reading.
            let heartbeatInterval = Self.heartbeatInterval(configuredSeconds: configManager.config.heartbeatSeconds)
            if evidence != lastForegroundEvidence || presence.isActive != lastPresenceActive
                || presence.idleLimitSeconds != lastIdleLimit
                || observedAt.throttleElapsed(since: lastHeartbeat) >= heartbeatInterval {
                recorder.record(
                    kind: .heartbeat,
                    context: current,
                    metadata: activityMetadata,
                    timestamp: observedAt
                )
                lastHeartbeat = observedAt
            }
            lastForegroundEvidence = evidence
            lastPresenceActive = presence.isActive
            lastIdleLimit = presence.idleLimitSeconds

            previous = current
            lastHistorySample = ProcessInfo.processInfo.systemUptime
            return current
        }

        static func heartbeatInterval(configuredSeconds: Int) -> TimeInterval {
            min(ForegroundUsageObservation.heartbeatInterval, TimeInterval(max(10, configuredSeconds)))
        }

        /// One context sample can change application, window, URL and focused element
        /// simultaneously. The selected event already carries the complete resulting
        /// context, so persisting four near-identical rows adds write volume without
        /// adding evidence. Keep the most informative transition kind and record every
        /// changed dimension as compact metadata.
        static func contextTransition(
            from previous: ContextSnapshot?,
            to current: ContextSnapshot
        ) -> ContextTransition? {
            var changedFields: [String] = []
            if previous?.app != current.app {
                changedFields.append("application")
            }
            if previous?.window != current.window {
                changedFields.append("window")
            }
            if previous?.url != current.url, current.url != nil {
                changedFields.append("url")
            }
            if previous?.focusedElement != current.focusedElement {
                changedFields.append("focus")
            }

            let kind: LocalHistoryCore.EventKind?
            if changedFields.contains("application") {
                kind = .applicationActivated
            } else if changedFields.contains("window") {
                kind = .windowChanged
            } else if changedFields.contains("url") {
                kind = .urlChanged
            } else if changedFields.contains("focus") {
                kind = .focusChanged
            } else {
                kind = nil
            }

            return kind.map { ContextTransition(kind: $0, changedFields: changedFields) }
        }

        private func setLatest(_ snapshot: ContextSnapshot?) {
            snapshotLock.lock()
            _latestSnapshot = snapshot
            snapshotLock.unlock()
        }

        private func requestEvidence(completion: @escaping (AXContextEvidence?) -> Void) {
            sampleNow { [weak self] snapshot in
                completion(snapshot.map { AXContextEvidence(snapshot: $0, boundary: self?.provider.lastCaptureBoundary) })
            }
        }

        private func suppressionMessage(for reason: SuppressionReason) -> String {
            switch reason {
            case .privateBrowserWindow:
                return "Browser activity suppressed because a private-mode marker was detected"
            case .excludedApplication:
                return "Application excluded by configuration"
            case .excludedDomain:
                return "Website excluded by configuration"
            case .secureInput:
                return "Secure input active"
            case .sessionUnavailable:
                return "User session unavailable"
            case .manualPause:
                return "Capture manually paused"
            case .accessibilityUnavailable:
                return "Accessibility permission unavailable"
            }
        }

        func recordFocusLimit(_ mark: FocusLimitMark) {
            guard historyRequested, state.isCapturing, !provider.historyPrivacyStopped else { return }
            recorder.record(kind: .diagnostic, metadata: ["goalong.focus.limit": mark.kind, "goalong.focus.period": mark.period], timestamp: mark.at)
        }
        private func idleSeconds() -> Double {
            hostGate.secondsSinceLastInput()
        }
    }
#endif

#if os(macOS) && DEBUG
// Test fixture: configure observation without installing app/AX observers.
extension ContextMonitor {
    func configureForAdversarialReview(blocking: Bool, polling: Bool) {
        historyRequested = true
        blockingObservationEnabled = blocking
        pollingIsActive = polling
        if !polling { timer?.invalidate(); timer = nil }
    }
    var hasPollForAdversarialReview: Bool { timer != nil }
    var pollDelayForAdversarialReview: TimeInterval? { timer.map { $0.fireDate.timeIntervalSinceNow } }
}
#endif
