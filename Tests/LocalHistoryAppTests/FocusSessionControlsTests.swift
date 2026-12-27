#if os(macOS)
import XCTest
@testable import LocalHistoryCore
@testable import LocalHistoryApp

/// T-portage D2: « Pause », « Continuer » and « + 15 min ». Fake clock, temporary folders.
@MainActor final class FocusSessionControlsTests: XCTestCase {
    private let calendar = Calendar.current
    private var now = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: 10))!
    private let list = BlockList(name: "Vidéo", sites: [BlockSiteRule(pattern: "youtube.com")])

    private func store() throws -> FocusStore {
        let value = FocusStore(directory: URL(fileURLWithPath: "/private/tmp/focus-d2-" + UUID().uuidString))
        addTeardownBlock { try? FileManager.default.removeItem(at: value.directory) }
        var settings = FocusSettings(); settings.morningPrompt = false; settings.eveningPrompt = false; try value.saveSettings(settings)
        return value
    }
    private func make(_ store: FocusStore? = nil) throws -> (ConcentrationController, BlockingController, FocusStore) {
        let store = try store ?? self.store()
        let blocking = BlockingController(document: BlockingDocument(lists: [list]), clock: { self.now }, calendar: calendar,
                                          continuous: { self.now.timeIntervalSince1970 })
        blocking.refresh()
        return (try ConcentrationController(store: store, clock: { self.now }, calendar: calendar, blocking: { blocking }), blocking, store)
    }

    func testFifteenMoreMinutesMoveTheSessionItsBlockAndItsSlot() throws {
        let (focus, blocking, store) = try make()
        let item = FocusPlanItem(title: "Écrire")
        var plan = focus.plan, agenda = FocusAgenda(timeZoneID: calendar.timeZone.identifier)
        agenda.slots = [FocusAgendaSlot(itemID: item.id, title: item.title, startMinute: 600, endMinute: 630)]
        plan.items = [item]; plan.agenda = agenda
        try focus.applyDayPlan(plan, expectedRevision: focus.plan.effectiveRevision)
        try focus.startSession(intent: "Écrire", mode: FocusMode(minutes: 30), planItemId: item.id, blockListIds: [list.id], lock: true)
        let block = try XCTUnwrap(blocking.activeBlocks.first), start = now
        now += 600; focus.refresh()
        XCTAssertEqual(FocusSessionControls.make(focus, blocking), FocusSessionControls(canExtend: true, session: focus.currentSession?.id), "locked, no pause: only longer")
        XCTAssertNil(FocusSessionControls.extend(focus))
        XCTAssertEqual(focus.currentSession?.plannedEndAt, start + 45 * 60)
        let longer = try XCTUnwrap(blocking.activeBlocks.first)
        XCTAssertEqual(longer.id, block.id); XCTAssertEqual(longer.lock, .locked)
        XCTAssertEqual(longer.end, block.end + 15 * 60)
        XCTAssertEqual(focus.plan.agenda?.slots.first?.endMinute, 645)
        XCTAssertThrowsError(try focus.stopSession(), "as locked as before")
        XCTAssertEqual(try store.sessions(FocusCalendar.dayKey(now)).first?.mode.minutes, 45, "on disk")
        now = start + 31 * 60; focus.refresh()
        XCTAssertNotNil(focus.currentSession, "the first end does not stop it")
        now = start + 45 * 60 + 1; blocking.refresh(); focus.refresh()
        XCTAssertNil(focus.currentSession)
    }

    func testOnlyASessionWithAnEndGetsLonger() throws {
        let (focus, blocking, _) = try make()
        XCTAssertNil(FocusSessionControls.make(focus, blocking))
        try focus.startSession(intent: "Libre", mode: FocusMode(minutes: nil), blockListIds: [list.id])
        XCTAssertFalse(focus.canExtend()); XCTAssertThrowsError(try focus.extendSession())
        let end = try XCTUnwrap(blocking.activeBlocks.first?.end), id = try XCTUnwrap(focus.ownedPhaseBlockID)
        XCTAssertFalse(blocking.extendFocusBlock(id, minutes: 0)); XCTAssertFalse(blocking.extendFocusBlock(id, minutes: -5))
        XCTAssertFalse(blocking.extendFocusBlock(UUID(), minutes: 15))
        XCTAssertEqual(blocking.activeBlocks.first?.end, end, "never shorter")
        try focus.stopSession()
        try focus.startSession(intent: "Longue", mode: FocusMode(minutes: 230))
        XCTAssertFalse(focus.canExtend(), "four hours at most"); XCTAssertNotNil(FocusSessionControls.extend(focus))
        XCTAssertEqual(focus.currentSession?.mode.minutes, 230)
    }

    func testThePauseIsTheOneOfTheRules() throws {
        for lock in [false, true] {
            let (focus, blocking, _) = try make()
            try focus.startSession(intent: "Écrire", mode: FocusMode(minutes: 60), blockListIds: [list.id], lock: lock,
                                   pause: PausePolicy(budgetMinutes: 10, maxPauseMinutes: 6))
            let end = focus.currentSession?.plannedEndAt
            let first = try XCTUnwrap(FocusSessionControls.make(focus, blocking))
            XCTAssertEqual(first.pause, .lists(list.id, minutes: 6, asks: false)); XCTAssertNil(first.listName); XCTAssertNil(first.resting)
            XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
            XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.resting, .lists(list.id, until: now + 360))
            XCTAssertEqual(focus.currentSession?.plannedEndAt, end, "the end holds"); XCTAssertEqual(blocking.activeBlocks.count, 1)
            now += 120
            XCTAssertNil(FocusSessionControls.resume(focus, blocking)); XCTAssertNil(FocusSessionControls.make(focus, blocking)?.resting)
            XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
            now += 361; blocking.refresh()
            XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.pause, .lists(list.id, minutes: 2, asks: false), "8 of 10 minutes used")
        }
    }

    func testAWaitOrAProofBeforeThePauseStays() throws {
        let (focus, blocking, _) = try make()
        try focus.startSession(intent: "Écrire", mode: FocusMode(minutes: 60), blockListIds: [list.id], pause: PausePolicy(gate: .wait(minutes: 5)))
        let answer = try XCTUnwrap(FocusSessionControls.takePause(focus, blocking))
        XCTAssertTrue(answer.hasPrefix("Pause possible"), answer); XCTAssertNil(FocusSessionControls.make(focus, blocking)?.resting)
        try focus.stopSession()
        try focus.startSession(intent: "Écrire", mode: FocusMode(minutes: 60), blockListIds: [list.id], pause: PausePolicy(gate: .typing))
        XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.pauseTitle, "Pause…")
        XCTAssertNil(FocusSessionControls.takePause(focus, blocking)); XCTAssertEqual(blocking.pauseTypingRequest, list.id)
        XCTAssertNil(FocusSessionControls.make(focus, blocking)?.resting, "no pause before the text")
    }

    func testAPomodoroGoesToItsRestAndBack() throws {
        let (focus, blocking, _) = try make()
        var mode = FocusMode(); mode.kind = .pomodoro; mode.cycles = 2
        try focus.startSession(intent: "Écrire", mode: mode)
        XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.pause, .rest); XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.canExtend, false)
        now += 60
        XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.resting, .rest(until: now + 300))
        now += 60
        XCTAssertNil(FocusSessionControls.resume(focus, blocking))
        let last = try XCTUnwrap(FocusSessionControls.make(focus, blocking))
        XCTAssertNil(last.resting); XCTAssertNil(last.pause, "the last cycle has no rest"); XCTAssertEqual(focus.phase?.cycle, 2)
        try focus.stopSession()
        try focus.startSession(intent: "Écrire", mode: mode, blockListIds: [list.id], lock: true)
        XCTAssertNil(FocusSessionControls.make(focus, blocking)?.pause, "locked: the engine refuses to leave the phase")
    }

    func testTheNewInterfaceGivesTheSessionTheEndOfItsSlot() throws {
        for timed in [false, true] {
            let (focus, _, _) = try make()
            let item = FocusPlanItem(title: "Écrire")
            var plan = focus.plan, agenda = FocusAgenda(timeZoneID: calendar.timeZone.identifier)
            agenda.slots = [FocusAgendaSlot(itemID: item.id, title: item.title, startMinute: 570, endMinute: 660, fixed: true)]
            plan.items = [item]; plan.agenda = agenda
            try focus.applyDayPlan(plan, expectedRevision: focus.plan.effectiveRevision)
            try focus.startAgendaSlot(agenda.slots[0].id, timed: timed)
            XCTAssertEqual(focus.currentSession?.mode.minutes, timed ? 60 : nil)
        }
    }

    func testAnAnswerGoesWithItsSession() {
        let id = UUID(), answer = FocusSessionAnswer(text: "Pause possible", session: id, at: now)
        XCTAssertTrue(answer.holds(session: id, now: now + 60))
        XCTAssertFalse(answer.holds(session: id, now: now + 600)); XCTAssertFalse(answer.holds(session: nil, now: now)); XCTAssertFalse(answer.holds(session: id, now: now - 1))
    }
}
#endif
