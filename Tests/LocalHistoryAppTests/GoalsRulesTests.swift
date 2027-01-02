#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// Each rule of the goals, with the cases checked by hand in the spec.
final class GoalsRulesTests: XCTestCase {
    private let today = HabitDay(key: "2026-07-18")!
    private func day(_ key: String) -> HabitDay { HabitDay(key: key)! }

    private func goal(_ title: String, target: Double? = nil, unit: String = "", due: HabitDay? = nil, side: GoalSide = .time, under: Goal? = nil,
                      kind: Goal.Kind = .finish, status: Goal.Status = .active) -> Goal {
        Goal(id: UUID(), title: title, side: side, parentID: under?.id, status: status, kind: kind, due: due, created: today - 100,
             measure: target == nil && unit.isEmpty ? nil : Goal.Measure(unit: unit, target: target))
    }
    private func rules(_ goals: [Goal], _ values: [(Goal, [(Int, Double)])] = [], quiet: HabitDay? = nil) -> GoalRules {
        var book = GoalBook(); book.goals = goals; book.quiet = quiet
        for (goal, points) in values { for (ago, value) in points { book.set(goal.id, value, on: today - ago) } }
        XCTAssertTrue(book.isValid)
        return GoalRules(book: book, today: today)
    }

    // MARK: Percent

    func testThePercentOfTheWay() {
        // Checked by hand: 412 of 1 000 is 41 %, 2 of 6 is 33 %.
        XCTAssertEqual(GoalRules.percent(412, start: GoalRules.start(first: 265, target: 1_000), target: 1_000), 41)
        XCTAssertEqual(GoalRules.percent(2, start: 0, target: 6), 33)
        XCTAssertEqual(GoalRules.start(first: 265, target: 1_000), 0, "under half of the target: the way starts at zero")
        XCTAssertEqual(GoalRules.start(first: 1_300, target: 2_000), 1_300, "a rating never starts at zero")
        XCTAssertEqual(GoalRules.percent(1_420, start: 1_300, target: 2_000), 17)
        XCTAssertEqual(GoalRules.percent(5, start: 5, target: 5), 0)
        XCTAssertEqual(GoalRules.percent(7, start: 0, target: 6), 100); XCTAssertEqual(GoalRules.percent(1_200, start: 1_300, target: 2_000), 0)
        // Less is better: 5:18 to 4:58, from 5:40.
        XCTAssertEqual(GoalRules.percent(318, start: GoalRules.start(first: 340, target: 298), target: 298), 52)
    }

    func testThePlanIsAStraightLineAndTheGapIsInDays() throws {
        // Ten things in 100 days from the first value; day 50: five are planned.
        let goal = goal("Livres", target: 10, unit: "livres", due: today + 50)
        var way = try XCTUnwrap(rules([goal], [(goal, [(50, 0), (1, 2)])]).way(goal))
        XCTAssertEqual(way.plan, 5); XCTAssertEqual(way.planPercent, 50); XCTAssertEqual(way.percent, 20)
        XCTAssertEqual(way.gap, -30, "two were planned for day 20")
        XCTAssertEqual(rules([goal], [(goal, [(50, 0), (1, 2)])]).state(goal), .late(30))
        XCTAssertEqual(rules([goal], [(goal, [(50, 0), (1, 6)])]).state(goal), .ahead(10))
        XCTAssertEqual(rules([goal], [(goal, [(50, 0), (1, 5)])]).state(goal), .onTime)
        way = try XCTUnwrap(rules([goal], [(goal, [(50, 0), (0, 10)])]).way(goal))
        XCTAssertTrue(way.reached); XCTAssertEqual(rules([goal], [(goal, [(50, 0), (0, 10)])]).state(goal), .reached)
    }

    func testAGoalJustStartedIsNeverLate() {
        let goal = goal("Livres", target: 12, unit: "livres", due: today + 100)
        XCTAssertEqual(rules([goal]).state(goal), .none); XCTAssertNil(rules([goal]).way(goal))
        XCTAssertEqual(rules([goal], [(goal, [(0, 0)])]).state(goal), .onTime)
        let undated = self.goal("Livres", target: 12, unit: "livres")
        XCTAssertEqual(rules([undated], [(undated, [(30, 0), (0, 3)])]).state(undated), .none)
        XCTAssertEqual(rules([undated], [(undated, [(30, 0), (0, 3)])]).way(undated)?.percent, 25)
    }

    func testAGoalWithNoFigureIsLateOnlyPastItsDate() {
        let late = goal("Envoyer le dossier", due: today - 3), open = goal("Envoyer le dossier", due: today + 3)
        XCTAssertEqual(rules([late]).state(late), .late(3)); XCTAssertEqual(rules([open]).state(open), .none)
    }

    // MARK: Words

    func testTheWordsOfTime() {
        XCTAssertEqual(GoalText.span(1), "1 jour"); XCTAssertEqual(GoalText.span(13), "13 jours")
        XCTAssertEqual(GoalText.span(14), "2 semaines"); XCTAssertEqual(GoalText.span(62), "9 semaines"); XCTAssertEqual(GoalText.span(63), "2 mois")
        XCTAssertEqual(GoalText.span(335), "11 mois")
        XCTAssertEqual(GoalText.state(.late(15)), "2 semaines de retard"); XCTAssertEqual(GoalText.state(.ahead(12)), "12 jours d’avance")
        XCTAssertEqual(GoalText.rest(goal("A"), today: today), "Pas encore de date")
        XCTAssertEqual(GoalText.rest(goal("A", due: today + 45), today: today), "Encore 6 semaines")
        XCTAssertEqual(GoalText.rest(goal("A", due: today - 1), today: today), "1 jour de retard")
        XCTAssertNil(GoalText.rest(goal("A", kind: .ongoing), today: today))
        XCTAssertEqual(GoalText.day(day("2026-10-08"), today: today), "8 octobre"); XCTAssertEqual(GoalText.day(day("2027-06-01"), today: today), "1er juin 2027")
    }

    func testTheWordsOfFigures() {
        func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ") }
        XCTAssertEqual(plain(GoalText.value(412_000, "€")), "412 k€"); XCTAssertEqual(plain(GoalText.value(1_000_000, "€")), "1 M€")
        XCTAssertEqual(plain(GoalText.value(1_250_000, "€")), "1,25 M€"); XCTAssertEqual(plain(GoalText.value(9_500, "€")), "9 500 €")
        XCTAssertEqual(plain(GoalText.value(62, "%")), "62 %"); XCTAssertEqual(plain(GoalText.value(105, "min")), "1 h 45")
        XCTAssertEqual(plain(GoalText.value(3.8, "")), "3,8"); XCTAssertEqual(plain(GoalText.value(-0.5, "")), "-0,5")
        XCTAssertEqual(plain(GoalText.value(2_000, "Elo")), "2 000"); XCTAssertEqual(plain(GoalText.quantity(12, "livres")), "12 livres")
        XCTAssertEqual(plain(GoalText.value(0.05, "")), "0,05")
    }

    // MARK: Order

    func testTheGoalThatAsksMostComesFirst() {
        let top = goal("CA", side: .health)
        let small = goal("A", target: 10, due: today + 50, under: top), big = goal("B", target: 10, due: today + 50, under: top), fine = goal("C", under: top)
        let deep = goal("D", target: 10, due: today + 10, under: fine)
        let rules = rules([top, small, big, fine, deep], [(small, [(50, 0), (1, 4)]), (big, [(50, 0), (1, 1)]), (deep, [(90, 0), (1, 1)])])
        XCTAssertEqual(rules.children(top.id).map(\.title), ["C", "B", "A"], "C carries the latest goal of all")
        XCTAssertEqual(rules.tops.map(\.title), ["CA"]); XCTAssertEqual(rules.side(deep), .health, "the goal at the top says it for all")
        XCTAssertEqual(rules.acting.map(\.title), ["D", "B", "A"], "the goals where one acts")
        XCTAssertEqual(rules.places(for: fine.id).map(\.title), ["CA", "A", "B"], "never under one of its own")
        XCTAssertEqual(rules.effort(small), 10.0 / 50, accuracy: 0.001)
    }

    func testOttoSpeaksOfOneLateGoalAtMost() {
        let health = goal("Santé", target: 10, due: today + 5, side: .health), parent = goal("CA", target: 10, due: today + 50)
        let child = goal("Articles", target: 10, unit: "articles", due: today + 50, under: parent)
        let late: [(Goal, [(Int, Double)])] = [(health, [(50, 0), (1, 1)]), (parent, [(50, 0), (1, 0)]), (child, [(50, 0), (1, 2)])]
        XCTAssertEqual(rules([health, parent, child], late).first?.title, "Articles", "the time first, then the one with nothing under it")
        XCTAssertNil(rules([health, parent, child], late, quiet: today).first); XCTAssertNotNil(rules([health, parent, child], late, quiet: today - 1).first)
        XCTAssertNil(rules([health]).first, "nothing late, nothing said")
        XCTAssertEqual(GoalText.why(child, rules([health, parent, child], late)), "Aujourd’hui, tu en as 2. Le plan en prévoyait 5. Encore 7 semaines.")
    }

    // MARK: Without an end, and seven days

    func testAGoalWithoutAnEnd() throws {
        let goal = goal("Forme", unit: "par semaine", kind: .ongoing)
        XCTAssertNil(rules([goal], [(goal, [(0, 2)])]).trend(goal), "one value is no curve")
        let trend = try XCTUnwrap(rules([goal], [(goal, [(84, 2), (30, 3), (0, 4)])]).trend(goal))
        XCTAssertEqual(trend.word, "En hausse"); XCTAssertEqual(trend.change, 2); XCTAssertEqual(GoalText.span(trend.days), "3 mois")
        XCTAssertEqual(rules([goal], [(goal, [(10, 2), (0, 2.04)])]).trend(goal)?.word, "Stable")
        XCTAssertNil(rules([goal], [(goal, [(10, 2), (0, 3)])]).way(goal))
    }

    func testThePointsOfTheLastSevenDays() {
        let goal = goal("Plateforme", target: 100, unit: "%")
        XCTAssertEqual(rules([goal], [(goal, [(20, 0), (9, 58), (2, 62)])]).gain(goal), 4)
        XCTAssertNil(rules([goal], [(goal, [(20, 0), (9, 58)])]).gain(goal), "no value in the period: nothing is said")
        XCTAssertNil(rules([goal], [(goal, [(2, 62)])]).gain(goal), "nothing to compare with")
        XCTAssertEqual(rules([goal], [(goal, [(7, 10), (0, 10)])]).gain(goal), 0)
    }

    // MARK: The sentence

    func testASentenceIsRead() {
        func read(_ text: String) -> GoalPhrase { GoalPhrase.read(text, today: today) }
        func check(_ text: String, _ target: Double?, _ unit: String, _ due: String?, _ kind: Goal.Kind = .finish, line: UInt = #line) {
            let phrase = read(text)
            XCTAssertEqual(phrase.target, target, text, line: line); XCTAssertEqual(phrase.unit, unit, text, line: line)
            XCTAssertEqual(phrase.due?.key, due, text, line: line); XCTAssertEqual(phrase.kind, kind, text, line: line)
        }
        check("lire 12 livres d’ici décembre", 12, "livres", "2026-12-31")
        check("Lire 12 livres d’ici le 31 déc.", 12, "livres", "2026-12-31")
        check("Atteindre 1 M€ de CA d’ici juin 2027", 1_000_000, "€", "2027-06-30")
        check("Atteindre 1,5 million d’euros", 1_500_000, "€", nil)
        check("Écrire et publier six articles techniques avant le 1er mars", 6, "articles", "2027-03-01")
        check("Lancer la plateforme v2 avant octobre", nil, "", "2026-09-30")
        check("Signer 12 nouveaux clients d’ici la fin de l’année", 12, "nouveaux clients", "2026-12-31")
        check("Courir un semi en moins de 1 h 45 en novembre", 105, "min", "2026-11-30")
        check("Courir 3 fois par semaine", 3, "fois par semaine", nil, .ongoing)
        check("Atteindre 2000 Elo aux échecs", 2_000, "Elo", nil)
        check("Avoir 10 000 utilisateurs dans 3 mois", 10_000, "utilisateurs", "2026-10-18")
        check("Finir la v2 à 100 % dans deux semaines", 100, "%", "2026-08-01")
        check("Mettre 5k€ de côté", 5_000, "€", nil)
        check("Rendre le dossier le 15/09", nil, "", "2026-09-15")
        check("Rendre le dossier le 31/02/2027", nil, "", nil)
        check("Garder la santé", nil, "", nil)
        XCTAssertTrue(read("Courir un semi en moins de 1 h 45").lowerIsBetter); XCTAssertFalse(read("Lire 12 livres").lowerIsBetter)
        XCTAssertEqual(read("lire 12 livres d’ici décembre").summary(today: today), "12 livres d’ici le 31 déc.")
        XCTAssertNil(read("Garder la santé").summary(today: today))
        XCTAssertEqual(GoalPhrase.after(day("2026-08-31"), months: 6).key, "2027-02-28")
    }

    func testTheExamplesAreRead() {
        let read = GoalExamples.all.map { GoalPhrase.read($0, today: day("2027-01-02")) }
        XCTAssertEqual(read.map(\.target), [12, 10, 3_000]); XCTAssertEqual(read.map(\.unit), ["livres", "km", "€"])
        XCTAssertEqual(read.map { $0.due?.key }, ["2027-12-31", "2027-06-30", "2027-12-31"]); XCTAssertEqual(read.map(\.kind), [.finish, .finish, .finish])
        XCTAssertTrue(GoalExamples.shows(" ")); XCTAssertTrue(GoalExamples.shows(GoalExamples.all[1])); XCTAssertFalse(GoalExamples.shows("lire"))
    }

    @MainActor func testBlockedOnlyWhenItHolds() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), list = BlockList(name: "Actualités", sites: [.init(pattern: "example.com")], quotaMinutesPerDay: 15)
        let usage = BlockDayUsage(day: BlockingController.dayKey(now))
        func held(used: Double, _ blocks: [BlockingActiveBlock]) -> Bool {
            !GoalsLimits.blocked([HomeLimit(list: list, used: used, limit: 900)], by: blocks, usage: usage, at: now).isEmpty
        }
        var block = BlockingActiveBlock(id: UUID(), listIDs: [list.id], start: now - 60, end: now + 3_600, lock: .free, origin: .manual)
        XCTAssertTrue(held(used: 900, [block])); XCTAssertFalse(held(used: 600, [block]), "some time is left"); XCTAssertFalse(held(used: 900, []), "nothing holds it")
        block.breakEnds[list.id] = now + 300
        XCTAssertFalse(held(used: 900, [block]), "a break is running")
    }

    func testThePlanHasNoFalsePrecision() {
        XCTAssertEqual(GoalText.plan(508_123, "€"), GoalText.value(508_000, "€")); XCTAssertEqual(GoalText.plan(56.12, "%"), GoalText.value(56, "%"))
        XCTAssertEqual(GoalText.plan(3.4444, "articles"), GoalText.value(3.4, "articles")); XCTAssertEqual(GoalText.plan(1_234.5, "Elo"), GoalText.value(1_235, "Elo"))
    }

    func testAValueIsTyped() {
        XCTAssertEqual(GoalPhrase.value("412 k€", unit: "€"), 412_000); XCTAssertEqual(GoalPhrase.value("1,5 M€", unit: "€"), 1_500_000)
        XCTAssertEqual(GoalPhrase.value("412000", unit: "€"), 412_000); XCTAssertEqual(GoalPhrase.value("9 500 €", unit: "€"), 9_500)
        XCTAssertEqual(GoalPhrase.value("1 h 45", unit: "min"), 105); XCTAssertEqual(GoalPhrase.value("45", unit: "min"), 45); XCTAssertEqual(GoalPhrase.value("1h", unit: "min"), 60)
        XCTAssertEqual(GoalPhrase.value("62 %", unit: "%"), 62); XCTAssertEqual(GoalPhrase.value("-2,5", unit: "kg"), -2.5)
        XCTAssertEqual(GoalPhrase.value("3 livres", unit: "livres"), 3); XCTAssertEqual(GoalPhrase.value("0", unit: ""), 0)
        for wrong in ["", "abc", "12 €", "1 2 3", "--4", "3,,4"] { XCTAssertNil(GoalPhrase.value(wrong, unit: "%"), wrong) }
    }

    // MARK: The book

    func testABookThatCannotBeIsRefused() {
        let a = goal("A"), b = goal("B", under: a)
        var book = GoalBook(); book.goals = [a, b]; XCTAssertTrue(book.isValid)
        book.goals[0].parentID = b.id; XCTAssertFalse(book.isValid, "a goal under itself")
        book.goals = [b]; XCTAssertFalse(book.isValid, "a parent that is not there")
        book = GoalBook(); book.goals = [a]; book.points = [UUID().uuidString: []]; XCTAssertFalse(book.isValid)
        book.points = [a.id.uuidString: [GoalPoint(day: today, value: 1), GoalPoint(day: today, value: 2)]]; XCTAssertFalse(book.isValid, "one value a day")
        book.points = [:]; book.set(a.id, 1, on: today); book.set(a.id, 2, on: today - 1); book.set(a.id, 3, on: today)
        XCTAssertEqual(book.values(a.id).map(\.value), [2, 3]); XCTAssertTrue(book.isValid)
        book.actions = [GoalAction(id: UUID(), goalID: UUID(), title: "X")]; XCTAssertFalse(book.isValid)
    }

    func testTheLinesOfTheCurveAreRound() {
        XCTAssertEqual(GoalChart.scale([265_000, 412_000, 1_000_000]), [200_000, 400_000, 600_000, 800_000, 1_000_000])
        XCTAssertEqual(GoalChart.scale([0, 62, 100]), [0, 25, 50, 75, 100]); XCTAssertEqual(GoalChart.scale([2, 4]), [2, 2.5, 3, 3.5, 4])
        for values in [[0.0], [5], [-3, 4], [0.001, 0.002]] {
            let lines = GoalChart.scale(values)
            XCTAssertGreaterThanOrEqual(lines.count, 2); XCTAssertLessThanOrEqual(lines.count, 7)
            XCTAssertLessThanOrEqual(lines[0], values.min()!); XCTAssertGreaterThanOrEqual(lines[lines.count - 1], values.max()! - 1e-9)
        }
    }
}
#endif
