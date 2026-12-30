#if os(macOS)
import AgentActivity
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Sources »: the goal a source serves and its bar, only with a real link and a real time.
@MainActor final class SourceUsesTests: XCTestCase {
    /// 2026-10-23 at 07:00 UTC. Only gaps from it are compared: no time zone is involved.
    private let start = Date(timeIntervalSince1970: 1_792_738_800)
    private let today = HabitDay(key: "2026-10-23")!
    private let work = UUID(), run = UUID(), gone = UUID()

    private func rules() -> GoalRules {
        var book = GoalBook()
        book.goals = [Goal(id: work, title: "Lancer la v2", created: today), Goal(id: run, title: "Semi-marathon", side: .health, created: today),
                      Goal(id: gone, title: "Abandonné", status: .dropped, created: today)]
        return GoalRules(book: book, today: today)
    }
    private func time(_ tasks: [String: UUID]) -> GoalTimeRules {
        var book = GoalTimeBook()
        for (task, goal) in tasks { book.set(.task, GoalTimeLink.target(task: task), goal: goal, shown: start, now: start) }
        return GoalTimeRules(book)
    }
    private func slot(_ title: String, _ hour: Double, _ hours: Double) -> SourceSlot {
        SourceSlot(title: title, start: start + hour * 3_600, end: start + (hour + hours) * 3_600)
    }

    func testTheCalendarCountsTheSlotsOfATaskAndOfAGoalWithTheSameName() throws {
        let use = SourceUse.calendar([slot("Atlas", 0, 2), slot("semi-marathon ", 3, 1), slot("Courses", 5, 1)], meetings: 4 * 3_600, time: time(["atlas": work]), goals: rules())
        XCTAssertEqual(use.total, 8 * 3_600)
        XCTAssertEqual(use.goals, [work: 7_200, run: 3_600])
        let served = try XCTUnwrap(SourceServed(use, rules: rules()))
        XCTAssertEqual(served.goal, work); XCTAssertEqual(served.name, "Lancer la v2"); XCTAssertEqual(served.more, 1)
        XCTAssertEqual(served.time, 0.25, accuracy: 0.001); XCTAssertEqual(served.health, 0.125, accuracy: 0.001)
        XCTAssertTrue(served.spoken.hasSuffix("pour « Lancer la v2 » et 1 autre objectif"), served.spoken)
    }

    func testWithoutALinkOrATimeThereIsNoBar() {
        let use = SourceUse.calendar([slot("Courses", 0, 1)], meetings: 3_600, time: time([:]), goals: rules())
        XCTAssertEqual(use.total, 7_200); XCTAssertNil(SourceServed(use, rules: rules()))
        XCTAssertNil(SourceServed(SourceUse(), rules: rules()))
        XCTAssertNil(SourceServed(SourceUse(goals: [gone: 60, UUID(): 60], total: 120), rules: rules()), "a goal deleted, or unknown here")
    }

    func testOnlyTheAppsOfTheToolsCount() {
        func segment(_ minutes: ClosedRange<Double>, _ kind: GoalongLocalAnalytics.Kind, _ bundle: String, task: String? = nil) -> GoalongLocalAnalytics.Segment {
            .init(start: start + minutes.lowerBound * 60, end: start + minutes.upperBound * 60, kind: kind, application: "App", bundleIdentifier: bundle, host: nil, task: task)
        }
        let day = GoalongLocalAnalytics.Day(date: start, end: start + 86_400, state: .ready, segments: [
            segment(0...30, .work, "com.openai.codex", task: "Atlas"), segment(30...40, .other, "com.openai.codex"), segment(40...50, .idle, "com.openai.codex"),
            segment(50...80, .work, "com.apple.dt.Xcode", task: "Atlas"),
        ], eventCount: 4, classifierVersions: [])
        let identifiers = SourceUse.identifiers([.codex, .gemini])
        XCTAssertEqual(identifiers, ["com.openai.codex", "com.t3tools.t3code"], "a tool without its own app is not guessed")
        let use = SourceUse.applications(identifiers, day, time: time(["Atlas": work]))
        XCTAssertEqual(use.total, 40 * 60); XCTAssertEqual(use.goals, [work: 30 * 60])
    }

    func testTheHoursOfTheMeetingsAreTheOnesCounted() {
        func event(_ hours: Double, people: Int, allDay: Bool = false) -> GoalongCalendarEvent {
            GoalongCalendarEvent(id: UUID().uuidString, start: start, end: start + hours * 3_600, allDay: allDay, availability: 0, title: "x", calendarName: "x", attendeeCount: people)
        }
        let events = [event(1, people: 3), event(0.5, people: 2), event(2, people: 0), event(24, people: 5, allDay: true)]
        XCTAssertEqual(SourceWeek.meetings(events), 2); XCTAssertEqual(SourceWeek.meetingSeconds(events), 5_400)
    }
}
#endif
