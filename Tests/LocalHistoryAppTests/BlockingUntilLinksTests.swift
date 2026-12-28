#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore
@testable import LocalHistoryQueryCLI

/// T-deblocage D1b: the habits and the routines wired to the rules « tant que je n’ai pas fait… ». A throwaway folder, a clock
/// given by the test.
@MainActor final class BlockingUntilLinksTests: XCTestCase {
    private var directory: URL!
    private let friday = HabitDay(key: "2026-10-23")!
    private var now = Date()
    private let social = BlockList(name: "Réseaux", sites: [.init(pattern: "discord.com")])
    private let games = BlockList(name: "Jeux", sites: [.init(pattern: "chess.com")], quotaMinutesPerDay: 60)

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("until-links-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real))
        now = at(12)
        GoalongNewInterface.currentOverride = true
        HabitsCenter.gallery = habitsCenter(); RoutinesCenter.gallery = routinesCenter()
    }
    override func tearDown() {
        UntilLinks.onChange = nil; UntilLinks.holdRefusal = nil; UntilLinks.rules = nil; UntilLinks.openRule = nil
        RoutinesCenter.onBlockChange = nil
        GoalongNewInterface.currentOverride = nil; HabitsCenter.gallery = nil; RoutinesCenter.gallery = nil
        _ = chflags(store.directory.path, 0)
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Fixtures

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: (friday + day).start())!
    }
    private var store: BlockingStore { BlockingStore(directory: directory.appendingPathComponent("Blocking")) }
    private var habits: HabitsCenter { HabitsCenter.current }
    private var routines: RoutinesCenter { RoutinesCenter.current }
    private func habitsCenter() -> HabitsCenter {
        HabitsCenter(store: .init(directory: directory.appendingPathComponent("Habits"), name: "habits"), clock: { self.now })
    }
    private func routinesCenter() -> RoutinesCenter {
        RoutinesCenter(store: .init(directory: directory.appendingPathComponent("Habits"), name: "routines"), clock: { self.now })
    }
    private func habit() -> Habit {
        let value = Habit.simple("Courir", from: friday - 30)
        XCTAssertTrue(habits.save(value))
        return value
    }
    private func routine(block: RoutineBlock? = nil) -> Routine {
        let value = Routine(name: "Matin", minute: 420, days: Habit.everyDay, steps: [.init(name: "A", seconds: 60), .init(name: "B", seconds: 60)],
                            created: friday - 30, block: block)
        XCTAssertTrue(routines.save(value))
        return value
    }
    /// `done`: how many steps were done; `seen`: how many were reached.
    private func run(_ value: Routine, done: Int, seen: Int, day: HabitDay? = nil, minute: Int = 480) -> RoutineRun {
        RoutineRun(day: day ?? friday, minute: minute, seconds: 9, steps: value.steps.prefix(seen).enumerated().map { index, step in
            .init(id: step.id, name: step.name, by: index < done ? .you : nil)
        }, total: value.steps.count)
    }
    private func rule(_ kind: BlockUntilThing.Kind, _ id: UUID, lock: BlockLock = .free, list: BlockList? = nil) -> BlockUntilRule {
        BlockUntilRule(listIDs: [(list ?? social).id], things: [BlockUntilThing(kind: kind, id: id.uuidString)], lock: lock)
    }
    /// Wired as `BlockingRuntime.apply` does.
    private func controller(_ rules: [BlockUntilRule], lists: [BlockList]? = nil, document: BlockingDocument? = nil, store: BlockingStore? = nil) -> BlockingController {
        var start = document ?? BlockingDocument(lists: lists ?? [social, games])
        if document == nil { start.untilRules = rules.map(BlockUntilEntry.rule) }
        let value = BlockingController(document: start, clock: { self.now }, store: store, continuous: { self.now.timeIntervalSince1970 },
                                       boot: { "boot" }, runsTimers: false, runningApps: { [] })
        value.routineRules = { RoutinesCenter.blockRules }
        RoutinesCenter.onBlockChange = { [weak value] in value?.routinesChanged() }
        value.untilFacts = { UntilLinks.fact($0) }
        value.markUntil = { UntilLinks.mark($0, on: $1, done: $2) }
        UntilLinks.onChange = { [weak value] in value?.untilFactsChanged() }
        UntilLinks.holdRefusal = { [weak value] in value?.untilHoldRefusal($0, id: $1) }
        UntilLinks.rules = { [weak value] kind, id in value?.untilLinks(kind, id: id) ?? [] }
        value.refresh()
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    /// Without a refresh: what was wired must have done it.
    private func closes(_ value: BlockingController, _ list: BlockList? = nil) -> Bool {
        BlockingRules.untilCloses((list ?? social).id, in: value.activeBlocks, at: value.now)
    }

    // MARK: Habits

    func testATickOpensAtOnceAndItsUndoCloses() {
        let run = habit(), mine = rule(.habit, run.id), value = controller([mine])
        XCTAssertTrue(closes(value))
        habits.toggle(run.id); XCTAssertFalse(closes(value))
        habits.toggle(run.id); XCTAssertTrue(closes(value))
        var renamed = run; renamed.name = "Footing"
        XCTAssertTrue(habits.save(renamed))
        XCTAssertEqual(value.untilOffer(listID: social.id)?.line, "Footing d’abord")
        XCTAssertEqual(UntilLinks.rules?(.habit, run.id.uuidString), [UntilLinks.Rule(id: mine.id, lists: ["Réseaux"])])
        // « Libre »: it can be deleted, and the rule closes nothing any more.
        XCTAssertTrue(habits.delete(run.id)); XCTAssertFalse(closes(value))
        XCTAssertEqual(value.untilStates.first?.moment, .broken(.missing))
    }
    func testDoneIsNotedOnTheDayOfTheWindow() {
        let run = habit(), mine = rule(.habit, run.id)
        now = at(1, day: 1)
        let value = controller([mine])
        XCTAssertTrue(closes(value))
        // The page ticks the civil day it shows: Saturday. The window of Friday stays closed.
        habits.toggle(run.id); XCTAssertEqual(habits.book.ticks(run.id), [friday + 1]); XCTAssertTrue(closes(value))
        habits.toggle(run.id)
        XCTAssertNil(value.declareUntil(mine.id)); XCTAssertFalse(closes(value))
        XCTAssertEqual(habits.book.ticks(run.id), [friday]); XCTAssertEqual(habits.book.declared, [run.id.uuidString: [friday]])
        XCTAssertNil(value.declareUntil(mine.id)); XCTAssertEqual(habits.book.declared, [run.id.uuidString: [friday]])
        XCTAssertEqual(habitsCenter().book, habits.book, "read again from the disk")
        XCTAssertNil(value.declareUntil(mine.id, done: false)); XCTAssertTrue(closes(value))
        XCTAssertTrue(habits.book.ticks(run.id).isEmpty); XCTAssertNil(habits.book.declared)
    }
    func testOnlyASimpleHabitCanBeWaitedFor() {
        let work = Habit.time("Travail", minutes: 60, days: Habit.everyDay, from: friday - 30)
        habits.save(work)
        XCTAssertEqual(habits.untilFact(work.id.uuidString), .missing)
        XCTAssertFalse(habits.markUntil(work.id.uuidString, on: friday.key, done: true))
        GoalongNewInterface.currentOverride = false
        XCTAssertEqual(UntilLinks.fact(BlockUntilThing(kind: .habit, id: habit().id.uuidString)), .off)
    }

    // MARK: Routines

    func testARoutineCountsOnlyWhenBroughtToItsLastStep() {
        let morning = routine(), value = controller([rule(.routine, morning.id)])
        XCTAssertTrue(closes(value))
        routines.finish(run(morning, done: 1, seen: 1), of: morning.id); XCTAssertTrue(closes(value), "stopped on the way")
        routines.finish(run(morning, done: 0, seen: 2), of: morning.id); XCTAssertTrue(closes(value), "all passed over")
        routines.finish(run(morning, done: 1, seen: 2), of: morning.id); XCTAssertFalse(closes(value), "one passed over, the last one reached")
        routines.finish(run(morning, done: 1, seen: 1), of: morning.id); XCTAssertFalse(closes(value), "begun again and left: still done")
        now = at(4, day: 1); value.refresh(); XCTAssertTrue(closes(value))
    }
    func testARoutineFollowedAtNightIsOnTheDayOfTheWindow() {
        let morning = routine()
        now = at(1, day: 1)
        let value = controller([rule(.routine, morning.id)])
        XCTAssertTrue(closes(value))
        routines.finish(run(morning, done: 2, seen: 2, day: friday + 1, minute: 60), of: morning.id)
        XCTAssertFalse(closes(value))
        now = at(8, day: 1); value.refresh(); XCTAssertTrue(closes(value))
    }
    /// With the setting of the routine itself (E2) on the same list: each one opens its own part.
    func testWithTheBlockOfARoutineOnTheSameList() {
        now = at(6)
        let run = habit(), morning = routine(block: RoutineBlock(lists: [social.id]))
        now = at(8)
        let value = controller([rule(.habit, run.id)])
        XCTAssertEqual(value.activeBlocks.count, 2)
        XCTAssertNil(value.untilOffer(listID: social.id), "doing it would open nothing yet")
        habits.toggle(run.id)
        XCTAssertEqual(value.activeBlocks.map(\.origin), [.routine(morning.id)])
        routines.finish(self.run(morning, done: 2, seen: 2), of: morning.id)
        XCTAssertTrue(value.activeBlocks.isEmpty)
    }

    // MARK: What a protected rule waits for

    func testAProtectedRuleKeepsWhatItWaitsFor() throws {
        let run = habit(), morning = routine()
        let value = controller([rule(.habit, run.id, lock: .typing), rule(.routine, morning.id, lock: .typing, list: games)])
        XCTAssertTrue(closes(value)); XCTAssertTrue(closes(value, games))
        XCTAssertFalse(habits.delete(run.id)); XCTAssertNotNil(habits.refusal); XCTAssertNil(habits.undo)
        var fewer = run; fewer.aim(.init(from: friday, weekdays: Habit.workDays))
        XCTAssertFalse(habits.save(fewer))
        var other = Habit.time("Courir", minutes: 1, days: Habit.everyDay, from: friday); other.id = run.id
        XCTAssertFalse(habits.save(other)); XCTAssertEqual(habits.habits, [run])
        var renamed = run; renamed.name = "Footing"
        XCTAssertTrue(habits.save(renamed)); XCTAssertNil(habits.refusal)

        XCTAssertFalse(routines.delete(morning.id)); XCTAssertNotNil(routines.refusal)
        XCTAssertFalse(routines.remove(morning.steps[0].id, from: morning.id))
        var short = morning; short.days = [5]
        XCTAssertFalse(routines.save(short)); XCTAssertEqual(routines.routines, [morning])
        XCTAssertTrue(routines.add(Routine.Step(name: "C", seconds: 60), to: morning.id)); XCTAssertNil(routines.refusal)

        // Done: the rule no longer blocks, so both can change.
        habits.toggle(run.id); XCTAssertTrue(habits.delete(run.id))
        let grown = try XCTUnwrap(routines.routines.first)
        routines.finish(self.run(grown, done: 3, seen: 3), of: grown.id); XCTAssertTrue(routines.remove(grown.steps[0].id, from: grown.id))
    }

    // MARK: The file

    func testAFailedWriteTakesNoPassAndARelaunchKeepsTheCounter() throws {
        let run = habit()
        var mine = rule(.habit, run.id); mine.passes = BlockPasses(id: mine.id)
        var document = BlockingDocument(lists: [social, games]); document.untilRules = [.rule(mine)]
        try store.save(document, now: now)
        let first = controller([], document: try store.load(), store: store)
        XCTAssertEqual(chflags(store.directory.path, UInt32(UF_IMMUTABLE)), 0)
        XCTAssertNotNil(first.takePass(blockID: mine.id))
        XCTAssertNil(first.snapshot.passUses); XCTAssertNil(first.snapshot.programSkips?[mine.id]); XCTAssertTrue(closes(first))
        XCTAssertEqual(chflags(store.directory.path, 0), 0)
        first.shutdown()

        let second = controller([], document: try store.load(), store: store)
        XCTAssertTrue(closes(second))
        XCTAssertNil(second.takePass(blockID: mine.id)); XCTAssertFalse(closes(second))
        second.shutdown()
        let third = controller([], document: try store.load(), store: store)
        XCTAssertFalse(closes(third)); XCTAssertEqual(third.untilStates.first?.passesLeft, 0)
        now = at(4, day: 1); third.refresh(); XCTAssertTrue(closes(third)); XCTAssertNotNil(third.takePass(blockID: mine.id))
    }
    /// An older build knows none of the keys: it writes them back as it read them.
    func testAnOlderBuildKeepsTheKeys() throws {
        var document = BlockingDocument(lists: [social]), mine = rule(.habit, UUID())
        mine.passes = BlockPasses(id: mine.id)
        document.untilRules = [.rule(mine)]
        document.passUses = [mine.id: BlockPassUse(left: 0, period: "week:2026-10-19", periodEnd: at(4, day: 3))]
        func renamed(_ data: Data, _ change: (String) -> String) throws -> Data {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: object.map { (change($0.key), $0.value) }))
        }
        let keys = ["untilRules", "passUses"]
        let later = try renamed(JSONEncoder().encode(document)) { keys.contains($0) ? "later-" + $0 : $0 }
        var old = try JSONDecoder().decode(BlockingDocument.self, from: later)
        XCTAssertNil(old.untilRules); XCTAssertEqual(old.unknownKeys?.count, 2)
        old.lists.append(games)
        let back = try renamed(JSONEncoder().encode(old)) { $0.replacingOccurrences(of: "later-", with: "") }
        let read = try JSONDecoder().decode(BlockingDocument.self, from: back)
        XCTAssertEqual(read.untilRules, document.untilRules); XCTAssertEqual(read.passUses, document.passUses); XCTAssertEqual(read.lists.count, 2)
    }

    // MARK: Every reader of the quota, and the command line

    func testTheQuotaOpensNothingWhileARuleCloses() {
        let run = habit(), value = controller([rule(.habit, run.id, list: games)])
        let page = BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 42, windowFrame: nil, isBrowser: true, url: "chess.com/play",
                                       privateWindow: false, at: now)
        func isStopped() -> Bool {
            let decision = value.decide(page, blocks: value.activeBlocks, usage: value.usage(at: now), freeze: nil, unreadableSince: nil, titleUnreadableSince: nil)
            if case .act = decision.outcome { return true }
            return false
        }
        func evaluated() -> [String: Any] {
            GoalongBlockingEvaluation.evaluate(.init(observation: page, source: "test", titleProvided: false, title: nil), controller: value, at: now, live: true)
        }
        XCTAssertTrue(isStopped(), "60 minutes are left, and it is closed all the same")
        XCTAssertNotEqual(evaluated()["verdict"] as? String, "allow")
        XCTAssertEqual((evaluated()["quota"] as? [String: Any])?["allows"] as? Bool, false)
        habits.toggle(run.id)
        XCTAssertFalse(isStopped()); XCTAssertEqual(evaluated()["verdict"] as? String, "allow")
    }
    func testBlockListApplyKeepsTheRulesAndThePasses() throws {
        now = at(10)
        var list = social
        let pool = UUID(), range = BlockProgramRange(weekdays: Set(1...7), startMinute: 540, endMinute: 720, lock: .free, passes: BlockPasses(id: pool))
        list.program.ranges = [range]
        var document = BlockingDocument(lists: [list, games]), mine = rule(.habit, habit().id)
        mine.passes = BlockPasses(id: mine.id)
        document.untilRules = [.rule(mine)]
        document.passUses = [pool: BlockPassUse(left: 0, period: "week:2026-10-19", periodEnd: at(4, day: 3))]
        let value = controller([], document: document)
        func object(_ list: BlockList) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: FocusJSON.encode(list)) as? [String: Any]) }
        func apply(_ changes: [[String: Any]]) throws {
            let body = try JSONSerialization.data(withJSONObject: ["changes": changes])
            _ = try GoalongBlockingConfiguration.handle(
                GoalongFocusCLI.parse(command: "block-list", arguments: ["apply", "--file", "/private/tmp/plan.json"], readFile: { _ in body }), controller: value)
        }
        // At 10:00 the range runs, and its passes are read-only: a plan that does not name them changes nothing of them.
        for hour in [10, 20] {
            now = at(hour); value.refresh()
            var row = try object(XCTUnwrap(value.list(list.id)))
            var program = try XCTUnwrap(row["program"] as? [String: Any]), ranges = try XCTUnwrap(program["ranges"] as? [[String: Any]])
            XCTAssertNotNil(ranges[0]["passes"])
            ranges[0]["passes"] = nil; program["ranges"] = ranges; row["program"] = program; row["name"] = "Réseaux \(hour)"
            try apply([["put": row, "ifMatch": GoalongBlockingConfiguration.fingerprint(XCTUnwrap(value.list(list.id)))]])
            XCTAssertEqual(value.list(list.id)?.name, "Réseaux \(hour)"); XCTAssertEqual(value.list(list.id)?.program.ranges, [range])
        }
        // What `block-list get` gives, passes included, can be put back.
        try apply([["put": object(XCTUnwrap(value.list(list.id))), "ifMatch": GoalongBlockingConfiguration.fingerprint(XCTUnwrap(value.list(list.id)))],
                   ["delete": games.id.uuidString, "ifMatch": GoalongBlockingConfiguration.fingerprint(XCTUnwrap(value.list(games.id)))]])
        XCTAssertNil(value.list(games.id)); XCTAssertEqual(value.list(list.id)?.program.ranges, [range])
        XCTAssertEqual(value.snapshot.untilRules, document.untilRules); XCTAssertEqual(value.snapshot.passUses?[pool]?.left, 0)
    }
}
#endif
