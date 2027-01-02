#if os(macOS)
import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The programmes of the page « Habitudes » (T-portage H1): their file, their days, a missed session, a pasted week.
@MainActor final class ProgramTests: XCTestCase {
    private var directory: URL!
    /// Friday 23 October 2026: the change of hour is on Sunday.
    private var now = HabitDay(key: "2026-10-23")!.start().addingTimeInterval(9 * 3_600)
    private var today: HabitDay { HabitDay(now) }
    private let week = ["Haut du corps", "Course 5 km", "", "Fractionné", "Course 8 km", "", "Sortie longue"]

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("programs-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Habits")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    private var store: PageFileStore<HabitBook> { .init(directory: directory, name: "habits") }
    private var programs: URL { directory.appendingPathComponent("programs.json") }
    private func center() -> HabitsCenter { HabitsCenter(store: store, clock: { self.now }) }
    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() }
    private func plan(from day: HabitDay, _ name: String = "Entraînement") -> Habit {
        Habit(name: name, kind: .plan, created: day, targets: [HabitProgram.target(week, from: day)])
    }
    private func rules(_ habits: [Habit], ticks: [HabitDay] = [], today: HabitDay? = nil) -> HabitRules {
        var book = HabitBook(habits: habits)
        for day in ticks { book.set(habits[0].id, on: day, done: true) }
        return HabitRules(book: book, measures: HabitMeasures(isLoaded: true), today: today ?? self.today)
    }

    // MARK: The files

    /// What today's Goalong wrote is read and written back to the same bytes, with or without a programme beside it.
    func testTheFileOfTheHabitsStaysTheSameToTheByte() throws {
        let id = UUID().uuidString, other = UUID().uuidString
        let old = Data("""
        {"checks":{"\(id)":["2026-10-22"]},"habits":[{"anchor":"Le soir","created":"2026-10-01","goalIDs":[],"id":"\(id)","kind":"simple","mini":"2 min","name":"Lire",\
        "targets":[{"from":"2026-10-01","weekdays":[1,2,3,4,5,6,7]}]},{"anchor":"","created":"2026-10-01","goalIDs":[],"id":"\(other)","kind":"time","mini":"","name":"Travail",\
        "targets":[{"from":"2026-10-01","minutes":360,"weekdays":[1,2,3,4,5]}]}],"refused":{},"version":1}
        """.utf8)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("habits.json")
        try old.write(to: file)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try encoder.encode(try JSONDecoder().decode(HabitBook.self, from: old)), old)

        let center = center()
        XCTAssertNil(center.notice); XCTAssertEqual(try names(), ["habits.json"], "reading writes nothing")
        XCTAssertTrue(center.save(plan(from: today)))
        center.toggle(center.habits[2].id)
        XCTAssertEqual(try Data(contentsOf: file), old, "a programme writes its own file only")
        XCTAssertEqual(try names(), ["habits.json", "programs.json", "programs.previous.json"])
        // An older Goalong ticks its habit: the programme and its tick are still there.
        var before = try store.load().book
        before.set(before.habits[0].id, on: today, done: true)
        try store.save(before)
        let read = self.center()
        XCTAssertEqual(read.habits.map(\.name), ["Lire", "Travail", "Entraînement"])
        XCTAssertEqual(read.book.ticks(read.habits[2].id), [today]); XCTAssertEqual(read.book.ticks(read.habits[0].id), [today - 1, today])
        XCTAssertThrowsError(try store.save(HabitBook(habits: [plan(from: today)])), "never in the file an older Goalong reads")
    }

    func testAProgrammeKeepsItsPlaceAndComesBackAfterADelete() throws {
        let center = center()
        _ = center.createSimple(name: "A", moment: ""); XCTAssertTrue(center.save(plan(from: today))); _ = center.createSimple(name: "B", moment: "")
        XCTAssertEqual(self.center().habits.map(\.name), ["A", "Entraînement", "B"])
        let id = center.habits[1].id
        center.toggle(id); center.delete(id)
        XCTAssertEqual(self.center().habits.map(\.name), ["A", "B"])
        center.undo?.restore()
        XCTAssertEqual(self.center().habits.map(\.name), ["A", "Entraînement", "B"]); XCTAssertEqual(self.center().book.ticks(id), [today])
    }

    func testADamagedFileOfProgrammesIsSetAsideAndTheHabitsStay() throws {
        let center = center()
        _ = center.createSimple(name: "A", moment: ""); XCTAssertTrue(center.save(plan(from: today)))
        let habits = try Data(contentsOf: directory.appendingPathComponent("habits.json")), damaged = Data("{\"version\":1,".utf8)
        try damaged.write(to: programs)
        let read = self.center()
        XCTAssertEqual(read.habits.map(\.name), ["A"]); XCTAssertNotNil(read.notice); XCTAssertFalse(read.isReadOnly)
        let aside = try XCTUnwrap(names().first { $0.hasPrefix("programs.damaged-") })
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(aside)), damaged)
        XCTAssertTrue(read.save(plan(from: today, "Autre")))
        XCTAssertTrue(try names().contains(aside)); XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("habits.json")), habits)
    }

    func testProgrammesOfALaterVersionAreNotWrittenOver() throws {
        let center = center(); _ = center.createSimple(name: "A", moment: "")
        let later = Data("{\"version\":2}".utf8)
        try later.write(to: programs)
        let read = self.center()
        XCTAssertFalse(read.canHaveProgram); XCTAssertFalse(read.isReadOnly); XCTAssertNotNil(read.notice)
        XCTAssertFalse(read.save(plan(from: today)))
        XCTAssertTrue(read.createSimple(name: "B", moment: ""), "the habits still work")
        XCTAssertEqual(try Data(contentsOf: programs), later)
    }

    // MARK: The days

    func testEachDayAsksItsOwnSession() {
        let plan = plan(from: today.monday), rules = rules([plan], ticks: [today.monday, today.monday + 1])
        XCTAssertEqual(plan.target.weekdays, [1, 2, 4, 5, 7])
        XCTAssertEqual((0...4).map { rules.mark(plan, today.monday + $0) }, [.done, .done, .rest, .missed, .open])
        XCTAssertEqual(rules.mark(plan, today + 1), .rest)
        XCTAssertEqual(rules.session(plan, today), "Course 8 km"); XCTAssertEqual(rules.session(plan, today + 1), "")
        XCTAssertEqual(rules.session(plan, today.monday - 1), "", "before the programme")
        XCTAssertEqual(rules.week(plan, of: today)?.aim, 5); XCTAssertEqual(rules.week(plan, of: today)?.got, 2)
        XCTAssertEqual(HabitText.program(rules.session(plan, today)), "Aujourd’hui : Course 8 km"); XCTAssertEqual(HabitText.program(""), "Repos aujourd’hui")
    }

    /// A programme changed today leaves its past days, and their scores, as they were.
    func testANewWeekDoesNotRewriteThePast() throws {
        let center = center(), old = plan(from: today.monday - 7)
        XCTAssertTrue(center.save(old))
        now = today.start().addingTimeInterval(9 * 3_600)
        let before = (today.monday - 7).number..<today.number
        func past() -> [String] { before.map { number in
            let day = HabitDay(number: number), rules = center.rules
            return "\(rules.session(center.habits[0], day)) \(rules.mark(center.habits[0], day)) \(rules.score(day)?.total ?? -1)"
        } }
        let first = past()
        var draft = HabitDraft(center.habits[0])
        draft.week = ["", "", "Natation", "", "", "Vélo", ""]
        XCTAssertNil(draft.problem)
        XCTAssertTrue(center.save(try XCTUnwrap(draft.habit(today: today))))
        XCTAssertEqual(past(), first)
        XCTAssertEqual(center.rules.session(center.habits[0], today), ""); XCTAssertEqual(center.rules.session(center.habits[0], today + 1), "Vélo")
        XCTAssertEqual(self.center().rules.session(center.habits[0], today - 1), "Fractionné")
    }

    // MARK: A missed session

    /// Thursday is missed, Saturday is free: the session goes there, once, and Thursday stays missed.
    func testAMissedSessionMovesToTheNextFreeDay() throws {
        let center = center(), plan = plan(from: today.monday)
        XCTAssertTrue(center.save(plan))
        let missed = try XCTUnwrap(center.rules.missedSession)
        XCTAssertEqual(missed.from, today - 1); XCTAssertEqual(missed.to, today + 1)
        XCTAssertEqual(HabitText.missed(missed), "Tu as raté « Fractionné » hier. Samedi est libre, mais vas-y doucement : « Sortie longue » dimanche.")
        let score = center.rules.score(today - 1)?.total, week = center.rules.week(center.habits[0], of: today)?.aim
        center.postpone(missed)
        let moved = center.habits[0]
        XCTAssertNil(center.rules.missedSession)
        XCTAssertEqual(center.rules.session(moved, today + 1), "Fractionné"); XCTAssertEqual(center.rules.mark(moved, today - 1), .missed)
        XCTAssertEqual(center.rules.week(moved, of: today)?.aim, week, "asked once in the week"); XCTAssertEqual(center.rules.score(today - 1)?.total, score)
        XCTAssertEqual(self.center().rules.session(self.center().habits[0], today + 1), "Fractionné")
        XCTAssertTrue(HabitText.spoken(moved, center.rules, today - 1).contains("déplacé à samedi 24 octobre"))
        center.undo?.restore()
        XCTAssertEqual(center.rules.session(center.habits[0], today + 1), ""); XCTAssertNotNil(center.rules.missedSession)
        center.refuseAdvice(plan.id)
        XCTAssertNil(center.rules.missedSession)
    }

    func testNoMoveOntoADayThatHasItsSession() {
        let saturday = today + 1, plan = plan(from: today.monday)
        XCTAssertNil(rules([plan], today: saturday).missedSession, "Sunday has its own")
        XCTAssertNil(rules([plan], ticks: [today - 1]).missedSession, "nothing missed")
    }

    // MARK: The score

    func testAProgrammeWeighsThirty() {
        XCTAssertEqual(HabitScore.points([.time, .plan, .simple]), [50, 30, 20]); XCTAssertEqual(HabitScore.points([.plan]), [100])
        XCTAssertEqual(HabitScore.points([.time, .simple]), [71, 29], "without a programme, nothing changes")
        XCTAssertEqual(HabitScore.points([.simple, .count, .simple]), [34, 33, 33])
        for times in 0...3 { for plans in 0...3 { for others in 0...4 where times + plans + others > 0 {
            let kinds = Array(repeating: Habit.Kind.time, count: times) + Array(repeating: .plan, count: plans) + Array(repeating: .simple, count: others)
            XCTAssertEqual(HabitScore.points(kinds).reduce(0, +), 100)
        } } }
    }

    func testTheScoreCountsTheSessionOfTheDayOnly() {
        let plan = plan(from: today.monday), read = Habit.simple("Lire", from: today.monday)
        XCTAssertEqual(rules([plan, read], ticks: [today]).score(today)?.total, 60)
        XCTAssertEqual(rules([plan, read]).score(today - 2)?.lines.count, 1, "Wednesday is a day off")
    }

    // MARK: A pasted week

    func testAWeekIsReadLineByLine() {
        let given = "Ma semaine :\n- **Lundi** : Haut du corps\n• mar. Course 5 km\nMercredi — repos\nJeudi\nFractionné 6 × 400 m\n\nVendredi: Course 8 km\nsam : -\nDimanche - Sortie longue\r\n"
        XCTAssertEqual(HabitProgram.pasted(given, over: HabitProgram.rest),
                       ["Haut du corps", "Course 5 km", "", "Fractionné 6 × 400 m", "Course 8 km", "", "Sortie longue"])
        XCTAssertEqual(HabitProgram.pasted("Lundi : Vélo\nMercredi : Repos.", over: week), ["Vélo", "Course 5 km", "", "Fractionné", "Course 8 km", "", "Sortie longue"],
                       "a day that is not given keeps its session")
        XCTAssertEqual(HabitProgram.pasted("Marche\nRepos\nMercure", over: HabitProgram.rest), ["Marche", "", "Mercure", "", "", "", ""], "no day named: from Monday")
        XCTAssertNil(HabitProgram.pasted("Lundi : course", over: week)); XCTAssertNil(HabitProgram.pasted("Course\n", over: week))
    }

    func testAnEmptyWeekIsRefusedAndALongSessionIsNeverCut() throws {
        var draft = HabitDraft(new: "Sport"); draft.kind = .plan
        XCTAssertNotNil(draft.problem)
        draft.week = ProgramWeekFields.typed("Lundi : \(String(repeating: "a", count: 90))\nMardi : Course", at: 4, in: draft.week)
        XCTAssertEqual(draft.week[0].count, 90); XCTAssertEqual(draft.week[1], "Course")
        XCTAssertEqual(draft.problem?.contains("Trop long de 30 lettres"), true, draft.problem ?? ""); XCTAssertNil(draft.habit(today: today))
        draft.week[0] = String(repeating: "a", count: 60); XCTAssertNil(draft.problem)
        let habit = try XCTUnwrap(draft.habit(today: today))
        XCTAssertTrue(habit.isValid); XCTAssertEqual(habit.target.weekdays, [1, 2]); XCTAssertEqual(habit.created, today)
        XCTAssertEqual(ProgramWeekFields.typed("Natation ", at: 2, in: week)[2], "Natation ", "a space can be typed")
    }

    /// The real field receives the real paste, from a pasteboard of the test: the member's own is never touched.
    func testAWeekPastedInTheFieldOfOneDayFillsThemAll() throws {
        final class Box: ObservableObject { @Published var week = HabitProgram.rest }
        struct Host: View {
            @ObservedObject var box: Box
            let today: HabitDay
            var body: some View { ProgramWeekFields(week: $box.week, proposal: .constant(nil), today: today).frame(width: 432) }
        }
        let box = Box(), host = NSHostingView(rootView: Host(box: box, today: today))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 432, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.alphaValue = 0
        defer { window.close() }
        func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        host.layoutSubtreeIfNeeded(); spin()
        func fields(_ view: NSView) -> [NSView] { (view is NSTextField || view is NSTextView ? [view] : []) + view.subviews.flatMap(fields) }
        let found = fields(host).filter { ($0 as? NSTextField)?.isEditable ?? ($0 as? NSTextView)?.isEditable ?? false }
        XCTAssertEqual(found.count, 7)
        XCTAssertTrue(window.makeFirstResponder(found[2])); spin()
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        let board = NSPasteboard(name: .init("goalong-test-" + UUID().uuidString)); defer { board.releaseGlobally() }
        board.clearContents(); board.setString("Lundi : Haut du corps\nMardi : Course 5 km\nMercredi : Natation\nJeudi : Fractionné\n", forType: .string)
        _ = editor.readSelection(from: board); spin()
        XCTAssertEqual(box.week, ["Haut du corps", "Course 5 km", "Natation", "Fractionné", "", "", ""])
        XCTAssertEqual(editor.string, "Natation", "the field under the cursor shows its day")
        editor.insertText(" libre", replacementRange: NSRange(location: 8, length: 0)); spin()
        XCTAssertEqual(box.week[2], "Natation libre")
        window.makeFirstResponder(nil); spin()
        XCTAssertEqual(box.week, ["Haut du corps", "Course 5 km", "Natation libre", "Fractionné", "", "", ""], "leaving the field writes nothing over it")
    }
}
#endif
