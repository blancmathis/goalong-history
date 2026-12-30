#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The file of the goals and what writes it. Everything in a throwaway folder.
@MainActor final class GoalsCenterTests: XCTestCase {
    private var root: URL!
    private var now = HabitDay(key: "2026-10-23")!.start().addingTimeInterval(9 * 3_600)
    private var today: HabitDay { HabitDay(now) }

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("goals-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The store follows no symbolic link: `/var` is one.
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private var directory: URL { root.appendingPathComponent("Goals") }
    private var store: PageFileStore<GoalBook> { .init(directory: directory, name: "goals") }
    private func center(_ habits: HabitsCenter? = nil) -> GoalsCenter { GoalsCenter(store: store, habits: habits, clock: { self.now }) }
    private func add(_ center: GoalsCenter, _ text: String, side: GoalSide = .time, under: UUID? = nil) throws -> UUID {
        try XCTUnwrap(center.add(text, GoalPhrase.read(text, today: today), side: side, under: under))
    }

    func testNothingIsWrittenBeforeTheFirstGoal() {
        XCTAssertTrue(center().book.goals.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testAGoalIsAddedWithItsSentenceThenItsValue() throws {
        let center = center(), id = try add(center, "lire 12 livres d’ici décembre")
        XCTAssertEqual(center.asking, id, "its line asks where the person stands"); XCTAssertNil(center.add("   "))
        center.set(id, value: 2); now = (today + 1).start(); center.refresh(); center.set(id, value: 3); center.set(id, value: 4)
        let read = self.center(), goal = try XCTUnwrap(read.book.goal(id))
        XCTAssertEqual(goal.title, "Lire 12 livres d’ici décembre"); XCTAssertEqual(goal.due?.key, "2026-12-31"); XCTAssertEqual(goal.measure?.target, 12)
        XCTAssertEqual(read.book.values(id).map(\.value), [2, 4]); XCTAssertEqual(read.rules.way(goal)?.percent, 33)
        let plain = try add(center, "Garder la santé"); XCTAssertNotEqual(center.asking, plain, "nothing to count, nothing to ask")
    }

    func testEachActionSaysItAndIsTakenBack() throws {
        let center = center(), top = try add(center, "Atteindre 1 M€"), child = try add(center, "Articles", under: top), other = try add(center, "Santé", side: .health)
        func undone(_ text: String, line: UInt = #line) {
            XCTAssertEqual(center.undo?.text, text, line: line)
            center.undo?.restore(); center.undo = nil
        }
        let before = center.book.goals
        center.finish(child); XCTAssertEqual(center.book.goal(child)?.status, .finished); XCTAssertEqual(center.book.goal(child)?.closed, today)
        undone("« Articles » : c’est fait. Bravo.")
        center.pause(child); undone("« Articles » est en pause.")
        center.pause(top); XCTAssertEqual(center.rules.tops.map(\.title), ["Santé"]); XCTAssertEqual(center.rules.drawer(.paused).map(\.title), ["Atteindre 1 M€"], "said once, by the parent")
        undone("« Atteindre 1 M€ » est en pause, avec son sous-objectif.")
        center.drop(child); undone("« Articles » : supprimé.")
        center.move(child, under: nil); undone("« Articles » est maintenant un grand objectif.")
        center.move(child, under: other); XCTAssertEqual(center.rules.side(try XCTUnwrap(center.book.goal(child))), .health)
        undone("« Articles » sert maintenant « Santé ».")
        center.count(top, as: .health); undone("« Atteindre 1 M€ » compte maintenant pour la santé.")
        center.count(other, as: .time); undone("« Santé » compte maintenant comme temps d’objectif.")
        XCTAssertEqual(center.book.goals, before); XCTAssertEqual(self.center().book.goals, before)
        center.count(top, as: .time); XCTAssertNil(center.undo, "already there: nothing happened, nothing is said")
    }

    func testTheGoalsUnderAnEndedOneStandByThemselves() throws {
        let center = center(), top = try add(center, "Énergie", side: .health), child = try add(center, "Courir", under: top)
        center.drop(top)
        XCTAssertEqual(center.rules.tops.map(\.title), ["Courir"]); XCTAssertEqual(center.rules.side(try XCTUnwrap(center.book.goal(child))), .health, "it keeps its side")
    }

    func testAPauseTakesEverythingUnderItAndGivesItBack() throws {
        let center = center(), top = try add(center, "A"), child = try add(center, "B", under: top), deep = try add(center, "C", under: child)
        center.pause(top); XCTAssertEqual(center.undo?.text, "« A » est en pause, avec ses 2 sous-objectifs."); XCTAssertTrue(center.rules.tops.isEmpty)
        center.resume(top); XCTAssertEqual(center.rules.children(child).map(\.id), [deep])
    }

    func testTheHabitsKnowTheGoalsAndTheirSide() throws {
        let habits = HabitsCenter(store: .init(directory: root.appendingPathComponent("Habits"), name: "habits"), clock: { self.now })
        let center = center(habits), time = try add(center, "Lancer la v2"), health = try add(center, "Garder la santé", side: .health), child = try add(center, "Courir", under: health)
        XCTAssertEqual(habits.goalChoices.map(\.name), ["Lancer la v2", "Garder la santé", "Courir"]); XCTAssertEqual(habits.healthGoals, [health, child])
        var habit = Habit.simple("Étirements", anchor: "", from: today)
        habit.goalIDs = [child]; habits.save(habit); XCTAssertTrue(habits.isHealth(habit))
        habit.goalIDs = [child, time]; habits.save(habit); XCTAssertFalse(habits.isHealth(habit), "blue only when all its goals are")
        center.drop(time); XCTAssertEqual(habits.goalChoices.map(\.name), ["Garder la santé", "Courir"])
    }

    func testTheStepsOfAGoal() throws {
        let center = center(), id = try add(center, "Articles")
        center.addAction("  Écrire le plan ", to: id); center.addAction(" ", to: id); center.addAction("Relire", to: id)
        XCTAssertEqual(center.rules.openActions(id), 2)
        let first = center.book.actions[0]; XCTAssertEqual(first.title, "Écrire le plan")
        center.toggleAction(first.id); XCTAssertEqual(center.rules.openActions(id), 1); XCTAssertEqual(self.center().book.actions[0].done, today)
        center.deleteAction(first.id); XCTAssertEqual(center.book.actions.map(\.title), ["Relire"])
        center.undo?.restore(); XCTAssertEqual(center.book.actions.map(\.title), ["Écrire le plan", "Relire"])
    }

    func testOttoIsQuietUntilTomorrow() throws {
        let center = center(), id = try add(center, "Lire 10 livres dans 3 mois")
        center.set(id, value: 0); now = (today + 40).start().addingTimeInterval(3_600); center.refresh()
        XCTAssertEqual(center.rules.first?.id, id)
        center.quiet(); XCTAssertNil(center.rules.first); XCTAssertNil(self.center().rules.first)
        now = (today + 1).start(); center.refresh(); XCTAssertEqual(center.rules.first?.id, id)
    }

    func testADamagedFileIsSetAsideAndNeverErased() throws {
        let center = center(); _ = try add(center, "A"); _ = try add(center, "B")
        let file = directory.appendingPathComponent("goals.json"), damaged = Data("{\"version\":1,\"goals\":[{".utf8)
        try damaged.write(to: file)
        let read = self.center()
        XCTAssertEqual(read.book.goals.map(\.title), ["A"], "the copy before the last write"); XCTAssertNotNil(read.notice); XCTAssertFalse(read.isReadOnly)
        let aside = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains("damaged") }
        XCTAssertEqual(try aside.map { try Data(contentsOf: directory.appendingPathComponent($0)) }, [damaged])
    }

    func testALaterVersionIsLeftAlone() throws {
        let center = center(); _ = try add(center, "A")
        let file = directory.appendingPathComponent("goals.json"), later = Data("{\"version\":2,\"plans\":[]}".utf8)
        try later.write(to: file)
        let read = self.center()
        XCTAssertTrue(read.isReadOnly); XCTAssertNil(read.add("B")); XCTAssertEqual(try Data(contentsOf: file), later)
        XCTAssertEqual(read.notice, "Tes objectifs ont été écrits par une version plus récente de Goalong. Mets Goalong à jour pour les voir.")
    }

    // MARK: The app

    func testThePageExistsOnlyInTheNewInterface() {
        XCTAssertEqual(DashboardSection.goals.simpleTitle, "Objectifs"); XCTAssertEqual(DashboardSection.goals.sidebarParent, .goals)
        XCTAssertTrue(DashboardSection.goals.keepsPage); XCTAssertFalse(DashboardSection.goals.isSecondary)
        XCTAssertFalse(DashboardSection.sidebarSections(modules: Set(GoalongModule.allCases)).contains(.goals))
        XCTAssertEqual(GoalongNewInterface.resumed(.goals, on: false), .overview); XCTAssertEqual(GoalongNewInterface.resumed(.goals, on: true), .goals)
    }

    func testTheOtherPagesOpenAGoal() throws {
        let center = center(), id = try add(center, "Articles")
        GoalsCenter.gallery = center; defer { GoalsCenter.gallery = nil }
        var opened: [DashboardSection] = []
        CalendarLinks.pages { opened.append($0) }.openGoal?(id); XCTAssertEqual(center.opened, id)
        PracticesLinks.pages { opened.append($0) }.openGoals?(); XCTAssertNil(center.opened, "the list")
        SourcesLinks.pages { opened.append($0) }.openGoal?(id); XCTAssertEqual(center.opened, id)
        XCTAssertEqual(opened, [.goals, .goals, .goals])
    }

    func testTheCardOfAccueilFollowsItsPeriod() throws {
        let center = center(), top = try add(center, "Atteindre 1 M€"), id = try add(center, "Lire 100 pages", under: top)
        center.set(id, value: 0); now = (today + 3).start(); center.refresh(); center.set(id, value: 5)
        now = (today + 1).start(); center.refresh(); center.set(id, value: 6)
        let goal = try XCTUnwrap(center.book.goal(id))
        XCTAssertEqual(HomeGoalsCard.parts(goal, center.rules, .today).gain, "+1 pt aujourd’hui")
        XCTAssertNil(HomeGoalsCard.parts(goal, center.rules, .week).gain, "nothing typed before these days")
        now = (today + 3).start(); center.refresh()
        XCTAssertEqual(HomeGoalsCard.parts(goal, center.rules, .week).gain, "+6 pts en 7 jours")
        XCTAssertEqual(HomeGoalsCard.parts(goal, center.rules, .week).parent, "Pour « Atteindre 1 M€ »")
    }

    /// D45: the field of « Où en es-tu ? » recalls the last value instead of « 0 ».
    func testTheFieldRecallsTheLastValue() {
        XCTAssertEqual(GoalAsk.placeholder(nil, unit: "livres"), "0"); XCTAssertEqual(GoalAsk.placeholder(nil, unit: "min"), "0 h 30")
        XCTAssertEqual(GoalAsk.placeholder(4, unit: "livres"), "4"); XCTAssertEqual(GoalAsk.placeholder(2.5, unit: ""), "2,5")
        XCTAssertEqual(GoalAsk.placeholder(90, unit: "min"), GoalEditSheet.typed(90, "min"))
    }

    /// D44: « Pas encore de date » opens the sheet on a date; the other ways leave it as it is.
    func testTheSheetOpensOnWhatWasClicked() throws {
        let center = center()
        // The book is read after the goal is in it.
        let first = try add(center, "Garder la santé"), second = try add(center, "lire 12 livres d’ici décembre")
        let plain = try XCTUnwrap(center.book.goal(first)), dated = try XCTUnwrap(center.book.goal(second))
        XCTAssertNil(plain.due); XCTAssertNotNil(dated.due)
        XCTAssertTrue(GoalEditSheet.startsWithDate(plain, .date)); XCTAssertFalse(GoalEditSheet.startsWithDate(plain, .measure)); XCTAssertFalse(GoalEditSheet.startsWithDate(plain, .nothing))
        XCTAssertTrue(GoalEditSheet.startsWithDate(dated, .nothing))
        XCTAssertEqual(GoalSheet.edit(plain.id, .measure).id, GoalSheet.edit(plain.id).id, "one sheet, whatever takes the keyboard")
    }
}
#endif
