#if os(macOS)
import Ambiance
import Combine
import Foundation
import LocalHistoryCore
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

final class MenuBarPanelModelTests: XCTestCase {
    @MainActor private final class Fixture {
        let name = "menubar-model-" + UUID().uuidString
        let root = URL(fileURLWithPath: "/private/tmp/menubar-model-" + UUID().uuidString)
        let defaults: UserDefaults
        let modules: GoalongModuleStore
        let ambiance: AmbianceModule
        let state = CaptureState(isGloballyPaused: { false })
        var now = Date(timeIntervalSince1970: 1791716400)
        var calendar: Calendar
        var focus: ConcentrationController?
        var blocking: BlockingController?
        var health: CaptureHealthState = .ready
        var globallyPaused = GoalongGlobalPause()
        var consent = true
        var pauseAccepted = true
        var opened: [DashboardSection] = []
        var openedPanes: [SettingsPane] = []
        var played: [AmbianceSource] = []
        var openedDay = false
        var openedClassicMenu = false

        init() {
            defaults = UserDefaults(suiteName: name)!
            modules = GoalongModuleStore(defaults: defaults)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            self.calendar = calendar
            let root = root
            ambiance = AmbianceModule(settings: AmbianceSettings(defaults: defaults), supportDirectory: { root })
        }

        func startFocusController() throws {
            modules.setEnabled(.concentration, true)
            let store = FocusStore(directory: root.appendingPathComponent("concentration"))
            var settings = FocusSettings()
            settings.morningPrompt = false; settings.eveningPrompt = false
            try store.saveSettings(settings)
            focus = try ConcentrationController(store: store, clock: { [unowned self] in self.now },
                calendar: calendar, blocking: { [unowned self] in self.blocking })
        }

        func model(loadDay: ((Date) async throws -> GoalongLocalAnalytics.Day)? = nil) -> MenuBarPanelModel {
            MenuBarPanelModel(state: state, modules: modules, concentration: { [unowned self] in self.focus },
                ambianceModule: ambiance, blocking: { [unowned self] in self.blocking },
                health: { [unowned self] in self.health }, localHistoryEnabled: { [unowned self] in self.consent },
                globalPause: { [unowned self] in self.globallyPaused }, clock: { [unowned self] in self.now },
                calendar: calendar, loadDay: loadDay,
                playAmbiance: { [unowned self] _, source in self.played.append(source) },
                onTogglePause: { [unowned self] in
                    if self.pauseAccepted { self.state.setManualPaused(!self.state.isManuallyPaused) }
                }, onOpenSection: { [unowned self] in self.opened.append($0) },
                onOpenSettingsPane: { [unowned self] in self.openedPanes.append($0) },
                onOpenDay: { [unowned self] in self.openedDay = true },
                onShowClassicMenu: { [unowned self] in self.openedClassicMenu = true })
        }
    }

    @MainActor private func fixture() -> Fixture {
        let value = Fixture()
        let root = value.root, defaults = value.defaults, name = value.name
        addTeardownBlock {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        return value
    }

    @MainActor func testPauseUsesExistingActionAndHonorsCancellation() throws {
        let f = fixture(); try f.startFocusController()
        let model = f.model(); model.refreshRuntimeState()
        XCTAssertEqual(model.tracking, .active); XCTAssertTrue(model.focusAvailable)
        f.pauseAccepted = false; model.togglePause()
        XCTAssertEqual(model.tracking, .active); XCTAssertFalse(f.state.isManuallyPaused)
        f.pauseAccepted = true; model.togglePause()
        XCTAssertEqual(model.tracking, .paused(since: f.now)); XCTAssertFalse(model.focusAvailable)
        XCTAssertEqual(model.focusUnavailableReason, "Reprenez le suivi pour lancer une séance.")
        model.startFocus(); XCTAssertNil(f.focus?.currentSession)
        model.togglePause()
        XCTAssertEqual(model.tracking, .active); XCTAssertTrue(model.focusAvailable)
    }

    @MainActor func testGlobalPauseConsentAndCaptureFailuresRemainVisible() {
        let f = fixture(), model = f.model()
        f.globallyPaused.paused = true; f.globallyPaused.changedAt = f.now
        model.refreshRuntimeState(); XCTAssertEqual(model.tracking, .paused(since: f.now))
        f.globallyPaused.paused = false; f.consent = false
        model.refreshRuntimeState(); XCTAssertEqual(model.tracking, .attention("Enregistrement désactivé"))
        f.consent = true; f.health = .storageUnavailable
        model.refreshRuntimeState(); XCTAssertEqual(model.tracking, .attention(f.health.frenchTitle))
        f.health = .permissionRequired
        model.refreshRuntimeState(); XCTAssertEqual(model.tracking, .attention(f.health.frenchTitle))
        XCTAssertEqual(model.attentionTitle, f.health.frenchTitle)
        f.health = .ready; f.consent = false
        model.refreshRuntimeState(); XCTAssertEqual(model.attentionTitle, "Enregistrement désactivé")
        f.consent = true
        model.refreshRuntimeState(); XCTAssertNil(model.attentionTitle)
    }

    @MainActor func testAttentionAndUnavailableFocusOfferARepairAction() {
        let f = fixture(), model = f.model()
        f.health = .permissionRequired
        model.refreshRuntimeState()
        XCTAssertEqual(model.attentionFix, .permissions)
        model.perform(.permissions)
        XCTAssertEqual(f.openedPanes, [.permissions])
        f.health = .storageUnavailable; model.refreshRuntimeState()
        XCTAssertNil(model.attentionFix)
        f.health = .ready; model.refreshRuntimeState()
        XCTAssertNil(model.attentionFix)
        // Concentration is off: the reason names Réglages and the action opens the modules pane.
        XCTAssertEqual(model.focusUnavailableReason, "Activez Concentration dans Réglages.")
        XCTAssertEqual(model.focusUnavailableFix, .modules)
        model.perform(.modules); model.perform(.recording); model.perform(.app)
        XCTAssertEqual(f.openedPanes, [.permissions, .modules, .recording])
        XCTAssertEqual(f.opened, [.overview])
        // Recording is off while Concentration is on: the panel shows this case, with the recording pane.
        f.modules.setEnabled(.concentration, true); f.consent = false
        model.refreshRuntimeState()
        XCTAssertEqual(model.focusUnavailableReason, "Activez l’enregistrement dans Réglages.")
        XCTAssertEqual(model.focusUnavailableFix, .recording)
    }

    @MainActor func testFocusStartIsGreyedWhilePermissionOrRecordingIsMissing() {
        let f = fixture(), model = f.model()
        f.modules.setEnabled(.concentration, true)
        model.refreshRuntimeState()
        // A missing permission: the header repair is the one action, « Commencer » is greyed with its reason.
        model.focusAvailable = true; model.attentionFix = .permissions
        XCTAssertTrue(model.focusStartBlocked)
        XCTAssertEqual(model.focusBlockedReason, "Accès à rétablir avant de commencer.")
        XCTAssertNil(model.focusBlockedFix)
        model.attentionFix = nil
        XCTAssertFalse(model.focusStartBlocked); XCTAssertNil(model.focusBlockedReason)
        // Recording off: the header gear opens the settings, so the focus block adds no second button.
        f.consent = false; model.refreshRuntimeState()
        XCTAssertTrue(model.focusStartBlocked)
        XCTAssertEqual(model.tracking, .attention("Enregistrement désactivé"))
        XCTAssertEqual(model.focusBlockedReason, "Activez l’enregistrement dans Réglages.")
        XCTAssertNil(model.focusBlockedFix)
    }

    @MainActor func testConsentOffWinsOverTheManualPauseSetByProduction() {
        let f = fixture(), model = f.model()
        // applyCapabilityConsents sets the manual pause whenever consent is off.
        f.consent = false; f.state.setManualPaused(true)
        model.refreshRuntimeState()
        XCTAssertEqual(model.tracking, .attention("Enregistrement désactivé"))
        XCTAssertEqual(model.trackingDetail, "Activez l’enregistrement dans Réglages")
        f.globallyPaused.paused = true; f.globallyPaused.changedAt = f.now
        model.refreshRuntimeState()
        XCTAssertEqual(model.tracking, .paused(since: f.now), "The global pause still wins")
        f.globallyPaused.paused = false; f.consent = true
        model.refreshRuntimeState()
        guard case .paused = model.tracking else { return XCTFail("Manual pause shows once consent is back") }
    }

    @MainActor func testOpenAppButtonOpensTheOverviewAndNothingElse() {
        let f = fixture(), model = f.model()
        model.openApp()
        XCTAssertEqual(f.opened, [.overview]); XCTAssertTrue(f.openedPanes.isEmpty)
    }
    @MainActor func testAmbianceSourceAndPlayButtonsDoNothingWhileTheModuleIsOffAndSendTheMemberToModules() {
        let f = fixture(), model = f.model()
        model.togglePlay()
        model.play(AmbianceSource(id: "rain", title: "Pluie douce", kind: .texture, isAvailable: true))
        XCTAssertTrue(f.played.isEmpty, "Module off: no sound starts")
        XCTAssertEqual(f.openedPanes, [.modules, .modules])
    }

    @MainActor func testInactiveModuleCallsToActionOpenTheModulesPane() {
        let f = fixture(), model = f.model()
        model.enableAmbiance(); model.openModulesSettings()
        XCTAssertEqual(f.openedPanes, [.modules, .modules])
        XCTAssertTrue(f.opened.isEmpty)
        f.modules.setEnabled(.ambiance, true)
        model.enableAmbiance()
        XCTAssertEqual(f.opened, [.ambiance], "An enabled module still opens its own page")
    }

    @MainActor func testConcentrationOffExposesFlagAndStartOpensModulesPane() {
        let f = fixture(), model = f.model()
        model.refreshRuntimeState()
        XCTAssertFalse(model.concentrationEnabled)
        model.startFocus()
        XCTAssertEqual(f.openedPanes, [.modules]); XCTAssertTrue(f.opened.isEmpty)
        f.modules.setEnabled(.concentration, true); model.refreshRuntimeState()
        XCTAssertTrue(model.concentrationEnabled)
    }

    @MainActor func testGlobalPauseHeaderLabelSaysItOpensSettingsNotManualResume() {
        let f = fixture(), model = f.model()
        f.globallyPaused.paused = true; model.refreshRuntimeState()
        XCTAssertTrue(model.globalPaused)
        XCTAssertEqual(model.headerActionLabel, "\(GoalongGlobalPauseText.resume)…")
        XCTAssertNotEqual(model.headerActionLabel, "Reprendre le suivi")
        f.globallyPaused.paused = false; model.refreshRuntimeState()
        XCTAssertFalse(model.globalPaused)
        XCTAssertEqual(model.headerActionLabel, "Suspendre l’enregistrement")
    }

    @MainActor func testConsentOffFlagIsSetOnlyForConsent() {
        let f = fixture(), model = f.model()
        f.consent = false; model.refreshRuntimeState(); XCTAssertTrue(model.consentOff)
        f.globallyPaused.paused = true; model.refreshRuntimeState(); XCTAssertFalse(model.consentOff)
        f.globallyPaused.paused = false; f.consent = true; model.refreshRuntimeState(); XCTAssertFalse(model.consentOff)
    }

    @MainActor func testWorkIsUnknownUntilVerdictsExistLikeTheActivityPage() {
        let f = fixture(), model = f.model(), day = f.calendar.startOfDay(for: f.now)
        func value(_ kind: GoalongLocalAnalytics.Kind) -> GoalongLocalAnalytics.Day {
            .init(date: day, end: day.addingTimeInterval(86400), state: .ready, segments: [
                .init(start: day, end: day.addingTimeInterval(3600), kind: kind, application: "A", bundleIdentifier: nil, host: nil)
            ], eventCount: 1, classifierVersions: [])
        }
        XCTAssertNil(model.unclassifiedSeconds)
        model.applyDay(value(.unclassified)); XCTAssertFalse(model.workKnown)
        XCTAssertEqual(model.unclassifiedSeconds, 3600)
        model.applyDay(value(.work)); XCTAssertTrue(model.workKnown)
        XCTAssertEqual(model.unclassifiedSeconds, 0)
        model.applyDay(value(.other)); XCTAssertTrue(model.workKnown, "Mostly classified: work is a real zero")
        model.applyDay(.init(date: day, end: day.addingTimeInterval(86400), state: .incomplete,
                             segments: value(.work).segments, eventCount: 1, classifierVersions: []))
        XCTAssertTrue(model.dayUnavailable)
        XCTAssertFalse(model.workKnown)
        XCTAssertNil(model.unclassifiedSeconds)
        XCTAssertTrue(model.segments.isEmpty)
    }

    @MainActor func testPlannedMenuStartLinksCurrentActionAndPreservesParallelProcesses() throws {
        let f = fixture(); try f.startFocusController()
        let controller = try XCTUnwrap(f.focus)
        let earlier = FocusPlanItem(title: "Écrire la documentation", project: "A", estimateMinutes: 25)
        var chosen = FocusPlanItem(title: "Enregistrer la vidéo", project: "B", estimateMinutes: 25)
        chosen.nextAction = "Enregistrer l’introduction"
        let minute = try XCTUnwrap(FocusDayPlanner.localMinute(at: f.now, timeZoneID: "UTC"))
        let slot = FocusAgendaSlot(itemID: chosen.id, title: chosen.title, startMinute: minute, endMinute: minute + 25)
        let waiting = FocusAgentProcess(title: "Export", status: .waitingForYou, question: "Quel format ?")
        let answered = FocusAgentProcess(title: "Tests", status: .waitingForYou, question: "Quelle version ?", answer: "La dernière")
        let review = FocusAgentProcess(title: "Interface", status: .readyForReview)
        var plan = controller.plan
        plan.items = [earlier, chosen]
        plan.agenda = FocusAgenda(timeZoneID: "UTC", autoAdjust: false, slots: [slot])
        plan.processes = [waiting, answered, review]
        try controller.applyDayPlan(plan, expectedRevision: controller.plan.effectiveRevision)

        let model = f.model()
        model.refreshRuntimeState()
        XCTAssertEqual(model.dayAction?.itemID, chosen.id)
        XCTAssertEqual(model.dayAction?.nextAction, chosen.nextAction)
        XCTAssertEqual(model.waitingProcessCount, 1, "An answer recorded for an agent is not another unanswered question")
        XCTAssertEqual(model.reviewProcessCount, 1)
        model.startFocus()
        XCTAssertEqual(controller.currentSession?.planItemId, chosen.id)
        XCTAssertEqual(model.focusRun?.intent, chosen.title)
        XCTAssertEqual(model.focusRun?.nextAction, chosen.nextAction)
        XCTAssertEqual(controller.plan.processes, plan.processes, "A human session never changes concurrent agent states")
    }

    @MainActor func testRoutineInMenuDoesNotStartUnrelatedWorkOrInventAWorkSession() throws {
        let f = fixture(); try f.startFocusController()
        let controller = try XCTUnwrap(f.focus)
        let item = FocusPlanItem(title: "Relire le projet", project: nil, estimateMinutes: 25)
        let minute = try XCTUnwrap(FocusDayPlanner.localMinute(at: f.now, timeZoneID: "UTC"))
        let meal = FocusAgendaSlot(title: "Déjeuner", startMinute: minute, endMinute: minute + 30, fixed: true)
        var plan = controller.plan
        plan.items = [item]
        plan.agenda = FocusAgenda(timeZoneID: "UTC", autoAdjust: false, slots: [meal])
        try controller.applyDayPlan(plan, expectedRevision: controller.plan.effectiveRevision)

        let model = f.model(); model.refreshRuntimeState()
        XCTAssertEqual(model.dayAction?.title, meal.title)
        XCTAssertEqual(model.dayAction?.isRoutine, true)
        model.startFocus()
        XCTAssertNil(controller.currentSession)
        XCTAssertEqual(controller.plan.agenda?.slots.first?.state, .active)
        XCTAssertEqual(controller.plan.items.first?.status, .open)
        model.startFocus()
        XCTAssertNil(controller.currentSession)
        XCTAssertEqual(controller.plan.agenda?.slots.first?.state, .done)
        XCTAssertEqual(controller.plan.items.first?.status, .open)
    }

    @MainActor func testJevPlanActionRequiresOptInAndAnExplicitlyLinkedSession() throws {
        let f = fixture(); try f.startFocusController()
        let controller = try XCTUnwrap(f.focus)
        var item = FocusPlanItem(title: "Écrire le guide", project: "Documentation", estimateMinutes: 25)
        item.nextAction = "Décrire le premier exemple"
        item.doneWhen = "PRIVATE_DONE_CRITERION"
        item.contextURL = "https://example.com/PRIVATE_DOCUMENT"
        var plan = controller.plan
        plan.items = [item]
        plan.processes = [FocusAgentProcess(title: "Autre processus", status: .waitingForYou, question: "PRIVATE_AGENT_QUESTION")]
        try controller.applyDayPlan(plan, expectedRevision: controller.plan.effectiveRevision)
        XCTAssertNil(controller.currentJevPlanAction)
        try controller.startPlannedItem(item.id)
        XCTAssertNil(controller.currentJevPlanAction, "A chosen session is not consent to disclose its plan")
        var settings = controller.settings
        settings.usePlanContext = true
        try controller.updateSettings(settings)
        let context = try XCTUnwrap(controller.currentJevPlanAction)
        XCTAssertTrue(context.contains(item.title))
        XCTAssertTrue(context.contains(try XCTUnwrap(item.nextAction)))
        XCTAssertFalse(context.contains("PRIVATE_"), "Neither documents, done criteria nor agent questions are sent")
        settings.usePlanContext = false
        try controller.updateSettings(settings)
        XCTAssertNil(controller.currentJevPlanAction)
        try controller.stopSession()
        settings.usePlanContext = true
        try controller.updateSettings(settings)
        XCTAssertNil(controller.currentJevPlanAction)
        try controller.startSession(intent: "Travail libre", mode: FocusMode(minutes: 25))
        XCTAssertNil(controller.currentJevPlanAction, "An unrelated free session does not inherit another task's context")
    }

    @MainActor func testPomodoroAndFreeSessionsUseControllerAndRealPhaseClock() throws {
        let f = fixture(); try f.startFocusController()
        let model = f.model(); model.focusMinutes = 50; model.startFocus()
        XCTAssertEqual(f.focus?.currentSession?.mode.workMinutes, 50)
        XCTAssertEqual(model.focusRun?.remaining, 3000); XCTAssertEqual(model.focusRun?.cycles, 4)
        f.now = f.now.addingTimeInterval(1500); model.refreshRuntimeState()
        XCTAssertEqual(model.focusRun?.progress, 0.5); XCTAssertEqual(model.focusRun?.elapsed, 1500)
        let id = f.focus?.currentSession?.id
        model.pauseOrResumeFocus()
        XCTAssertEqual(f.opened.last, .concentration); XCTAssertEqual(f.focus?.currentSession?.id, id)
        XCTAssertEqual(model.focusRun?.isPaused, false)
        model.stopFocus(); XCTAssertNil(model.focusRun); XCTAssertNil(f.focus?.currentSession)
        model.focusKind = .free; model.startFocus()
        XCTAssertEqual(f.focus?.currentSession?.mode.kind, .free)
        XCTAssertNil(model.focusRun?.remaining); XCTAssertNil(model.focusRun?.progress)
        f.now = f.now.addingTimeInterval(37); model.refreshRuntimeState()
        XCTAssertEqual(model.focusRun?.elapsed, 37)
    }

    /// T-050 B1 correction 2: « Arrêter » in the panel asks the stop of the session's « Surveillance ».
    @MainActor func testPanelStopAsksTheSurveillanceStop() throws {
        let f = fixture(); try f.startFocusController()
        f.focus!.surveillanceLock = { _ in .password }
        try f.focus!.startSession(intent: "Écrire", mode: FocusMode(minutes: 25))
        let model = f.model(); var asked = 0
        model.confirmSurveillanceStop = { asked += 1; return false }
        model.stopFocus()
        XCTAssertNotNil(f.focus?.currentSession, "stop refused: the session and its surveillance go on")
        model.confirmSurveillanceStop = { asked += 1; return true }
        model.stopFocus()
        XCTAssertNil(f.focus?.currentSession); XCTAssertEqual(asked, 2)
    }

    /// A session stopped from the popover asks « C’est fait ? » inside the popover, with no floating panel; once answered
    /// or closed, the popover's content comes back. A session ended anywhere else keeps the floating panel.
    @MainActor func testStopFromPopoverAsksTheReviewInline() throws {
        let f = fixture(); try f.startFocusController()
        let model = f.model(); model.focusKind = .free; model.startFocus()
        let id = try XCTUnwrap(f.focus?.currentSession?.id)
        f.now = f.now.addingTimeInterval(600)
        model.stopFocus()
        let panel = try XCTUnwrap(f.focus?.panel)
        XCTAssertEqual(panel.kind, .sessionReview); XCTAssertEqual(panel.sessionID, id)
        XCTAssertFalse(f.focus!.presentsFloating(panel), "a stop from the popover opens no floating window")
        XCTAssertEqual(model.review?.sessionID, id); XCTAssertEqual(model.review?.intent, "Concentration")
        XCTAssertEqual(model.review?.seconds ?? 0, 600, accuracy: 1)
        f.now = f.now.addingTimeInterval(5); model.refreshRuntimeState()
        XCTAssertEqual(model.review?.sessionID, id, "still asked while pending (popover reopened)")
        model.answerReview(.partly, note: "Presque")
        XCTAssertNil(model.review); XCTAssertNil(f.focus?.panel); XCTAssertNil(f.focus?.inlineReviewSessionID)
        f.focus!.refresh()
        let saved = try XCTUnwrap(f.focus?.sessions.first { $0.id == id })
        XCTAssertEqual(saved.outcome, .partly); XCTAssertEqual(saved.note, "Presque")

        // « Fermer sans répondre »: the question goes, nothing is recorded.
        f.now = f.now.addingTimeInterval(60); model.startFocus()
        let second = try XCTUnwrap(f.focus?.currentSession?.id)
        f.now = f.now.addingTimeInterval(300); model.stopFocus()
        XCTAssertEqual(model.review?.sessionID, second)
        model.closeReview()
        XCTAssertNil(model.review); XCTAssertNil(f.focus?.panel)
        f.focus!.refresh(); XCTAssertNil(f.focus?.sessions.first { $0.id == second }?.outcome)

        // Ended elsewhere (main window, CLI, timer): the floating panel, as before.
        f.now = f.now.addingTimeInterval(60); model.startFocus()
        f.now = f.now.addingTimeInterval(300); try f.focus!.stopSession()
        XCTAssertTrue(f.focus!.presentsFloating(try XCTUnwrap(f.focus?.panel)))
        model.refreshRuntimeState(); XCTAssertNil(model.review)
    }

    @MainActor func testLockedSessionStopCannotBypassController() throws {
        let f = fixture(), list = LocalHistoryApp.BlockList(name: "Protégée")
        f.blocking = BlockingController(document: BlockingDocument(lists: [list]), clock: { f.now },
            calendar: f.calendar, continuous: { f.now.timeIntervalSince1970 }, runningApps: { [] })
        try f.startFocusController()
        try f.focus!.startSession(intent: "Écrire", mode: FocusMode(minutes: 25), blockListIds: [list.id], lock: true)
        let model = f.model(); model.stopFocus()
        XCTAssertNotNil(f.focus?.currentSession); XCTAssertNotNil(model.focusRun)
        XCTAssertEqual(f.opened.last, .concentration)
        XCTAssertEqual(f.blocking?.activeBlocks.first?.lock, .locked)
        // T-057 U1 (idea 3): the panel says until when, and offers no stop. Text only: the refusal above is the engine's.
        model.refreshRuntimeState()
        let until = try XCTUnwrap(model.focusRun?.lockedUntil)
        XCTAssertEqual(until, f.blocking?.activeBlocks.first?.end)
        XCTAssertTrue(try XCTUnwrap(model.focusRun?.lockedLine).hasPrefix("Verrouillé jusqu’à "))
    }

    @MainActor func testFreeSessionShowsNoLockLine() throws {
        let f = fixture()
        try f.startFocusController()
        try f.focus!.startSession(intent: "Écrire", mode: FocusMode(minutes: 25))
        let model = f.model(); model.refreshRuntimeState()
        XCTAssertNotNil(model.focusRun); XCTAssertNil(model.focusRun?.lockedUntil); XCTAssertNil(model.focusRun?.lockedLine)
    }

    /// T-050 B2c: the panel shows the running rules of « Blocages », the page's own objects, with the page's stop.
    @MainActor private func liveModel(_ f: Fixture, lock: BlockLock, jev: [JevSurveillanceRange] = []) -> (MenuBarPanelModel, LocalHistoryApp.BlockList) {
        // 10:00–12:00 every day; the fixture's clock reads Sunday 11:00 UTC.
        let range = BlockProgramRange(weekdays: Set(1...7), startMinute: 600, endMinute: 720, lock: lock)
        let list = LocalHistoryApp.BlockList(name: "Vidéo", sites: [.init(pattern: "example.invalid")],
                                             program: BlockProgram(ranges: [range]))
        f.blocking = BlockingController(document: BlockingDocument(lists: [list]), clock: { f.now },
            calendar: f.calendar, continuous: { f.now.timeIntervalSince1970 }, runningApps: { [] })
        f.modules.setEnabled(.blocking, true)
        let model = f.model(); model.braise = { nil }; model.surveillanceRanges = { jev }
        model.refreshRuntimeState()
        return (model, list)
    }

    /// ux-popover-02: « Bloque A et B » with a pause pool per list: the button names the one list it suspends.
    @MainActor func testPauseOfGroupedRuleNamesTheListItSuspends() throws {
        let f = fixture()
        func list(_ name: String, minutes: Int) -> LocalHistoryApp.BlockList {
            var range = BlockProgramRange(weekdays: Set(1...7), startMinute: 600, endMinute: 720, lock: .free)
            range.pause = PausePolicy(budgetMinutes: minutes, maxPauseMinutes: 5)
            return LocalHistoryApp.BlockList(name: name, sites: [.init(pattern: "\(name.lowercased()).invalid")], program: BlockProgram(ranges: [range]))
        }
        let a = list("Alpha", minutes: 10), b = list("Beta", minutes: 20)
        f.blocking = BlockingController(document: BlockingDocument(lists: [a, b]), clock: { f.now },
            calendar: f.calendar, continuous: { f.now.timeIntervalSince1970 }, runningApps: { [] })
        f.modules.setEnabled(.blocking, true)
        let model = f.model(); model.braise = { nil }; model.surveillanceRanges = { [] }
        model.refreshRuntimeState()
        let item = try XCTUnwrap(model.live.first { $0.pauseMinutes != nil })
        XCTAssertTrue(item.title.contains("Alpha") && item.title.contains("Beta"), item.title)
        XCTAssertEqual(item.pauseListName, item.pauseList == a.id ? "Alpha" : "Beta")
    }

    @MainActor func testFreeRunningRuleStopsFromPanelWithThePageSwitch() throws {
        let f = fixture(), (model, list) = liveModel(f, lock: .free)
        let item = try XCTUnwrap(model.live.first)
        XCTAssertEqual(model.live.count, 1); XCTAssertEqual(item.title, "Bloque Vidéo"); XCTAssertEqual(item.stop, .now)
        XCTAssertEqual(item.stopTitle, "Arrêter")
        XCTAssertTrue(item.stopHelp.contains("uniquement la plage en cours"))
        XCTAssertEqual(f.blocking?.activeBlocks.first?.listIDs, [list.id])
        model.stopLive(item.id)
        XCTAssertTrue(f.blocking?.activeBlocks.isEmpty == true); XCTAssertTrue(f.opened.isEmpty)
    }

    @MainActor func testProtectedRunningRulesNeverStopFromPanel() throws {
        for lock: BlockLock in [.typing, .password, .locked] {
            let f = fixture(), (model, _) = liveModel(f, lock: lock)
            let item = try XCTUnwrap(model.live.first), before = f.blocking?.activeBlocks
            XCTAssertFalse(before?.isEmpty ?? true)
            // The applied lock: « Mot de passe » without a password set holds like « Verrouillé ».
            let locked = item.lock == .locked
            XCTAssertEqual(locked, lock != .typing, "\(lock)")
            XCTAssertEqual(item.stop, locked ? .none : .page, "\(lock)")
            XCTAssertEqual(item.stopTitle, locked ? "" : "Gérer…")
            XCTAssertTrue(item.detail.contains(locked ? "Verrouillé" : "Texte à recopier"))
            model.stopLive(item.id)
            XCTAssertEqual(f.blocking?.activeBlocks, before, "\(lock): the panel never weakens a protected rule")
            XCTAssertEqual(f.opened, locked ? [] : [.blocking], "\(lock)")
        }
    }

    @MainActor func testRuleWithSurveillanceOpensThePageInsteadOfStopping() throws {
        let surveillance = JevSurveillanceRange(weekdays: Set(1...7), startMinute: 600, endMinute: 720, lock: .free,
                                                settings: JevInterventionSettings())
        let f = fixture(), (model, _) = liveModel(f, lock: .free, jev: [surveillance])
        let item = try XCTUnwrap(model.live.first { $0.stop != .none }), before = f.blocking?.activeBlocks
        XCTAssertEqual(item.stop, .page)
        model.stopLive(item.id)
        XCTAssertEqual(f.blocking?.activeBlocks, before); XCTAssertEqual(f.opened, [.blocking])
    }

    @MainActor func testBlockOutsideARuleShowsAndOnlyOpensThePage() throws {
        let f = fixture(), list = LocalHistoryApp.BlockList(name: "Sites")
        f.blocking = BlockingController(document: BlockingDocument(lists: [list]), clock: { f.now },
            calendar: f.calendar, continuous: { f.now.timeIntervalSince1970 }, runningApps: { [] })
        f.modules.setEnabled(.blocking, true)
        f.blocking?.start(listIDs: [list.id], until: f.now.addingTimeInterval(3600), lock: .free)
        let model = f.model(); model.braise = { nil }; model.surveillanceRanges = { [] }
        model.refreshRuntimeState()
        let item = try XCTUnwrap(model.live.first), before = f.blocking?.activeBlocks
        XCTAssertEqual(item.title, "Bloque Sites"); XCTAssertEqual(item.stop, .page)
        model.stopLive(item.id)
        XCTAssertEqual(f.blocking?.activeBlocks, before); XCTAssertEqual(f.opened, [.blocking])
    }

    @MainActor func testBlockingModuleOffShowsNoLiveRule() {
        let f = fixture(), (model, _) = liveModel(f, lock: .free)
        f.modules.setEnabled(.blocking, false); model.refreshRuntimeState()
        XCTAssertTrue(model.live.isEmpty)
    }

    @MainActor func testPlayNextStaysInCurrentFamilySkipsUnavailableAndWraps() throws {
        let f = fixture(); f.modules.setEnabled(.ambiance, true)
        try FileManager.default.createDirectory(at: f.root, withIntermediateDirectories: true)
        let first = f.root.appendingPathComponent("first.wav"), second = f.root.appendingPathComponent("second.wav")
        try Data().write(to: first); try Data().write(to: second)
        f.ambiance.settings.ownFiles = [first.path, f.root.appendingPathComponent("missing.wav").path, second.path]
        f.ambiance.settings.lastSource = "file:" + first.path
        let model = f.model(); model.playNext()
        XCTAssertEqual(f.played.last?.id, "file:" + second.path)
        XCTAssertEqual(f.played.last?.kind, .ownFile)
        f.ambiance.settings.lastSource = "file:" + second.path; model.playNext()
        XCTAssertEqual(f.played.last?.id, "file:" + first.path)
        f.ambiance.settings.lastSource = "ambre"; model.playNext()
        XCTAssertEqual(f.played.count, 2, "No installed focus source: never switch to another tab")
        XCTAssertTrue(model.ambianceSources.contains { $0.kind == .texture && !$0.isAvailable })
        model.ambianceVolume = 1.5
        XCTAssertEqual(f.ambiance.controller?.volume, 1); XCTAssertEqual(model.ambianceVolume, 1)
        model.ambianceVolume = .nan
        XCTAssertEqual(f.ambiance.controller?.volume, 0.5)
    }

    @MainActor func testDayProjectionPreservesTotalsAndLeavesCoverageGapsEmpty() {
        let f = fixture(), model = f.model(), day = f.calendar.startOfDay(for: f.now)
        let end = day.addingTimeInterval(86400)
        let value = GoalongLocalAnalytics.Day(date: day, end: end, state: .ready, segments: [
            .init(start: day, end: day.addingTimeInterval(3600), kind: .unobserved, application: nil, bundleIdentifier: nil, host: nil),
            .init(start: day.addingTimeInterval(3600), end: day.addingTimeInterval(7200), kind: .work, application: "Editor", bundleIdentifier: nil, host: nil),
            .init(start: day.addingTimeInterval(7200), end: day.addingTimeInterval(7500), kind: .other, application: "Video", bundleIdentifier: nil, host: nil),
            .init(start: day.addingTimeInterval(7500), end: day.addingTimeInterval(7800), kind: .unclassified, application: "Notes", bundleIdentifier: nil, host: nil)
        ], eventCount: 4, classifierVersions: [])
        model.applyDay(value)
        XCTAssertEqual(model.workSeconds, 3600); XCTAssertEqual(model.otherSeconds, 300)
        XCTAssertEqual(model.segments.count, 3)
        XCTAssertEqual(model.segments.first?.start, 1.0 / 24)
        XCTAssertTrue(model.segments.allSatisfy { $0.start >= 0 && $0.end <= 1 && $0.end > $0.start })
        model.openDay(); model.openSettings(); model.showClassicMenu()
        XCTAssertTrue(f.openedDay); XCTAssertEqual(f.opened.last, .settings); XCTAssertTrue(f.openedClassicMenu)
    }

    @MainActor func testRefreshCoalescesAndCloseRejectsLateAnalytics() async {
        let f = fixture()
        var requests = 0
        var continuation: CheckedContinuation<GoalongLocalAnalytics.Day, Error>?
        let model = f.model(loadDay: { _ in
            requests += 1
            return try await withCheckedThrowingContinuation { continuation = $0 }
        })
        model.refresh(); model.refresh()
        await Task.yield()
        XCTAssertEqual(requests, 1)
        model.stopRefreshing()
        let day = f.calendar.startOfDay(for: f.now)
        let value = GoalongLocalAnalytics.Day(date: day, end: day.addingTimeInterval(86400), state: .ready,
            segments: [.init(start: day, end: day.addingTimeInterval(600), kind: .work, application: "Editor", bundleIdentifier: nil, host: nil)],
            eventCount: 2, classifierVersions: [])
        continuation?.resume(returning: value)
        await Task.yield()
        XCTAssertEqual(model.workSeconds, 0)
    }

    @MainActor func testThreadStopsAtTheReadTimeAndLeavesTheSkippedHourEmpty() throws {
        let f = fixture()
        f.calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Paris"))
        let day = try XCTUnwrap(f.calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        let start = day.addingTimeInterval(90 * 60), now = day.addingTimeInterval(150 * 60)
        let model = f.model()
        model.applyDay(.init(date: day, end: now, state: .ready, segments: [
            .init(start: start, end: now, kind: .work, application: "Editor", bundleIdentifier: nil, host: nil)
        ], eventCount: 2, classifierVersions: []))
        XCTAssertEqual(model.workSeconds, 3600)
        XCTAssertEqual(model.segments.count, 2)
        let first = try XCTUnwrap(model.segments.first), last = try XCTUnwrap(model.segments.last)
        XCTAssertEqual(first.start * 24, 1.5, accuracy: 0.00001)
        XCTAssertEqual(first.end * 24, 2, accuracy: 0.00001)
        XCTAssertEqual(last.start * 24, 3, accuracy: 0.00001)
        XCTAssertEqual(last.end * 24, 3.5, accuracy: 0.00001)
    }

    @MainActor func testGlobalPauseCancelsAnInFlightDayAndDoesNotReadAgainUntilResume() async throws {
        let f = fixture()
        var requests = 0
        var continuation: CheckedContinuation<GoalongLocalAnalytics.Day, Error>?
        let day = f.calendar.startOfDay(for: f.now)
        let value = GoalongLocalAnalytics.Day(date: day, end: day.addingTimeInterval(86400), state: .ready,
            segments: [.init(start: day, end: day.addingTimeInterval(600), kind: .work, application: "Editor", bundleIdentifier: nil, host: nil)],
            eventCount: 2, classifierVersions: [])
        let model = f.model(loadDay: { _ in
            requests += 1
            if requests == 1 { return try await withCheckedThrowingContinuation { continuation = $0 } }
            return value
        })
        model.refresh()
        for _ in 0..<20 where continuation == nil { await Task.yield() }
        let pending = try XCTUnwrap(continuation)
        f.globallyPaused.paused = true
        model.refresh()
        pending.resume(returning: value)
        model.refresh()
        await Task.yield()
        XCTAssertEqual(requests, 1)
        XCTAssertFalse(model.workKnown)
        XCTAssertFalse(model.dayUnavailable)
        f.globallyPaused.paused = false
        model.refresh()
        for _ in 0..<20 where !model.workKnown { await Task.yield() }
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(model.workSeconds, 600)
    }

    private struct DayReadFailure: Error {}

    @MainActor func testFailedDayReadStaysFlaggedAfterRuntimeRefreshAndClearsOnSuccess() async {
        let f = fixture()
        var fail = true
        let day = f.calendar.startOfDay(for: f.now)
        let model = f.model(loadDay: { _ in
            if fail { throw DayReadFailure() }
            return GoalongLocalAnalytics.Day(date: day, end: day.addingTimeInterval(86400), state: .ready, segments: [], eventCount: 0, classifierVersions: [])
        })
        model.refresh()
        for _ in 0..<20 where !model.dayUnavailable { await Task.yield() }
        XCTAssertTrue(model.dayUnavailable)
        model.refreshRuntimeState()
        XCTAssertTrue(model.dayUnavailable)
        XCTAssertFalse(model.trackingDetail.contains("Journée indisponible"))
        fail = false
        model.refresh()
        for _ in 0..<20 where model.dayUnavailable { await Task.yield() }
        XCTAssertFalse(model.dayUnavailable)
    }
}
#endif
