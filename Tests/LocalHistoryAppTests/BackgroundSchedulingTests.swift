#if os(macOS)
    import ApplicationServices
    import Foundation
    import LocalHistoryCore
    import XCTest
    @testable import LocalHistoryApp

    final class BackgroundSchedulingTests: XCTestCase {
        func testBrowserProcessCacheIsBoundedAndUsesLRUEviction() {
            var cache = BoundedProcessIdentifierCache(capacity: 3)
            cache.insert(1)
            cache.insert(2)
            cache.insert(3)
            cache.insert(1)
            cache.insert(4)

            XCTAssertEqual(cache.count, 3)
            XCTAssertTrue(cache.contains(1))
            XCTAssertFalse(cache.contains(2))
            XCTAssertTrue(cache.contains(3))
            XCTAssertTrue(cache.contains(4))
        }

        func testActivityAnalysisUsesTenMinuteBackgroundCadenceAndNoDisabledRichTimer() {
            XCTAssertEqual(ActivityAnalysisRuntime.backgroundRefreshInterval, 10 * 60)
            XCTAssertFalse(
                ActivityAnalysisRuntime.shouldScheduleRichContextTimer(
                    started: true,
                    enabled: false
                )
            )
            XCTAssertTrue(
                ActivityAnalysisRuntime.shouldScheduleRichContextTimer(
                    started: true,
                    enabled: true
                )
            )
        }

        func testPeriodicRichContextBacksOffAtRestButStaysImmediateDuringWork() {
            XCTAssertEqual(
                ActivityAnalysisRuntime.nextRichContextInterval(
                    configuredInterval: 15,
                    idleSeconds: 2
                ),
                15
            )
            XCTAssertEqual(
                ActivityAnalysisRuntime.nextRichContextInterval(
                    configuredInterval: 15,
                    idleSeconds: 20
                ),
                30
            )
            XCTAssertEqual(
                ActivityAnalysisRuntime.nextRichContextInterval(
                    configuredInterval: 15,
                    idleSeconds: 90
                ),
                60
            )
            XCTAssertEqual(
                ActivityAnalysisRuntime.nextRichContextInterval(
                    configuredInterval: 15,
                    idleSeconds: 600
                ),
                120
            )
            XCTAssertEqual(
                ActivityAnalysisRuntime.nextRichContextInterval(
                    configuredInterval: 500,
                    idleSeconds: .infinity
                ),
                120
            )
        }

        func testKnownBrowserSkipsRedundantCapabilityTreeProbe() {
            XCTAssertTrue(
                ContextProvider.shouldProbeBrowserCapability(
                    isKnownBrowser: false,
                    capturesURLs: true
                )
            )
            XCTAssertFalse(
                ContextProvider.shouldProbeBrowserCapability(
                    isKnownBrowser: true,
                    capturesURLs: true
                )
            )
            XCTAssertFalse(
                ContextProvider.shouldProbeBrowserCapability(
                    isKnownBrowser: false,
                    capturesURLs: false
                )
            )
        }

        func testFastInputPrivacySkipsBrowserChromeWalkForOrdinaryWebWrappers() {
            XCTAssertFalse(
                ContextProvider.shouldProbeWebPrivacyOnInput(
                    isWebContainer: true,
                    privateWindowCapable: false,
                    hasDomainRules: false
                )
            )
            XCTAssertTrue(
                ContextProvider.shouldProbeWebPrivacyOnInput(
                    isWebContainer: true,
                    privateWindowCapable: true,
                    hasDomainRules: false
                )
            )
            XCTAssertTrue(
                ContextProvider.shouldProbeWebPrivacyOnInput(
                    isWebContainer: true,
                    privateWindowCapable: false,
                    hasDomainRules: true
                )
            )
            XCTAssertFalse(
                ContextProvider.shouldProbeWebPrivacyOnInput(
                    isWebContainer: false,
                    privateWindowCapable: true,
                    hasDomainRules: true
                )
            )
        }

        func testAccessibilityValueStormWaitsForQuietButStructuralChangesStayFast() {
            XCTAssertEqual(
                AccessibilityEventMonitor.debounceDelay(
                    for: [kAXValueChangedNotification as String]
                ),
                1.4,
                accuracy: 0.001
            )
            XCTAssertEqual(
                AccessibilityEventMonitor.debounceDelay(
                    for: [
                        kAXValueChangedNotification as String,
                        kAXFocusedWindowChangedNotification as String,
                    ]
                ),
                0.18,
                accuracy: 0.001
            )
        }

        func testAccessibilityObserverSleepsWhileCachedPermissionIsUnavailable() {
            let unavailable = AccessibilityEventMonitor(
                isAccessibilityAvailable: { false },
                onChange: { _ in }
            )
            let available = AccessibilityEventMonitor(
                isAccessibilityAvailable: { true },
                onChange: { _ in }
            )

            XCTAssertFalse(unavailable.canAttemptAttachment)
            XCTAssertTrue(available.canAttemptAttachment)
        }

        func testRecentOwnedSemanticCaptureSuppressesRedundantObservedTreeWalk() {
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            XCTAssertFalse(
                ActivityAnalysisRuntime.shouldAttemptObservedContextCapture(
                    lastCaptureAt: now.addingTimeInterval(-1.99),
                    now: now
                )
            )
            XCTAssertTrue(
                ActivityAnalysisRuntime.shouldAttemptObservedContextCapture(
                    lastCaptureAt: now.addingTimeInterval(-2),
                    now: now
                )
            )
            XCTAssertTrue(
                ActivityAnalysisRuntime.shouldAttemptObservedContextCapture(
                    lastCaptureAt: nil,
                    now: now
                )
            )
            XCTAssertTrue(
                ActivityAnalysisRuntime.observedContextUsesRecentCaptureCooldown(
                    trigger: "ax:value_changed+selected_text_changed"
                )
            )
            XCTAssertFalse(
                ActivityAnalysisRuntime.observedContextUsesRecentCaptureCooldown(
                    trigger: "ax:focused_element_changed"
                )
            )
        }

        func testContextPollingPreservesConfiguredCadenceDuringActiveInputWithoutCoverage() {
            XCTAssertEqual(
                ContextMonitor.nextPollInterval(
                    configuredInterval: 0.65,
                    idleSeconds: 2.9,
                    isCapturing: true,
                    suppressionReason: nil,
                    eventDrivenCoverageAvailable: false
                ) ?? -1,
                0.65,
                accuracy: 0.001
            )
        }

        func testContextChangesCoalesceIntoOneHighestLevelTransition() throws {
            let chrome = AppSnapshot(
                name: "Chrome",
                bundleIdentifier: "com.google.Chrome",
                processIdentifier: 10
            )
            let safari = AppSnapshot(
                name: "Safari",
                bundleIdentifier: "com.apple.Safari",
                processIdentifier: 11
            )
            let firstWindow = WindowSnapshot(title: "First", role: "AXWindow", subrole: nil)
            let secondWindow = WindowSnapshot(title: "Second", role: "AXWindow", subrole: nil)
            let firstFocus = ElementSnapshot(
                role: "AXTextField",
                subrole: nil,
                title: "First field",
                label: nil,
                identifier: "first",
                isSecure: false
            )
            let secondFocus = ElementSnapshot(
                role: "AXButton",
                subrole: nil,
                title: "Continue",
                label: nil,
                identifier: "continue",
                isSecure: false
            )
            let firstURL = URLSnapshot(
                value: "https://example.com/first",
                host: "example.com",
                redactionApplied: false
            )
            let secondURL = URLSnapshot(
                value: "https://example.com/second",
                host: "example.com",
                redactionApplied: false
            )
            let initial = ContextSnapshot(
                app: chrome,
                window: firstWindow,
                focusedElement: firstFocus,
                url: firstURL,
                suppressionReason: nil
            )

            let applicationChange = try XCTUnwrap(
                ContextMonitor.contextTransition(
                    from: initial,
                    to: ContextSnapshot(
                        app: safari,
                        window: secondWindow,
                        focusedElement: secondFocus,
                        url: secondURL,
                        suppressionReason: nil
                    )
                )
            )
            XCTAssertEqual(applicationChange.kind.rawValue, EventKind.applicationActivated.rawValue)
            XCTAssertEqual(applicationChange.changedFields, ["application", "window", "url", "focus"])

            let windowChange = try XCTUnwrap(
                ContextMonitor.contextTransition(
                    from: initial,
                    to: ContextSnapshot(
                        app: chrome,
                        window: secondWindow,
                        focusedElement: secondFocus,
                        url: secondURL,
                        suppressionReason: nil
                    )
                )
            )
            XCTAssertEqual(windowChange.kind.rawValue, EventKind.windowChanged.rawValue)
            XCTAssertEqual(windowChange.changedFields, ["window", "url", "focus"])

            XCTAssertNil(ContextMonitor.contextTransition(from: initial, to: initial))
        }

        func testScrollBurstsWaitForHumanPauseBeforeCapture() {
            XCTAssertGreaterThanOrEqual(EventTapMonitor.scrollBurstQuietInterval, 1.0)
            XCTAssertLessThanOrEqual(EventTapMonitor.scrollBurstQuietInterval, 2.0)
            XCTAssertGreaterThan(
                EventTapMonitor.scrollSettledCaptureInterval,
                EventTapMonitor.scrollBurstQuietInterval
            )
        }

        func testContextPollingBacksOffAtRestWithoutExceedingMinuteFreshness() throws {
            let warmIdle = try XCTUnwrap(
                ContextMonitor.nextPollInterval(
                    configuredInterval: 0.65,
                    idleSeconds: 20,
                    isCapturing: true,
                    suppressionReason: nil,
                    eventDrivenCoverageAvailable: true
                ))
            let longIdle = try XCTUnwrap(
                ContextMonitor.nextPollInterval(
                    configuredInterval: 0.65,
                    idleSeconds: 600,
                    isCapturing: true,
                    suppressionReason: nil,
                    eventDrivenCoverageAvailable: true
                ))
            let paused = ContextMonitor.nextPollInterval(
                configuredInterval: 0.65,
                idleSeconds: 600,
                isCapturing: false,
                suppressionReason: nil,
                eventDrivenCoverageAvailable: true
            )

            XCTAssertEqual(warmIdle, 5, accuracy: 0.001)
            XCTAssertEqual(longIdle, 30, accuracy: 0.001)
            XCTAssertNil(paused)
            XCTAssertLessThanOrEqual(max(warmIdle, longIdle), 45)
        }

        func testMissingEventCoverageKeepsConfiguredFallbackCadence() {
            XCTAssertEqual(
                ContextMonitor.nextPollInterval(
                    configuredInterval: 0.65,
                    idleSeconds: 14,
                    isCapturing: true,
                    suppressionReason: nil,
                    eventDrivenCoverageAvailable: false
                ) ?? -1,
                0.65,
                accuracy: 0.001
            )
        }

        func testSensitiveOrUnavailableContextIsRecheckedQuickly() {
            for reason in [
                SuppressionReason.secureInput,
                .accessibilityUnavailable,
                .sessionUnavailable,
            ] {
                XCTAssertLessThanOrEqual(
                    ContextMonitor.nextPollInterval(
                        configuredInterval: 0.65,
                        idleSeconds: 600,
                        isCapturing: true,
                        suppressionReason: reason,
                        eventDrivenCoverageAvailable: true
                    ) ?? .infinity,
                    5
                )
            }
            XCTAssertEqual(
                ContextMonitor.nextPollInterval(
                    configuredInterval: 0.65,
                    idleSeconds: 600,
                    isCapturing: true,
                    suppressionReason: .accessibilityUnavailable,
                    eventDrivenCoverageAvailable: false
                ) ?? -1,
                3,
                accuracy: 0.001
            )
        }

        func testMinuteSealerAlignsFirstWakeupAfterBoundaryGrace() {
            XCTAssertEqual(
                MinuteSealer.secondsUntilNextMinute(
                    now: Date(timeIntervalSince1970: 120)
                ),
                61,
                accuracy: 0.001
            )
            XCTAssertEqual(
                MinuteSealer.secondsUntilNextMinute(
                    now: Date(timeIntervalSince1970: 179.75)
                ),
                1.25,
                accuracy: 0.001
            )
            XCTAssertEqual(
                MinuteSealer.secondsUntilNextMinute(
                    now: Date(timeIntervalSince1970: -0.25)
                ),
                1.25,
                accuracy: 0.001
            )
        }

        func testMinuteSealerCatchesUpImmediatelyAfterSlowWork() {
            XCTAssertEqual(
                MinuteSealer.nextWakeDelay(
                    now: Date(timeIntervalSince1970: 182),
                    currentMinuteStart: Date(timeIntervalSince1970: 120)
                ),
                0.01,
                accuracy: 0.001
            )
            XCTAssertEqual(
                MinuteSealer.nextWakeDelay(
                    now: Date(timeIntervalSince1970: 181),
                    currentMinuteStart: Date(timeIntervalSince1970: 180)
                ),
                60,
                accuracy: 0.001
            )
        }

        func testDailyMaintenanceGateRunsOncePerLocalDay() {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            var gate = DailyMaintenanceGate(calendar: calendar)
            let day = Date(timeIntervalSince1970: 1_800_000_000)

            XCTAssertTrue(gate.admit(now: day))
            XCTAssertFalse(gate.admit(now: day.addingTimeInterval(60 * 60 * 12)))
            XCTAssertTrue(gate.admit(now: day.addingTimeInterval(60 * 60 * 24)))
            XCTAssertFalse(gate.admit(now: day.addingTimeInterval((60 * 60 * 24) + 30)))
        }

        func testDashboardRefreshSchedulerHasNoWakeupsWhileHidden() {
            let virtual = VirtualDashboardTimerScheduler()
            let scheduler = DashboardRefreshScheduler(schedule: virtual.schedule)
            var runtimeRefreshes = 0
            var dataRefreshes = 0

            XCTAssertEqual(scheduler.activeTaskCount, 0)
            virtual.advance(by: 300)
            XCTAssertEqual(runtimeRefreshes, 0)
            XCTAssertEqual(dataRefreshes, 0)

            scheduler.activate(
                isToday: true,
                refreshRuntime: { runtimeRefreshes += 1 },
                refreshData: { dataRefreshes += 1 }
            )
            XCTAssertEqual(scheduler.activeTaskCount, 2)
            XCTAssertEqual(virtual.activeIntervals, [5, 60])
            virtual.advance(by: 60)
            XCTAssertEqual(runtimeRefreshes, 12)
            XCTAssertEqual(dataRefreshes, 1)

            scheduler.deactivate()
            XCTAssertEqual(scheduler.activeTaskCount, 0)
            XCTAssertTrue(virtual.activeIntervals.isEmpty)
            virtual.advance(by: 300)
            XCTAssertEqual(runtimeRefreshes, 12)
            XCTAssertEqual(dataRefreshes, 1)
        }

        func testDashboardRefreshSchedulerSkipsHistoricalDataWakeups() {
            let virtual = VirtualDashboardTimerScheduler()
            let scheduler = DashboardRefreshScheduler(schedule: virtual.schedule)
            var runtimeRefreshes = 0
            var dataRefreshes = 0

            scheduler.activate(
                isToday: false,
                refreshRuntime: { runtimeRefreshes += 1 },
                refreshData: { dataRefreshes += 1 }
            )

            XCTAssertEqual(scheduler.activeTaskCount, 1)
            XCTAssertEqual(virtual.activeIntervals, [5])
            virtual.advance(by: 60)
            XCTAssertEqual(runtimeRefreshes, 12)
            XCTAssertEqual(dataRefreshes, 0)
            XCTAssertGreaterThanOrEqual(DashboardRefreshScheduler.todayDataInterval, 60)
        }

        func testDashboardVisibilityCoordinatorStopsAndResumesOnlyOnRealVisibility() {
            var changes: [Bool] = []
            let coordinator = DashboardVisibilityCoordinator {
                changes.append($0)
            }
            var state = DashboardVisibilityState(
                windowIsVisible: true,
                windowIsMiniaturized: false,
                applicationIsHidden: false,
                windowIsOccluded: false,
                windowIsKey: false
            )

            coordinator.update(state)
            coordinator.update(state)
            state.windowIsKey = true
            coordinator.update(state)
            state.windowIsMiniaturized = true
            coordinator.update(state)
            coordinator.update(state)
            state.windowIsMiniaturized = false
            coordinator.update(state)
            state.applicationIsHidden = true
            coordinator.update(state)
            state.applicationIsHidden = false
            coordinator.update(state)
            state.windowIsOccluded = true
            coordinator.update(state)
            state.windowIsOccluded = false
            coordinator.update(state)
            state.windowIsKey = false
            coordinator.update(state)
            state.windowIsVisible = false
            coordinator.update(state)

            XCTAssertEqual(changes, [true, false, true, false, true, false])
            XCTAssertFalse(coordinator.permitsRefresh)
        }

        func testDashboardVisibilityDoesNotRefreshWhileAnotherApplicationHasTheKeyboard() {
            var changes: [Bool] = []
            let coordinator = DashboardVisibilityCoordinator {
                changes.append($0)
            }
            let state = DashboardVisibilityState(
                windowIsVisible: true,
                windowIsMiniaturized: false,
                applicationIsHidden: false,
                windowIsOccluded: false,
                windowIsKey: false
            )

            coordinator.update(state)

            XCTAssertFalse(coordinator.permitsRefresh)
            XCTAssertTrue(changes.isEmpty)
        }

        func testOnlyAWindowNobodySeesIsOutOfSight() {
            func outOfSight(visible: Bool = true, miniaturized: Bool = false, hidden: Bool = false,
                            occluded: Bool = false, key: Bool = false) -> Bool {
                DashboardVisibilityState(windowIsVisible: visible, windowIsMiniaturized: miniaturized,
                                         applicationIsHidden: hidden, windowIsOccluded: occluded, windowIsKey: key).isOutOfSight
            }
            XCTAssertFalse(outOfSight(), "beside another window, without the keyboard")
            XCTAssertTrue(outOfSight(occluded: true))
            XCTAssertTrue(outOfSight(miniaturized: true))
            XCTAssertTrue(outOfSight(hidden: true))
            XCTAssertTrue(outOfSight(visible: false))
            XCTAssertFalse(outOfSight(occluded: true, key: true), "occlusion can lag behind a window just opened")
        }

        func testDashboardVisibilityTreatsAKeyWindowAsVisibleDuringOcclusionStateLag() {
            var changes: [Bool] = []
            let coordinator = DashboardVisibilityCoordinator {
                changes.append($0)
            }
            let state = DashboardVisibilityState(
                windowIsVisible: true,
                windowIsMiniaturized: false,
                applicationIsHidden: false,
                windowIsOccluded: true,
                windowIsKey: true
            )

            coordinator.update(state)

            XCTAssertTrue(coordinator.permitsRefresh)
            XCTAssertEqual(changes, [true])
        }

        func testDashboardKeyWindowDoesNotRefreshWhileSessionIsLockedAndResumesOnUnlock() {
            var changes: [Bool] = []
            let coordinator = DashboardVisibilityCoordinator { changes.append($0) }
            var state = DashboardVisibilityState(
                windowIsVisible: true,
                windowIsMiniaturized: false,
                applicationIsHidden: false,
                windowIsOccluded: false,
                windowIsKey: true,
                sessionIsAvailable: false
            )

            coordinator.update(state)
            XCTAssertFalse(coordinator.permitsRefresh)
            XCTAssertTrue(changes.isEmpty)
            state.sessionIsAvailable = true
            coordinator.update(state)
            XCTAssertTrue(coordinator.permitsRefresh)
            state.sessionIsAvailable = false
            coordinator.update(state)
            XCTAssertEqual(changes, [true, false])
        }

        /// DEF-04: a window shown beside another app must not keep saying « Enregistrement actif »
        /// while the disk is full, nor « disque plein » after recovery. Only the cheap status is read.
        func testVisibleNonKeyDashboardRefreshesOnlyTheStatus() {
            var changes: [Bool] = []
            var statusChanges: [Bool] = []
            let coordinator = DashboardVisibilityCoordinator(
                visibilityDidChange: { changes.append($0) },
                statusVisibilityDidChange: { statusChanges.append($0) }
            )
            var state = DashboardVisibilityState(
                windowIsVisible: true,
                windowIsMiniaturized: false,
                applicationIsHidden: false,
                windowIsOccluded: false,
                windowIsKey: false
            )

            coordinator.update(state)
            XCTAssertFalse(coordinator.permitsRefresh)
            XCTAssertTrue(coordinator.permitsStatusRefresh)
            state.windowIsKey = true
            coordinator.update(state)
            state.windowIsKey = false
            coordinator.update(state)
            state.windowIsOccluded = true
            coordinator.update(state)
            state.windowIsOccluded = false
            state.sessionIsAvailable = false
            coordinator.update(state)

            XCTAssertEqual(changes, [true, false])
            XCTAssertEqual(statusChanges, [true, false])
        }

        @MainActor private func statusModel(
            health: CaptureHealthStore, virtual: VirtualDashboardTimerScheduler,
            onHealthRead: @escaping () -> Void = {}
        ) throws -> DashboardViewModel {
            guard FileManager.default.homeDirectoryForCurrentUser.path.hasPrefix("/tmp/goalong-") else {
                throw XCTSkip("Dashboard tests require an isolated test HOME")
            }
            let config = ConfigManager(), permissions = PermissionManager()
            let agents = try AgentActivityRuntime(
                rootDirectory: AppPaths.agentActivityDirectory,
                executableURL: URL(fileURLWithPath: "/nonexistent/def04-test"), performInitialDiscovery: false,
                sourceDiscovery: { [] }, onCaptured: { _ in })
            return DashboardViewModel(
                state: CaptureState(), permissions: permissions, configManager: config,
                sharingRulesStore: SharingRulesStore(), agentActivityRuntime: agents,
                deviceInfo: DeviceIdentityInfo(
                    deviceID: "def04-fixture", publicKeyBase64: "", trustTier: "test", algorithm: "test"),
                eventTapStatus: { false }, currentSuppression: { nil },
                captureHealthSnapshot: { onHealthRead(); return health.snapshot },
                onBeginCaptureValidation: {}, onTogglePause: {}, onRequestPermissions: {},
                onSaveConfiguration: { try config.save($0) }, onDeleteDetails: { _, done in done(.success(0)) },
                onDeleteTargetedDetails: { _, done in done(.success(0)) },
                refreshScheduler: DashboardRefreshScheduler(schedule: virtual.schedule))
        }

        @MainActor func testNonKeyDashboardStatusFollowsStorageWithoutDataWakeups() throws {
            let virtual = VirtualDashboardTimerScheduler()
            let health = CaptureHealthStore(permissions: PermissionManager())
            let model = try statusModel(health: health, virtual: virtual)

            health.markStorageInterrupted(.diskFull)
            model.dashboardStatusDidBecomeVisible()
            XCTAssertFalse(model.runtimeStore.dashboardIsVisible)
            XCTAssertEqual(model.runtimeStore.runtime.storageFailure, .diskFull)
            XCTAssertEqual(virtual.activeIntervals, [DashboardRefreshScheduler.runtimeInterval])

            health.markStorageRestored()
            virtual.advance(by: DashboardRefreshScheduler.runtimeInterval)
            XCTAssertNil(model.runtimeStore.runtime.storageFailure)

            // Key, then key lost while still visible: the status timer stays, the data timer stops.
            model.dashboardDidBecomeVisible()
            model.dashboardDidBecomeHidden(discardContents: false)
            XCTAssertEqual(virtual.activeIntervals, [DashboardRefreshScheduler.runtimeInterval])
            health.markStorageInterrupted(.diskFull)
            virtual.advance(by: DashboardRefreshScheduler.runtimeInterval)
            XCTAssertEqual(model.runtimeStore.runtime.storageFailure, .diskFull)

            model.dashboardStatusDidBecomeHidden()
            XCTAssertTrue(virtual.activeIntervals.isEmpty)
            model.waitForPendingWorkForTesting()
        }

        /// R4-207: paused, window visible without the keyboard. The page body and the banner
        /// read the same live status, so the body never contradicts the banner.
        @MainActor func testNonKeyPausedDashboardBodyAndBannerAgree() throws {
            let virtual = VirtualDashboardTimerScheduler()
            let health = CaptureHealthStore(permissions: PermissionManager())
            let model = try statusModel(health: health, virtual: virtual)

            health.setPaused(true)
            model.dashboardStatusDidBecomeVisible()
            XCTAssertFalse(model.runtimeStore.dashboardIsVisible)
            XCTAssertTrue(model.runtimeStore.recordingStatusIsLive)
            XCTAssertEqual(
                GoalongRecordingStateNotice.kind(
                    localEnabled: true, globallyPaused: false,
                    dashboardVisible: model.runtimeStore.recordingStatusIsLive, runtime: model.runtimeStore.runtime.state),
                .paused)

            let repositoryRoot = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            for file in ["GoalongRecordingSetup.swift", "GoalongAnalyticsPage.swift"] {
                let source = try String(
                    contentsOf: repositoryRoot.appendingPathComponent("Sources/LocalHistoryApp/\(file)"),
                    encoding: .utf8)
                XCTAssertTrue(source.contains("dashboardVisible: runtimeStore.recordingStatusIsLive"), file)
                XCTAssertFalse(source.contains("dashboardVisible: runtimeStore.dashboardIsVisible"), file)
            }
            model.dashboardStatusDidBecomeHidden()
            model.waitForPendingWorkForTesting()
        }

        /// R4-207: opening with the keyboard reads the status once and arms the timers once.
        @MainActor func testKeyedOpenReadsTheStatusOnce() throws {
            let virtual = VirtualDashboardTimerScheduler()
            let health = CaptureHealthStore(permissions: PermissionManager())
            var reads = 0
            let model = try statusModel(health: health, virtual: virtual, onHealthRead: { reads += 1 })

            model.dashboardDidBecomeVisible()
            let afterKeyedOpen = reads
            model.dashboardStatusDidBecomeVisible()
            XCTAssertEqual(reads, afterKeyedOpen)
            XCTAssertEqual(virtual.scheduledCount, 2)

            model.dashboardDidBecomeHidden(discardContents: false)
            model.dashboardStatusDidBecomeHidden()
            XCTAssertTrue(virtual.activeIntervals.isEmpty)
            model.waitForPendingWorkForTesting()
        }

        func testDashboardWindowLifecycleOwnsRefreshScheduler() throws {
            let repositoryRoot = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            let viewModel = try String(
                contentsOf:
                    repositoryRoot
                    .appendingPathComponent("Sources/LocalHistoryApp/DashboardViewModel.swift"),
                encoding: .utf8
            )
            let windowController = try String(
                contentsOf:
                    repositoryRoot
                    .appendingPathComponent("Sources/LocalHistoryApp/DashboardWindowController.swift"),
                encoding: .utf8
            )

            let initializer = try XCTUnwrap(
                viewModel.slice(from: "        init(\n", through: "        deinit {")
            )
            let hidden = try XCTUnwrap(
                viewModel.slice(
                    from: "        func dashboardDidBecomeHidden(",
                    through: "        func togglePause()"
                )
            )
            let close = try XCTUnwrap(
                windowController.slice(
                    from: "        func windowWillClose(",
                    through: "    }\n#endif"
                )
            )

            XCTAssertFalse(initializer.contains("refreshData("))
            XCTAssertFalse(initializer.contains("refreshScheduler.activate("))
            XCTAssertTrue(windowController.contains("viewModel.dashboardDidBecomeVisible()"))
            XCTAssertTrue(close.contains("visibilityCoordinator.update(.hidden)"))
            XCTAssertTrue(close.contains("closingWindow?.contentViewController = nil"))
            XCTAssertTrue(close.contains("self.window = nil"))
            XCTAssertTrue(close.contains("malloc_zone_pressure_relief(nil, 0)"))
            XCTAssertTrue(windowController.contains("windowDidMiniaturize"))
            XCTAssertTrue(windowController.contains("windowDidDeminiaturize"))
            XCTAssertTrue(windowController.contains("windowDidChangeOcclusionState"))
            XCTAssertTrue(windowController.contains("windowDidResignKey"))
            XCTAssertTrue(windowController.contains("NSApplication.didHideNotification"))
            XCTAssertTrue(windowController.contains("NSApplication.didUnhideNotification"))
            XCTAssertTrue(windowController.contains("NSApplication.didResignActiveNotification"))
            XCTAssertFalse(windowController.contains("NSApplication.didBecomeActiveNotification"))
            XCTAssertTrue(hidden.contains("refreshScheduler.deactivate()"))
            XCTAssertTrue(hidden.contains("snapshotStore.discard(day: selectedDay)"))
        }

        func testComputerHistoryPageScrollsLazily() throws {
            let repositoryRoot = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            let page = try String(
                contentsOf:
                    repositoryRoot
                    .appendingPathComponent("Sources/LocalHistoryApp/ComputerHistoryPage.swift"),
                encoding: .utf8
            )
            XCTAssertTrue(page.contains("ScrollView {\n                LazyVStack"))
        }
    }

    private final class VirtualDashboardTimerScheduler {
        private final class Task: DashboardScheduledTask {
            let interval: TimeInterval
            let action: () -> Void
            var nextFire: TimeInterval
            var isCancelled = false

            init(interval: TimeInterval, startingAt start: TimeInterval, action: @escaping () -> Void) {
                self.interval = interval
                self.action = action
                nextFire = start + interval
            }

            func cancel() {
                isCancelled = true
            }
        }

        private var now: TimeInterval = 0
        private var tasks: [Task] = []

        lazy var schedule: DashboardRefreshScheduler.Schedule = { [weak self] interval, action in
            let task = Task(interval: interval, startingAt: self?.now ?? 0, action: action)
            self?.tasks.append(task)
            return task
        }

        var scheduledCount: Int { tasks.count }

        var activeIntervals: [TimeInterval] {
            tasks.filter { !$0.isCancelled }.map(\.interval).sorted()
        }

        func advance(by interval: TimeInterval) {
            let target = now + interval
            while let next =
                tasks
                .filter({ !$0.isCancelled && $0.nextFire <= target })
                .min(by: { $0.nextFire < $1.nextFire })
            {
                now = next.nextFire
                next.action()
                next.nextFire += next.interval
            }
            now = target
        }
    }

    extension String {
        fileprivate func slice(from start: String, through end: String) -> String? {
            guard let startRange = range(of: start),
                let endRange = range(of: end, range: startRange.upperBound..<endIndex)
            else { return nil }
            return String(self[startRange.lowerBound..<endRange.lowerBound])
        }
    }
#endif
