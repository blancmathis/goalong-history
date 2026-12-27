#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage E2: a routine blocks lists until it is done, up to its limit. A throwaway folder, a clock given by the test.
@MainActor final class RoutineBlockingTests: XCTestCase {
    private var directory: URL!
    /// Friday.
    private let friday = HabitDay(key: "2026-10-23")!
    private var now = Date()
    private let social = BlockList(name: "Réseaux", sites: [.init(pattern: "discord.com")]), video = BlockList(name: "Vidéo", sites: [.init(pattern: "youtube.com")])

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("routine-blocks-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real))
        now = at(12, day: -1)
    }
    override func tearDown() {
        RoutinesCenter.onBlockChange = nil
        GoalongNewInterface.currentOverride = nil; RoutinesCenter.gallery = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: (friday + day).start())!
    }
    private var file: URL { directory.appendingPathComponent("Habits/routines.json") }
    private func center() -> RoutinesCenter {
        RoutinesCenter(store: .init(directory: directory.appendingPathComponent("Habits"), name: "routines"), clock: { self.now })
    }
    private func routine(_ name: String = "Matin", _ minute: Int = 420, days: [Int] = Habit.everyDay, limit: Int = 120, lists: [UUID]? = nil) -> Routine {
        Routine(name: name, minute: minute, days: days, steps: [.init(name: "A", seconds: 60), .init(name: "B", seconds: 60)], created: friday - 30,
                block: RoutineBlock(lists: lists ?? [social.id], limit: limit))
    }
    private func run(_ value: Routine, _ day: HabitDay, passed: Bool = false) -> RoutineRun {
        RoutineRun(day: day, minute: 420, seconds: 9, steps: value.steps.map { .init(id: $0.id, name: $0.name, by: passed ? nil : .you) }, total: value.steps.count)
    }
    private func controller(_ center: RoutinesCenter, _ document: BlockingDocument? = nil, store: BlockingStore? = nil, timers: Bool = false,
                            clock: (() -> Date)? = nil) -> BlockingController {
        let clock = clock ?? { self.now }
        let value = BlockingController(document: document ?? BlockingDocument(lists: [social, video]), clock: clock, store: store,
                                       continuous: { clock().timeIntervalSince1970 }, boot: { "boot" }, runsTimers: timers, runningApps: { [] })
        value.routineRules = { [weak center] in center?.blockRules ?? [] }
        RoutinesCenter.onBlockChange = { [weak value] in value?.routinesChanged() }
        value.refresh()
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func blocks(_ controller: BlockingController, _ date: Date) -> [BlockingActiveBlock] { now = date; controller.refresh(); return controller.activeBlocks }

    // MARK: When

    func testItBlocksFromItsHourToItsLimitOnItsDays() {
        let center = center(), controller = controller(center), value = routine(days: [5], limit: 90)
        center.save(value)
        XCTAssertTrue(blocks(controller, at(6, 59)).isEmpty)
        XCTAssertEqual(controller.nextProgramStart?.date, at(7)); XCTAssertTrue(controller.needsObservation, "a minute before, the windows are read")
        let block = blocks(controller, at(7)).first
        XCTAssertEqual(block?.id, value.id); XCTAssertEqual(block?.origin, .routine(value.id)); XCTAssertEqual(block?.listIDs, [social.id])
        XCTAssertEqual(block?.start, at(7)); XCTAssertEqual(block?.end, at(8, 30)); XCTAssertEqual(block?.lock, .free)
        XCTAssertEqual(blocks(controller, at(8, 30).addingTimeInterval(-1)).count, 1)
        XCTAssertTrue(blocks(controller, at(8, 30)).isEmpty, "the limit opens it")
        XCTAssertTrue(blocks(controller, at(7, 30, day: 1)).isEmpty, "Saturday is not one of its days")
        XCTAssertEqual(blocks(controller, at(7, 30, day: 7)).count, 1)
    }
    func testTheTimerSeesTheStartAloneAndTheLimitAlone() async throws {
        let center = center()
        center.save(routine(limit: 15))
        for (moment, count) in [(at(7), 1), (at(7, 15), 0)] {
            let began = Date(), first = moment.addingTimeInterval(-0.4)
            now = first
            let controller = controller(center, timers: true, clock: { first.addingTimeInterval(Date().timeIntervalSince(began)) })
            XCTAssertEqual(controller.activeBlocks.count, 1 - count); XCTAssertTrue(controller.hasTimer)
            for _ in 0..<60 where controller.activeBlocks.count != count { try await Task.sleep(nanoseconds: 50_000_000) }
            XCTAssertEqual(controller.activeBlocks.count, count)
        }
    }
    func testAnEveningCrossesMidnightAndKeepsItsDay() {
        let center = center(), controller = controller(center), value = routine("Soir", 23 * 60, days: [5], limit: 150)
        center.save(value)
        XCTAssertEqual(blocks(controller, at(0, 30, day: 1)).first?.end, at(1, 30, day: 1))
        XCTAssertEqual(center.rules.day(value), friday - 1, "read again below")
        center.refresh(); XCTAssertEqual(center.rules.day(value), friday, "00:30 still belongs to Friday")
        center.finish(run(value, center.rules.day(value)), of: value.id)
        XCTAssertTrue(controller.activeBlocks.isEmpty)
        XCTAssertTrue(blocks(controller, at(23, 30, day: 1)).isEmpty)
        XCTAssertEqual(blocks(controller, at(23, 30, day: 7)).count, 1, "the next Friday blocks again")
    }
    func testTheLimitStaysBetweenAQuarterOfAnHourAndFourInTheMorning() {
        XCTAssertEqual(RoutineBlock.longest(from: 420), 360); XCTAssertEqual(RoutineBlock.longest(from: 23 * 60), 300); XCTAssertEqual(RoutineBlock.longest(from: 60), 180)
        XCTAssertEqual(RoutineBlock.clamped(5, from: 420), 15); XCTAssertEqual(RoutineBlock.clamped(900, from: 23 * 60), 300)
        XCTAssertEqual(RoutineBlock.limit(at: 90, from: 23 * 60), 150); XCTAssertEqual(RoutineBlock.limit(at: 540, from: 420), 120)
        let center = center(), controller = controller(center)
        center.save(routine("Soir", 23 * 60, limit: 900))
        XCTAssertEqual(blocks(controller, at(23, 30)).first?.end, at(4, day: 1))
    }

    // MARK: The end

    func testTheEndOfTheRoutineOpensAtOnce() {
        let center = center(), controller = controller(center), value = routine()
        center.save(value)
        XCTAssertEqual(blocks(controller, at(7, 30)).count, 1)
        center.keep(RoutinePlace(routineID: value.id, day: friday, minute: 440, spent: 60, results: [.init(id: value.steps[0].id, name: "A", by: .you)]))
        XCTAssertEqual(controller.activeBlocks.count, 1, "left midway, it still blocks")
        XCTAssertEqual(controller.routineOffer(listID: social.id)?.line, "Ta routine du matin d’abord · étape 2 sur 2")
        center.finish(run(value, friday), of: value.id)
        XCTAssertTrue(controller.activeBlocks.isEmpty, "no action, no tick needed")
        XCTAssertEqual(blocks(controller, at(7, day: 1)).count, 1)
    }
    func testAllStepsPassedIsEnoughEvenWithoutARecordedDay() {
        let center = center(), controller = controller(center), value = routine()
        center.save(value); _ = blocks(controller, at(7, 30))
        center.finish(run(value, friday, passed: true), of: value.id)
        XCTAssertNil(center.book.run(value.id, friday)); XCTAssertTrue(controller.activeBlocks.isEmpty)
        var draft = value; draft.name = "Réveil"; center.save(draft)
        XCTAssertTrue(controller.activeBlocks.isEmpty, "a stale sheet does not take the end back")
        XCTAssertTrue(self.center().blockRules[0].doneDays.contains(friday.key), "read again after a relaunch")
    }
    func testDoneBeforeItsHourItNeverBlocksThatDay() {
        let center = center(), controller = controller(center), value = routine("Soir", 22 * 60)
        center.save(value); now = at(21); center.refresh()
        center.finish(run(value, friday), of: value.id)
        XCTAssertTrue(blocks(controller, at(22, 30)).isEmpty); XCTAssertEqual(blocks(controller, at(22, 30, day: 1)).count, 1)
    }
    func testDeletedOffWithoutStepsOrWithoutListItBlocksNothing() {
        let center = center(), controller = controller(center), value = routine()
        center.save(value); XCTAssertEqual(blocks(controller, at(7, 30)).count, 1)
        center.delete(value.id); XCTAssertTrue(controller.activeBlocks.isEmpty)
        center.undo?.restore(); XCTAssertTrue(controller.activeBlocks.isEmpty, "coming back is no surprise either")
        XCTAssertEqual(blocks(controller, at(7, 30, day: 1)).count, 1)
        for step in value.steps { center.remove(step.id, from: value.id) }
        XCTAssertTrue(controller.activeBlocks.isEmpty)
        var other = routine("Midi", 720, lists: [UUID()]); center.save(other)
        XCTAssertTrue(blocks(controller, at(12, 30, day: 2)).isEmpty, "a deleted list")
        XCTAssertNil(controller.nextProgramStart); XCTAssertTrue(controller.routineStates.isEmpty)
        other.block = nil; center.save(other); XCTAssertTrue(center.blockRules.isEmpty)
    }

    // MARK: Never a surprise

    func testTurnedOnInsideItsWindowItWaitsForTheNextOne() {
        let center = center(), controller = controller(center)
        var value = routine(); value.block = nil
        now = at(7, 30); center.save(value)
        value.block = RoutineBlock(lists: [social.id])
        let effect = RoutineBlocking.effect(of: value, old: center.routines[0], book: center.book, now: now)
        XCTAssertEqual(effect.flatMap { RoutineBlocking.line($0, now: now) }, "À partir de demain, 07:00.")
        center.save(value)
        XCTAssertTrue(controller.activeBlocks.isEmpty); XCTAssertTrue(blocks(controller, at(8, 59)).isEmpty)
        XCTAssertEqual(blocks(controller, at(7, day: 1)).count, 1)
    }
    func testAStricterSettingWaitsAndASofterOneActsAtOnce() {
        let center = center(), controller = controller(center)
        var value = routine(); center.save(value)
        XCTAssertEqual(blocks(controller, at(7, 30)).first?.end, at(9))
        value.block?.lists = [social.id, video.id]; value.block?.limit = 240; center.save(value)
        XCTAssertEqual(controller.activeBlocks.first?.listIDs, [social.id]); XCTAssertEqual(controller.activeBlocks.first?.end, at(9))
        XCTAssertEqual(RoutineBlockSection.effectLine(center.routines[0], center: center), "En cours, jusqu’à 09:00. Tout le réglage à partir de demain, 07:00.")
        value.block?.limit = 60; center.save(value)
        XCTAssertEqual(controller.activeBlocks.first?.end, at(8), "shorter: at once")
        value.block?.limit = 120; center.save(value)
        XCTAssertEqual(controller.activeBlocks.first?.end, at(8), "and it does not come back today")
        value.block?.lists = [video.id]; center.save(value)
        XCTAssertTrue(controller.activeBlocks.isEmpty, "the first list opens, the second one waits")
        let next = blocks(controller, at(7, 30, day: 1)).first
        XCTAssertEqual(next?.listIDs, [video.id]); XCTAssertEqual(next?.end, at(9, day: 1))
    }
    func testAMovedHourNeverStartsABlockInThePast() {
        let center = center(), controller = controller(center)
        var value = routine("Matin", 480); center.save(value)
        XCTAssertTrue(blocks(controller, at(7, 30)).isEmpty)
        value.minute = 420; center.save(value)
        XCTAssertTrue(controller.activeBlocks.isEmpty, "its window would have begun at 7")
        value.minute = 465; center.save(value)
        XCTAssertEqual(blocks(controller, at(7, 45)).count, 1, "a window to come is not a surprise: the screen says it")
    }
    func testAnotherChangeOfTheRoutineMovesNothing() {
        let center = center(), controller = controller(center)
        let value = routine(); center.save(value); _ = blocks(controller, at(7, 30))
        let since = center.routines[0].block?.since
        now = at(7, 40); center.add(Routine.Step(name: "C", seconds: 60), to: value.id)
        var renamed = center.routines[0]; renamed.name = "Réveil"; renamed.block?.since = nil; center.save(renamed)
        XCTAssertEqual(center.routines[0].block?.since, since); XCTAssertEqual(controller.activeBlocks.first?.end, at(9))
    }

    // MARK: Force

    func testItIsFreeAndStopsForTheDay() {
        let center = center(), controller = controller(center)
        var value = routine(); center.save(value); _ = blocks(controller, at(7, 30))
        XCTAssertEqual(controller.routineStates.map(\.moment), [.running(end: at(9))])
        controller.stop(value.id)
        XCTAssertTrue(controller.activeBlocks.isEmpty); XCTAssertEqual(controller.routineStates.map(\.moment), [.stopped])
        now = at(8); value.minute = 600; center.save(value)
        XCTAssertTrue(blocks(controller, at(10, 30)).isEmpty, "stopped for today, whatever its hour becomes")
        XCTAssertEqual(blocks(controller, at(10, 30, day: 1)).count, 1)
    }
    func testNothingItDoesLocksTheMac() throws {
        let store = BlockingStore(directory: directory.appendingPathComponent("Blocking"))
        try store.save(BlockingDocument(lists: [social, video]), now: now)
        let center = center(), controller = controller(center, store: store)
        center.save(routine()); XCTAssertEqual(blocks(controller, at(7, 30)).count, 1)
        XCTAssertNil(controller.lockedUntil); XCTAssertNil(controller.guardUntil); XCTAssertFalse(controller.isStricterOnly(social.id))
        XCTAssertFalse(controller.requiresLaunchAtLogin)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
        XCTAssertFalse(names.contains("guard-until")); XCTAssertFalse(names.contains("locked-until"))
    }
    /// Invariant 1: a locked block never ends sooner because a routine starts, ends or is stopped over the same list.
    func testAnotherRuleOnTheSameListKeepsItsForce() {
        let center = center(), value = routine()
        center.save(value)
        var list = social
        list.program = BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 360, endMinute: 600, lock: .locked)])
        let session = BlockSession(listIDs: [social.id], start: at(6), end: at(11), lock: .typing, origin: .manual)
        let document = BlockingDocument(lists: [list, video], sessions: [session])
        now = at(6, 30)
        let alone = controller(self.center(), document), with = controller(center, document)
        alone.routineRules = { [] }
        func others(_ controller: BlockingController) -> [BlockingActiveBlock] { controller.activeBlocks.filter { $0.id != value.id } }
        for (hour, minute) in [(6, 45), (7, 0), (7, 30), (8, 0), (8, 59), (9, 0), (9, 59), (10, 0), (10, 59), (11, 0)] {
            now = at(hour, minute)
            if hour == 8, minute == 0 { with.stop(value.id) }
            alone.refresh(); with.refresh()
            XCTAssertEqual(others(with), others(alone), "\(hour):\(minute)")
            XCTAssertEqual(with.lockedUntil, alone.lockedUntil); XCTAssertEqual(with.guardUntil, alone.guardUntil)
            XCTAssertEqual(with.rulingBlock(for: social.id)?.lock, alone.rulingBlock(for: social.id)?.lock ?? with.rulingBlock(for: social.id)?.lock)
        }
        now = at(6, 45); let again = controller(center, document)
        now = at(7, 30); again.refresh()
        XCTAssertNil(again.routineOffer(listID: social.id), "finishing the routine would open nothing: the screen does not say it")
        center.finish(run(value, friday), of: value.id)
        XCTAssertEqual(again.activeBlocks.map(\.lock).sorted { $0.strength < $1.strength }, [.typing, .locked])
    }
    func testThePausesStayThoseOfTheList() {
        var list = social; list.breaks = BlockBreaks(count: 1, minutes: 5)
        let center = center(), controller = controller(center, BlockingDocument(lists: [list]))
        center.save(routine()); let block = blocks(controller, at(7, 30)).first
        XCTAssertEqual(block?.breaksLeft[social.id], 1); XCTAssertEqual(block?.pauses[social.id]?.id, social.id)
        controller.breakFromVeil(listID: social.id)
        XCTAssertNotNil(controller.pauseEnd(of: social.id, at: now))
        XCTAssertNil(blocks(controller, at(7, 36)).first?.breakEnds[social.id])
    }
    func testGoalongIsNeverBlockedByAnAllowOnlyList() {
        let list = BlockList(id: social.id, name: "Travail", mode: .allowOnly, sites: [.init(pattern: "example.com")])
        let center = center(), controller = controller(center, BlockingDocument(lists: [list]))
        center.save(routine()); XCTAssertEqual(blocks(controller, at(7, 30)).count, 1)
        func observed(_ id: String) -> BlockingObservation {
            BlockingObservation(bundleIdentifier: id, pid: 42_000, windowFrame: .zero, isBrowser: false, url: nil, privateWindow: false, at: now)
        }
        XCTAssertTrue(BlockingRules.wouldBlock(observed("com.hnc.Discord"), list: list))
        XCTAssertTrue(BlockingRules.exempt(observed(ProductIdentity.bundleIdentifier)), "the player stays usable")
    }

    // MARK: The files

    /// Invariants 2 and 3.
    func testWithoutTheSettingNothingChanges() throws {
        let center = center(); var value = routine(); value.block = nil; center.save(value)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("block"), "the file is the one of before")
        XCTAssertTrue(center.blockRules.isEmpty)
        let list = BlockList(name: "Prog", sites: [.init(pattern: "example.com")],
                             program: BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 420, endMinute: 540)]))
        now = at(6); let with = controller(center, BlockingDocument(lists: [list])), without = controller(center, BlockingDocument(lists: [list]))
        without.routineRules = { [] }
        for minute in stride(from: 0, through: 240, by: 7) {
            now = at(6).addingTimeInterval(Double(minute * 60)); with.refresh(); without.refresh()
            XCTAssertEqual(with.activeBlocks, without.activeBlocks); XCTAssertEqual(with.nextProgramStart?.date, without.nextProgramStart?.date)
            XCTAssertEqual(with.needsObservation, without.needsObservation); XCTAssertEqual(with.snapshot, without.snapshot)
        }
    }
    func testAnOlderBuildReadsTheRoutinesAndAnOldFileReadsHere() throws {
        /// What the build before this lot reads: the same book, a routine without `block`.
        struct OldRoutine: Decodable { var id: UUID; var name: String; var minute: Int; var start: Routine.Start; var days: [Int]; var cue: Routine.Cue; var steps: [Routine.Step]; let created: HabitDay }
        struct OldBook: Decodable { var version: Int; var routines: [OldRoutine]; var runs: [String: [RoutineRun]]; var place: RoutinePlace? }
        let center = center(), value = routine(); center.save(value)
        let old = try JSONDecoder().decode(OldBook.self, from: Data(contentsOf: file))
        XCTAssertEqual(old.version, 1); XCTAssertEqual(old.routines.map(\.id), [value.id])
        XCTAssertEqual(self.center().routines, center.routines); XCTAssertEqual(self.center().blockRules, center.blockRules)
        var plain = value; plain.block = nil
        let data = try JSONEncoder().encode(RoutineBook(routines: [plain]))
        XCTAssertEqual(try JSONDecoder().decode(RoutineBook.self, from: data).routines, [plain])
    }
    func testAnUnreadableSettingBlocksNothingAndLosesNoRoutine() throws {
        let center = center(), value = routine(); center.save(value)
        let text = try String(contentsOf: file, encoding: .utf8)
        for bad in ["\"block\":7", "\"block\":{\"lists\":\"x\",\"limit\":60}", "\"block\":{\"lists\":[\"\(social.id.uuidString)\"],\"limit\":60,\"since\":\"hier\"}"] {
            guard let start = text.range(of: "\"block\""), let end = text[start.lowerBound...].firstIndex(of: "}") else { return XCTFail("no block in the file") }
            try Data(text.replacingCharacters(in: start.lowerBound...end, with: bad).utf8).write(to: file)
            let read = self.center()
            XCTAssertNil(read.notice, bad); XCTAssertEqual(read.routines.map(\.id), [value.id]); XCTAssertTrue(read.blockRules.isEmpty, bad)
        }
    }
    /// The origin is computed: a document that holds one is refused, and none is ever written.
    func testTheOriginIsNeverWritten() throws {
        let store = BlockingStore(directory: directory.appendingPathComponent("Blocking"))
        try store.save(BlockingDocument(lists: [social, video]), now: now)
        let center = center(), controller = controller(center, store: store), value = routine()
        center.save(value); XCTAssertEqual(blocks(controller, at(7, 30)).count, 1)
        controller.stop(value.id); _ = controller.save(video); controller.shutdown()
        XCTAssertTrue(controller.snapshot.sessions.isEmpty); XCTAssertTrue((controller.snapshot.heldPrograms ?? []).isEmpty)
        for name in try FileManager.default.contentsOfDirectory(atPath: store.directory.path) {
            let data = FileManager.default.contents(atPath: store.directory.appendingPathComponent(name).path) ?? Data()
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"routine\""), name)
        }
        XCTAssertEqual(try store.load().programSkips?.keys.map { $0 }, [value.id], "only the stop of the day, in a field older builds read")
        var bad = BlockingDocument(lists: [social])
        bad.sessions = [BlockSession(listIDs: [social.id], start: at(7), end: at(9), lock: .free, origin: .routine(value.id))]
        XCTAssertThrowsError(try store.save(bad, now: at(7)))
    }

    // MARK: What the screens say

    func testTheNewInterfaceOffReadsNoRoutine() {
        let center = center(); center.save(routine()); RoutinesCenter.gallery = center
        GoalongNewInterface.currentOverride = false; XCTAssertTrue(RoutinesCenter.blockRules.isEmpty)
        GoalongNewInterface.currentOverride = true; XCTAssertEqual(RoutinesCenter.blockRules, center.blockRules)
    }
    func testTheWordsOfTheScreenAndOfThePage() {
        let center = center(), controller = controller(center), value = routine("Après le travail", 1_110, lists: [social.id, video.id])
        center.save(value); _ = blocks(controller, at(19))
        let offer = controller.routineOffer(listID: video.id)
        XCTAssertEqual(offer?.line, "« Après le travail » d’abord · 2 étapes"); XCTAssertEqual(offer?.button, "Commencer la routine")
        XCTAssertEqual(offer?.latest(now: now), "Au plus tard à 20:30")
        let late = BlockRoutineOffer(id: value.id, title: "Routine du soir", step: 3, steps: 7, limit: at(1, day: 1))
        XCTAssertEqual(late.line, "Ta routine du soir d’abord · étape 3 sur 7"); XCTAssertEqual(late.button, "Continuer la routine")
        XCTAssertEqual(late.latest(now: at(23)), "Au plus tard demain à 01:00")
        let row = BlocageNow.rows(blocking: controller, braise: nil, focus: nil, watch: nil, now: now)
        XCTAssertEqual(row.map(\.sentence), ["Bloquer Réseaux et Vidéo tant que « Après le travail » n’est pas fait"])
        XCTAssertEqual(row.map(\.state), ["au plus tard à 20:30"]); XCTAssertEqual(row.map(\.routine), [value.id])
        XCTAssertEqual(BlocageNow.routineUses(video.id, controller), 1, "its card must not say « Pas encore utilisée »")
        XCTAssertEqual(BlocageNow.routineUses(UUID(), controller), 0)
        controller.stop(value.id)
        XCTAssertEqual(BlocageNow.rows(blocking: controller, braise: nil, focus: nil, watch: nil, now: now).map(\.state), ["Arrêté pour aujourd’hui"])
    }
    func testTheSheetSaysWhatIsMissing() {
        var value = routine(lists: [])
        XCTAssertEqual(RoutineBlockSection.problem(value, hourIsRight: true), "Choisis au moins une liste à bloquer.")
        value.block = RoutineBlock(lists: [social.id], limit: 400)
        XCTAssertEqual(RoutineBlockSection.problem(value, hourIsRight: true), "Choisis une limite entre 07:15 et 13:00.")
        value.block?.limit = 120; XCTAssertNil(RoutineBlockSection.problem(value, hourIsRight: true))
        XCTAssertEqual(RoutineBlockSection.title(value, lists: [social, video]), "Bloquer Réseaux tant que ce n’est pas fait")
        XCTAssertNil(RoutineBlockSection.current(value, lists: [video]).block, "its only list was deleted")
        XCTAssertNotNil(RoutineBlockSection.current(value, lists: nil).block, "Blocage off: kept")
        value.start = .mac; XCTAssertEqual(RoutineBlockSection.standard(value), 360)
    }
}
#endif
