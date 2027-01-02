#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// T-deblocage D1b-3: what the page « Blocage » and the screen of a blocked app say of « tant que je n’ai pas fait… », and what
/// their buttons give. In memory, with a clock given by the test. 2026-12-28 is a Monday.
@MainActor final class BlockingUntilScreenTests: XCTestCase {
    private var now = Date(), done: Set<String> = [], writes = true
    private let calendar = Calendar.current
    private let games = BlockList(name: "Jeux", sites: [.init(pattern: "chess.com")])

    override func setUp() async throws { now = at(28, 14); done = []; writes = true }
    override func tearDown() async throws { UntilRuleRequest.shared.rule = nil; RoutineBlockLinks.gallery = nil }

    private func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
    private func rule(per: BlockUntilThing.Per = .day, amount: Int = 1, limit: Int? = nil, passes: Int? = 1) -> BlockUntilRule {
        var rule = BlockUntilRule(listIDs: [games.id], things: [BlockUntilThing(kind: .habit, id: "run", amount: amount, per: per)], limitMinute: limit)
        rule.passes = passes.map { BlockPasses(id: rule.id, count: $0, keep: $0) }
        return rule
    }
    private func controller(_ rules: [BlockUntilRule], unreadable: Int = 0) -> BlockingController {
        var document = BlockingDocument(lists: [games])
        document.untilRules = rules.map(BlockUntilEntry.rule) + Array(repeating: BlockUntilEntry.unreadable(.object([:])), count: unreadable)
        let value = BlockingController(document: document, clock: { self.now }, calendar: calendar, continuous: { self.now.timeIntervalSince1970 }, boot: { "test" })
        value.untilFacts = { $0.id == "run" ? .known(BlockUntilProgress(title: "Courir", doneDays: self.done)) : .missing }
        value.markUntil = { _, day, isDone in
            guard self.writes else { return false }
            if isDone { self.done.insert(day) } else { self.done.remove(day) }
            return true
        }
        value.refresh()
        return value
    }
    private func screen(_ value: BlockingController) -> BlockScreenOffer { BlockScreenOffer(listID: games.id, until: value.untilOffer(listID: games.id)) }

    // MARK: The buttons of the screen

    func testDoneOpensADayGoal() {
        let mine = rule(), value = controller([mine]), asked = screen(value)
        XCTAssertEqual(asked.until.map(BlockingUntilWords.line), "Courir d’abord")
        let answer = value.answer(.declare(mine.id), asked: asked, target: nil)
        XCTAssertEqual(done, ["2026-12-28"]); XCTAssertNil(answer.screen.until); XCTAssertEqual(answer.said, "C’est noté.")
        XCTAssertTrue(value.activeBlocks.isEmpty)
    }

    func testDoneOnAWeekGoalStaysClosedAndSaysWhy() {
        let mine = rule(per: .week, amount: 3), value = controller([mine]), asked = screen(value)
        XCTAssertEqual(asked.until.map(BlockingUntilWords.line), "Courir d’abord · 0 fois sur 3 cette semaine")
        for _ in 0..<2 {
            let answer = value.answer(.declare(mine.id), asked: asked, target: nil)
            XCTAssertEqual(answer.screen.until?.progress, "1 fois sur 3 cette semaine", "a second click the same day adds nothing")
            XCTAssertEqual(answer.said, "C’est noté. Une journée compte une seule fois.")
        }
        XCTAssertFalse(value.activeBlocks.isEmpty)
    }

    func testADayAlreadyTickedIsSaidInsteadOfTheButton() {
        let value = controller([rule(per: .week, amount: 3)])
        XCTAssertEqual(screen(value).until?.isMarked, false)
        done = ["2026-12-28"]; value.untilFactsChanged()
        XCTAssertEqual(screen(value).until?.isMarked, true); XCTAssertEqual(screen(value).until?.progress, "1 fois sur 3 cette semaine")
        XCTAssertEqual(screen(value).until.map { BlockingUntilWords.opens($0, now: now) }, "Ouvre quand le compte y est.")
        now = at(29, 1); value.refresh()
        XCTAssertEqual(screen(value).until?.isMarked, true, "at 1 h it is still the day before")
        now = at(29, 5); value.refresh()
        XCTAssertEqual(screen(value).until?.isMarked, false)
    }

    // MARK: What protects a rule at any time

    func testTheModuleSwitchAsksTheStopOfAProtectedRule() {
        var mine = rule(); mine.lock = .typing
        done = ["2026-12-28"]
        let value = controller([mine])
        XCTAssertTrue(value.activeBlocks.isEmpty); XCTAssertEqual(value.moduleOffRuleStop, .typing)
        XCTAssertNil(controller([rule()]).moduleOffRuleStop)
    }

    func testAClockStepMovesTheWindowOfALockedRule() {
        var mine = rule(limit: 18 * 60, passes: nil); mine.lock = .locked
        let value = controller([mine])
        let later = value.untilHolds(movedBy: 3_600, at: now)?[mine.id], sooner = value.untilHolds(movedBy: -3_600, at: now)?[mine.id]
        XCTAssertEqual(later, BlockUntilHold(day: "2026-12-28", start: at(28, 4), end: at(28, 19), dayEnd: at(29, 5)))
        XCTAssertEqual(sooner, BlockUntilHold(day: "2026-12-28", start: at(28, 3), end: at(28, 17), dayEnd: at(29, 3)))
        XCTAssertNil(controller([rule()]).untilHolds(movedBy: 3_600, at: now), "« Libre » is not held")
    }

    func testPassesKeptAddUpFromTheDayTheyAreWritten() {
        var mine = rule(); mine.passes?.keep = 2
        let value = controller([])
        XCTAssertNil(value.saveUntilRule(mine)); XCTAssertEqual(value.untilStates.first?.passesLeft, 1)
        now = at(36, 14); value.refresh()
        XCTAssertEqual(value.untilStates.first?.passesLeft, 2, "none was taken in the first week")
    }

    func testAFailedWriteIsSaidAndOpensNothing() {
        let mine = rule(), value = controller([mine]), asked = screen(value)
        writes = false
        let answer = value.answer(.declare(mine.id), asked: asked, target: nil)
        XCTAssertEqual(answer.said, "Ce n’est pas enregistré. Réessaie."); XCTAssertEqual(answer.screen.until?.ruleID, mine.id)
        XCTAssertFalse(value.activeBlocks.isEmpty)
    }

    func testAPassIsTakenOnce() {
        let mine = rule(), value = controller([mine]), asked = screen(value)
        XCTAssertEqual(BlockingUntilWords.pass(asked)?.button, "Passer aujourd’hui · il en reste 1")
        let answer = value.answer(.pass(mine.id), asked: asked, target: nil)
        XCTAssertNil(answer.said); XCTAssertNil(answer.screen.until); XCTAssertEqual(value.untilStates.first?.passesLeft, 0)
        XCTAssertEqual(value.answer(.pass(mine.id), asked: asked, target: nil).said, "Ce blocage est terminé.")
        XCTAssertEqual(value.untilStates.first?.passesLeft, 0)
        now = at(29, 14); value.refresh()
        let refusal = BlockingUntilWords.pass(screen(value))
        XCTAssertEqual(refusal?.left, 0); XCTAssertTrue(refusal?.refusal?.hasPrefix("Plus de passage. Le prochain : ") == true)
    }

    /// What a click gave is not shown over another state of the screen.
    func testAnAnswerLeavesWithItsScreen() {
        let asked = BlockScreenOffer(listID: games.id), other = BlockScreenOffer(listID: games.id, codeRelease: true)
        let answer = BlockScreenAnswer(asked: asked, screen: asked, said: "Non")
        XCTAssertEqual(BlockScreenAnswer.shown(answer, over: asked).said, "Non")
        XCTAssertNil(BlockScreenAnswer.shown(answer, over: other).said)
        XCTAssertEqual(BlockScreenAnswer.shown(answer, over: other).screen, other)
    }

    // MARK: Words

    func testWordsOfTheScreen() {
        let id = UUID(), monday = calendar.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 4))!
        var pass = BlockPassOffer(blockID: id, left: 1, next: monday, isDay: true)
        XCTAssertEqual(BlockingUntilWords.asks(pass), "Passer aujourd’hui ? Tes autres limites restent.")
        XCTAssertEqual(BlockingUntilWords.next(pass), "Prochain passage : lundi 4 janvier.")
        pass.left = 3; pass.isDay = false
        XCTAssertEqual(BlockingUntilWords.asks(pass), "Passer cette fois ? Tes autres limites restent.")
        XCTAssertEqual(BlockingUntilWords.next(pass), "Il t’en restera 2. Les suivants : lundi 4 janvier.")
        var offer = BlockUntilOffer(ruleID: id, line: "Courir d’abord", canDeclare: true)
        XCTAssertEqual(BlockingUntilWords.opens(offer, now: now), "Ouvre quand c’est fait.")
        offer.progress = "1 fois sur 3 cette semaine"
        XCTAssertEqual(BlockingUntilWords.opens(offer, now: now), "Ouvre quand le compte y est.")
        offer.routineID = UUID(); offer.progress = "étape 3 sur 7"; offer.hasBegun = true
        XCTAssertEqual(BlockingUntilWords.opens(offer, now: now), "Ouvre quand c’est fait.")
        XCTAssertEqual(BlockingUntilWords.routine(offer), "Continuer la routine")
        // The passes of the hours would open nothing under a rule « tant que ».
        XCTAssertNil(BlockingUntilWords.pass(BlockScreenOffer(until: offer, pass: pass)))
        XCTAssertEqual(BlockingUntilWords.pass(BlockScreenOffer(pass: pass)), pass)
        XCTAssertEqual(MenuBarPanelModel.untilDetail("Courir", limit: nil), "Courir d’abord")
    }

    // MARK: One action, and « Autres choix »

    private func things(_ steps: [BlockUntilStep]) -> BlockScreenOffer {
        BlockScreenOffer(listID: games.id, until: BlockUntilOffer(ruleID: UUID(), line: "D’abord, tout ça", canDeclare: false, steps: steps))
    }

    /// Nothing is lost: the main action and the others are the ways of the rule, « C’est fait » is beside its thing, never for a
    /// measure that only has to go on.
    func testEveryWayIsKept() throws {
        let id = UUID(), run = BlockUntilThing(kind: .habit, id: "run")
        let asked = things([BlockUntilStep(thing: run, title: "Courir", canDeclare: true),
                            BlockUntilStep(thing: .work(60), title: "1 h de travail", detail: "38 min sur 1 h", canDeclare: true, canResume: true),
                            BlockUntilStep(thing: .init(kind: .routine, id: id.uuidString), title: "Routine du matin", routineID: id, hasBegun: true)])
        let rule = try XCTUnwrap(asked.until).ruleID
        let ways: Set<BlockScreenMain> = [.act(.resume(rule)), .untilRoutine(id), .act(.check(rule))]
        // An app is hidden first: every way of the rule waits.
        XCTAssertEqual(BlockScreenMain.of(asked, app: true), .hide); XCTAssertNil(BlockScreenWay.main(asked, app: true))
        XCTAssertEqual(Set(BlockScreenWay.others(asked, app: true).map(\.main)), ways); XCTAssertEqual(BlockScreenWay.others(asked, app: true).count, ways.count)
        // On a site the routine leads, and is not said twice.
        let main = try XCTUnwrap(BlockScreenWay.main(asked, app: false))
        XCTAssertEqual(main.main, .untilRoutine(id)); XCTAssertEqual(main.title, "Continuer la routine")
        XCTAssertEqual(Set(BlockScreenWay.others(asked, app: false).map(\.main)), ways.subtracting([main.main]))
        XCTAssertEqual(asked.until?.steps.map(\.offersDone), [true, false, false])
        // What broke by itself cannot be measured again: it can still be said.
        XCTAssertTrue(BlockUntilStep(thing: .work(60), title: "1 h de travail", canDeclare: true).offersDone)
        XCTAssertFalse(BlockUntilStep(thing: run, title: "Courir", isDone: true, canDeclare: true).offersDone)
    }

    /// What Goalong can read comes before « C’est fait ».
    func testTheMainActionOfASite() throws {
        let run = BlockUntilStep(thing: .init(kind: .habit, id: "run"), title: "Courir", canDeclare: true)
        var hour = BlockUntilStep(thing: .work(60), title: "1 h de travail", detail: "38 min sur 1 h")
        XCTAssertEqual(BlockScreenWay.main(things([run, hour]), app: false)?.title, "Vérifier maintenant")
        hour.canResume = true; hour.canDeclare = true
        XCTAssertEqual(BlockScreenWay.main(things([run, hour, hour]), app: false)?.title, "Reprendre l’enregistrement")
        XCTAssertNil(BlockScreenWay.main(things([run]), app: false), "« C’est fait » is in the list; the page can be closed")
        let habit = screen(controller([rule()]))
        XCTAssertEqual(BlockScreenWay.main(habit, app: false)?.title, "C’est fait"); XCTAssertTrue(BlockScreenWay.others(habit, app: false).isEmpty)
        // Counted today, or no rule « tant que »: nothing to do but wait.
        var marked = habit; marked.until?.isMarked = true
        XCTAssertNil(BlockScreenMain.of(marked, app: false)); XCTAssertNil(BlockScreenMain.of(BlockScreenOffer(listID: games.id), app: false))
        XCTAssertTrue(BlockScreenWay.others(marked, app: true).isEmpty)
    }

    /// The routine that blocks by itself leads; what the rule asks for is still there.
    func testTheRoutineOfTheBlockLeads() {
        var asked = screen(controller([rule()]))
        let id = UUID()
        asked.routine = BlockRoutineOffer(id: id, title: "Routine du matin", steps: 7, limit: now)
        for app in [true, false] {
            XCTAssertEqual(BlockScreenMain.of(asked, app: app), .routine(id))
            XCTAssertEqual(BlockScreenWay.others(asked, app: app).map(\.title), ["C’est fait"])
        }
    }

    /// « C’est fait » is wanted: no key does it.
    func testDoneHasNoKey() {
        let id = UUID()
        XCTAssertFalse(BlockScreenMain.act(.declare(id)).takesReturn)
        XCTAssertFalse(BlockScreenMain.act(.declareThing(id, .work(60))).takesReturn)
        XCTAssertTrue(BlockScreenMain.hide.takesReturn); XCTAssertTrue(BlockScreenMain.untilRoutine(id).takesReturn)
    }

    // MARK: The page

    func testOneLineForEachState() {
        let mine = rule(per: .week, amount: 3, limit: 20 * 60), value = controller([mine], unreadable: 1)
        var row = BlocageUntilRow.rows(value, now: now)[0]
        XCTAssertEqual(row.sentence, "Bloquer Jeux tant que « Courir » n’est pas fait · tu peux passer 1 fois")
        XCTAssertEqual(row.note, "0 fois sur 3 cette semaine"); XCTAssertEqual(row.state, "jusqu’à 20:00"); XCTAssertTrue(row.running); XCTAssertNotNil(row.stop)
        XCTAssertEqual(value.unreadableUntilRules, 1); XCTAssertEqual(BlocageUntilRow.uses([games.id], value), 1)
        XCTAssertNil(value.takePass(blockID: mine.id))
        row = BlocageUntilRow.rows(value, now: now)[0]
        XCTAssertTrue(row.state.hasPrefix("Arrêtée jusqu’à demain")); XCTAssertFalse(row.running); XCTAssertNil(row.stop)
    }

    func testStatesInWords() {
        func words(_ moment: BlockingController.UntilState.Moment, _ rule: BlockUntilRule) -> (String, String?) {
            let value = BlockingController.UntilState(rule: rule, titles: ["Courir"], moment: moment)
            return (BlocageUntilRow.state(value, now: now), BlocageUntilRow.note(value))
        }
        var late = rule(); late.weekdays = [1, 2, 3, 4, 5]; late.startMinute = 9 * 60
        XCTAssertEqual(words(.running(end: at(29, 4)), late).0, "En cours"); XCTAssertEqual(words(.running(end: at(29, 4)), late).1, "lun.–ven. · dès 09:00")
        XCTAssertEqual(words(.done, rule()).0, "Fait aujourd’hui"); XCTAssertEqual(words(.done, rule(per: .week, amount: 2)).0, "Fait cette semaine")
        XCTAssertEqual(words(.notPlanned, rule()).0, "Pas prévu aujourd’hui"); XCTAssertEqual(words(.waiting(next: nil), rule()).0, "Inactif")
        XCTAssertEqual(words(.broken(.missing), late).0, "Ne bloque rien"); XCTAssertEqual(words(.broken(.missing), late).1, "La chose à faire n’existe plus.")
    }

    func testTheLinkOfAHabitAsksForItsRule() {
        var opened = 0
        RoutineBlockLinks.gallery = RoutineBlockLinks(lists: { [] }, openBlocage: { opened += 1 })
        let id = UUID()
        UntilRuleRequest.shared.ask(id)
        XCTAssertEqual(UntilRuleRequest.shared.rule, id); XCTAssertEqual(opened, 1)
    }
}
#endif