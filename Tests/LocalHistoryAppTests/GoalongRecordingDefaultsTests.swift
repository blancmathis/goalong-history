#if os(macOS)
import XCTest
import Foundation
import LocalHistoryCore
import Ambiance
@testable import LocalHistoryApp
import AppleScreenTime

final class GoalongRecordingDefaultsTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "goalong-recording-tests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
    func testEveryFirstActivationProposesAllEightWithoutPersistingAnything() {
        let preferences = defaults()
        let current = DashboardSettingsDraft(config: .default)
        for legacySourceAlreadyEnabled in [false, true] {
            preferences.set(legacySourceAlreadyEnabled, forKey: "didShowLocalHistoryConsentOnboardingV5")
            let proposal = GoalongRecordingSetup.proposal(from: current, visibleText: false, defaults: preferences)
            XCTAssertEqual(GoalongRecordingSetup.enabledCount(proposal.settings, visibleText: proposal.visibleText), 8)
            XCTAssertFalse(GoalongRecordingSetup.hasReviewedChoices(defaults: preferences))
            XCTAssertFalse(current.captureClicks)
            XCTAssertNil(preferences.object(forKey: ActivityAnalysisPreferences.richContextEnabledKey))
        }
    }
    func testPreviouslyReviewedOptOutSurvivesActivationAndAnotherLaunch() {
        let preferences = defaults()
        preferences.set(true, forKey: GoalongRecordingSetup.reviewedKey)
        for bits in 0..<256 {
            var saved = DashboardSettingsDraft(config: .default)
            for (index, signal) in RecordingSignal.allCases.enumerated() { saved[keyPath: signal.keyPath] = bits & (1 << index) != 0 }
            let text = bits & 128 != 0
            let first = GoalongRecordingSetup.proposal(from: saved, visibleText: text, defaults: preferences)
            let second = GoalongRecordingSetup.proposal(from: first.settings, visibleText: first.visibleText, defaults: preferences)
            XCTAssertEqual(first.settings, saved); XCTAssertEqual(first.visibleText, text)
            XCTAssertEqual(second, first, "A restart must not change any of 256 accepted profiles")
        }
    }
    func testExplicitIndividualOptOutDoesNotTurnUnreviewedDefaultsIntoOptOuts() {
        let preferences = defaults()
        let baseline = DashboardSettingsDraft(config: .default)
        var enabled = baseline; enabled.captureClicks = true
        GoalongRecordingSetup.rememberChanges(from: baseline, to: enabled, defaults: preferences)
        GoalongRecordingSetup.rememberChanges(from: enabled, to: baseline, defaults: preferences)
        GoalongRecordingSetup.rememberVisibleText(false, defaults: preferences)
        let proposed = GoalongRecordingSetup.proposal(from: baseline, visibleText: false, defaults: preferences)
        XCTAssertFalse(proposed.settings.captureClicks); XCTAssertFalse(proposed.visibleText)
        for signal in RecordingSignal.allCases where signal != .clicks { XCTAssertTrue(proposed.settings[keyPath: signal.keyPath]) }
        XCTAssertFalse(GoalongRecordingSetup.hasReviewedChoices(defaults: preferences))
    }
    func testRequestingCompleteProfileKeepsExclusionsPrivateBrowsingRetentionAndNetwork() {
        let preferences = defaults(); preferences.set(true, forKey: GoalongRecordingSetup.reviewedKey)
        var previous = DashboardSettingsDraft(config: .default)
        previous.excludedApplicationsText = "com.test.private"
        previous.excludedDomainsText = "private.example"
        previous.includedApplicationsText = "com.test.work"
        previous.retentionDays = 90
        let requested = GoalongRecordingSetup.proposal(from: previous, visibleText: false, complete: true, defaults: preferences)
        var expected = previous
        for signal in RecordingSignal.allCases { expected[keyPath: signal.keyPath] = true }
        XCTAssertEqual(requested.settings, expected)
        XCTAssertTrue(requested.visibleText)
        XCTAssertFalse(requested.settings.capturePrivateBrowsing)
        XCTAssertTrue(requested.settings.redactAllURLQueryValues)
        XCTAssertFalse(requested.settings.verificationEnabled)
    }
    func testOldCompleteReviewIsRespectedButOldWelcomeFlagIsNotRecordingConsent() {
        for legacyKey in [GoalongRecordingSetup.preparedKey, "goalongOnboardingPrivacyReviewedV1"] {
            let preferences = defaults(); preferences.set(true, forKey: legacyKey)
            let saved = DashboardSettingsDraft(config: .default)
            XCTAssertEqual(GoalongRecordingSetup.proposal(from: saved, visibleText: false, defaults: preferences).settings, saved)
        }
        let preferences = defaults()
        preferences.set(true, forKey: "didShowLocalHistoryConsentOnboardingV5")
        XCTAssertFalse(GoalongRecordingSetup.hasReviewedChoices(defaults: preferences))
    }
    func testStatusCannotCallAnIncompleteConfigurationComplete() {
        var settings = DashboardSettingsDraft(config: .default)
        XCTAssertEqual(GoalongRecordingSetup.profile(settings, visibleText: false), "Applications seules")
        settings.captureClicks = true
        XCTAssertEqual(GoalongRecordingSetup.profile(settings, visibleText: false), "Personnalisé, 1/8")
        settings = GoalongRecordingSetup.proposed(from: settings)
        XCTAssertEqual(GoalongRecordingSetup.profile(settings, visibleText: false), "Personnalisé, 7/8")
        XCTAssertEqual(GoalongRecordingSetup.profile(settings, visibleText: true), "Complet, 8/8")
    }
    private func isolatedModel(save: ((RecorderConfig) throws -> RecorderConfig)? = nil) throws -> (DashboardViewModel, ConfigManager) {
        guard FileManager.default.homeDirectoryForCurrentUser.path.hasPrefix("/tmp/goalong-") else {
            throw XCTSkip("Recording persistence tests require an isolated test HOME")
        }
        let config = ConfigManager(), original = ConfigManager().config
        addTeardownBlock { _ = try? config.save(original) }
        _ = try config.save(.default)
        let permissions = PermissionManager(), health = CaptureHealthStore(permissions: PermissionManager())
        let agents = try AgentActivityRuntime(rootDirectory: AppPaths.agentActivityDirectory,
            executableURL: URL(fileURLWithPath: "/nonexistent/recording-test"), performInitialDiscovery: false,
            sourceDiscovery: { [] }, onCaptured: { _ in })
        let model = DashboardViewModel(state: CaptureState(), permissions: permissions, configManager: config,
            sharingRulesStore: SharingRulesStore(), agentActivityRuntime: agents,
            deviceInfo: DeviceIdentityInfo(deviceID: "recording-fixture", publicKeyBase64: "", trustTier: "test", algorithm: "test"),
            eventTapStatus: { false }, currentSuppression: { nil }, captureHealthSnapshot: { health.snapshot },
            onBeginCaptureValidation: {}, onTogglePause: {}, onRequestPermissions: {},
            onSaveConfiguration: save ?? { try config.save($0) }, onDeleteDetails: { _, done in done(.success(0)) },
            onDeleteTargetedDetails: { _, done in done(.success(0)) })
        return (model, config)
    }
    @MainActor func testBuildingAppModelDoesNotCreateDisabledAmbianceController() throws {
        guard FileManager.default.homeDirectoryForCurrentUser.path.hasPrefix("/tmp/goalong-") else {
            throw XCTSkip("App model construction requires an isolated HOME")
        }
        let preferences = GoalongDefaults.standard
        let original = preferences.object(forKey: AmbianceSettings.enabledKey)
        preferences.removeObject(forKey: AmbianceSettings.enabledKey)
        defer { preferences.set(original, forKey: AmbianceSettings.enabledKey) }
        let (model, _) = try isolatedModel()
        let lazyStorage = Mirror(reflecting: model).children.first { $0.label?.contains("ambianceModule") == true }
        XCTAssertEqual(String(describing: try XCTUnwrap(lazyStorage).value), "nil")
        XCTAssertFalse(model.ambianceModule.settings.isEnabled)
        XCTAssertNil(model.ambianceModule.controller)
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.applicationSupportDirectory.appendingPathComponent("Ambiance").path))
    }
    @MainActor func testCompleteChoiceActuallyReachesPersistedRecorderAndPreservesRemoteConsents() throws {
        let preferences = defaults(), (model, config) = try isolatedModel()
        let remoteBefore = GoalongCapabilityConsentStore.shared.document
        let proposal = GoalongRecordingSetup.proposal(from: model.settingsStore.appliedSettings, visibleText: false, defaults: preferences)
        XCTAssertTrue(model.applyRecordingSetup(proposal, defaults: preferences, notifyRuntime: false))
        let readBack = try RecorderConfig.load(from: AppPaths.configFile)
        XCTAssertEqual(config.config, readBack)
        for signal in RecordingSignal.allCases { XCTAssertTrue(DashboardSettingsDraft(config: readBack)[keyPath: signal.keyPath]) }
        XCTAssertTrue(preferences.bool(forKey: ActivityAnalysisPreferences.richContextEnabledKey))
        XCTAssertTrue(GoalongRecordingSetup.hasReviewedChoices(defaults: preferences))
        XCTAssertEqual(GoalongCapabilityConsentStore.shared.document, remoteBefore)
    }
    @MainActor func testSavingOptOutThenReloadingDoesNotReenableIt() throws {
        let preferences = defaults(), (model, _) = try isolatedModel()
        var proposal = GoalongRecordingSetup.proposal(from: model.settingsStore.appliedSettings, visibleText: false, defaults: preferences)
        proposal.settings.captureScroll = false; proposal.visibleText = false
        XCTAssertTrue(model.applyRecordingSetup(proposal, defaults: preferences, notifyRuntime: false))
        let stored = DashboardSettingsDraft(config: try RecorderConfig.load(from: AppPaths.configFile))
        let resumed = GoalongRecordingSetup.proposal(from: stored,
            visibleText: preferences.bool(forKey: ActivityAnalysisPreferences.richContextEnabledKey), defaults: preferences)
        XCTAssertEqual(resumed, proposal)
        XCTAssertFalse(resumed.settings.captureScroll); XCTAssertFalse(resumed.visibleText)
        XCTAssertTrue(resumed.settings.captureClicks)
    }
    @MainActor func testReloadedConfigurationSurvivesALaterRecordingToggle() throws {
        let (model, config) = try isolatedModel()
        var edited = config.config
        edited.foregroundIdleSeconds = (edited.foregroundIdleSeconds ?? 0) + 17
        edited.captureURLs.toggle()
        try edited.write(to: AppPaths.configFile)
        XCTAssertNoThrow(try config.reload())
        model.reloadSettings(from: config.config)
        XCTAssertEqual(model.settingsStore.appliedSettings, DashboardSettingsDraft(config: edited))
        var next = model.settingsStore.appliedSettings
        next.captureScroll.toggle()
        XCTAssertTrue(model.applyRecordingChoice(next))
        let saved = try RecorderConfig.load(from: AppPaths.configFile)
        XCTAssertEqual(saved.foregroundIdleSeconds, edited.foregroundIdleSeconds)
        XCTAssertEqual(saved.captureURLs, edited.captureURLs)
    }
    func testFailedKeychainRetryIsVisibleAndSuccessClearsIt() {
        let state = DeviceTrustState()
        state.setSealingSuspended(status: errSecInteractionNotAllowed)
        let notice = state.sealingSuspendedNotice
        XCTAssertNil(state.retryFeedback)
        XCTAssertTrue(state.beginRetry())
        XCTAssertFalse(state.beginRetry())
        let posted = expectation(forNotification: DeviceTrustState.didChange, object: nil)
        state.markRetryFailed()
        wait(for: [posted], timeout: 1)
        XCTAssertFalse(state.isRetryInFlight)
        XCTAssertNotNil(state.retryFeedback)
        XCTAssertEqual(state.sealingSuspendedNotice, notice)
        state.setSealingSuspended(status: nil)
        XCTAssertNil(state.retryFeedback)
    }
    @MainActor func testConfigurationWriteFailureDoesNotAcceptOrEnableTheProposal() throws {
        let preferences = defaults()
        let (model, config) = try isolatedModel(save: { _ in throw CocoaError(.fileWriteNoPermission) })
        let original = config.config
        let proposal = GoalongRecordingSetup.proposal(from: model.settingsStore.appliedSettings, visibleText: false, defaults: preferences)
        XCTAssertFalse(model.applyRecordingSetup(proposal, defaults: preferences, notifyRuntime: false))
        XCTAssertEqual(config.config, original)
        XCTAssertFalse(GoalongRecordingSetup.hasReviewedChoices(defaults: preferences))
        XCTAssertNil(preferences.object(forKey: ActivityAnalysisPreferences.richContextEnabledKey))
        XCTAssertNotNil(model.alertStore.alert)
    }
    @MainActor func testPreferencesFailureRollsBackAllRecordingChoices() throws {
        let preferences = defaults(), (model, config) = try isolatedModel()
        let original = config.config
        let proposal = GoalongRecordingSetup.proposal(from: model.settingsStore.appliedSettings, visibleText: false, defaults: preferences)
        XCTAssertFalse(model.applyRecordingSetup(proposal, defaults: preferences, flushPreferences: { false }, notifyRuntime: false))
        XCTAssertEqual(config.config, original)
        XCTAssertFalse(GoalongRecordingSetup.hasReviewedChoices(defaults: preferences))
        XCTAssertNil(preferences.object(forKey: ActivityAnalysisPreferences.richContextEnabledKey))
        XCTAssertFalse(model.settingsStore.appliedSettings.captureClicks)
    }
    func testEveryUIActivationPathUsesTheSameReviewGate() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/LocalHistoryApp/SourceActivation.swift"))
        XCTAssertTrue(source.contains("if capability == .localComputerHistory && !GoalongRecordingSetup.hasReviewedChoices()"))
        XCTAssertTrue(source.contains("guard recordingChoicesReady() else { return }"))
        let onboarding = try String(contentsOf: root.appendingPathComponent("Sources/LocalHistoryApp/Welcome/WelcomeSystem.swift"))
        XCTAssertTrue(onboarding.contains("if capability == .localComputerHistory, !GoalongRecordingSetup.hasReviewedChoices()"))
        XCTAssertTrue(onboarding.contains("guard model.applyRecordingSetup(model.recordingProposal) else"))
        // Every source of the first launch turns on there: no other file of it writes a consent.
        let folder = root.appendingPathComponent("Sources/LocalHistoryApp/Welcome")
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.lastPathComponent != "WelcomeSystem.swift" {
            XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("consents.set("), file.lastPathComponent)
        }
    }
    func testReloadReportsInvalidConfigAndKeepsPreviousSettings() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("goalong-reload-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("config.json")
        var custom = RecorderConfig.default
        custom.captureClicks = !custom.captureClicks
        try RecorderConfig.default.write(to: file)
        let manager = ConfigManager(fileURL: file, prepareStorage: {})
        try custom.write(to: file)
        XCTAssertNoThrow(try manager.reload())
        XCTAssertEqual(manager.config.captureClicks, custom.captureClicks)
        try Data("{\"captureClicks\": true,}".utf8).write(to: file)
        XCTAssertThrowsError(try manager.reload())
        XCTAssertEqual(manager.config.captureClicks, custom.captureClicks)
    }
    func testClassicMenuTellsInputTapFailureApartFromWaiting() {
        func display(_ health: CaptureHealthState) -> (title: String, symbol: String, description: String) {
            MenuBarController.statusDisplay(health: health, localEnabled: true, globalPaused: false, recording: true, suppression: nil)
        }
        let failed = display(.inputTapUnavailable)
        XCTAssertEqual(failed.title, CaptureHealthState.inputTapUnavailable.frenchTitle)
        XCTAssertTrue(failed.description.contains("surveillance de l’entrée"))
        let waiting = display(.awaitingInputEvidence)
        XCTAssertEqual(waiting.title, "Interactions en attente")
        XCTAssertTrue(waiting.description.contains("premier événement"))
        XCTAssertEqual(MenuBarController.statusDisplay(health: .inputTapUnavailable, localEnabled: true, globalPaused: false,
            recording: true, suppression: nil).title, "Interactions non reçues")
        XCTAssertEqual(MenuBarController.statusDisplay(health: .permissionRequired, localEnabled: true, globalPaused: false,
            recording: true, suppression: nil).title, "Autorisation macOS à vérifier")
    }

    func testMenuBarSaysWhenNothingIsRecorded() {
        let stuck = MenuBarController.statusDisplay(health: .excludedPrivateOrSecure, localEnabled: true, globalPaused: false,
            recording: true, suppression: .secureInput, secureInputStuck: true)
        XCTAssertEqual(stuck.title, SecureInputNotice.title)
        XCTAssertEqual(MenuBarController.statusDisplay(health: .excludedPrivateOrSecure, localEnabled: true, globalPaused: false,
            recording: true, suppression: .secureInput).title, "Enregistrement local actif", "a password being typed is normal")
        func off(_ health: CaptureHealthState = .ready, enabled: Bool = true, global: Bool = false, paused: Bool = false, stuck: Bool = false) -> Bool {
            MenuBarController.showsRecordingOff(health: health, localEnabled: enabled, globalPaused: global, manuallyPaused: paused, secureInputStuck: stuck)
        }
        XCTAssertTrue(off(paused: true)); XCTAssertTrue(off(global: true)); XCTAssertTrue(off(stuck: true))
        XCTAssertTrue(off(.storageUnavailable)); XCTAssertTrue(off(.permissionRequired))
        XCTAssertFalse(off()); XCTAssertFalse(off(.healthyButIdle)); XCTAssertFalse(off(.excludedPrivateOrSecure))
        XCTAssertFalse(off(enabled: false, paused: true), "turned off in Réglages is a choice")
        XCTAssertNotEqual(GoalongBrandAssets.menuBarOffImageData, GoalongBrandAssets.menuBarImageData)
        XCTAssertTrue(GoalongBrandAssets.menuBarOffImage.isTemplate)
    }

    /// The lock says its cause, and names « Appels » only when that switch stays on (UI-12C, screens 24/44).
    func testLockedRecordingChoicesSayTheirCause() {
        let off = RecordingChoicesView.lockedReason(localRecordingOn: false, callsOn: false)
        XCTAssertTrue(off.hasPrefix("Activez l’enregistrement"))
        XCTAssertFalse(off.contains("Appels"))
        XCTAssertTrue(RecordingChoicesView.lockedReason(localRecordingOn: false, callsOn: true).contains("« Appels »"))
        let config = RecordingChoicesView.lockedReason(localRecordingOn: true, callsOn: true)
        XCTAssertFalse(config.contains("Activez"))
        XCTAssertFalse(config.contains("Appels"))
    }
}
#endif
