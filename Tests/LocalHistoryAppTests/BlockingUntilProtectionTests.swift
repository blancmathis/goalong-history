#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// T-portage E1: what protects a rule « tant que je n’ai pas fait… » outside its window, across a clock step, and in the week
/// editor. In memory, with a wall clock, a continuous time and a boot given by the test. 2026-12-28 is a Monday.
@MainActor final class BlockingUntilProtectionTests: XCTestCase {
    private var now = Date(), uptime = 1_000.0, boot = "a"
    private let calendar = Calendar.current
    private let games = BlockList(name: "Jeux", sites: [.init(pattern: "chess.com")])

    override func setUp() async throws { now = at(28, 14); uptime = 1_000; boot = "a" }

    private func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
    /// Real time: both clocks.
    private func pass(_ seconds: TimeInterval) { now += seconds; uptime += seconds }
    /// Closes from 4:00 to 18:00, every day.
    private func rule(_ lock: BlockLock, password: UUID? = nil) -> BlockUntilRule {
        BlockUntilRule(listIDs: [games.id], things: [BlockUntilThing(kind: .habit, id: "run")], limitMinute: 18 * 60, lock: lock, passwordProfileID: password)
    }
    private func controller(_ rules: [BlockUntilRule], lists: [BlockList]? = nil, passwords: [BlockPasswordProfile]? = nil,
                            passUses: [UUID: BlockPassUse]? = nil) -> BlockingController {
        var document = BlockingDocument(lists: lists ?? [games])
        document.untilRules = rules.isEmpty ? nil : rules.map(BlockUntilEntry.rule)
        document.passwordProfiles = passwords; document.passUses = passUses
        let value = BlockingController(document: document, clock: { self.now }, calendar: calendar, continuous: { self.uptime }, boot: { self.boot })
        value.untilFacts = { _ in .known(BlockUntilProgress(title: "Courir")) }
        value.refresh()
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func closes(_ value: BlockingController) -> Bool {
        value.refresh()
        return BlockingRules.untilCloses(games.id, in: value.activeBlocks, at: value.now)
    }

    // MARK: The switch of the module « Blocage »

    func testTheModuleStaysOnOutsideTheWindowOfALockedRule() {
        now = at(28, 20)
        let value = controller([rule(.locked)])
        XCTAssertFalse(closes(value)); XCTAssertNil(value.moduleOffRefusal, "nothing runs")
        XCTAssertEqual(value.moduleOffRuleStop, .locked); XCTAssertEqual(value.moduleOffRuleRefusal, RuleStopGrant.lockedText)
        var tuesday = rule(.locked); tuesday.weekdays = [2]
        now = at(28, 14)
        let other = controller([tuesday])
        XCTAssertFalse(closes(other)); XCTAssertEqual(other.moduleOffRuleRefusal, RuleStopGrant.lockedText)
        XCTAssertNil(controller([rule(.free)]).moduleOffRuleRefusal)
    }
    func testTheModuleAsksTheStopOutsideTheWindow() {
        now = at(28, 20)
        let grant = RuleStopGrant(uptime: { 1_000 }, verifyPassword: { _ in .ok }), value = controller([rule(.typing)])
        value.stopGrant = grant
        XCTAssertFalse(closes(value)); XCTAssertNotNil(value.moduleOffRuleRefusal)
        let text = grant.newChallenge()
        XCTAssertNil(grant.pass(.typing, proof: .typed(text, challenge: text)))
        XCTAssertNil(value.moduleOffRuleRefusal, "the stop passed")
    }

    // MARK: The password a rule names

    func testANamedPasswordStaysWhileARuleNamesIt() {
        now = at(28, 20)
        let profile = BlockPasswordProfile(name: "Ami", lock: BlockPasswordLock.make("friend-word", at: now))
        let value = controller([rule(.password, password: profile.id)], passwords: [profile])
        XCTAssertFalse(closes(value), "after its limit")
        XCTAssertEqual(value.moduleOffRuleStop, .password); XCTAssertEqual(value.moduleOffRuleKeys, [profile.id])
        guard case .refused = value.deletePasswordProfile(profile.id, password: "friend-word") else { return XCTFail("deleted") }
        guard case .refused = value.changePasswordProfile(profile.id, old: "friend-word", new: "other-word") else { return XCTFail("changed") }
        XCTAssertEqual(value.snapshot.passwordProfiles, [profile])
        // The right word, and no rule: it goes.
        let unused = controller([], passwords: [profile])
        XCTAssertEqual(unused.deletePasswordProfile(profile.id, password: "friend-word"), .ok); XCTAssertNil(unused.snapshot.passwordProfiles)
    }

    // MARK: The clock

    /// Four hours are left at 14:00. The Mac clock set forward or back changes nothing of it.
    func testAClockStepNeitherShortensNorLengthensALockedRule() {
        for step in [5 * 3_600.0, -3 * 3_600.0] {
            now = at(28, 14); uptime = 1_000
            let value = controller([rule(.locked)])
            XCTAssertTrue(closes(value))
            now += step; uptime += 1
            XCTAssertTrue(closes(value), "step \(step)")
            pass(3 * 3_600 + 58 * 60); XCTAssertTrue(closes(value), "step \(step): two minutes are left")
            pass(4 * 60); XCTAssertFalse(closes(value), "step \(step): the limit is over")
        }
    }
    /// The Mac restarts with its clock set back three hours: the four hours left stay due.
    func testARestartWithTheClockSetBackKeepsALockedRule() {
        let value = controller([rule(.locked)])
        XCTAssertTrue(closes(value))
        boot = "b"; uptime = 30; now = at(28, 11)
        XCTAssertTrue(closes(value))
        XCTAssertEqual(value.snapshot.untilHeld?.count, 1)
        pass(3 * 3_600 + 58 * 60); XCTAssertTrue(closes(value))
    }

    // MARK: The week editor

    func testTheWeekEditorKeepsThePassesOfTheRange() {
        let pool = BlockPasses(id: UUID(), count: 1, keep: 2)
        let old = BlockProgramRange(weekdays: [2], startMinute: 540, endMinute: 720, lock: .free, warnMinutes: 5, passes: pool)
        var list = games; list.program.ranges = [old]
        let spent = BlockPassUse(left: 0, period: "week:2026-12-28", periodEnd: calendar.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 4))!)
        let value = controller([], lists: [list], passUses: [pool.id: spent])
        let next = BlockingRangePopover.changed(old, to: BlockProgramRange(weekdays: [2, 3], startMinute: 600, endMinute: 780, lock: .typing))
        XCTAssertEqual(next.id, old.id); XCTAssertEqual(next.passes, pool); XCTAssertEqual(next.warnMinutes, 5)
        XCTAssertEqual(next.weekdays, [2, 3]); XCTAssertEqual(next.startMinute, 600); XCTAssertEqual(next.endMinute, 780); XCTAssertEqual(next.lock, .typing)
        list.program.ranges = [next]
        XCTAssertNil(value.save(list))
        XCTAssertEqual(value.list(list.id)?.program.ranges, [next]); XCTAssertEqual(value.snapshot.passUses?[pool.id], spent, "the counter goes on")
    }
}
#endif
