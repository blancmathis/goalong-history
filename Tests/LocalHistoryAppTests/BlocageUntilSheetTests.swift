#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// T-deblocage D1b-2: the sheet « tant que je n’ai pas fait… », and the passes of a rule with fixed hours, never lost.
@MainActor final class BlocageUntilSheetTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_455_600) // 2026-12-28, a Monday.

    private func list(_ name: String, _ ranges: [BlockProgramRange] = []) -> BlockList {
        BlockList(name: name, sites: [BlockSiteRule(pattern: "\(name.lowercased()).example")], program: BlockProgram(ranges: ranges))
    }
    private func range(_ passes: BlockPasses?) -> BlockProgramRange {
        var value = BlockProgramRange(weekdays: Set(1...5), startMinute: 540, endMinute: 1_080, lock: .free)
        value.passes = passes
        return value
    }
    private func rule(_ lists: [BlockList]) throws -> BlockRule {
        try XCTUnwrap(BlockRules.rules(.init(lists: lists, now: now)).first)
    }

    // MARK: Passes

    func testPassWords() {
        let id = UUID()
        XCTAssertEqual(BlocagePassWords.title(nil), "Aucun")
        XCTAssertEqual(BlocagePassWords.title(BlockPasses(id: id)), "1 par semaine")
        XCTAssertEqual(BlocagePassWords.title(BlockPasses(id: id, count: 2, per: .month, keep: 4)), "2 par mois, 4 gardés au plus")
        XCTAssertEqual(BlocagePassWords.title(BlockPasses(id: id, count: 1, per: .days(14), keep: 1)), "1 tous les 14 jours")
        XCTAssertEqual(BlocagePassWords.title(BlockPasses(id: id, count: 0, per: .week, keep: 0, raw: .int(3))), "Réglage inconnu")
    }

    func testPassSettingKeepsTheCounterAndStaysValid() {
        let id = UUID(), old = BlockPasses(id: id, count: 2, per: .week, keep: 2)
        let more = BlocagePassWords.setting(5, .month, from: old, counter: UUID())
        XCTAssertEqual(more, BlockPasses(id: id, count: 5, per: .month, keep: 5))
        let kept = BlocagePassWords.setting(1, .week, from: BlockPasses(id: id, count: 2, per: .week, keep: 4), counter: UUID())
        XCTAssertEqual(kept.keep, 4)
        XCTAssertTrue(more.isValid && kept.isValid)
        XCTAssertFalse(BlocagePassWords.isQuick(kept))
        XCTAssertEqual(BlocagePassWords.setting(1, .week, from: nil, counter: id).id, id)
    }

    func testEditingARuleKeepsItsPasses() throws {
        let passes = BlockPasses(id: UUID(), count: 2, per: .week, keep: 3)
        let games = list("Jeux", [range(passes)]), video = list("Video")
        let rule = try self.rule([games, video])
        XCTAssertEqual(rule.passes, passes)
        var draft = BlockRuleDraft(rule)
        XCTAssertFalse(draft.passesChanged)
        draft.endMinute = 1_200; draft.listIDs.insert(video.id)
        let lists = BlockRulePlan.writes(draft, replacing: rule, lists: [games, video], red: nil).lists
        XCTAssertEqual(lists.count, 2)
        XCTAssertTrue(lists.allSatisfy { $0.program.ranges.map(\.passes) == [passes] }, "a list added to the rule shares its counter")
        XCTAssertEqual(lists.first { $0.id == games.id }?.program.ranges.map(\.id), games.program.ranges.map(\.id))
    }

    func testPassesAddedChangedAndRemoved() throws {
        let games = list("Jeux", [range(nil)]), rule = try self.rule([games])
        var draft = BlockRuleDraft(rule)
        XCTAssertEqual(draft.passCounter(of: rule), games.program.ranges[0].id)
        XCTAssertTrue(BlockRulePlan.writes(draft, replacing: rule, lists: [games], red: nil).isEmpty)
        draft.passes = BlockPasses(id: draft.passCounter(of: rule))
        let added = BlockRulePlan.writes(draft, replacing: rule, lists: [games], red: nil).lists
        XCTAssertEqual(added.first?.program.ranges.first?.passes?.id, games.program.ranges[0].id)
        let saved = try self.rule(added)
        var next = BlockRuleDraft(saved)
        next.passes = nil
        XCTAssertEqual(next.passCounter(of: saved), games.program.ranges[0].id, "the same counter when they come back")
        XCTAssertNil(BlockRulePlan.writes(next, replacing: saved, lists: added, red: nil).lists.first?.program.ranges.first?.passes)
    }

    func testANewRuleSharesOneCounterAndLockedHasNone() {
        let games = list("Jeux"), video = list("Video")
        var draft = BlockRuleDraft()
        draft.listIDs = [games.id, video.id]; draft.passes = BlockPasses(id: UUID())
        let ranges = BlockRulePlan.writes(draft, replacing: nil, lists: [games, video], red: nil).lists.flatMap(\.program.ranges)
        XCTAssertEqual(ranges.compactMap(\.passes?.id), [draft.passes?.id, draft.passes?.id].compactMap { $0 })
        XCTAssertEqual(ranges.first?.id, draft.passes?.id, "found again after the passes are removed")
        XCTAssertEqual(Set(ranges.map(\.id)).count, 2)
        draft.lock = .locked
        XCTAssertTrue(BlockRulePlan.writes(draft, replacing: nil, lists: [games], red: nil).lists.flatMap(\.program.ranges).allSatisfy { $0.passes == nil })
    }

    // MARK: The sheet « tant que »

    func testChoicesLeaveOutWhatCannotBeDeclaredOrFinished() {
        let day = HabitDay(now), run = Habit.simple("Courir", from: day)
        let timed = Habit.time("Lire", minutes: 20, days: Habit.everyDay, from: day)
        let empty = Routine(name: "Vide", minute: 420, days: Habit.everyDay, steps: [], created: day)
        let choices = BlocageUntilChoice.all(habits: [run, timed], routines: [empty])
        XCTAssertEqual(choices.map(\.title), ["Courir"])
        XCTAssertEqual(choices.first?.thingID, run.id.uuidString)
    }

    func testFreshRuleAndWhatIsWritten() {
        let id = UUID()
        var rule = BlocageUntilForm.fresh(lists: [id])
        XCTAssertEqual(rule.listIDs, [id])
        XCTAssertEqual(rule.weekdays, Set(1...7))
        XCTAssertEqual(rule.startMinute, BlockUntilDay.turn)
        XCTAssertNil(rule.limitMinute)
        XCTAssertEqual(rule.passes, BlockPasses(id: rule.id, count: 1, per: .week, keep: 1))
        rule.lock = .locked; rule.passwordProfileID = UUID()
        XCTAssertNil(BlocageUntilForm.written(rule).passes)
        XCTAssertNil(BlocageUntilForm.written(rule).passwordProfileID)
        XCTAssertNotNil(rule.passes, "the choice comes back when « Verrouillé » is left")
    }

    func testFirstLimitIsAfterTheStart() {
        for start in [240, 540, 1_079, 1_080, 1_380, 0, 120] {
            let limit = BlocageUntilForm.firstLimit(after: start)
            XCTAssertGreaterThan(BlockUntilDay.offset(limit), BlockUntilDay.offset(start), "\(start)")
            XCTAssertTrue((0..<1_440).contains(limit))
        }
        XCTAssertEqual(BlocageUntilForm.firstLimit(after: 240), 1_080)
    }

    func testTheSheetIsSavedByTheEngine() {
        let games = list("Jeux")
        let blocking = BlockingController(document: BlockingDocument(lists: [games]), clock: { self.now }, continuous: { self.now.timeIntervalSince1970 })
        blocking.untilFacts = { _ in .known(BlockUntilProgress(title: "Courir")) }
        var rule = BlocageUntilForm.fresh(lists: [games.id])
        XCTAssertEqual(blocking.untilRefusal(rule), "Choisis une chose à faire.")
        rule.things = [BlockUntilThing(kind: .habit, id: "run")]
        XCTAssertNil(blocking.untilRefusal(rule))
        XCTAssertNil(blocking.saveUntilRule(BlocageUntilForm.written(rule)))
        XCTAssertEqual(blocking.untilRules.map(\.id), [rule.id])
    }
}
#endif
