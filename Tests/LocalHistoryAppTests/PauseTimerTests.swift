#if os(macOS)
import GoalongGuardCore
import XCTest
@testable import LocalHistoryCore
@testable import LocalHistoryApp

/// T-portage E1: « Pendant une pause, le minuteur » continue ou s’arrête. Fake clock, temporary folders.
@MainActor final class PauseTimerTests: XCTestCase {
    private let calendar = Calendar.current
    private var now = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: 10))!
    private var start = Date.distantPast
    private let list = BlockList(name: "Vidéo", sites: [BlockSiteRule(pattern: "youtube.com")])

    override func setUp() async throws { start = now }

    private func store() throws -> FocusStore {
        let value = FocusStore(directory: URL(fileURLWithPath: "/private/tmp/focus-e1-" + UUID().uuidString))
        addTeardownBlock { try? FileManager.default.removeItem(at: value.directory) }
        var settings = FocusSettings(); settings.morningPrompt = false; settings.eveningPrompt = false; try value.saveSettings(settings)
        return value
    }
    private func blocking(_ document: BlockingDocument) -> BlockingController {
        let value = BlockingController(document: document, clock: { self.now }, calendar: calendar, continuous: { self.now.timeIntervalSince1970 })
        value.refresh()
        return value
    }
    /// The two controllers linked as in the app.
    private func link(_ store: FocusStore, _ blocking: BlockingController, hook: Bool = true) throws -> ConcentrationController {
        let focus = try ConcentrationController(store: store, clock: { self.now }, calendar: calendar, blocking: { blocking })
        blocking.focusWork = { [weak focus] in focus?.runningWork }
        if hook { blocking.onFocusTimerPause = { [weak focus] in focus?.refresh() } }
        return focus
    }
    private func make(_ lists: [BlockList]? = nil) throws -> (ConcentrationController, BlockingController, FocusStore) {
        let store = try store(), blocking = blocking(BlockingDocument(lists: lists ?? [list]))
        return (try link(store, blocking), blocking, store)
    }
    private func policy(_ stops: Bool? = true, budget: Int = 20, longest: Int? = 5) -> PausePolicy {
        PausePolicy(budgetMinutes: budget, maxPauseMinutes: longest, stopsTimer: stops)
    }
    /// 60 min from 10:00 over the list.
    private func begin(_ focus: ConcentrationController, stops: Bool? = true, lock: Bool = false, mode: FocusMode = FocusMode(minutes: 60),
                       item: UUID? = nil) throws {
        try focus.startSession(intent: "Écrire", mode: mode, planItemId: item, blockListIds: [list.id], lock: lock, pause: policy(stops))
    }
    private func reload(_ document: BlockingDocument) throws -> BlockingDocument {
        try JSONDecoder().decode(BlockingDocument.self, from: JSONEncoder().encode(document))
    }

    // MARK: Invariant 1: the block never ends earlier

    func testThePauseMovesTheSessionAndItsLockedBlockAtOnce() throws {
        for lock in [false, true] {
            now = start
            let (focus, blocking, store) = try make()
            try begin(focus, lock: lock)
            let block = try XCTUnwrap(blocking.activeBlocks.first)
            now += 600
            XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
            let longer = try XCTUnwrap(blocking.activeBlocks.first)
            XCTAssertEqual(longer.id, block.id); XCTAssertEqual(longer.lock, block.lock)
            XCTAssertEqual(longer.end, block.end + 300, "the whole pause, at once")
            XCTAssertEqual(focus.currentSession?.plannedEndAt, start + 65 * 60); XCTAssertEqual(focus.phase?.endsAt, start + 65 * 60)
            XCTAssertEqual(focus.currentSession?.mode.minutes, 60, "the chosen length stays")
            XCTAssertEqual(try store.sessions(FocusCalendar.dayKey(now)).first?.timerPauses?.first?.seconds, 300, "on disk")
            if lock { XCTAssertThrowsError(try focus.stopSession()) }
            now = start + 60 * 60 + 1; blocking.refresh(); focus.refresh()
            XCTAssertNotNil(focus.currentSession); XCTAssertEqual(blocking.activeBlocks.count, 1, "no hole at the first end")
            now = start + 65 * 60 + 1; blocking.refresh(); focus.refresh()
            XCTAssertNil(focus.currentSession); XCTAssertTrue(blocking.activeBlocks.isEmpty)
        }
    }

    func testComingBackEarlyGivesOnlyTheRestBack() throws {
        let (focus, blocking, _) = try make()
        try begin(focus, lock: true)
        let end = try XCTUnwrap(blocking.activeBlocks.first?.end)
        now += 600; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        now += 100.4; XCTAssertNil(FocusSessionControls.resume(focus, blocking))
        let taken = 100.4, block = try XCTUnwrap(blocking.activeBlocks.first)
        XCTAssertGreaterThanOrEqual(block.end, end, "never before the first end")
        XCTAssertEqual(block.end.timeIntervalSince(end), taken, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(focus.phase?.endsAt).timeIntervalSince(start), 3_600 + taken, accuracy: 0.001)
        XCTAssertNil(focus.timerFrozenUntil); XCTAssertNil(FocusSessionControls.make(focus, blocking)?.resting)
        // « Continuer » again, or without a pause: nothing moves.
        blocking.endBreak(listID: list.id)
        XCTAssertEqual(blocking.activeBlocks.first?.end, block.end)
        // A second pause adds up.
        now += 60; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        XCTAssertEqual(try XCTUnwrap(blocking.activeBlocks.first?.end).timeIntervalSince(end), taken + 300, accuracy: 0.001)
    }

    func testTwoPausesAtOnceStopTheTimerOnce() throws {
        var other = BlockList(name: "Jeux", sites: [BlockSiteRule(pattern: "chess.com")])
        var range = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .free)
        range.pause = policy(); other.program.ranges = [range]
        let (focus, blocking, _) = try make([list, other])
        try focus.startSession(intent: "Écrire", mode: FocusMode(minutes: 60), blockListIds: [list.id, other.id])
        blocking.save({ var next = list; next.breaks = BlockBreaks(count: 2, minutes: 5, stopsTimer: true); return next }())
        let end = try XCTUnwrap(focus.phase?.endsAt)
        now += 60; XCTAssertEqual(blocking.takeBreak(listID: list.id), .ok)
        now += 120; XCTAssertEqual(blocking.takeBreak(listID: other.id), .ok, "the pause of a rule on a list of the session")
        XCTAssertEqual(focus.phase?.endsAt, end + 420, "10:01 to 10:08, once")
        now += 60; blocking.endBreak(listID: list.id)
        XCTAssertEqual(focus.phase?.endsAt, end + 420, "the other pause still runs")
        now += 60; blocking.endBreak(listID: other.id)
        XCTAssertEqual(focus.phase?.endsAt, end + 240)
        XCTAssertEqual(blocking.snapshot.sessions.first?.end, end + 240)
    }

    func testAPauseElsewhereOrOutsideWorkStopsNothing() throws {
        var other = BlockList(name: "Jeux", sites: [BlockSiteRule(pattern: "chess.com")])
        var range = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .free)
        range.pause = policy(); other.program.ranges = [range]
        let (focus, blocking, _) = try make([list, other])
        XCTAssertEqual(blocking.takeBreak(listID: other.id), .ok, "no session"); XCTAssertNil(blocking.snapshot.timerPauses)
        now += 400; blocking.refresh()
        try begin(focus)
        XCTAssertEqual(blocking.takeBreak(listID: other.id), .ok, "a list the session does not block")
        XCTAssertNil(blocking.snapshot.timerPauses); XCTAssertEqual(focus.phase?.endsAt, now + 3_600); XCTAssertNil(focus.timerFrozenUntil)
    }

    // MARK: Invariant 2: not chosen = as before

    func testWithoutTheChoiceNothingChanges() throws {
        for stops in [nil, false] as [Bool?] {
            now = start
            let (focus, blocking, _) = try make()
            try begin(focus, stops: stops, lock: true)
            let block = try XCTUnwrap(blocking.activeBlocks.first), session = focus.currentSession
            now += 600; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
            XCTAssertEqual(blocking.activeBlocks.first?.end, block.end); XCTAssertEqual(focus.currentSession, session)
            XCTAssertNil(blocking.snapshot.timerPauses); XCTAssertNil(focus.timerFrozenUntil)
            XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.restingText, "La séance continue.")
            now += 30; XCTAssertNil(FocusSessionControls.resume(focus, blocking))
            XCTAssertEqual(blocking.activeBlocks.first?.end, block.end); XCTAssertEqual(focus.phase?.endsAt, start + 3_600)
            XCTAssertEqual(FocusMeasurement.workIntervals(try XCTUnwrap(focus.currentSession), until: now), [DateInterval(start: start, end: now)])
        }
    }

    // MARK: Invariant 3: files

    func testOldFilesReadAndNewFilesOnlyAddOptionalFields() throws {
        let old = #"{"id":"7B1C1C1E-0000-4000-8000-000000000001","budgetMinutes":10,"period":"day","gate":{"none":{}},"extraPerPeriod":0}"#
        XCTAssertFalse(try JSONDecoder().decode(PausePolicy.self, from: Data(old.utf8)).timerStops)
        XCTAssertFalse(try JSONDecoder().decode(BlockBreaks.self, from: Data(#"{"count":2,"minutes":5}"#.utf8)).timerStops)
        func keys<T: Encodable>(_ value: T) throws -> Set<String> {
            Set(try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any]).keys)
        }
        var chosen = policy(nil)
        let before = try keys(chosen)
        chosen.timerStops = true; XCTAssertEqual(try keys(chosen).subtracting(before), ["stopsTimer"])
        chosen.timerStops = false; XCTAssertEqual(try keys(chosen), before, "« Continue » writes nothing"); XCTAssertEqual(chosen.stopsTimer, nil)

        let (focus, blocking, _) = try make()
        try begin(focus)
        let document = try keys(blocking.snapshot), session = try keys(XCTUnwrap(focus.currentSession))
        now += 60; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        XCTAssertEqual(try keys(blocking.snapshot).subtracting(document).subtracting(["pauses", "clock"]), ["timerPauses"])
        XCTAssertEqual(try keys(XCTUnwrap(focus.currentSession)).subtracting(session), ["timerPauses"])
        XCTAssertEqual(try reload(blocking.snapshot), blocking.snapshot)
        // Unreadable, the pause of the timer is dropped and the block keeps its end.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(blocking.snapshot)) as? [String: Any])
        json["timerPauses"] = "?"
        let read = try JSONDecoder().decode(BlockingDocument.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(read.timerPauses); XCTAssertEqual(read.sessions, blocking.snapshot.sessions)
    }

    // MARK: Invariant 4: markers, seals and password passes

    private final class Guard: GoalongGuardClienting {
        var onChange: (() -> Void)?
        var needsConsent = false, canRemove = true
        func update(severeUntil: Date?) -> BlockingProtectionState.Component { severeUntil == nil ? .notInstalled : .running }
        func removeService() {}
    }
    /// What the guard, the installers and uninstall.sh read next to `blocking.json`.
    private struct Marks: Equatable { var locked: String?, guarded: GuardMarker, files: Set<String>, seal: Data? }

    /// The two markers follow the end of the locked block by the same rule as before; no other file appears; `seals/` stays.
    func testTheMarkersOnlyFollowTheBlockAndTheSealsStay() throws {
        func run(_ stops: Bool?) throws -> [Marks] {
            now = start
            let root = URL(fileURLWithPath: "/private/tmp/e1-marks-" + UUID().uuidString), manager = FileManager.default
            addTeardownBlock { try? manager.removeItem(at: root) }
            let seal = root.appendingPathComponent("seals/000001.json")
            try manager.createDirectory(at: seal.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("sealed".utf8).write(to: seal)
            let disk = BlockingStore(directory: root.appendingPathComponent("Blocking"))
            try disk.save(BlockingDocument(lists: [list]))
            let blocking = BlockingController(clock: { self.now }, store: disk, calendar: calendar, continuous: { self.now.timeIntervalSince1970 },
                                              guardClient: Guard())
            let focus = try link(store(), blocking)
            func marks() throws -> Marks {
                Marks(locked: try? String(contentsOf: disk.directory.appendingPathComponent("locked-until"), encoding: .utf8),
                      guarded: GoalongGuardFiles.files(for: disk.directory).readMarker(now: now),
                      files: Set(try manager.contentsOfDirectory(atPath: disk.directory.path)), seal: try? Data(contentsOf: seal))
            }
            func tick(_ seconds: Double) { now += seconds; blocking.refresh(); focus.refresh() }
            try begin(focus, stops: stops, lock: true); var result = [try marks()]
            tick(600); XCTAssertNil(FocusSessionControls.takePause(focus, blocking)); result.append(try marks())
            tick(100); XCTAssertNil(FocusSessionControls.resume(focus, blocking)); result.append(try marks())
            XCTAssertNil(blocking.error); XCTAssertEqual(try disk.load().sessions, blocking.snapshot.sessions, "the file is the one Goalong wrote")
            tick(3_600); result.append(try marks())
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.path).sorted(), ["Blocking", "seals"])
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.appendingPathComponent("seals").path), ["000001.json"])
            return result
        }
        func expected(_ end: Double) -> (String, GuardMarker) { ("\(Int(start.timeIntervalSince1970 + end))\n", .date(start + end)) }
        let before = try run(nil), stopped = try run(true)
        for (marks, ends) in [(before, [3_600.0, 3_600, 3_600]), (stopped, [3_600, 3_900, 3_700])] {
            for (index, end) in ends.enumerated() {
                XCTAssertEqual(marks[index].locked, expected(end).0, "locked-until, step \(index)")
                XCTAssertEqual(marks[index].guarded, expected(end).1, "guard-until, step \(index)")
            }
            XCTAssertNil(marks[3].locked); XCTAssertEqual(marks[3].guarded, .absent)
            XCTAssertTrue(marks.allSatisfy { $0.seal == Data("sealed".utf8) })
        }
        XCTAssertEqual(before.map(\.files), stopped.map(\.files), "no file more, none less")
    }

    /// The code on the block screen: same pass, same end, and it never stops the timer.
    func testAPasswordPassStaysAsItWas() throws {
        func run(_ stops: Bool?) throws -> [UUID: Date]? {
            now = start
            var night = BlockList(id: UUID(uuidString: "7B1C1C1E-0000-4000-8000-00000000000A")!, name: "Jeux", sites: [BlockSiteRule(pattern: "chess.com")])
            var range = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .password)
            range.id = UUID(uuidString: "7B1C1C1E-0000-4000-8000-00000000000B")!
            range.pause = policy(stops); night.program.ranges = [range]
            let blocking = blocking(BlockingDocument(lists: [list, night], passwordLock: try XCTUnwrap(BlockPasswordLock.make("code", at: now))))
            let focus = try link(store(), blocking)
            try begin(focus, stops: stops)
            now += 60; XCTAssertEqual(blocking.releaseWithPassword("code", listID: night.id, .minutes(5)), .ok)
            let passes = blocking.snapshot.passwordPasses
            XCTAssertEqual(passes?.values.first, start + 360); XCTAssertEqual(passes?.count, 1)
            XCTAssertNil(blocking.snapshot.timerPauses); XCTAssertEqual(focus.phase?.endsAt, start + 3_600)
            now += 30; XCTAssertNil(FocusSessionControls.takePause(focus, blocking)); XCTAssertEqual(blocking.snapshot.passwordPasses, passes)
            now += 30; XCTAssertNil(FocusSessionControls.resume(focus, blocking)); XCTAssertEqual(blocking.snapshot.passwordPasses, passes)
            XCTAssertEqual(blocking.pauseEnd(of: night.id, at: now), start + 360)
            return passes
        }
        XCTAssertEqual(try run(nil), try run(true))
    }

    // MARK: Goalong closed and opened again

    func testClosingGoalongDuringOrAfterThePauseChangesNothing() throws {
        for (gap, back) in [(100.0, true), (100.0, false), (900.0, false)] {
            now = start
            let (focus, blocking, store) = try make()
            try begin(focus, lock: true)
            now += 600; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
            let saved = try reload(blocking.snapshot)
            now += gap
            let after = self.blocking(saved), again = try link(store, after)
            XCTAssertEqual(again.phase?.endsAt, start + 65 * 60); XCTAssertEqual(after.activeBlocks.first?.end, start + 65 * 60)
            XCTAssertEqual(again.ownedPhaseBlockID, after.activeBlocks.first?.id); XCTAssertEqual(after.snapshot.timerPauses?.count, 1)
            XCTAssertEqual(again.timerFrozenUntil != nil, gap < 300)
            guard back else { continue }
            XCTAssertNil(FocusSessionControls.resume(again, after))
            XCTAssertEqual(again.phase?.endsAt, start + 3_600 + 100); XCTAssertEqual(after.activeBlocks.first?.end, start + 3_600 + 100)
        }
    }

    func testAPauseSavedOnlyWithTheBlockReachesTheSession() throws {
        let store = try store(), blocking = blocking(BlockingDocument(lists: [list]))
        let focus = try link(store, blocking, hook: false)
        try begin(focus, lock: true)
        now += 600; XCTAssertEqual(blocking.takeBreak(listID: list.id), .ok)
        XCTAssertNil(try store.sessions(FocusCalendar.dayKey(now)).first?.timerPauses, "stopped between the two files")
        // Opened again after the first end: the session still runs, under its block.
        now = start + 62 * 60
        let after = self.blocking(try reload(blocking.snapshot)), again = try link(store, after)
        XCTAssertEqual(again.phase?.endsAt, start + 65 * 60); XCTAssertEqual(after.activeBlocks.count, 1)
        XCTAssertEqual(try store.sessions(FocusCalendar.dayKey(now)).first?.timerPauses?.count, 1)
    }

    // MARK: What the timer counts

    func testAPomodoroMovesItsPhasesAndKeepsItsRest() throws {
        var mode = FocusMode(); mode.kind = .pomodoro; mode.cycles = 2
        let (focus, blocking, _) = try make()
        try begin(focus, mode: mode)
        let end = try XCTUnwrap(focus.currentSession?.plannedEndAt)
        XCTAssertEqual(end, start + 55 * 60)
        now += 600; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        XCTAssertEqual(focus.phase?.endsAt, start + 30 * 60); XCTAssertEqual(focus.currentSession?.plannedEndAt, end + 300)
        now = start + 30 * 60 + 1; blocking.refresh(); focus.refresh()
        XCTAssertEqual(focus.phase?.kind, .shortBreak); XCTAssertEqual(focus.phase?.endsAt, start + 35 * 60)
        XCTAssertNil(focus.timerFrozenUntil)
        now = start + 35 * 60 + 1; blocking.refresh(); focus.refresh()
        XCTAssertEqual(focus.phase?.cycle, 2); XCTAssertEqual(focus.phase?.endsAt, end + 300)
        let session = try XCTUnwrap(focus.currentSession)
        XCTAssertEqual(FocusMeasurement.unionSeconds(FocusMeasurement.workIntervals(session, until: end + 400)), 50 * 60, accuracy: 0.001)
        // A long Pomodoro without cycles, with and without a pause: same phase, moved by the pause.
        var plain = FocusSession(intent: "·", mode: mode, startedAt: start, events: [.init(kind: .start, at: start)]); plain.mode.cycles = nil
        var paused = plain
        paused.timerPauses = [FocusTimerPause(sessionID: plain.id, poolID: UUID(), listID: list.id, cycle: 1, start: start + 60, seconds: 300)]
        let far = start + 40 * 3_600, one = FocusPhases.phase(plain, at: far), two = FocusPhases.phase(paused, at: far + 300)
        XCTAssertEqual(one.cycle, two.cycle); XCTAssertEqual(one.kind, two.kind); XCTAssertEqual(two.startedAt, one.startedAt + 300)
    }

    func testAnOpenEndedSessionOnlyStopsItsCount() throws {
        let (focus, blocking, _) = try make()
        try begin(focus, mode: FocusMode(minutes: nil))
        now += 600; blocking.refresh(); focus.refresh()
        XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        XCTAssertNil(focus.phase?.endsAt); XCTAssertNil(focus.currentSession?.plannedEndAt)
        XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.restingText, "Le minuteur est arrêté.")
        now += 200; blocking.refresh(); focus.refresh()
        let session = try XCTUnwrap(focus.currentSession), phase = try XCTUnwrap(focus.phase)
        XCTAssertEqual(session.elapsed(phase, at: now), 600)
        XCTAssertEqual(focus.menuBarText, "En pause")
        now += 200; blocking.refresh(); focus.refresh()
        XCTAssertEqual(session.elapsed(phase, at: now), 700); XCTAssertEqual(blocking.activeBlocks.count, 1)
    }

    func testThePauseIsNotWorkedTime() throws {
        let (focus, blocking, _) = try make()
        try begin(focus)
        now += 600; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        now += 900; blocking.refresh(); focus.refresh(); try focus.stopSession()
        let session = try XCTUnwrap(focus.reviewedSession)
        XCTAssertEqual(FocusMeasurement.workIntervals(session, until: now), [DateInterval(start: start, duration: 600), DateInterval(start: start + 900, end: now)])
        XCTAssertEqual(FocusPanelMath.workSeconds(session), 1_200)
        XCTAssertEqual(session.countedParts(until: now).count, 2)
    }

    // MARK: The slot

    private func plan(_ focus: ConcentrationController, fixed: Bool = false) throws -> UUID {
        let item = FocusPlanItem(title: "Écrire"), next = FocusPlanItem(title: "Relire")
        var plan = focus.plan, agenda = FocusAgenda(timeZoneID: calendar.timeZone.identifier)
        agenda.slots = [FocusAgendaSlot(itemID: item.id, title: item.title, startMinute: 600, endMinute: 660, fixed: fixed),
                        FocusAgendaSlot(itemID: next.id, title: next.title, startMinute: 660, endMinute: 690)]
        plan.items = [item, next]; plan.agenda = agenda
        try focus.applyDayPlan(plan, expectedRevision: focus.plan.effectiveRevision)
        return item.id
    }

    func testTheSlotAndTheNextOnesFollow() throws {
        let (focus, blocking, _) = try make()
        try begin(focus, item: plan(focus))
        let first = focus.plan.agenda?.slots.map { [$0.startMinute, $0.endMinute] }
        func slots() -> [[Int]]? { focus.plan.agenda?.slots.map { [$0.startMinute, $0.endMinute] } }
        now += 600; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        XCTAssertEqual(slots()?.first, [600, 665]); XCTAssertEqual(slots()?.last?.first, (first?.last?.first ?? 0) + 5)
        now += 61; XCTAssertNil(FocusSessionControls.resume(focus, blocking))
        XCTAssertEqual(slots()?.first, [600, 662], "a minute begun counts"); XCTAssertEqual(slots()?.last?.first, (first?.last?.first ?? 0) + 2)
        now += 60; XCTAssertNil(FocusSessionControls.takePause(focus, blocking)); XCTAssertNil(FocusSessionControls.resume(focus, blocking))
        XCTAssertEqual(slots()?.first, [600, 662], "taken by mistake: as before")
    }

    func testAFixedSlotStays() throws {
        let (focus, blocking, _) = try make()
        try begin(focus, item: plan(focus, fixed: true))
        now += 600; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        XCTAssertEqual(focus.plan.agenda?.slots.first?.endMinute, 660); XCTAssertEqual(focus.phase?.endsAt, start + 65 * 60)
        now += 61; XCTAssertNil(FocusSessionControls.resume(focus, blocking))
        XCTAssertEqual(focus.plan.agenda?.slots.first?.endMinute, 660)
    }

    // MARK: The setting

    func testAProtectedRuleNeverGoesBackToContinue() throws {
        let stops = policy(), goesOn = policy(nil)
        var back = stops; back.timerStops = false
        var on = goesOn; on.timerStops = true
        XCTAssertNotNil(PauseEngine.weakening(stops, back)); XCTAssertNil(PauseEngine.weakening(goesOn, on)); XCTAssertNil(PauseEngine.weakening(stops, nil))
        var strict = list
        var range = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .locked)
        range.pause = goesOn; strict.program.ranges = [range]; strict.breaks = BlockBreaks(count: 2, minutes: 5)
        let blocking = blocking(BlockingDocument(lists: [strict]))
        func set(_ value: Bool) -> Bool {
            var next = blocking.lists[0]; next.program.ranges[0].pause?.timerStops = value; next.breaks?.timerStops = value
            blocking.save(next)
            return blocking.lists[0].program.ranges[0].pause?.timerStops == true && blocking.lists[0].breaks?.timerStops == true
        }
        XCTAssertTrue(set(true), "stricter: allowed"); XCTAssertTrue(set(false), "refused")
        // The copy of the protected rules puts the choice back when the file is edited outside Goalong.
        let floor = try XCTUnwrap(BlockingFloor.of(blocking.snapshot, now: now))
        var edited = blocking.snapshot; edited.lists[0].program.ranges[0].pause?.timerStops = false; edited.lists[0].breaks?.timerStops = false
        let restored = BlockingFloor.restore(edited, floor: floor, now: now)
        XCTAssertEqual(restored.restored, 1); XCTAssertEqual(restored.document.lists, blocking.snapshot.lists)
    }

    func testTheListsFormerPausesCarryTheChoice() throws {
        var former = list; former.breaks = BlockBreaks(count: 2, minutes: 5, stopsTimer: true)
        former.program.ranges = [BlockProgramRange(weekdays: [1], startMinute: 0, endMinute: 60, lock: .free)]
        let migrated = PausePolicy.migrated(try XCTUnwrap(former.breaks), listID: former.id, lock: .free)
        XCTAssertTrue(migrated.timerStops)
        let (focus, blocking, _) = try make([former])
        try focus.startSession(intent: "Écrire", mode: FocusMode(minutes: 60), blockListIds: [list.id])
        XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.pauseHelp, "Pause de 5\u{00A0}min. La fin recule d’autant.")
        now += 60; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        XCTAssertEqual(focus.phase?.endsAt, start + 65 * 60); XCTAssertEqual(blocking.activeBlocks.first?.end, start + 65 * 60)
        now += 60; XCTAssertNil(FocusSessionControls.resume(focus, blocking))
        XCTAssertEqual(focus.phase?.endsAt, start + 61 * 60); XCTAssertEqual(blocking.activeBlocks.first?.end, start + 61 * 60)
        // In a rule, the timer alone changes: the pool, so the pauses already used, stays.
        var ranged = former; ranged.program.ranges[0].pause = PausePolicy.migrated(BlockBreaks(count: 2, minutes: 5), listID: former.id, lock: .free)
        let rule = try XCTUnwrap(BlockRules.rules(.init(lists: [ranged], now: now, calendar: calendar)).first)
        var draft = BlockRuleDraft(rule)
        var next = try XCTUnwrap(draft.pause); next.timerStops = true; draft.setPause(next)
        XCTAssertTrue(draft.pauseTimerOnly)
        let saved = try XCTUnwrap(BlockRulePlan.writes(draft, replacing: rule, lists: [ranged], red: nil).lists.first?.program.ranges.first?.pause)
        XCTAssertTrue(saved.timerStops); XCTAssertEqual(saved.id, former.id)
    }

    // MARK: Words

    func testTheScreensSayThatTheTimerWaits() throws {
        let (focus, blocking, _) = try make()
        try begin(focus)
        XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.pauseHelp, "Pause de 5\u{00A0}min. La fin recule d’autant.")
        now += 600; XCTAssertNil(FocusSessionControls.takePause(focus, blocking))
        func today() -> HomeToday.Now? { HomeToday.make(plan: focus.plan, session: focus.currentSession, phase: focus.phase, now: now, calendar: calendar).now }
        let first = try XCTUnwrap(today())
        XCTAssertEqual(first.heading, "En pause"); XCTAssertEqual(first.fraction ?? 0, 600 / 3_600, accuracy: 0.0001)
        XCTAssertEqual(first.time, "10:00 – 11:05"); XCTAssertEqual(first.remaining, HomeToday.left(3_000))
        XCTAssertEqual(focus.menuBarText, "En pause 50:00")
        now += 120
        XCTAssertEqual(today()?.remaining, first.remaining, "frozen"); XCTAssertEqual(today()?.fraction, first.fraction)
        XCTAssertEqual(focus.menuBarText, "En pause 50:00")
        XCTAssertEqual(FocusSessionControls.make(focus, blocking)?.restingText, "La séance finira à 11:05.")
        now += 181; blocking.refresh(); focus.refresh()
        XCTAssertNil(focus.timerFrozenUntil); XCTAssertEqual(today()?.heading, "Maintenant"); XCTAssertEqual(today()?.remaining, HomeToday.left(2_999))
    }
}
#endif
