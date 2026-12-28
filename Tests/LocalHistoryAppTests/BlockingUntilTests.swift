#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// T-deblocage D1b-1: « tant que je n’ai pas fait… » and the passes. Pure or in memory, with a clock given by the test.
/// 2026-12-28 is a Monday.
@MainActor final class BlockingUntilTests: XCTestCase {
    private let paris = BlockingUntilTests.zone("Europe/Paris"), tokyo = BlockingUntilTests.zone("Asia/Tokyo"), newYork = BlockingUntilTests.zone("America/New_York")
    private var now = Date(), calendar = BlockingUntilTests.zone("Europe/Paris")
    private var done: Set<String> = [], fact: BlockUntilFact?
    private let games = BlockList(name: "Jeux", sites: [.init(pattern: "chess.com")], quotaMinutesPerDay: 60)
    private let video = BlockList(name: "Vidéo", sites: [.init(pattern: "youtube.com")])
    private let course = BlockUntilThing(kind: .habit, id: "run")

    private nonisolated static func zone(_ name: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: name)!
        return calendar
    }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, year: Int = 2026, in calendar: Calendar? = nil) -> Date {
        (calendar ?? paris).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    private func rule(_ thing: BlockUntilThing? = nil, lists: [UUID]? = nil, limit: Int? = nil, lock: BlockLock = .free, passes: Int? = 1) -> BlockUntilRule {
        var rule = BlockUntilRule(listIDs: lists ?? [games.id], things: [thing ?? course], limitMinute: limit, lock: lock)
        rule.passes = passes.map { BlockPasses(id: rule.id, count: $0, keep: $0) }
        return rule
    }
    private func controller(_ rules: [BlockUntilRule], lists: [BlockList]? = nil) -> BlockingController {
        var document = BlockingDocument(lists: lists ?? [games, video])
        document.untilRules = rules.map(BlockUntilEntry.rule)
        let value = BlockingController(document: document, clock: { self.now }, calendarProvider: { self.calendar },
                                       continuous: { self.now.timeIntervalSince1970 }, boot: { "test" })
        value.untilFacts = { _ in self.fact ?? .known(BlockUntilProgress(title: "Courir", doneDays: self.done)) }
        value.markUntil = { _, day, isDone in
            if isDone { self.done.insert(day) } else { self.done.remove(day) }
            return true
        }
        value.refresh()
        return value
    }
    private func closes(_ value: BlockingController, _ list: BlockList? = nil) -> Bool {
        value.refresh()
        return BlockingRules.untilCloses((list ?? games).id, in: value.activeBlocks, at: value.now)
    }

    // 1. Not done, done, limit hour, day not chosen.
    func testClosedUntilDoneOrLimit() {
        now = at(28, 14)
        let value = controller([rule(limit: 20 * 60)])
        XCTAssertTrue(closes(value)); XCTAssertFalse(closes(value, video))
        done = ["2026-12-28"]; XCTAssertFalse(closes(value))
        done = []; XCTAssertTrue(closes(value))
        now = at(28, 20); XCTAssertFalse(closes(value))
        var tuesday = rule(); tuesday.weekdays = [2]
        now = at(28, 14); XCTAssertFalse(closes(controller([tuesday])))
        now = at(29, 14); XCTAssertTrue(closes(controller([tuesday])))
    }

    // 2. The day turns at 4 h, the week on Monday at 4 h.
    func testDayAndWeekTurnAtFour() {
        done = ["2026-12-28"]
        now = at(28, 23, 59)
        let value = controller([rule()])
        XCTAssertFalse(closes(value))
        now = at(29, 1); XCTAssertFalse(closes(value))
        now = at(29, 3, 59); XCTAssertFalse(closes(value))
        now = at(29, 4); XCTAssertTrue(closes(value))

        var three = course; three.per = .week; three.amount = 3
        done = ["2026-12-28", "2026-12-30"]
        now = at(31, 12)
        let week = controller([rule(three)])
        XCTAssertTrue(closes(week))
        XCTAssertEqual(week.untilOffer(listID: games.id)?.progress, "2 fois sur 3 cette semaine")
        done.insert("2026-12-31"); XCTAssertFalse(closes(week))
        now = at(4, 3, 59, month: 1, year: 2027); XCTAssertFalse(closes(week))
        now = at(4, 4, month: 1, year: 2027); XCTAssertTrue(closes(week))
    }

    // 3. « C’est fait » marks the day of the window; twice is once; undone closes again.
    func testDeclareMarksTheDayOfTheWindow() {
        now = at(29, 1)
        let mine = rule(), value = controller([mine])
        XCTAssertNil(value.declareUntil(mine.id)); XCTAssertNil(value.declareUntil(mine.id))
        XCTAssertEqual(done, ["2026-12-28"]); XCTAssertFalse(closes(value))
        XCTAssertNil(value.declareUntil(mine.id, done: false)); XCTAssertTrue(closes(value))
        fact = .known(BlockUntilProgress(title: "Courir", source: .measured))
        XCTAssertNotNil(value.declareUntil(mine.id))
    }

    // 4. A pass lifts one rule, once, until 4 h.
    func testPassLiftsOneRuleOnce() {
        now = at(28, 10)
        let mine = rule(), other = rule(lists: [video.id], passes: nil), value = controller([mine, other])
        XCTAssertNil(value.takePass(blockID: mine.id))
        XCTAssertNotNil(value.takePass(blockID: mine.id))
        XCTAssertEqual(value.snapshot.passUses?[mine.id]?.left, 0)
        XCTAssertFalse(closes(value)); XCTAssertTrue(closes(value, video))
        now = at(29, 3, 59); XCTAssertFalse(closes(value))
        now = at(29, 4); XCTAssertTrue(closes(value))
        XCTAssertNotNil(value.takePass(blockID: mine.id)); XCTAssertTrue(closes(value))
    }
    func testPassRefusedWhenItWouldOpenNothing() {
        now = at(28, 10)
        let mine = rule(), value = controller([mine, rule(passes: nil)])
        XCTAssertNotNil(value.takePass(blockID: mine.id))
        XCTAssertNil(value.snapshot.passUses)
        XCTAssertTrue(closes(value))
    }
    func testPassOfARuleWithFixedHours() {
        now = at(28, 10)
        var list = video
        let pool = UUID()
        list.program.ranges = [BlockProgramRange(weekdays: [1], startMinute: 540, endMinute: 720, lock: .typing, passes: BlockPasses(id: pool))]
        let value = controller([], lists: [list])
        XCTAssertEqual(value.activeBlocks.count, 1)
        XCTAssertNil(value.takePass(blockID: list.program.ranges[0].id))
        XCTAssertTrue(value.activeBlocks.isEmpty)
        XCTAssertEqual(value.snapshot.passUses?[pool]?.left, 0)
    }

    // 5. Periods, what is kept, zones, a date set back.
    func testPassPeriods() {
        let one = BlockPasses(id: UUID()), two = BlockPasses(id: UUID(), count: 1, keep: 2)
        func use(_ passes: BlockPasses, _ stored: BlockPassUse?, _ date: Date, _ calendar: Calendar? = nil) -> BlockPassUse {
            BlockPassEngine.current(stored, passes, now: date, calendar: calendar ?? paris)
        }
        var spent = use(one, nil, at(30, 12)); XCTAssertEqual(spent.left, 1)
        XCTAssertEqual(spent.periodEnd, at(4, 4, month: 1, year: 2027))
        spent.left = 0
        XCTAssertEqual(use(one, spent, at(4, 3, 59, month: 1, year: 2027)).left, 0)
        XCTAssertEqual(use(one, spent, at(4, 4, month: 1, year: 2027)).left, 1)
        XCTAssertEqual(use(one, spent, at(20, 12, month: 1, year: 2027)).left, 1)
        XCTAssertEqual(use(two, spent, at(20, 12, month: 1, year: 2027)).left, 2)
        XCTAssertEqual(use(one, spent, at(20, 12)).left, 0)
        // Monday 5 h in Tokyo is Sunday in Paris; Sunday 23 h in New York is Monday in Paris.
        XCTAssertEqual(use(one, spent, at(4, 5, month: 1, year: 2027, in: tokyo), tokyo).left, 0)
        XCTAssertEqual(use(one, spent, at(3, 23, month: 1, year: 2027, in: newYork), newYork).left, 0)
        XCTAssertEqual(use(one, spent, at(4, 4, month: 1, year: 2027, in: newYork), newYork).left, 1)

        let month = BlockPasses(id: UUID(), per: .month), ten = BlockPasses(id: UUID(), per: .days(10))
        XCTAssertEqual(use(month, nil, at(1, 3)).periodEnd, at(1, 4))
        XCTAssertEqual(use(month, nil, at(1, 4)).periodEnd, at(1, 4, month: 1, year: 2027))
        XCTAssertEqual(use(ten, nil, at(10, 12)).periodEnd, at(20, 4))
    }

    // 6. Every way to make it easier; read-only while it closes.
    func testWeakening() {
        var old = rule(lists: [games.id, video.id], limit: 1_200, lock: .password, passes: 2); old.things[0].per = .week; old.things[0].amount = 3
        func weak(_ change: (inout BlockUntilRule) -> Void) -> Bool { var next = old; change(&next); return BlockUntilRule.weakening(old, next) != nil }
        XCTAssertFalse(weak { _ in })
        XCTAssertTrue(weak { $0.lock = .typing }); XCTAssertFalse(weak { $0.lock = .locked })
        XCTAssertTrue(weak { $0.listIDs = [self.games.id] }); XCTAssertTrue(weak { $0.weekdays = [1] })
        XCTAssertTrue(weak { $0.startMinute = 300 }); XCTAssertTrue(weak { $0.limitMinute = 1_100 }); XCTAssertFalse(weak { $0.limitMinute = nil })
        XCTAssertTrue(weak { $0.things[0].amount = 2 }); XCTAssertTrue(weak { $0.things[0].id = "read" }); XCTAssertFalse(weak { $0.things[0].amount = 4 })
        XCTAssertTrue(weak { $0.passes?.count = 3; $0.passes?.keep = 3 }); XCTAssertTrue(weak { $0.passes?.keep = 3 })
        XCTAssertTrue(weak { $0.passes?.per = .days(3) }); XCTAssertFalse(weak { $0.passes?.per = .month }); XCTAssertFalse(weak { $0.passes = nil })
        old.passes = nil; XCTAssertTrue(weak { $0.passes = BlockPasses(id: $0.id) })
    }
    func testReadOnlyWhileItCloses() {
        now = at(28, 10)
        var mine = rule()
        let value = controller([mine])
        mine.weekdays = [1]
        XCTAssertEqual(value.saveUntilRule(mine), BlockingController.untilReadOnly)
        XCTAssertEqual(value.deleteUntilRule(mine.id), BlockingController.untilReadOnly)
        done = ["2026-12-28"]; value.refresh()
        XCTAssertNil(value.saveUntilRule(mine)); XCTAssertNil(value.deleteUntilRule(mine.id))
        XCTAssertTrue(value.untilRules.isEmpty)
    }

    // 7. Nothing found, nothing read, an unreadable rule, a later build's keys.
    func testBrokenThingClosesNothing() {
        now = at(28, 10)
        for why in [BlockUntilFact.missing, .unreadable, .off] { fact = why; XCTAssertFalse(closes(controller([rule()]))) }
        fact = .pending
        let value = controller([rule()])
        XCTAssertTrue(closes(value))
        now += 11; XCTAssertFalse(closes(value))
    }
    func testFileKeepsWhatItCannotRead() throws {
        var known = rule(); known.unknown = ["later": .string("x")]
        var document = BlockingDocument(lists: [games])
        document.untilRules = [.rule(known), .unreadable(.object(["id": .int(3)]))]
        document.passUses = [known.id: BlockPassUse(left: 0, period: "week:2026-12-28", periodEnd: at(4, 4, month: 1, year: 2027))]
        let read = try JSONDecoder().decode(BlockingDocument.self, from: JSONEncoder().encode(document))
        XCTAssertEqual(read, document); XCTAssertTrue(BlockingRules.validate(read))
        let old = try JSONDecoder().decode(BlockingDocument.self, from: JSONEncoder().encode(BlockingDocument(lists: [games])))
        XCTAssertNil(old.untilRules)
        let odd = try JSONDecoder().decode(BlockPasses.self, from: Data(#"{"id":"\#(UUID().uuidString)","count":1,"per":"year"}"#.utf8))
        XCTAssertFalse(odd.isValid); XCTAssertNotNil(odd.raw)
    }

    // 8. Created in its window: the next one. Several lists. A zone changed during a protected window.
    func testCreatedInItsWindowWaits() {
        now = at(28, 14)
        let value = controller([]), mine = rule(lists: [games.id, video.id])
        XCTAssertEqual(value.untilEffect(of: mine), at(29, 4))
        XCTAssertNil(value.saveUntilRule(mine)); XCTAssertFalse(closes(value))
        now = at(29, 4); XCTAssertTrue(closes(value)); XCTAssertTrue(closes(value, video))
    }
    func testZoneChangeKeepsAProtectedWindow() {
        now = at(28, 10)
        let mine = rule(limit: 20 * 60, lock: .typing), value = controller([mine])
        XCTAssertTrue(closes(value))
        calendar = tokyo // 18 h there: its own window would end two hours from now.
        XCTAssertTrue(closes(value))
        now = at(28, 19); XCTAssertTrue(closes(value))
    }
}
#endif
