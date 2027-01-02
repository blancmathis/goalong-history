#if os(macOS)
import AppKit
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage R13d: « Se concentrer » is grey for the same reasons on every page, and « Reprendre » of the panel resumes.
@MainActor final class FocusHoldTests: XCTestCase {
    private func runtime(_ state: RuntimeStateKind, _ health: CaptureHealthState? = .ready) -> RuntimePresentation {
        RuntimePresentation(state: state, accessibilityGranted: true, inputMonitoringGranted: true, eventTapRunning: true, verificationEnabled: false,
                            verificationServer: nil, captureHealth: health.map { CaptureHealthAssessment(state: $0, detail: "", captureProven: false) })
    }
    private func way(_ runtime: RuntimePresentation, chosen: Bool = true, everything: Bool = false) -> FocusHold.Way? {
        FocusHold.way(recordingChosen: chosen, everythingPaused: everything, runtime: runtime)
    }

    func testTheReasonsAreThoseOfTheMenuBar() {
        XCTAssertNil(way(runtime(.recording)))
        XCTAssertEqual(way(runtime(.paused, .paused)), .paused); XCTAssertEqual(way(runtime(.suppressed(.manualPause))), .paused)
        XCTAssertEqual(way(runtime(.paused, .paused), everything: true), .everything)
        XCTAssertEqual(way(runtime(.paused, .paused), chosen: false, everything: true), .off)
        for health in CaptureHealthState.allCases where health != .paused {
            XCTAssertEqual(way(runtime(.recording, health)), MenuBarPanelModel.lacksAccess(health) ? .access : nil, health.rawValue)
        }
        XCTAssertTrue(MenuBarPanelModel.lacksAccess(.inputTapUnavailable)); XCTAssertFalse(MenuBarPanelModel.lacksAccess(.awaitingInputEvidence))
        XCTAssertNil(way(runtime(.permissionsMissing, nil)), "not measured yet: nothing is held")
        XCTAssertNil(way(runtime(.suppressed(.secureInput), .excludedPrivateOrSecure)))
    }
    func testASheetClosesBeforeReglagesOpens() {
        var order: [String] = []
        FocusHold(way: .access) { order.append("open") }.leaving { order.append("close") }.act?()
        FocusHold(way: .paused) { order.append("resume") }.leaving { order.append("close") }.act?()
        XCTAssertEqual(order, ["close", "open", "resume"])
        XCTAssertNil(FocusHold(way: .everything).leaving {}.act)
    }

    private final class Identity: MinuteSealSigningIdentity {
        let info = DeviceIdentityInfo(deviceID: "focus-hold", publicKeyBase64: Data("key".utf8).base64EncodedString(), trustTier: "test", algorithm: "test-signature")
        func sign(_ message: Data) throws -> Data { Data(SHA256Digest.hashHex(message).utf8) }
    }
    /// « Reprendre… » under « Tout est suspendu »: it lifts that pause, and adds none to the recording.
    func testReprendreOfThePanelLiftsTheGlobalPauseAndAddsNone() throws {
        XCTAssertFalse(GoalongGlobalPause.isPaused())
        defer { _ = try? GoalongGlobalPause.setPaused(false) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("focus-hold-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("events"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = try JSONLStore(retentionDays: 0, eventsDirectory: root.appendingPathComponent("events"), prepareApplicationStorage: false)
        let integrity = IntegrityStateStore(fileURL: root.appendingPathComponent("integrity.json"), prepareStorage: {})
        let sealer = MinuteSealer(stateStore: integrity, identity: Identity(), initialDate: Date(), sealDirectory: root.appendingPathComponent("seals"),
                                  prepareStorage: {}, sealAppender: { _, _ in })
        let permissions = PermissionManager(statusProbe: { .galleryAllGranted }), state = CaptureState()
        let health = CaptureHealthStore(permissions: permissions, fileURL: root.appendingPathComponent("health.json"))
        var toggled = 0, lengths = 0
        let menu = MenuBarController(state: state, permissions: permissions, store: store,
                                     recorder: EventRecorder(store: store, integrityJournal: IntegrityJournal(stateStore: integrity), minuteSealer: sealer),
                                     configManager: ConfigManager(config: .default), eventTapStatus: { true }, currentSuppression: { nil },
                                     captureHealth: { CaptureHealthEvaluator.assess(health.snapshot, now: Date()) }, onDeleteDetails: { _, done in done(.success(0)) },
                                     onOpenDashboard: {}, onOpenMonitoring: {}, onOpenShare: {}, onTogglePause: { toggled += 1 }, onPause: { _ in lengths += 1 },
                                     onRequestPermissions: {}, onReloadConfig: { true }, onRetryKeychain: {}, onQuit: {})
        try GoalongGlobalPause.setPaused(true, recordingWasPaused: false)
        XCTAssertFalse(state.isCapturing)
        menu.togglePauseFromPanel()
        XCTAssertFalse(GoalongGlobalPause.isPaused()); XCTAssertTrue(state.isCapturing)
        XCTAssertEqual(toggled, 0, "the pause of the recording is another one"); XCTAssertEqual(lengths, 0)
        // The pause made by hand: only that one changes.
        state.setManualPaused(true)
        menu.togglePauseFromPanel()
        XCTAssertEqual(toggled, 1); XCTAssertFalse(GoalongGlobalPause.isPaused())
    }
}
#endif
