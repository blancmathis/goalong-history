#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Proposer une semaine » (T-portage L3): fixed rules, and nothing kept before « Accepter ».
@MainActor final class ProgramProposalTests: XCTestCase {
    private func proposal(_ sessions: [String], days: [Int] = Habit.everyDay, rest: Int = 1) -> ProgramProposal {
        var value = ProgramProposal(week: [])
        value.sessions = sessions.map { .init($0) }; value.days = days; value.rest = rest
        return value
    }
    private func week(_ name: String) throws -> [String] {
        try XCTUnwrap(proposal(XCTUnwrap(ProgramProposal.examples.first { $0.name == name }).sessions).spread()).week
    }

    func testTheWeeksOfTheExamples() throws {
        XCTAssertEqual(try week("Course"), ["Course facile 5 km", "Renforcement 30 min", "", "Fractionné 6 × 400 m", "", "Sortie longue 10 km", ""])
        XCTAssertEqual(try week("Boxe et course"), ["Course facile 5 km", "Technique de boxe", "Renforcement 40 min", "Sparring", "Course 8 km", "Sortie longue 10 km", ""])
        for example in ProgramProposal.examples { XCTAssertEqual(try week(example.name).filter { !$0.isEmpty }, example.sessions, example.name) }
    }
    func testOnlyTheChosenDaysAndAlwaysTheRest() throws {
        for rest in ProgramProposal.rests {
            for count in 1...7 {
                let plan = try XCTUnwrap(proposal((1...count).map { "Séance \($0)" }, rest: rest).spread())
                XCTAssertGreaterThanOrEqual(plan.week.filter(\.isEmpty).count, rest); XCTAssertEqual(plan.week.count, 7)
                XCTAssertEqual(plan.left.count, max(0, count - (7 - rest))); XCTAssertTrue(plan.keepsOrder)
            }
        }
        let plan = try XCTUnwrap(proposal(["A", "B", "C"], days: [2, 6]).spread())
        XCTAssertEqual(HabitProgram.days(plan.week), [2, 6]); XCTAssertEqual(plan.left, ["C"]); XCTAssertTrue(ProgramProposal.reasons(plan).contains("Sans jour : C."))
    }
    func testDemandingSessionsAreApart() throws {
        let three = try XCTUnwrap(proposal(["Fractionné", "Sprint", "Mobilité"], days: [1, 2, 3]).spread())
        XCTAssertEqual(three.week, ["Fractionné", "Mobilité", "Sprint", "", "", "", ""]); XCTAssertEqual(three.hardPairs, 0); XCTAssertFalse(three.keepsOrder)
        // Sunday and Monday follow each other too.
        let edge = try XCTUnwrap(proposal(["Sparring", "Course facile", "Sortie longue"], days: [1, 3, 7]).spread())
        XCTAssertEqual(edge.hardPairs, 0); XCTAssertEqual([edge.week[0], edge.week[6]].filter { ProgramProposal.soundsHard($0) }.count, 1)
        let forced = try XCTUnwrap(proposal(["Fractionné", "Sparring"], days: [1, 2]).spread())
        XCTAssertEqual(forced.hardPairs, 1); XCTAssertFalse(ProgramProposal.reasons(forced).contains { $0.hasPrefix("Jamais") }, "a rule that was not kept is not said")
    }
    func testDemandingIsReadInTheWordsThenChosen() {
        for text in ["Fractionné 6 × 400 m", "SPARRING", "Sortie longue 10 km"] { XCTAssertTrue(ProgramProposal.Session(text).isHard, text) }
        for text in ["Course facile", "Mobilité", "Matcha"] { XCTAssertFalse(ProgramProposal.Session(text).isHard, text) }
        XCTAssertFalse(ProgramProposal.Session("Sparring", hard: false).isHard); XCTAssertTrue(ProgramProposal.Session("Yoga", hard: true).isHard)
    }
    func testTheSameAnswerEachTimeAndNoneWithoutSessionsOrDays() {
        let value = proposal(["Fractionné", "Sparring", "Yoga", "Course"], rest: 2)
        XCTAssertEqual(value.spread(), value.spread())
        XCTAssertNil(proposal([" ", ""]).spread()); XCTAssertNotNil(proposal([]).problem); XCTAssertNil(proposal(["A"], days: []).spread())
        XCTAssertEqual(ProgramProposal(week: ["Course", "", " Yoga ", "", "", "", ""]).sessions.map(\.text), ["Course", "Yoga"])
    }
    func testNothingIsKeptBeforeAccept() throws {
        let today = HabitDay(key: "2026-10-23")!
        var draft = HabitDraft(new: "Sport"); draft.kind = .plan; draft.week[0] = "Natation"
        var value = proposal(["Course", "Yoga"]); value.plan = value.spread(); draft.proposal = value
        XCTAssertNotNil(draft.problem); XCTAssertNil(draft.habit(today: today), "the sheet does not save over an open proposal")
        XCTAssertEqual(draft.week, ["Natation", "", "", "", "", "", ""])
        var refused = draft; refused.proposal = nil
        XCTAssertEqual(try XCTUnwrap(refused.habit(today: today)).target.texts?.first, "Natation")
        draft.week = try XCTUnwrap(value.plan).week; draft.proposal = nil
        XCTAssertEqual(try XCTUnwrap(draft.habit(today: today)).target.texts?.filter { !$0.isEmpty }, ["Course", "Yoga"])
        draft.proposal = value; draft.kind = .simple
        XCTAssertNil(draft.problem, "another type of habit has no week")
    }
}
#endif
