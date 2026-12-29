#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-deblocage D2: one to three things to do, « Tout » or « Une au choix », and what the Mac measures. In memory, with a clock
/// and figures given by the test. 2026-12-28 is a Monday.
@MainActor final class BlockingUntilThingsTests: XCTestCase {
    private var now = Date()
    private var facts: [BlockUntilThing.Kind: BlockUntilFact] = [:]
    private let paris: Calendar = {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()
    private let games = BlockList(name: "Jeux", sites: [.init(pattern: "chess.com")])
    private let monday = "2026-12-28"
    private let run = BlockUntilThing(kind: .habit, id: "run"), hour = BlockUntilThing.work(60), session = BlockUntilThing.sessions(1), training = BlockUntilThing.training()

    override func setUp() async throws { now = at(28, 14); facts = [:] }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        paris.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }
    private func rule(_ things: [BlockUntilThing], _ need: BlockUntilRule.Need = .all, limit: Int? = nil, lock: BlockLock = .free, passes: Bool = true) -> BlockUntilRule {
        var rule = BlockUntilRule(listIDs: [games.id], things: things, limitMinute: limit, lock: lock)
        rule.need = need
        if passes, lock != .locked { rule.passes = BlockPasses(id: rule.id) }
        return rule
    }
    private func controller(_ document: BlockingDocument) -> BlockingController {
        let value = BlockingController(document: document, clock: { self.now }, calendarProvider: { self.paris }, continuous: { self.now.timeIntervalSince1970 }, boot: { "test" })
        value.untilFacts = { self.facts[$0.kind] ?? .known(BlockUntilProgress(title: "Courir", source: $0.kind.isMeasured ? .measured : .declared)) }
        value.markUntil = { _, day, _ in self.facts[.habit] = .known(BlockUntilProgress(title: "Courir", doneDays: [day])); return true }
        value.refresh()
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func controller(_ rule: BlockUntilRule) -> BlockingController {
        var document = BlockingDocument(lists: [games]); document.untilRules = [.rule(rule)]
        return controller(document)
    }
    private func closes(_ value: BlockingController) -> Bool {
        value.refresh()
        return BlockingRules.untilCloses(games.id, in: value.activeBlocks, at: value.now)
    }
    private func measured(_ amount: Double, unseen: Double = 0, day: String? = nil, blind: BlockUntilBlind? = nil) -> BlockUntilFact {
        .known(BlockUntilProgress(title: "", source: .measured, measures: [day ?? monday: .init(value: amount, unseen: unseen)], blind: blind))
    }
    private func did(_ kind: BlockUntilThing.Kind) -> BlockUntilFact {
        kind == .habit ? .known(BlockUntilProgress(title: "Courir", doneDays: [monday])) : measured(kind == .work ? 60 : 1)
    }

    // MARK: Tout, une au choix

    /// Every mix of done and not done, with one, two and three things.
    func testAllAndAny() {
        let things = [run, hour, session]
        for count in 1...3 {
            for mask in 0..<(1 << count) {
                facts = [:]
                let used = Array(things.prefix(count)), done = used.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
                for thing in done { facts[thing.kind] = did(thing.kind) }
                XCTAssertEqual(closes(controller(rule(used))), done.count < count, "tout, \(count), \(mask)")
                if count > 1 { XCTAssertEqual(closes(controller(rule(used, .any))), done.isEmpty, "une, \(count), \(mask)") }
            }
        }
    }
    /// A thing that cannot be found is passed over. None left: the rule closes nothing, and says it.
    func testAMissingThingIsPassedOver() {
        facts = [.habit: .missing]
        for need in [BlockUntilRule.Need.all, .any] {
            facts[.work] = measured(10); XCTAssertTrue(closes(controller(rule([run, hour], need))))
            facts[.work] = measured(60); XCTAssertFalse(closes(controller(rule([run, hour], need))))
        }
        facts = [.habit: .missing, .routine: .missing]
        let value = controller(rule([run, .init(kind: .routine, id: "morning")]))
        XCTAssertFalse(closes(value))
        XCTAssertEqual(value.untilStates.first.map { BlocageUntilRow.state($0, now: now) }, "Ne bloque rien")
    }
    /// What cannot be verified is not done: closed, and « C’est fait » for it alone.
    func testAnUnverifiableThingIsDeclaredAlone() throws {
        facts = [.work: measured(38, blind: .paused)]
        let mine = rule([run, hour]), value = controller(mine)
        XCTAssertTrue(closes(value))
        let steps = try XCTUnwrap(value.untilOffer(listID: games.id)?.steps)
        XCTAssertEqual(steps.map(\.canDeclare), [true, true]); XCTAssertEqual(steps.map(\.canResume), [false, true])
        XCTAssertEqual(steps[1].reason, BlockUntilBlind.paused.text); XCTAssertEqual(steps[1].detail, "38 min sur 1 h")
        XCTAssertNil(value.declareUntil(mine.id, thing: hour)); XCTAssertTrue(closes(value), "the habit is left")
        XCTAssertEqual(value.snapshot.untilMarks?.map(\.declared), [true])
        XCTAssertEqual(value.untilOffer(listID: games.id)?.steps[1].detail?.hasPrefix("déclaré à "), true)
        XCTAssertNil(value.declareUntil(mine.id, thing: run)); XCTAssertFalse(closes(value))
    }
    /// Pausing the recording never opens a protected rule; a file that cannot be read still can be declared.
    func testAPauseIsNoWayOutOfAProtectedRule() throws {
        for (why, open) in [(BlockUntilBlind.paused, false), (.recordingOff, false), (.unreadable, true), (.undefined, true)] {
            facts = [.work: measured(38, blind: why)]
            let mine = rule([hour], limit: 20 * 60, lock: .locked), value = controller(mine)
            XCTAssertTrue(closes(value))
            let step = try XCTUnwrap(value.untilOffer(listID: games.id)?.steps.first)
            XCTAssertEqual(step.canDeclare, open); XCTAssertEqual(step.canResume, why == .paused); XCTAssertEqual(step.reason, why.text)
            if !open { XCTAssertNotNil(value.declareUntil(mine.id)) }
            XCTAssertEqual(value.declareUntil(mine.id, thing: hour) == nil, open)
            XCTAssertEqual(closes(value), !open)
        }
        facts = [.work: measured(38, blind: .paused)]
        let free = rule([hour], lock: .typing), value = controller(free)
        XCTAssertNil(value.declareUntil(free.id, thing: hour)); XCTAssertFalse(closes(value), "« Strict » keeps « C’est fait »")
    }
    /// An hour of pause, then the recording goes on: the hole it leaves opens no protected rule.
    func testTheHoleOfAPauseOpensNoProtectedRule() throws {
        facts = [.work: measured(0, unseen: 60)]
        let mine = rule([hour], limit: 20 * 60, lock: .locked), value = controller(mine)
        XCTAssertTrue(closes(value))
        let step = try XCTUnwrap(value.untilOffer(listID: games.id)?.steps.first)
        XCTAssertFalse(step.canDeclare); XCTAssertEqual(step.reason?.hasPrefix(BlockUntilBlind.unseen.text), true)
        XCTAssertNotNil(value.declareUntil(mine.id)); XCTAssertNotNil(value.declareUntil(mine.id, thing: hour))
        XCTAssertTrue(closes(value)); XCTAssertNil(value.snapshot.untilMarks)
        let free = rule([hour]), other = controller(free)
        XCTAssertNil(other.declareUntil(free.id, thing: hour)); XCTAssertFalse(closes(other), "« Libre » keeps « C’est fait »")
    }
    func testAVerifiableMeasureIsNeverDeclared() {
        facts = [.work: measured(59)]
        let mine = rule([hour]), value = controller(mine)
        XCTAssertNotNil(value.declareUntil(mine.id, thing: hour)); XCTAssertTrue(closes(value)); XCTAssertNil(value.snapshot.untilMarks)
        XCTAssertEqual(value.untilOffer(listID: games.id)?.steps.first?.canDeclare, false)
    }

    // MARK: The threshold and the day

    func testTheThresholdToTheSecond() {
        for (amount, isClosed) in [(59.0, true), (59.0 + 59 / 60, true), (60.0, false), (61.0, false)] {
            facts = [.work: measured(amount)]
            XCTAssertEqual(closes(controller(rule([hour]))), isClosed, "\(amount) min")
        }
    }
    func testTheDayTurnsAtFour() {
        now = at(29, 3, 59); facts = [.work: measured(60)]
        let value = controller(rule([hour]))
        XCTAssertFalse(closes(value))
        now = at(29, 4, 1); XCTAssertTrue(closes(value), "a new day, a new hour of work"); XCTAssertNil(value.snapshot.untilMarks)
        // One minute on each side of 4 h: each on its own day.
        let start = HabitDay(at(29, 12)).start(), turn = UntilMeasures.turn(of: HabitDay(at(29, 12)), calendar: .current)
        func work(_ from: Date, _ to: Date) -> GoalongLocalAnalytics.Segment {
            .init(start: from, end: to, kind: .work, application: "Éditeur", bundleIdentifier: "com.example.editor", host: nil)
        }
        let day = GoalongLocalAnalytics.Day(date: start, end: start.addingTimeInterval(86_400), state: .ready,
                                            segments: [work(turn.addingTimeInterval(-60), turn.addingTimeInterval(120))], eventCount: 1, classifierVersions: [])
        let slice = UntilMeasures.slice(day, turn: turn, until: turn.addingTimeInterval(60))
        XCTAssertEqual(slice.night.value, 1, accuracy: 0.001); XCTAssertEqual(slice.day.value, 1, accuracy: 0.001, "nothing after now")
        XCTAssertEqual(slice.places.apps, ["com.example.editor"])
        let today = HabitDay(at(29, 12)), days = UntilMeasures.work([today: slice], from: today + -1, to: today)
        XCTAssertEqual(days[(today + -1).key]?.value, 1); XCTAssertEqual(days[today.key]?.value, 1)
    }
    /// Reached, it stays done until the period ends, across a relaunch too.
    func testAGoalReachedStaysReached() {
        facts = [.work: measured(60)]
        let first = controller(rule([hour]))
        XCTAssertFalse(closes(first)); XCTAssertEqual(first.snapshot.untilMarks?.map(\.declared), [false])
        facts = [.work: measured(20)]
        XCTAssertFalse(closes(first), "the measure went down")
        XCTAssertFalse(closes(controller(first.snapshot)), "after a relaunch")
        facts = [.work: .pending]
        XCTAssertFalse(closes(controller(first.snapshot)), "before the first reading")
        now = at(29, 4); facts = [.work: measured(20)]
        XCTAssertTrue(closes(first))
    }
    /// Not read yet: closed, and after a minute it cannot be verified. It never opens alone.
    func testAMeasureNotReadNeverOpens() {
        facts = [.work: .pending]
        let value = controller(rule([hour]))
        XCTAssertTrue(closes(value)); XCTAssertEqual(value.untilOffer(listID: games.id)?.steps.first?.canDeclare, false)
        now += 61
        XCTAssertTrue(closes(value)); XCTAssertEqual(value.untilOffer(listID: games.id)?.steps.first?.reason, BlockUntilBlind.late.text)
    }
    /// The recording stops, then goes on: closed all along, declared only while it is stopped.
    func testTheRecordingStopsAndGoesOn() {
        let mine = rule([hour]), value = controller(mine)
        facts = [.work: measured(38, blind: .paused)]
        XCTAssertTrue(closes(value)); XCTAssertEqual(value.untilOffer(listID: games.id)?.steps.first?.canResume, true)
        facts = [.work: measured(38)]
        XCTAssertTrue(closes(value)); XCTAssertNotNil(value.declareUntil(mine.id, thing: hour))
        facts = [.work: measured(38, unseen: 22)]
        XCTAssertTrue(closes(value)); XCTAssertEqual(value.untilOffer(listID: games.id)?.steps.first?.reason, BlockUntilBlind.unseen.text)
        facts = [.work: measured(60)]
        XCTAssertFalse(closes(value))
    }
    func testAPassLiftsTheWholeRule() {
        let mine = rule([run, hour, training]), value = controller(mine)
        XCTAssertTrue(closes(value)); XCTAssertNil(value.takePass(blockID: mine.id)); XCTAssertFalse(closes(value))
        now = at(29, 3, 59); XCTAssertFalse(closes(value))
        now = at(29, 4, 1); XCTAssertTrue(closes(value))
    }

    // MARK: What is counted

    func testSessionsAndWorkouts() {
        let start = HabitDay(at(28, 12)).start().addingTimeInterval(9 * 3_600), end = start.addingTimeInterval(86_400), key = HabitDay(start).key
        func focus(_ minutes: Double, stopped: Bool = true) -> FocusSession {
            var value = FocusSession(intent: "Écrire", mode: FocusMode(kind: .free, minutes: nil), startedAt: start, events: [.init(kind: .start, at: start)])
            if stopped { value.events.append(.init(kind: .stop, at: start.addingTimeInterval(minutes * 60), reason: .member)) }
            return value
        }
        let read = UntilMeasures.sessions([focus(14), focus(15), focus(50), focus(50, stopped: false)], now: end, calendar: .current)
        XCTAssertEqual(read.counts[key]?.value, 2, "fifteen minutes at least, and finished")
        XCTAssertEqual(read.minutes[key]?.value ?? 0, 79, accuracy: 0.01)
        func workout(_ finished: Bool) -> TrainingRun {
            TrainingRun(workoutID: nil, workoutName: "Dos", startedAt: start, day: key, activeSeconds: 600, finished: finished, stepsDone: 1, stepsTotal: 2)
        }
        XCTAssertEqual(UntilMeasures.runs([workout(true), workout(false), workout(true)], calendar: .current)[key]?.value, 2)
    }

    // MARK: Protection, one test for each way

    /// At 20:00 the window is over: the rule can be changed, and anything easier asks its stop.
    private func refused(_ things: [BlockUntilThing], _ need: BlockUntilRule.Need = .all, file: StaticString = #filePath, line: UInt = #line,
                         _ change: (inout BlockUntilRule) -> Void) {
        now = at(28, 20)
        for lock in [BlockLock.typing, .locked] {
            let old = rule(things, need, limit: 18 * 60, lock: lock), value = controller(old)
            // Nobody types the stop here.
            value.stopGrant = RuleStopGrant(uptime: { 1_000 }, verifyPassword: { _ in .ok })
            XCTAssertFalse(closes(value), file: file, line: line)
            var next = old; change(&next)
            XCTAssertNotNil(value.saveUntilRule(next), "\(lock)", file: file, line: line)
            XCTAssertEqual(value.untilRule(old.id)?.things, old.things, file: file, line: line); XCTAssertEqual(value.untilRule(old.id)?.need, old.need, file: file, line: line)
            // A file edited by hand gives nothing either.
            var forged = value.snapshot; forged.untilRules = [.rule(next)]
            guard let floor = BlockingFloor.of(value.snapshot, now: now) else { XCTFail("no copy", file: file, line: line); continue }
            let back = BlockingFloor.restore(forged, floor: floor, now: now).document.untilRules?.first?.rule
            XCTAssertEqual(back?.things, old.things, file: file, line: line); XCTAssertEqual(back?.need, old.need, file: file, line: line)
        }
    }
    func testAThingAddedToAnyIsRefused() { refused([run, hour], .any) { $0.things.append(self.training) } }
    func testAThingRemovedIsRefused() { refused([run, hour]) { $0.things.removeLast() } }
    func testAThingReplacedIsRefused() { refused([run, hour]) { $0.things[1] = self.training } }
    func testAllToAnyIsRefused() { refused([run, hour]) { $0.need = .any } }
    func testALowerGoalIsRefused() { refused([run, hour]) { $0.things[1].amount = 30 } }
    func testAWeekInsteadOfADayIsRefused() { refused([run, hour]) { $0.things[1].per = .week } }
    func testAThingAddedToAllIsAccepted() {
        now = at(28, 20)
        var mine = rule([run], limit: 18 * 60, lock: .locked)
        let value = controller(mine)
        mine.things.append(hour)
        XCTAssertNil(value.saveUntilRule(mine)); XCTAssertEqual(value.untilRule(mine.id)?.things.count, 2)
    }
    func testNothingChangesWhileItCloses() {
        var mine = rule([run, hour])
        let value = controller(mine)
        XCTAssertTrue(closes(value)); mine.things.removeLast()
        XCTAssertEqual(value.saveUntilRule(mine), BlockingController.untilReadOnly)
    }
    func testTheHabitOfALockedRuleStays() {
        now = at(28, 20)
        XCTAssertNotNil(controller(rule([run, hour], limit: 18 * 60, lock: .locked)).untilHoldRefusal(.habit, id: "run"))
        XCTAssertNil(controller(rule([run, hour], limit: 18 * 60)).untilHoldRefusal(.habit, id: "run"))
    }
    func testAForgedMarkIsDropped() throws {
        let mine = rule([hour], limit: 18 * 60, lock: .locked), value = controller(mine)
        XCTAssertTrue(closes(value))
        let floor = try XCTUnwrap(BlockingFloor.of(value.snapshot, now: now)), civil = try XCTUnwrap(BlockUntilDay.civil(monday, calendar: paris))
        var forged = value.snapshot
        forged.untilMarks = [BlockUntilMark(hour, rule: mine.id, on: civil, at: now, declared: true, calendar: paris)]
        XCTAssertFalse(closes(controller(forged)), "the mark alone would open")
        let back = BlockingFloor.restore(forged, floor: floor, now: now)
        XCTAssertNil(back.document.untilMarks); XCTAssertEqual(back.restored, 1)
    }

    // MARK: Time classed again

    func testTimeIsNotClassedAgainToOpenAProtectedRule() {
        facts = [.work: measured(38)]
        XCTAssertNil(controller(rule([hour])).untilReclassifyRefusal(), "« Libre »")
        let value = controller(rule([hour], limit: 18 * 60, lock: .typing))
        XCTAssertNotNil(value.untilReclassifyRefusal())
        XCTAssertNil(controller(rule([run], limit: 18 * 60, lock: .typing)).untilReclassifyRefusal(), "it waits for no work")
        facts = [.work: measured(60)]; value.refresh()
        XCTAssertNil(value.untilReclassifyRefusal(), "done already")
        facts = [.work: measured(38)]; now = at(28, 20)
        XCTAssertNil(controller(rule([hour], limit: 18 * 60, lock: .typing)).untilReclassifyRefusal(), "its window is over")
    }

    func testTheRefusalStopsTheRuleOfASite() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("until-things-\(UUID().uuidString)").appendingPathComponent("work.json")
        let store = GoalongWorkStore(fileURL: file, definition: { GoalongWorkDefinition(goals: "Exemple") }, committedTasks: { [] })
        addTeardownBlock { @MainActor in UntilLinks.reclassifyRefusal = nil; try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        func say(_ verdict: GoalongWorkVerdict?) { store.setRule(scope: .site, target: "example.com", label: "example.com", verdict: verdict, day: monday) }
        UntilLinks.reclassifyRefusal = { "Pas maintenant." }
        say(.other); XCTAssertEqual(store.verdicts.rules.sites["example.com"]?.verdict, .other, "harder is always accepted")
        for verdict in [GoalongWorkVerdict.work, nil] {
            say(verdict); XCTAssertEqual(store.verdicts.rules.sites["example.com"]?.verdict, .other); XCTAssertEqual(store.lastError, "Pas maintenant.")
        }
        UntilLinks.reclassifyRefusal = nil
        say(.work); XCTAssertEqual(store.verdicts.rules.sites["example.com"]?.verdict, .work)
    }

    // MARK: What is written

    func testRefusals() {
        let value = controller(BlockingDocument(lists: [games]))
        XCTAssertNotNil(value.untilRefusal(rule([])))
        XCTAssertNotNil(value.untilRefusal(rule([run, hour, session, training]))); XCTAssertNotNil(value.untilRefusal(rule([hour, .work(30)])))
        XCTAssertNotNil(value.untilRefusal(rule([.work(2)]))); XCTAssertNotNil(value.untilRefusal(rule([.training(2)])))
        XCTAssertNil(value.untilRefusal(rule([run, hour, .training(3, per: .week)]))); XCTAssertNil(value.untilRefusal(rule([session, .focus(45)], .any)))
        facts = [.work: .pending]; XCTAssertNil(value.untilRefusal(rule([hour])), "read a few seconds later")
    }
    func testARuleThatClosesItsOwnWorkIsSaidAndSaved() {
        let value = controller(BlockingDocument(lists: [games]))
        value.untilWorkPlaces = { .init(apps: [], hosts: ["chess.com"]) }
        XCTAssertNotNil(value.untilClash(rule([hour]))); XCTAssertNil(value.untilClash(rule([run]))); XCTAssertNil(value.untilRefusal(rule([hour])))
    }
    func testTheFileKeepsThingsAndMarks() throws {
        facts = [.work: measured(60)]
        let value = controller(rule([hour, training], .any))
        XCTAssertFalse(closes(value))
        let read = try JSONDecoder().decode(BlockingDocument.self, from: JSONEncoder().encode(value.snapshot))
        XCTAssertEqual(read, value.snapshot); XCTAssertEqual(read.untilMarks?.count, 1); XCTAssertTrue(BlockingRules.validate(read))
    }
    func testOneUnreadableMarkKeepsTheOthers() throws {
        facts = [.work: measured(60)]
        let value = controller(rule([hour, training], .any))
        XCTAssertFalse(closes(value))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value.snapshot)) as? [String: Any])
        json["untilMarks"] = try [["kind": "work"] as Any] + XCTUnwrap(json["untilMarks"] as? [Any])
        let read = try JSONDecoder().decode(BlockingDocument.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(read.untilMarks, value.snapshot.untilMarks); XCTAssertEqual(read.untilMarks?.count, 1)
    }
    /// What a build before D2 sees: kinds it does not know. The rule closes nothing, says so, and is kept.
    func testAnUnknownKindClosesNothingAndIsKept() throws {
        let odd = BlockUntilThing(kind: .other("walk"), id: "steps", amount: 9_000), mine = rule([odd])
        let value = controller(mine)
        XCTAssertFalse(closes(value)); XCTAssertEqual(value.untilStates.first.map { BlocageUntilRow.state($0, now: now) }, "Ne bloque rien")
        let read = try JSONDecoder().decode(BlockUntilRule.self, from: JSONEncoder().encode(mine))
        XCTAssertEqual(read.things, [odd])
    }

    // MARK: The screen

    func testCheckAsksAgainWhileItReads() throws {
        facts = [.work: measured(38)]
        let mine = rule([hour]), value = controller(mine), asked = try XCTUnwrap(value.untilOffer(listID: games.id))
        XCTAssertTrue(asked.canCheck); XCTAssertEqual(asked.steps.first?.detail, "38 min sur 1 h")
        XCTAssertEqual(BlockingUntilWords.opens(controller(rule([hour, run], .any)).untilOffer(listID: games.id)!, now: now).hasPrefix("Ouvre dès que l’une"), true)
        XCTAssertEqual(BlockingUntilWords.opens(controller(rule([hour, run])).untilOffer(listID: games.id)!, now: now).hasPrefix("Ouvre quand tout"), true)
    }

    // MARK: Réglages

    func testTheDefaultStopIsForNewRulesAndNeverLocked() throws {
        XCTAssertEqual(BlockDefaultLock.read(nil), .free); XCTAssertEqual(BlockDefaultLock.read("odd"), .free)
        XCTAssertEqual(BlockDefaultLock.read(BlockLock.locked.rawValue), .free, "never « Verrouillé »")
        XCTAssertEqual(BlockDefaultLock.read(BlockLock.typing.rawValue), .typing); XCTAssertFalse(BlockDefaultLock.choices.contains(.locked))
        XCTAssertEqual(BlocageUntilForm.amounts(.work(50)), BlocageUntilForm.amounts(.work(50)).sorted()); XCTAssertTrue(BlocageUntilForm.amounts(.work(50)).contains(50))
    }
}
#endif
