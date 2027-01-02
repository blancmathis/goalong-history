#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// Journal › Jour: naming a time away from the screen (T-portage J2). Instants only: no time zone counts here.
@MainActor final class JournalAwayTests: XCTestCase {
    private typealias Gap = GoalongDayBlocks.Gap
    private var directory: URL!
    /// Friday 17 July 2026, 08:00 UTC.
    private let morning = Date(timeIntervalSince1970: 1_784_275_200)

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("away-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Journal")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    private var file: URL { directory.appendingPathComponent("away.json") }
    private func center() -> JournalAwayCenter { JournalAwayCenter(store: .init(directory: directory, name: "away")) }
    /// Minutes after 08:00.
    private func gap(_ from: Double, _ to: Double, _ kind: GoalongDayBlocks.GapKind = .away) -> Gap {
        Gap(start: morning.addingTimeInterval(from * 60), end: morning.addingTimeInterval(to * 60), kind: kind)
    }

    func testANameIsKeptWithItsGoalAndReadAgain() throws {
        let goal = UUID(), first = center()
        XCTAssertTrue(first.name(gap(0, 47), "  Déjeuner \n avec Léa ", goal: goal))
        XCTAssertTrue(first.name(gap(120, 180), "Marche", goal: nil))
        let read = center()
        XCTAssertNil(read.notice)
        XCTAssertEqual(read.book.note(gap(0, 47)), JournalAwayNote(start: gap(0, 47).start, end: gap(0, 47).end, text: "Déjeuner avec Léa", goal: goal))
        XCTAssertNil(try XCTUnwrap(read.book.note(gap(120, 180))).goal)
        XCTAssertNil(read.book.note(gap(60, 100)))
    }

    func testAnEmptyNameIsNotSavedAndALongOneIsCut() {
        let center = center()
        XCTAssertFalse(center.name(gap(0, 47), " \n ", goal: UUID()))
        XCTAssertTrue(center.book.notes.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(JournalAway.clean(String(repeating: "a", count: 80))?.count, JournalAway.limit)
    }

    func testANameIsChangedThenTakenBackThenGivenAgain() throws {
        let center = center()
        center.name(gap(0, 47), "Déjeuner", goal: nil); center.name(gap(0, 47), "Sieste", goal: nil)
        XCTAssertEqual(center.book.notes.map(\.text), ["Sieste"])
        let taken = try XCTUnwrap(center.forget(gap(0, 47)))
        XCTAssertTrue(self.center().book.notes.isEmpty)
        center.restore(taken)
        XCTAssertEqual(self.center().book.note(gap(0, 47))?.text, "Sieste")
        XCTAssertNil(center.forget(gap(300, 360)), "nothing to take back")
    }

    /// The day is read again and the gap moves a little: its name stays. Another gap never takes it.
    func testTheNameFollowsAGapThatMovesALittle() {
        let center = center()
        center.name(gap(0, 60), "Déjeuner", goal: nil)
        XCTAssertEqual(center.book.note(gap(2, 58))?.text, "Déjeuner")
        XCTAssertNil(center.book.note(gap(50, 110)), "ten minutes in common")
        XCTAssertNil(center.book.note(gap(0, 20)), "a small part of it")
        XCTAssertNil(center.book.note(gap(60, 120)), "it only touches")
        center.name(gap(2, 58), "Repas", goal: nil)
        XCTAssertEqual(center.book.notes.map(\.text), ["Repas"], "one name per gap")
    }

    func testOnlyTimeAwayFromTheScreenCanBeNamed() {
        let rows: [GoalongDayBlocks.Row] = [.gap(gap(0, 20)), .gap(gap(30, 60, .hidden)), .gap(gap(70, 90, .paused)), .gap(gap(100, 130, .off)), .gap(gap(140, 200))]
        var book = JournalAwayBook()
        XCTAssertEqual(JournalAway.unnamed(rows, book).map(\.start), [gap(0, 20).start, gap(140, 200).start])
        book.put(JournalAwayNote(start: gap(0, 20).start, end: gap(0, 20).end, text: "Café", goal: nil))
        XCTAssertEqual(JournalAway.unnamed(rows, book).map(\.start), [gap(140, 200).start])
        XCTAssertEqual(JournalAway.names(rows, book), [gap(0, 20).start: "Café (noté par toi)"])
        XCTAssertEqual([1, 2].map(JournalAway.title), ["1 moment à nommer", "2 moments à nommer"])
    }

    func testTheSearchOfTheDayFindsAName() {
        var book = JournalAwayBook()
        book.put(JournalAwayNote(start: gap(0, 47).start, end: gap(0, 47).end, text: "Déjeuner", goal: nil))
        XCTAssertTrue(JournalAway.matches(.gap(gap(0, 47)), "dejeuner", book))
        XCTAssertFalse(JournalAway.matches(.gap(gap(0, 47)), "sieste", book)); XCTAssertFalse(JournalAway.matches(.gap(gap(0, 47)), " ", book))
        XCTAssertFalse(JournalAway.matches(.gap(gap(100, 147)), "dejeuner", book))
    }

    func testAFileOfALaterGoalongIsLeftAsItIs() throws {
        center().name(gap(0, 47), "Déjeuner", goal: nil)
        let later = Data("{\"version\":2,\"notes\":[]}".utf8)
        try later.write(to: file)
        let center = center()
        XCTAssertTrue(center.isReadOnly); XCTAssertNotNil(center.notice)
        XCTAssertFalse(center.name(gap(0, 47), "Sieste", goal: nil)); XCTAssertNil(center.forget(gap(0, 47)))
        XCTAssertEqual(try Data(contentsOf: file), later)
    }

    func testADamagedFileIsSetAsideAndThePreviousOneRead() throws {
        let first = center()
        first.name(gap(0, 47), "Déjeuner", goal: nil); first.name(gap(100, 147), "Marche", goal: nil)
        try Data("{".utf8).write(to: file)
        let center = center()
        XCTAssertFalse(center.isReadOnly); XCTAssertNotNil(center.notice)
        XCTAssertEqual(center.book.notes.map(\.text), ["Déjeuner"])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix("away.damaged-") })
    }
}
#endif
