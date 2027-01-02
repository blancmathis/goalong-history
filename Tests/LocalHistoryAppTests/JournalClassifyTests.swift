#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Classer » and « Préciser »: the longest applications and sites nobody classified, each with its answer.
@MainActor final class JournalClassifyTests: XCTestCase {
    private typealias Segment = GoalongLocalAnalytics.Segment
    private var folder = URL(fileURLWithPath: "/dev/null")
    private var midnight: Date { Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 17))! }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("classify-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func store() -> GoalongWorkStore {
        GoalongWorkStore(fileURL: folder.appendingPathComponent("work.json"), definition: { GoalongWorkDefinition(goals: "Atlas") }, committedTasks: { [] })
    }
    /// (application, site, minutes), classified by the rules of the store like the app does.
    private func day(_ visits: [(app: String, host: String?, minutes: Double)], _ verdicts: GoalongWorkVerdicts = .init()) -> GoalongTrendDay {
        var clock = midnight.addingTimeInterval(9 * 3_600)
        let segments = visits.enumerated().map { index, visit -> Segment in
            defer { clock += visit.minutes * 60 }
            return Segment(start: clock, end: clock + visit.minutes * 60, kind: .unclassified, application: visit.app, bundleIdentifier: "fixture." + visit.app,
                           host: visit.host, contextKey: "k\(index)")
        }
        return GoalongTrendDay(GoalongLocalAnalytics.Day(date: midnight, end: midnight + 86_400, state: .ready, segments: segments, eventCount: 1,
                                                         classifierVersions: []).applying(verdicts))
    }
    private let visits: [(app: String, host: String?, minutes: Double)] = [
        ("Notes", nil, 20), ("Safari", "www.exemple.fr", 30), ("Safari", "exemple.fr", 15), ("Safari", nil, 5), ("Figma", nil, 40),
    ]

    func testTheLongestComeFirstAndEverythingIsCounted() {
        let list = JournalClassify([day(visits), day([("Notes", nil, 30)])])
        XCTAssertEqual(list.places.map(\.target), ["fixture.notes", "exemple.fr", "fixture.figma"])
        XCTAssertEqual(list.places.map(\.seconds), [3_000, 2_700, 2_400], "The two days, and the two names of one site, together")
        XCTAssertEqual(list.rest, 300, "A browser without its site: « Toujours pour Safari » would decide for every site")
        XCTAssertEqual(list.total, 140 * 60)
    }

    func testThePlaceClickedComesFirst() {
        let list = JournalClassify([day(visits), day([("Notes", nil, 30)])]), last = list.places[2]
        let moved = list.starting(with: last.id)
        XCTAssertEqual(moved.places.map(\.target), ["fixture.figma", "fixture.notes", "exemple.fr"]); XCTAssertEqual(moved.total, list.total)
        XCTAssertEqual(list.starting(with: nil), list); XCTAssertEqual(list.starting(with: "app:inconnue"), list)
    }

    func testAnAnswerIsARuleAndTheTotalDropsAtOnce() throws {
        let store = store(), list = JournalClassify([day(visits)]), site = try XCTUnwrap(list.places.first { $0.scope == .site })
        let undo = try XCTUnwrap(site.answer(.work, day: midnight, store: store))
        XCTAssertEqual(store.verdicts.rules.sites["exemple.fr"]?.verdict, .work)
        XCTAssertEqual(list.without([site.id]).total, list.total - 45 * 60, "Before the days are read again")
        let after = JournalClassify([day(visits, store.verdicts)])
        XCTAssertEqual(after.total, list.total - 45 * 60, "And the same once they are"); XCTAssertFalse(after.places.contains { $0.id == site.id })
        undo.run()
        XCTAssertNil(store.verdicts.rules.sites["exemple.fr"]); XCTAssertEqual(JournalClassify([day(visits, store.verdicts)]), list)
    }

    func testAnApplicationAnswersForItselfOnly() throws {
        let store = store(), list = JournalClassify([day(visits)]), notes = try XCTUnwrap(list.places.first { $0.bundleIdentifier == "fixture.Notes" })
        XCTAssertNotNil(notes.answer(.other, day: midnight, store: store))
        let after = day(visits, store.verdicts)
        XCTAssertEqual(after.parts.other, 1_200); XCTAssertEqual(after.parts.unclassified, list.total - 1_200)
    }

    func testTheTitleSaysWhatIsLeft() {
        XCTAssertEqual(JournalClassifySheet.title(5_400), "\(DashboardFormatters.duration(seconds: 5_400)) à classer"); XCTAssertEqual(JournalClassifySheet.title(0), "Tout est classé")
    }
}
#endif
