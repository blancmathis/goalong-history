#if os(macOS)
import Ambiance
import AppleScreenTime
import XCTest
import LocalHistoryQueryCLI
@testable import LocalHistoryApp

final class ConcentrationControllerTests: XCTestCase {
    private func store() -> FocusStore {
        let root = URL(fileURLWithPath: "/private/tmp/focus-controller-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }; return FocusStore(directory: root)
    }
    private func quiet(_ store: FocusStore) throws {
        var settings = FocusSettings(); settings.morningPrompt = false; settings.eveningPrompt = false; try store.saveSettings(settings)
    }
    @MainActor func testOffCreatesNoControllerFactoryTimerPanelOrFileAndRoutesDisabled() throws {
        let name = "focus-off-" + UUID().uuidString, s = store()
        let defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
        let modules = GoalongModuleStore(defaults: defaults); var stores = 0, controllers = 0
        let runtime = ConcentrationRuntime(storeFactory: { stores += 1; return s }, factory: { store in controllers += 1; return try ConcentrationController(store: store) })
        runtime.start(modules: modules)
        XCTAssertNil(runtime.controller); XCTAssertEqual(stores, 0); XCTAssertEqual(controllers, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.directory.path))
        for command in ["focus status", "session current", "sessions", "plan show", "review show", "limits"] {
            XCTAssertThrowsError(try runtime.handle(.init(command: command))) { XCTAssertEqual($0 as? GoalongFocusError, .moduleDisabled) }
        }
        // No entry of its own: the page « Blocages » stays, and its part « Séances » offers to turn the module on.
        let sidebar = DashboardSection.sidebarSections(modules: modules.enabled)
        XCTAssertTrue(sidebar.contains(.blocking)); XCTAssertFalse(sidebar.contains(.concentration))
        XCTAssertEqual(DashboardSection.concentration.sidebarParent, .blocking)
    }
    /// R2-019: plan, review and session files saved under a pre-Gregorian key move to the Gregorian name, once.
    @MainActor func testLegacyCalendarDayFilesAreRenamedOnLoad() throws {
        let now = Date(timeIntervalSince1970: 1792065600)  // 2026-10-15 12:00 UTC
        for (identifier, today, yesterday) in [(Calendar.Identifier.buddhist, "2569-10-15", "2569-10-14"), (.japanese, "0008-10-15", "0008-10-14"), (.indian, "1948-07-23", "1948-07-22")] {
            var legacy = Calendar(identifier: identifier); legacy.timeZone = TimeZone(identifier: "UTC")!
            let s = store(); try quiet(s)
            let session = FocusSession(intent: "Lire", mode: FocusMode(minutes: 5), startedAt: now.addingTimeInterval(-86_400), events: [.init(kind: .start, at: now.addingTimeInterval(-86_400))])
            try s.saveSessions([session], day: yesterday)
            try s.savePlans([FocusPlan(day: today)], review: FocusReview(day: yesterday))
            for _ in 0..<2 {  // the second launch changes nothing
                let c = try ConcentrationController(store: s, clock: { now }, calendar: legacy)
                XCTAssertEqual(try c.plan(on: "2026-10-15").day, "2026-10-15");
                XCTAssertEqual(try s.plan("2026-10-15")?.day, "2026-10-15", "\(identifier)")
                XCTAssertEqual(try s.sessions("2026-10-14").count, 1, "\(identifier)")
                XCTAssertEqual(try s.review("2026-10-14")?.day, "2026-10-14")
                XCTAssertEqual(try s.sessionDays(), ["2026-10-14"]); XCTAssertEqual(try s.planDays(), ["2026-10-15"])
            }
        }
    }
    @MainActor func testRestoreRunningAndAppClosedEnd() throws {
        let s = store(); try quiet(s)
        var now = Date(timeIntervalSince1970: 1791201600)
        let c = try ConcentrationController(store: s, clock: { now })
        try c.startSession(intent: "Écrire", mode: FocusMode(minutes: 5))
        let id = c.currentSession!.id
        now = now.addingTimeInterval(120)
        let restored = try ConcentrationController(store: s, clock: { now })
        XCTAssertEqual(restored.currentSession?.id, id); XCTAssertEqual(restored.phase?.kind, .work)
        now = now.addingTimeInterval(300)
        let closed = try ConcentrationController(store: s, clock: { now })
        XCTAssertNil(closed.currentSession)
        let values = try s.sessions(BlockingController.dayKey(now))
        XCTAssertEqual(values.last?.events.last?.reason, .appClosed)
        XCTAssertNil(values.last?.outcome)
    }
    @MainActor func testWorkBlocksBreaksAndLockedStopSkipBothAppAndCLI() throws {
        let s = store(); try quiet(s); var now = Date(timeIntervalSince1970: 1791201600)
        let list = BlockList(name: "Sites", sites: [.init(pattern: "example.org")])
        let b = BlockingController(document: BlockingDocument(lists: [list]), clock: { now }, continuous: { now.timeIntervalSince1970 })
        let c = try ConcentrationController(store: s, clock: { now }, blocking: { b })
        var mode = FocusMode(); mode.kind = .pomodoro; mode.workMinutes = 5
        try c.startSession(intent: "Travail", mode: mode, blockListIds: [list.id], lock: true)
        XCTAssertEqual(b.activeBlocks.count, 1); XCTAssertEqual(b.activeBlocks[0].lock, .locked)
        XCTAssertThrowsError(try c.stopSession()) { XCTAssertEqual($0 as? FocusFailure, .locked) }
        XCTAssertThrowsError(try c.skipPhase()) { XCTAssertEqual($0 as? FocusFailure, .locked) }
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: GoalongModule.concentration.defaultsKey)
        let modules = GoalongModuleStore(defaults: defaults)
        let runtime = ConcentrationRuntime(storeFactory: { s }, factory: { _ in c }, blockingProvider: { b }, presentsPanels: false); runtime.start(modules: modules)
        XCTAssertThrowsError(try runtime.handle(.init(command: "session stop"))) { XCTAssertEqual($0 as? GoalongFocusError, .locked) }
        modules.setEnabled(.concentration, false); XCTAssertTrue(modules.isEnabled(.concentration)); XCTAssertNotNil(runtime.controller)
        now = now.addingTimeInterval(300); c.refresh()
        XCTAssertEqual(c.phase?.kind, .shortBreak); XCTAssertTrue(b.activeBlocks.isEmpty)
        now = now.addingTimeInterval(300); c.refresh(); XCTAssertEqual(c.phase?.kind, .work); XCTAssertEqual(b.activeBlocks.count, 1)
    }
    /// R4-concentration-01: a session list cannot be deleted during a free break; a list gone anyway
    /// (older build, hand edit) does not release the session's other lists.
    @MainActor func testSessionListsSurviveDeletionDuringBreak() throws {
        let s = store(); try quiet(s); var now = Date(timeIntervalSince1970: 1791201600)
        let social = BlockList(name: "Réseaux", sites: [.init(pattern: "example.org")])
        let video = BlockList(name: "Vidéos", sites: [.init(pattern: "example.net")])
        let b = BlockingController(document: BlockingDocument(lists: [social, video]), clock: { now }, continuous: { now.timeIntervalSince1970 })
        let c = try ConcentrationController(store: s, clock: { now }, blocking: { b })
        var mode = FocusMode(); mode.kind = .pomodoro; mode.workMinutes = 5
        try c.startSession(intent: "Travail", mode: mode, blockListIds: [social.id, video.id], lock: true)
        now = now.addingTimeInterval(300); c.refresh(); XCTAssertEqual(c.phase?.kind, .shortBreak); XCTAssertTrue(b.activeBlocks.isEmpty)
        // Without the guard (no wired session), the list goes; the next work phase still blocks the other one.
        b.delete(video.id); XCTAssertNil(b.list(video.id))
        now = now.addingTimeInterval(300); c.refresh()
        XCTAssertEqual(c.phase?.kind, .work); XCTAssertNil(c.error)
        XCTAssertEqual(b.activeBlocks.map(\.listIDs), [[social.id]]); XCTAssertEqual(b.activeBlocks.first?.lock, .locked)
        // Wired as the app does, the delete is refused while the session runs.
        b.focusSessionUsesList = { c.currentSession?.blockListIds.contains($0) == true }
        now = now.addingTimeInterval(300); c.refresh(); XCTAssertTrue(b.activeBlocks.isEmpty)
        b.delete(social.id)
        XCTAssertNotNil(b.list(social.id)); XCTAssertEqual(b.error, "La séance de concentration en cours bloque cette liste. Arrêtez la séance pour la supprimer.")
    }
    /// H31 L1: a block error the member closed stays closed while it is the same failure.
    @MainActor func testClosedBlockErrorIsNotRepublishedByTheNextRefresh() throws {
        let s = store(); try quiet(s); var now = Date(timeIntervalSince1970: 1791201600)
        let social = BlockList(name: "Réseaux", sites: [.init(pattern: "example.org")])
        let b = BlockingController(document: BlockingDocument(lists: [social]), clock: { now }, continuous: { now.timeIntervalSince1970 })
        let c = try ConcentrationController(store: s, clock: { now }, blocking: { b })
        var mode = FocusMode(); mode.kind = .pomodoro; mode.workMinutes = 5
        try c.startSession(intent: "Travail", mode: mode, blockListIds: [social.id])
        now = now.addingTimeInterval(300); c.refresh(); b.delete(social.id)
        now = now.addingTimeInterval(300); c.refresh()
        XCTAssertNotNil(c.error)
        c.error = nil; now = now.addingTimeInterval(5); c.refresh(); c.refresh()
        XCTAssertNil(c.error)
    }
    /// H31 L2: answering for an older session leaves the panel of another one alone.
    @MainActor func testOutcomeOfAnOlderSessionKeepsTheOtherPanel() throws {
        let s = store(); try quiet(s); let now = Date(timeIntervalSince1970: 1791201600)
        let c = try ConcentrationController(store: s, clock: { now })
        try c.startSession(intent: "Un", mode: FocusMode(minutes: nil)); let first = try XCTUnwrap(c.currentSession).id; try c.stopSession(outcome: nil, note: nil)
        try c.startSession(intent: "Deux", mode: FocusMode(minutes: nil)); let second = try XCTUnwrap(c.currentSession).id; try c.stopSession(outcome: nil, note: nil)
        XCTAssertEqual(c.panel?.sessionID, second)
        try c.recordOutcome(sessionID: first, outcome: .done)
        XCTAssertEqual(c.panel?.sessionID, second)
        try c.recordOutcome(sessionID: second, outcome: .done)
        XCTAssertNil(c.panel)
    }
    /// H31 L3: the session question survives the evening time; the evening review comes after it.
    @MainActor func testEveningReviewWaitsForTheSessionQuestion() throws {
        let s = store(); var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var settings = FocusSettings(); settings.morningPrompt = false; settings.eveningPrompt = true; settings.eveningMinute = 18 * 60 + 30; try s.saveSettings(settings)
        var now = calendar.date(from: .init(year: 2026, month: 10, day: 5, hour: 17, minute: 50))!
        let c = try ConcentrationController(store: s, clock: { now }, calendar: calendar)
        try c.startSession(intent: "Écrire", mode: FocusMode(minutes: 45))
        let id = try XCTUnwrap(c.currentSession).id
        now = calendar.date(from: .init(year: 2026, month: 10, day: 5, hour: 18, minute: 35))!; c.refresh()
        XCTAssertEqual(c.panel?.kind, .sessionReview); XCTAssertEqual(c.panel?.sessionID, id)
        try c.recordOutcome(sessionID: id, outcome: .done); XCTAssertNil(c.panel)
        c.refresh(); XCTAssertEqual(c.panel?.kind, .evening)
    }
    /// H31: the socket path re-parses every request app side (ConcentrationRuntime.handle → validated()), so a short `--pomodoro` never reaches `n[3]`.
    func testSocketPomodoroNeedsFourValuesAppSide() throws {
        for value in ["25", "25/5", "25/5/15", "25//15/4", "25/5/15/4/9", "25/5/15/x"] {
            let request = GoalongFocusRequest(command: "session start", options: ["--intent": "Lire", "--pomodoro": value])
            XCTAssertThrowsError(try request.validated(), value) { XCTAssertEqual($0 as? GoalongFocusError, .invalidArgument) }
        }
        XCTAssertNoThrow(try GoalongFocusRequest(command: "session start", options: ["--intent": "Lire", "--pomodoro": "25/5/15/4"]).validated())
    }
    /// R4-concentration-02: a link to an item done since it was chosen is dropped; the session starts.
    @MainActor func testStalePlanLinkIsDroppedAtStart() throws {
        let s = store(); try quiet(s); let c = try ConcentrationController(store: s)
        let day = BlockingController.dayKey(Date())
        let item = try c.addPlanItem(title: "Rédiger rapport", day: day)
        XCTAssertEqual(c.openPlanItemID(item.id), item.id); XCTAssertNil(c.openPlanItemID(nil))
        try c.setItemStatus(item.id, day: day, status: .done)
        XCTAssertNil(c.openPlanItemID(item.id)); XCTAssertNil(c.openPlanItemID(UUID()))
        try c.startSession(intent: item.title, mode: FocusMode(minutes: 25), planItemId: c.openPlanItemID(item.id))
        XCTAssertEqual(c.currentSession?.intent, "Rédiger rapport"); XCTAssertNil(c.currentSession?.planItemId)
    }
    /// R4-concentration-04: the ten-item limit has its own failure, also when a move fills tomorrow.
    @MainActor func testFullPlanSaysSo() throws {
        let s = store(); try quiet(s); let c = try ConcentrationController(store: s)
        let day = BlockingController.dayKey(Date()), tomorrow = BlockingController.dayKey(Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
        for i in 0..<FocusPlan.maximumItems { try c.addPlanItem(title: "Demain \(i)", day: tomorrow) }
        XCTAssertThrowsError(try c.addPlanItem(title: "Onzième", day: tomorrow)) { XCTAssertEqual($0 as? FocusFailure, .planFull) }
        let item = try c.addPlanItem(title: "Aujourd’hui", day: day)
        XCTAssertThrowsError(try c.movePlanItem(item.id, day: day, to: tomorrow)) { XCTAssertEqual($0 as? FocusFailure, .planFull) }
        XCTAssertEqual(try c.plan(on: day).items.first?.status, .open); XCTAssertEqual(try c.plan(on: tomorrow).items.count, 10)
        XCTAssertEqual(FocusUIError.message(FocusFailure.planFull), "Le plan compte déjà dix tâches.")
    }
    /// R4-concentration-07: a panel action that fails opens the Concentration page, where its error shows.
    @MainActor func testPanelErrorOpensThePage() throws {
        let s = store(); try quiet(s); let c = try ConcentrationController(store: s)
        var opened: [FocusPanel.Kind] = []; c.onOpenRequested = { opened.append($0) }
        c.reportPanelError("Plus de joker ce mois-ci, ou le délai est passé.")
        XCTAssertEqual(c.error, "Plus de joker ce mois-ci, ou le délai est passé."); XCTAssertEqual(opened.count, 1)
    }
    @MainActor func testBreakBlockingFreeAndOpenLeaseRenewal() throws {
        let s = store(); try quiet(s); var now = Date(timeIntervalSince1970: 1791201600)
        let list = BlockList(name: "Apps")
        let b = BlockingController(document: BlockingDocument(lists: [list]), clock: { now }, continuous: { now.timeIntervalSince1970 })
        let c = try ConcentrationController(store: s, clock: { now }, blocking: { b })
        var mode = FocusMode(); mode.kind = .pomodoro; mode.workMinutes = 5
        try c.startSession(intent: "Écrire", mode: mode, blockListIds: [list.id], blockDuringBreaks: true, lock: true)
        now = now.addingTimeInterval(300); c.refresh(); XCTAssertEqual(b.activeBlocks.first?.lock, .free)
        try c.stopSession(); XCTAssertTrue(b.activeBlocks.isEmpty)
        mode = FocusMode(minutes: nil); try c.startSession(intent: "Lire", mode: mode, blockListIds: [list.id])
        let before = b.activeBlocks.first!.end
        now = now.addingTimeInterval(45); c.refresh(); XCTAssertGreaterThan(b.activeBlocks.first!.end, before)
        try c.stopSession(); XCTAssertTrue(b.activeBlocks.isEmpty)
    }
    @MainActor func testAudioWorkBreakStopAndOutcomeDismissed() throws {
        let s = store(); try quiet(s); var now = Date(timeIntervalSince1970: 1791201600)
        let audio = AudioSpy(), c = try ConcentrationController(store: s, clock: { now }, audio: audio)
        var mode = FocusMode(); mode.kind = .pomodoro; mode.workMinutes = 5
        try c.startSession(intent: "Écrire", mode: mode, ambiance: true)
        XCTAssertEqual(audio.actions, ["work"])
        now = now.addingTimeInterval(300); c.refresh(); XCTAssertEqual(audio.actions, ["work", "break"])
        try c.stopSession(); XCTAssertEqual(audio.actions.last, "stop"); XCTAssertEqual(c.panel?.kind, .sessionReview)
        c.dismissPanel(); XCTAssertNil(c.sessions.last?.outcome)
    }
    @MainActor func testPlanReviewMovesBoundsAndCarryIdentityPreservesHumanItem() throws {
        let s = store(); try quiet(s); let c = try ConcentrationController(store: s)
        let day = BlockingController.dayKey(Date()), tomorrow = BlockingController.dayKey(Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
        let item = try c.addPlanItem(title: "Écrire", day: day, estimateMinutes: 30)
        let human = try c.addPlanItem(title: "Commencer", day: tomorrow)
        try c.setReview(FocusReview(day: day, items: [.init(id: item.id, toDay: tomorrow)], tomorrowFirst: "Commencer"))
        var next = try c.plan(on: tomorrow); XCTAssertEqual(next.items.count, 3); XCTAssertEqual(next.items.first?.title, "Commencer")
        try c.setReview(FocusReview(day: day, items: [.init(id: item.id, toDay: tomorrow)], tomorrowFirst: "Finir"))
        next = try c.plan(on: tomorrow); XCTAssertEqual(next.items.count, 3); XCTAssertTrue(next.items.contains { $0.id == human.id })
        XCTAssertEqual(try c.plan(on: day).items.first?.status, .moved)
        XCTAssertThrowsError(try c.addPlanItem(title: "a\nb", day: day))
        for i in 0..<7 { _ = try c.addPlanItem(title: "\(i)", day: tomorrow) }
        XCTAssertThrowsError(try c.addPlanItem(title: "11e", day: tomorrow))
    }
    @MainActor func testPromptOneReminderAndStatusChangesOnly() throws {
        let s = store(); var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var settings = FocusSettings(); settings.morningPrompt = true
        try s.saveSettings(settings)
        var now = calendar.date(from: .init(year: 2026, month: 10, day: 5, hour: 7))!
        let c = try ConcentrationController(store: s, clock: { now }, calendar: calendar)
        var changes = 0; c.onStatusChange = { _ in changes += 1 }
        c.observe(.init(at: now, input: true, context: "a")); XCTAssertEqual(c.panel?.kind, .morning)
        c.observe(.init(at: now, input: true, context: "a")); XCTAssertEqual(changes, 1)
        c.promptLater(); now = now.addingTimeInterval(1800); c.refresh(); XCTAssertEqual(c.panel?.kind, .morning)
        c.promptLater(); now = now.addingTimeInterval(1800); c.refresh(); XCTAssertNil(c.panel)
        let restored = try ConcentrationController(store: s, clock: { now }, calendar: calendar)
        restored.observe(.init(at: now, input: true, context: "a")); XCTAssertNil(restored.panel)
    }
    @MainActor func testCLIPlanJSONRoundTripAndEveryRoute() throws {
        let s = store(); try quiet(s)
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: GoalongModule.concentration.defaultsKey)
        let runtime = ConcentrationRuntime(storeFactory: { s }, factory: { try ConcentrationController(store: $0) }, presentsPanels: false); runtime.start(modules: GoalongModuleStore(defaults: defaults))
        let add = try GoalongFocusCLI.parse(command: "plan", arguments: ["add", "Écrire", "--estimate", "30"])
        let shown = try runtime.handle(add)
        let set = try GoalongFocusCLI.parse(command: "plan", arguments: ["set", "--file", "-"], readFile: { _ in shown })
        XCTAssertEqual(try runtime.handle(set), shown)
        let value = try FocusJSON.decode(FocusPlan.self, from: shown), id = value.items[0].id.uuidString
        for action in ["done", "drop"] { _ = try runtime.handle(GoalongFocusCLI.parse(command: "plan", arguments: [action, id])) }
        for command in ["focus status", "session current", "sessions", "plan show", "review show", "limits"] {
            let p = command.split(separator: " ").map(String.init)
            _ = try runtime.handle(GoalongFocusCLI.parse(command: p[0], arguments: Array(p.dropFirst())))
        }
        _ = try runtime.handle(GoalongFocusCLI.parse(command: "session", arguments: ["start", "--intent", "Lire", "--open"]))
        _ = try runtime.handle(GoalongFocusCLI.parse(command: "session", arguments: ["stop", "--outcome", "partly", "--note", "Suite demain"]))
        XCTAssertThrowsError(try runtime.handle(.init(command: "session skip"))) { XCTAssertEqual($0 as? GoalongFocusError, .notFound) }
        let body = Data("{\"items\":[{\"outcome\":\"done\"}]}".utf8)
        _ = try runtime.handle(GoalongFocusCLI.parse(command: "review", arguments: ["set", "--file", "-"], readFile: { _ in body }))
        XCTAssertEqual(runtime.controller?.review?.items.first?.id.uuidString, id)
        XCTAssertThrowsError(try runtime.handle(.init(command: "plan add", options: ["title": "Invalid", "--estimate": "9999"])))
    }
    @MainActor func testForwardClockJumpCannotCutFocusLockShort() throws {
        let s = store(); try quiet(s); var now = Date(timeIntervalSince1970: 1791201600), uptime = 100.0
        let list = BlockList(name: "Travail")
        let b = BlockingController(document: .init(lists: [list]), clock: { now }, continuous: { uptime }, boot: { "boot" })
        let c = try ConcentrationController(store: s, clock: { now }, blocking: { b })
        try c.startSession(intent: "Écrire", mode: FocusMode(minutes: 5), blockListIds: [list.id], lock: true)
        now = now.addingTimeInterval(1800); uptime += 1; c.refresh()
        XCTAssertTrue(c.hasLockedBlock); XCTAssertEqual(c.phase?.kind, .work)
        XCTAssertThrowsError(try c.stopSession()) { XCTAssertEqual($0 as? FocusFailure, .locked) }
    }
    @MainActor func testEarnedCreditFailureStillEndsTheSessionInMemory() throws {
        let s = store(); try quiet(s); var now = Date(timeIntervalSince1970: 1791453600)
        let list = BlockList(name: "Sites", quotaMinutesPerDay: 10, earn: .init())
        var document = BlockingDocument(lists: [list]), usage = BlockDayUsage(day: BlockingController.dayKey(now))
        usage.earnedSessionIDs = (0..<4096).map { _ in UUID() }; document.usage = usage
        let b = BlockingController(document: document, clock: { now }, continuous: { now.timeIntervalSince1970 })
        let c = try ConcentrationController(store: s, clock: { now }, blocking: { b })
        try c.startSession(intent: "Écrire", mode: FocusMode(minutes: 60), blockListIds: [list.id])
        now = now.addingTimeInterval(600)
        XCTAssertNoThrow(try c.stopSession(outcome: .done))
        XCTAssertNil(c.currentSession); XCTAssertNil(c.phase); XCTAssertTrue(b.activeBlocks.isEmpty); XCTAssertNotNil(c.error)
        XCTAssertEqual(c.sessions.last?.events.filter { $0.kind == .stop }.count, 1)
        // A timed session reaching its end through refresh also ends once.
        try c.startSession(intent: "Lire", mode: FocusMode(minutes: 5))
        now = now.addingTimeInterval(300); c.refresh(); c.refresh()
        XCTAssertNil(c.currentSession)
        XCTAssertEqual(c.sessions.last?.events.filter { $0.kind == .stop }.count, 1)
        XCTAssertEqual(c.sessions.last?.events.last?.reason, .completed)
    }
    @MainActor func testReviewPanelKeepsCLINoteAndSessionAfterMidnight() throws {
        let s = store(); try quiet(s); var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var now = calendar.date(from: .init(year: 2026, month: 10, day: 5, hour: 23, minute: 30))!
        let c = try ConcentrationController(store: s, clock: { now }, calendar: calendar)
        try c.startSession(intent: "Écrire", mode: FocusMode(minutes: nil))
        now = now.addingTimeInterval(50 * 60); c.refresh()
        try c.stopSession(outcome: .partly, note: "reste les tests")
        XCTAssertEqual(c.panel?.kind, .sessionReview)
        XCTAssertFalse(c.sessions.contains { $0.id == c.panel?.sessionID }, "the session is stored under its start day")
        let reviewed = try XCTUnwrap(c.reviewedSession); XCTAssertEqual(reviewed.id, c.panel?.sessionID)
        XCTAssertEqual(reviewed.intent, "Écrire"); XCTAssertEqual(reviewed.note, "reste les tests")
        XCTAssertEqual(FocusPanelMath.workSeconds(reviewed), 50 * 60, accuracy: 1)
        try c.recordOutcome(sessionID: reviewed.id, outcome: .done, note: reviewed.note)
        XCTAssertNil(c.reviewedSession)
        let saved = try s.sessions("2026-10-05").first { $0.id == reviewed.id }
        XCTAssertEqual(saved?.outcome, .done); XCTAssertEqual(saved?.note, "reste les tests")
    }
    @MainActor func testDayKeysStayCivilGregorianWithABuddhistSystemCalendar() throws {
        let s = store(); try quiet(s); var calendar = Calendar(identifier: .buddhist); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        let now = Date(timeIntervalSince1970: 1791201600)
        let c = try ConcentrationController(store: s, clock: { now }, calendar: calendar)
        let today = FocusCalendar.dayKey(now, calendar: calendar)
        XCTAssertTrue(today.hasPrefix("2026-")); XCTAssertEqual(c.plan.day, today)
        _ = try c.setCommitment(period: .init(kind: .day, key: today), kind: .sessions, target: 1)
        XCTAssertNotNil(c.todayCommitment)
        XCTAssertEqual(try c.dayAfter("2026-10-31"), "2026-11-01")
        try c.startSession(intent: "Écrire", mode: FocusMode(minutes: 5))
        XCTAssertEqual(try s.sessions(today).count, 1)
    }
    @MainActor func testReviewSavedAfterMidnightMovesItemsToTheDayAfterThePlan() throws {
        let s = store(); try quiet(s); var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var now = calendar.date(from: .init(year: 2026, month: 10, day: 5, hour: 23, minute: 50))!
        let c = try ConcentrationController(store: s, clock: { now }, calendar: calendar)
        let item = try c.addPlanItem(title: "Rédiger", day: "2026-10-05")
        now = now.addingTimeInterval(15 * 60); c.refresh()   // 00:05 on 2026-10-06
        // The sheet path: it used Date() + 1 day, which gave 2026-10-07 here.
        let review = try ConcentrationReviewSheet.review(of: try c.plan(on: "2026-10-05"), choices: [item.id: .tomorrow],
                                                         tomorrowFirst: " Relire ", note: "", controller: c)
        XCTAssertEqual(review.items.first?.toDay, "2026-10-06"); XCTAssertEqual(review.tomorrowFirst, "Relire")
        try c.setReview(review)
        XCTAssertEqual(try c.plan(on: "2026-10-06").items.map(\.title), ["Relire", "Rédiger"])
        XCTAssertTrue(try c.plan(on: "2026-10-07").items.isEmpty)
    }
    @MainActor func testReReviewWithdrawsOnlyTheStillOpenMovedCopy() throws {
        let s = store(); try quiet(s); var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: .init(year: 2026, month: 10, day: 5, hour: 20))!
        let c = try ConcentrationController(store: s, clock: { now }, calendar: calendar)
        let (d0, d1, d2) = ("2026-10-05", "2026-10-06", "2026-10-07")
        let item = try c.addPlanItem(title: "Rédiger", day: d0), human = try c.addPlanItem(title: "Appeler", day: d1)
        // (a) moved, then answered done: the open copy leaves tomorrow; the human item stays.
        try c.setReview(FocusReview(day: d0, items: [.init(id: item.id, toDay: d1)], tomorrowFirst: "Relire"))
        XCTAssertTrue(try c.plan(on: d1).items.contains { $0.id == item.id })
        try c.setReview(FocusReview(day: d0, items: [.init(id: item.id, outcome: .done)], tomorrowFirst: "Relire"))
        XCTAssertEqual(try c.plan(on: d1).items.map(\.title), ["Relire", "Appeler"])
        XCTAssertEqual(try c.plan(on: d0).items.first?.status, .done)
        // (b) moved to D+1, then to D+2: one copy, in D+2 only.
        try c.setReview(FocusReview(day: d0, items: [.init(id: item.id, toDay: d1)]))
        try c.setReview(FocusReview(day: d0, items: [.init(id: item.id, toDay: d2)]))
        XCTAssertFalse(try c.plan(on: d1).items.contains { $0.id == item.id })
        XCTAssertEqual(try c.plan(on: d2).items.filter { $0.id == item.id }.count, 1)
        // (c) a copy finished in its new day stays when the review changes again.
        try c.setItemStatus(item.id, day: d2, status: .done)
        try c.setReview(FocusReview(day: d0, items: [.init(id: item.id, outcome: .notDone)]))
        XCTAssertEqual(try c.plan(on: d2).items.first { $0.id == item.id }?.status, .done)
        // (d) a removal that empties the day is saved without error; reopen also withdraws the copy.
        try c.movePlanItem(item.id, day: d0, to: "2026-10-08")
        try c.reopenPlanItem(item.id, day: d0)
        XCTAssertTrue(try c.plan(on: "2026-10-08").items.isEmpty)
        XCTAssertEqual(try c.plan(on: d0).items.first?.status, .open)
        XCTAssertTrue(try c.plan(on: d1).items.contains { $0.id == human.id })
    }
    @MainActor func testSessionsCommitmentProgressCountsOldOpenSessionsAndFollowsNewStops() throws {
        let s = store(); try quiet(s); var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // An open session started three days before the week (2026-W41 starts Monday 5 October).
        var now = calendar.date(from: .init(year: 2026, month: 10, day: 2, hour: 9))!
        let c = try ConcentrationController(store: s, clock: { now }, calendar: calendar)
        try c.startSession(intent: "Longue", mode: FocusMode(minutes: nil))
        now = calendar.date(from: .init(year: 2026, month: 10, day: 5, hour: 9))!; c.refresh()
        let week = FocusCommitmentPeriod(kind: .week, key: "2026-W41")
        let value = try c.setCommitment(period: week, kind: .sessions, target: 3)
        now = now.addingTimeInterval(1800)
        XCTAssertEqual(try c.commitmentProgress(value).measured, 1)
        try c.stopSession()
        try c.startSession(intent: "Courte", mode: FocusMode(minutes: 20))
        now = now.addingTimeInterval(20 * 60); c.refresh()
        XCTAssertNil(c.currentSession)
        // The cached days follow every stop this controller writes.
        XCTAssertEqual(try c.commitmentProgress(value).measured, 2)
        XCTAssertEqual(try ConcentrationController(store: s, clock: { now }, calendar: calendar).commitmentProgress(value).measured, 2)
        // Decoded once: an outside rewrite of the old day file is not read again by this controller.
        try s.saveSessions([], day: "2026-10-02")
        XCTAssertEqual(try c.commitmentProgress(value).measured, 2)
        XCTAssertEqual(try ConcentrationController(store: s, clock: { now }, calendar: calendar).commitmentProgress(value).measured, 1)
    }
}
extension ConcentrationControllerTests {
    @MainActor func testFailedStopWriteEndsTheSessionInMemoryAndRetryRecovers() throws {
        let s = store(); try quiet(s)
        var now = Date(timeIntervalSince1970: 1791201600)
        let c = try ConcentrationController(store: s, clock: { now })
        try c.startSession(intent: "Écrire", mode: FocusMode(minutes: 5))
        let dir = s.directory.appendingPathComponent("sessions").path
        // A read-only folder makes the write fail while reads still work.
        chmod(dir, 0o500); defer { chmod(dir, 0o700) }
        now = now.addingTimeInterval(400)
        c.refresh()
        XCTAssertNil(c.currentSession); XCTAssertNil(c.phase); XCTAssertNotEqual(c.status.state, "focus")
        XCTAssertNotNil(c.error)
        c.error = nil; c.refresh()
        XCTAssertNil(c.error, "a dismissed note must not come back on each refresh")
        XCTAssertThrowsError(try c.startSession(intent: "Encore", mode: FocusMode(minutes: 5))) { XCTAssertEqual($0 as? FocusFailure, .storageFailed) }
        // The disk still has the open session: the next launch closes it.
        chmod(dir, 0o700)
        let relaunched = try ConcentrationController(store: s, clock: { now })
        XCTAssertNil(relaunched.currentSession)
        XCTAssertEqual(try s.sessions(BlockingController.dayKey(now)).last?.events.last?.reason, .appClosed)
        // The healthy store lets the retry clear the latch.
        XCTAssertTrue(c.retryStorage())
        XCTAssertNil(c.error)
        try c.startSession(intent: "Encore", mode: FocusMode(minutes: 5))
        XCTAssertNotNil(c.currentSession)
    }
    @MainActor func testRetrySavesTheStopOfAFreeSessionEndedInMemory() throws {
        let s = store(); try quiet(s)
        let now = Date(timeIntervalSince1970: 1791201600)
        let c = try ConcentrationController(store: s, clock: { now })
        try c.startSession(intent: "Libre", mode: FocusMode(minutes: nil))
        let first = try XCTUnwrap(c.currentSession).id
        let dir = s.directory.appendingPathComponent("sessions").path
        chmod(dir, 0o500); defer { chmod(dir, 0o700) }
        XCTAssertThrowsError(try c.stopSession())
        XCTAssertThrowsError(try c.stopSession())
        XCTAssertNil(c.currentSession)
        chmod(dir, 0o700)
        XCTAssertTrue(c.retryStorage())
        try c.startSession(intent: "Suite", mode: FocusMode(minutes: nil))
        let relaunched = try ConcentrationController(store: s, clock: { now })
        XCTAssertNotNil(relaunched.currentSession)
        let saved = try s.sessions(BlockingController.dayKey(now)).first { $0.id == first }
        XCTAssertEqual(saved?.events.last?.kind, .stop)
    }
    @MainActor func testStopWhileTheWriteLatchIsSetClearsTheSessionInMemory() throws {
        let s = store(); try quiet(s)
        let now = Date(timeIntervalSince1970: 1791201600)
        let c = try ConcentrationController(store: s, clock: { now })
        try c.startSession(intent: "Écrire", mode: FocusMode(minutes: 5))
        let dir = s.directory.appendingPathComponent("sessions").path
        chmod(dir, 0o500); defer { chmod(dir, 0o700) }
        // The first stop fails to write and sets the latch. The second ends the session in memory.
        XCTAssertThrowsError(try c.stopSession()) { XCTAssertEqual($0 as? FocusFailure, .storageFailed) }
        XCTAssertNotNil(c.currentSession)
        XCTAssertThrowsError(try c.stopSession()) { XCTAssertEqual($0 as? FocusFailure, .storageFailed) }
        XCTAssertNil(c.currentSession)
    }
}
extension ConcentrationControllerTests {
    /// R3-016: a stop that could not be saved is written at shutdown once the store works again.
    @MainActor func testShutdownSavesAPendingStopSoTheSessionDoesNotComeBack() throws {
        let s = store(); try quiet(s)
        let now = Date(timeIntervalSince1970: 1791201600)
        let c = try ConcentrationController(store: s, clock: { now })
        try c.startSession(intent: "Libre", mode: FocusMode(minutes: nil))
        let id = try XCTUnwrap(c.currentSession).id
        let dir = s.directory.appendingPathComponent("sessions").path
        chmod(dir, 0o500); defer { chmod(dir, 0o700) }
        XCTAssertThrowsError(try c.stopSession()); XCTAssertThrowsError(try c.stopSession())
        XCTAssertNil(c.currentSession)
        chmod(dir, 0o700)
        c.shutdown()
        let relaunched = try ConcentrationController(store: s, clock: { now })
        XCTAssertNil(relaunched.currentSession)
        XCTAssertEqual(try s.sessions(BlockingController.dayKey(now)).first { $0.id == id }?.events.last?.kind, .stop)
        XCTAssertNil(try s.pendingStopTombstone())
    }
    /// R3-016: the store still fails at shutdown, so a tombstone keeps the stop for the next launch.
    @MainActor func testShutdownLeavesATombstoneWhenTheStoreStillFails() throws {
        let s = store(); try quiet(s)
        let now = Date(timeIntervalSince1970: 1791201600)
        let c = try ConcentrationController(store: s, clock: { now })
        try c.startSession(intent: "Libre", mode: FocusMode(minutes: nil))
        let id = try XCTUnwrap(c.currentSession).id
        let dir = s.directory.appendingPathComponent("sessions").path
        chmod(dir, 0o500); defer { chmod(dir, 0o700) }
        XCTAssertThrowsError(try c.stopSession()); XCTAssertThrowsError(try c.stopSession())
        c.shutdown()
        XCTAssertEqual(try s.pendingStopTombstone()?.sessionID, id)
        chmod(dir, 0o700)
        let relaunched = try ConcentrationController(store: s, clock: { now })
        XCTAssertNil(relaunched.currentSession)
        XCTAssertEqual(try s.sessions(BlockingController.dayKey(now)).first { $0.id == id }?.events.last?.kind, .stop)
        XCTAssertNil(try s.pendingStopTombstone())
    }
    /// bugs-cycle-de-vie-01: module-off while the sessions file refuses writes keeps the stop (tombstone), so the free
    /// session does not come back open when the module is turned on again.
    @MainActor func testModuleOffWithFailingSessionWriteKeepsTheStop() throws {
        let s = store(); try quiet(s)
        let start = Date(timeIntervalSince1970: 1791201600); var now = start
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: GoalongModule.concentration.defaultsKey)
        let modules = GoalongModuleStore(defaults: defaults)
        let runtime = ConcentrationRuntime(storeFactory: { s }, factory: { try ConcentrationController(store: $0, clock: { now }) }, blockingProvider: { nil }, presentsPanels: false)
        runtime.start(modules: modules)
        try XCTUnwrap(runtime.controller).startSession(intent: "Libre", mode: FocusMode(minutes: nil))
        let id = try XCTUnwrap(runtime.controller?.currentSession).id
        now = start.addingTimeInterval(600)
        let dir = s.directory.appendingPathComponent("sessions").path
        chmod(dir, 0o500); defer { chmod(dir, 0o700) }
        modules.setEnabled(.concentration, false)
        XCTAssertNil(runtime.controller)
        XCTAssertEqual(try s.pendingStopTombstone()?.sessionID, id)
        chmod(dir, 0o700); now = start.addingTimeInterval(3600)
        modules.setEnabled(.concentration, true)
        XCTAssertNil(runtime.controller?.currentSession)
        let saved = try XCTUnwrap(s.sessions(BlockingController.dayKey(start)).first { $0.id == id })
        XCTAssertEqual(saved.events.last?.kind, .stop); XCTAssertEqual(saved.events.last?.at, start.addingTimeInterval(600))
        XCTAssertNil(try s.pendingStopTombstone())
        runtime.apply(enabled: false)
    }
    /// bugs-cycle-de-vie-01: the tombstone fails too, so module-off is refused and the controller keeps the stop.
    @MainActor func testModuleOffIsRefusedWhenTheStopCanBeWrittenNowhere() throws {
        let s = store(); try quiet(s)
        let start = Date(timeIntervalSince1970: 1791201600); var now = start
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: GoalongModule.concentration.defaultsKey)
        let modules = GoalongModuleStore(defaults: defaults)
        let runtime = ConcentrationRuntime(storeFactory: { s }, factory: { try ConcentrationController(store: $0, clock: { now }) }, blockingProvider: { nil }, presentsPanels: false)
        runtime.start(modules: modules)
        try XCTUnwrap(runtime.controller).startSession(intent: "Libre", mode: FocusMode(minutes: nil))
        let id = try XCTUnwrap(runtime.controller?.currentSession).id
        now = start.addingTimeInterval(600)
        let root = s.directory.path, dir = s.directory.appendingPathComponent("sessions").path
        chmod(dir, 0o500); chmod(root, 0o500); defer { chmod(root, 0o700); chmod(dir, 0o700) }
        modules.setEnabled(.concentration, false)
        XCTAssertNotNil(runtime.controller)
        XCTAssertTrue(modules.isEnabled(.concentration))
        XCTAssertEqual(runtime.error, FocusFailure.storageFailed.rawValue)
        chmod(root, 0o700); chmod(dir, 0o700); now = start.addingTimeInterval(3600)
        modules.setEnabled(.concentration, false)
        XCTAssertNil(runtime.controller)
        let saved = try XCTUnwrap(s.sessions(BlockingController.dayKey(start)).first { $0.id == id })
        XCTAssertEqual(saved.events.last?.kind, .stop); XCTAssertEqual(saved.events.last?.at, start.addingTimeInterval(600))
        XCTAssertNil(try s.pendingStopTombstone())
    }
    /// R34-04: a time-zone change or a wake recomputes the evening prompt once, with the new zone.
    @MainActor func testTimeZoneChangeRecomputesTheEveningPromptWithoutDuplicates() throws {
        let previousZone = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "Europe/Paris")!
        addTeardownBlock { NSTimeZone.default = previousZone }
        let s = store()
        var settings = FocusSettings(); settings.morningPrompt = false; settings.eveningPrompt = true; try s.saveSettings(settings)
        let now = Date(timeIntervalSince1970: 1_791_216_000)   // 2026-10-05 16:00 UTC: 18:00 in Paris (evening at 18:30), 20:00 in Dubai
        let c = try ConcentrationController(store: s, clock: { now }, calendar: .autoupdatingCurrent, runsTimers: true)
        defer { c.shutdown() }
        var shown = 0
        c.onPanelChange = { if $0?.kind == .evening { shown += 1 } }
        c.refresh(); XCTAssertEqual(shown, 0)
        NSTimeZone.default = TimeZone(identifier: "Asia/Dubai")!
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        XCTAssertEqual(shown, 1)
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(shown, 1)
    }
    /// R3-017: the retry runs from its own timer, without observe() or a user action.
    @MainActor func testStorageRetryIsScheduledWhileTheLatchIsSet() throws {
        let s = store(); try quiet(s)
        var now = Date(timeIntervalSince1970: 1791201600)
        let c = try ConcentrationController(store: s, clock: { now }, runsTimers: true)
        defer { c.shutdown() }
        try c.startSession(intent: "Libre", mode: FocusMode(minutes: nil))
        let dir = s.directory.appendingPathComponent("sessions").path
        chmod(dir, 0o500); defer { chmod(dir, 0o700) }
        XCTAssertThrowsError(try c.stopSession()); XCTAssertThrowsError(try c.stopSession())
        chmod(dir, 0o700); now = now.addingTimeInterval(61)
        let done = expectation(description: "retry"); 
        Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { _ in done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertNil(c.error)
        XCTAssertNoThrow(try c.startSession(intent: "Suite", mode: FocusMode(minutes: nil)))
    }
    /// R3-018: `toDay` follows the day files to their Gregorian key, so reopening withdraws the copy.
    @MainActor func testLegacyToDayIsRekeyedAndReopenWithdrawsTheCopy() throws {
        let now = Date(timeIntervalSince1970: 1792065600)  // 2026-10-15 12:00 UTC
        var legacy = Calendar(identifier: .buddhist); legacy.timeZone = TimeZone(identifier: "UTC")!
        let s = store(); try quiet(s)
        var moved = FocusPlanItem(title: "Lire"); moved.status = .moved; moved.toDay = "2569-10-16"
        var copy = FocusPlanItem(title: "Lire"); copy.id = moved.id
        var old = FocusPlan(day: "2569-10-15"); old.items = [moved]
        var next = FocusPlan(day: "2569-10-16"); next.items = [copy]
        try s.savePlans([old, next], review: nil)
        let c = try ConcentrationController(store: s, clock: { now }, calendar: legacy)
        XCTAssertEqual(try s.plan("2026-10-15")?.items.first?.toDay, "2026-10-16")
        XCTAssertEqual(try s.plan("2026-10-16")?.items.count, 1)
        try c.reopenPlanItem(moved.id, day: "2026-10-15")
        XCTAssertEqual(try s.plan("2026-10-16")?.items.count, 0)
        XCTAssertEqual(try s.planDays(), ["2026-10-15", "2026-10-16"])
        _ = try ConcentrationController(store: s, clock: { now }, calendar: legacy)  // idempotent
    }
}
extension ConcentrationControllerTests {
    @MainActor func testAmbianceAdapterPicksAnInstalledFocusSourceAndNothingElse() {
        let sources = [AmbianceSource(id: "calm", title: "Calme", kind: .focus, isAvailable: false),
                       AmbianceSource(id: "rain", title: "Pluie", kind: .texture, isAvailable: true),
                       AmbianceSource(id: "deep", title: "Profond", kind: .focus, isAvailable: true),
                       AmbianceSource(id: "flow", title: "Flux", kind: .focus, isAvailable: true)]
        XCTAssertEqual(AmbianceFocusSessionAudio.focusSource(in: sources, last: "flow")?.id, "flow")
        XCTAssertEqual(AmbianceFocusSessionAudio.focusSource(in: sources, last: "rain")?.id, "deep")
        XCTAssertEqual(AmbianceFocusSessionAudio.focusSource(in: sources, last: "calm")?.id, "deep")
        XCTAssertNil(AmbianceFocusSessionAudio.focusSource(in: Array(sources.prefix(2)), last: nil))
    }

    @MainActor func testAmbianceAdapterOwnsAnAsyncLoadingSource() {
        let deep = AmbianceSource(id: "deep", title: "Profond", kind: .focus, isAvailable: true)
        let other = AmbianceSource(id: "rain", title: "Pluie", kind: .texture, isAvailable: true)
        // Focus sources start in .loading: stop() must still reach them (R2-018).
        XCTAssertTrue(AmbianceFocusSessionAudio.isOurs(.loading, deep))
        XCTAssertTrue(AmbianceFocusSessionAudio.isOurs(.playing(deep), deep))
        XCTAssertFalse(AmbianceFocusSessionAudio.isOurs(.playing(other), deep))
        XCTAssertFalse(AmbianceFocusSessionAudio.isOurs(.idle, deep))
        XCTAssertFalse(AmbianceFocusSessionAudio.isOurs(.loading, nil))
    }

    @MainActor func testAmbianceAdapterIsSilentWhileTheModuleIsOff() {
        var asked = 0
        let audio = AmbianceFocusSessionAudio(controller: { asked += 1; return nil }, lastSource: { nil })
        audio.startWork(); audio.startBreak(); audio.stop()
        XCTAssertGreaterThan(asked, 0)
    }

    @MainActor func testRuntimeHandsItsAudioToTheController() throws {
        let s = store(); try quiet(s)
        let spy = AudioSpy()
        let runtime = ConcentrationRuntime(storeFactory: { s }, blockingProvider: { nil }, presentsPanels: false)
        runtime.audio = spy
        runtime.apply(enabled: true)
        defer { runtime.apply(enabled: false) }
        let controller = try XCTUnwrap(runtime.controller)
        var mode = FocusMode(); mode.kind = .pomodoro; mode.workMinutes = 5
        try controller.startSession(intent: "Code", mode: mode, ambiance: true)
        XCTAssertEqual(spy.actions.first, "work")
    }
}

extension ConcentrationControllerTests {
    /// « Lancer avec les séances »: off, a session makes no sound; on, the sound starts with the work and stops at the break.
    @MainActor func testThePlannedItemFollowsTheChoiceOfTheSoundsPage() throws {
        defer {
            GoalongNewInterface.currentOverride = nil
            GoalongDefaults.standard.removeObject(forKey: SoundsWithSessions.key)
        }
        GoalongNewInterface.currentOverride = true
        for on in [false, true] {
            GoalongDefaults.standard.set(on, forKey: SoundsWithSessions.key)
            let s = store(); try quiet(s); var now = Date(timeIntervalSince1970: 1791201600)
            let audio = AudioSpy(), c = try ConcentrationController(store: s, clock: { now }, audio: audio)
            let item = try c.addPlanItem(title: "Écrire", day: c.plan.day)
            var mode = FocusMode(); mode.kind = .pomodoro; mode.workMinutes = 5
            try c.startPlannedItem(item.id, mode: mode)
            XCTAssertEqual(audio.actions.contains("work"), on)
            now = now.addingTimeInterval(300); c.refresh()
            XCTAssertEqual(audio.actions.contains("break"), on)
        }
    }
}

private final class AudioSpy: FocusSessionAudio {
    var actions: [String] = []
    func startWork() { actions.append("work") }; func startBreak() { actions.append("break") }; func stop() { actions.append("stop") }
}
#endif
