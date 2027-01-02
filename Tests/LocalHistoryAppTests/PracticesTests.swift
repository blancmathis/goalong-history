#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// T-portage, lot C5: « Bonnes pratiques ».
@MainActor final class PracticesTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("practices-" + UUID().uuidString)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder!) }
    }
    private func store() -> PracticeStore { let folder = folder!; let store = PracticeStore(folder: { folder }); store.reload(); return store }
    private var fileURL: URL { folder.appendingPathComponent("state.json") }
    private func practice(_ id: String) throws -> Practice { try XCTUnwrap(Practice.find(id)) }

    func testTheCatalogueIsWhole() {
        let all = PracticeCatalog.all
        XCTAssertEqual(all.count, 44)
        XCTAssertEqual(Set(all.map(\.id)).count, 44)
        XCTAssertEqual(all.filter(\.top).count, 3)
        for practice in all {
            for text in [practice.title, practice.todo, practice.change, practice.level, practice.limit, practice.study] {
                XCTAssertFalse(text.trimmingCharacters(in: .whitespaces).isEmpty, practice.id)
            }
            XCTAssertTrue((1...3).contains(practice.proof), practice.id)
            XCTAssertFalse(practice.gain.hasSuffix("."), practice.id)
            if case .practice(let other) = practice.action { XCTAssertNotNil(Practice.find(other), practice.id) }
        }
        for topic in Practice.Topic.allCases { XCTAssertFalse(PracticeOrder.topic(topic, weak: false) { _ in .none }.isEmpty) }
    }

    /// The mock-up's examples are not the member's life.
    func testNoSampleTextOfTheMockUpIsLeft() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LocalHistoryApp/Practices")
        let files = try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 3)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for sample in ["Discord", "7 900", "la boxe jeudi"] { XCTAssertFalse(text.contains(sample), "\(file.lastPathComponent): \(sample)") }
        }
    }

    func testOnlyTheStudiesOfTheCatalogueOpen() throws {
        for practice in PracticeCatalog.all {
            XCTAssertEqual(GoalongWorkspaceOpenPolicy.permits(try XCTUnwrap(practice.studyURL), purpose: .documentation),
                           GoalongBuildCapabilities.permitsHTTPWorkspaceOpening, practice.id)
        }
        for refused in ["https://pubmed.ncbi.nlm.nih.gov/", "https://pubmed.ncbi.nlm.nih.gov/?term=sleep", "https://pubmed.ncbi.nlm.nih.gov/123/?x=1",
                        "https://pubmed.ncbi.nlm.nih.gov/123/#a", "http://pubmed.ncbi.nlm.nih.gov/123/", "https://ncbi.nlm.nih.gov/123/",
                        "https://pubmed.ncbi.nlm.nih.gov/123/../search/"] {
            XCTAssertFalse(GoalongWorkspaceOpenPolicy.permits(try XCTUnwrap(URL(string: refused)), purpose: .documentation), refused)
        }
    }

    /// Without another lot's page, a button is absent; with it, every practice leads somewhere.
    func testEveryActionLeadsToAPageThatExists() throws {
        var opened: [String] = []
        let full = PracticesLinks(openHabits: { opened.append("habits") }, openGoals: { opened.append("goals") }, openWeekReview: { opened.append("week") },
                                  openMonthReview: { opened.append("month") }, openFood: { opened.append("food") }, openBreathing: { opened.append("breathing") })
        for practice in PracticeCatalog.all {
            guard case .page(let page) = practice.action else { continue }
            let before = opened.count
            if let target = PracticeTarget.of(page, links: full, select: { opened.append($0.rawValue) }) {
                target.open()
                XCTAssertEqual(opened.count, before + 1, practice.id)
            } else { XCTFail("no page for \(practice.id)") }
            for missing in [Practice.Page.food, .breathing, .goals, .habits] where missing == page {
                XCTAssertNil(PracticeTarget.of(page, links: PracticesLinks(), select: { _ in }), practice.id)
            }
        }
        XCTAssertEqual(PracticeTarget.of(.weekReview, links: PracticesLinks(), select: { _ in })?.label, "Ouvrir le Journal")
    }

    func testTheThreeCardsOfTheFirstDayThenAfterARefusal() throws {
        let store = store()
        func cards(measured: Set<String> = []) -> [String] {
            PracticeOrder.cards(measured: measured) { store.status($0, links: PracticesLinks()) }.map(\.id)
        }
        XCTAssertEqual(cards(), ["bed", "todo", "internet"])
        XCTAssertEqual(cards(measured: ["steps"]), ["steps", "bed", "todo"])
        store.refuse(try practice("bed"))
        XCTAssertEqual(Array(cards().prefix(2)), ["todo", "internet"])
        XCTAssertFalse(cards().contains("bed"))
        XCTAssertEqual(PracticeOrder.topic(.sleep, weak: false) { store.status($0, links: PracticesLinks()) }.last?.id, "bed", "at the end, never hidden")
        store.allow(try practice("bed"))
        XCTAssertEqual(cards(), ["bed", "todo", "internet"])
    }

    func testTwoClicksCreateOneHabitAndADeletedOneLeaves() throws {
        var habits: [String] = []
        let links = PracticesLinks(createHabit: { name, _ in habits.append(name); return true }, hasHabit: { habits.contains($0) },
                                   removeHabit: { name in habits.removeAll { $0 == name }; return true })
        let store = store(), todo = try practice("todo")
        store.startTrying(todo, links: links, now: Date(timeIntervalSince1970: 1_800_000_000))
        store.startTrying(todo, links: links, now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(habits.count, 1)
        XCTAssertEqual(store.status(todo, links: links), .trying)
        XCTAssertEqual(self.store().status(todo, links: links), .trying, "kept in the file")
        XCTAssertEqual(PracticeOrder.started { store.status($0, links: links) }.map(\.id), ["todo"])
        habits = []
        XCTAssertEqual(store.status(todo, links: links), .none, "deleted in Habitudes")
        store.startTrying(todo, links: links, now: Date(timeIntervalSince1970: 1_800_000_000))
        store.stopTrying(todo, links: links)
        XCTAssertTrue(habits.isEmpty); XCTAssertEqual(store.status(todo, links: links), .none)
        guard case .habit(let own, _) = todo.action else { return XCTFail("a practice with a habit") }
        habits = [own]
        store.startTrying(todo, links: links, now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(store.status(todo, links: links), .trying)
        store.stopTrying(todo, links: links)
        XCTAssertEqual(habits, [own], "the member had it before: it stays"); XCTAssertEqual(store.status(todo, links: links), .none)
        habits = []
        let refusing = PracticesLinks(createHabit: { _, _ in false })
        store.startTrying(todo, links: refusing, now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(store.status(todo, links: refusing), .none); XCTAssertNotNil(store.notice)
    }

    /// « Essai, encore N jours », then a question that stays until it is answered.
    func testTheTwoWeeksAreToldThenAsked() throws {
        let store = store(), todo = try practice("todo"), links = PracticesLinks(createHabit: { _, _ in true }, hasHabit: { _ in false })
        guard case .habit(let name, _) = todo.action else { return XCTFail("a practice with a habit") }
        let start = HabitDay(number: 20_000), noon = start.start().addingTimeInterval(43_200)
        store.startTrying(todo, links: links, now: noon)
        let habit = Habit.simple(name, from: start)
        XCTAssertEqual(store.trial(habit, today: start)?.text, "Essai, encore 14 jours")
        XCTAssertEqual(store.trial(habit, today: start + 13)?.text, "Essai, encore 1 jour")
        XCTAssertEqual(store.trial(habit, today: start + 14)?.isOver, true)
        XCTAssertEqual(store.trial(habit, today: start + 90)?.isOver, true, "no answer: the question stays")
        XCTAssertNil(store.trial(.simple(name, from: start + 20), today: start + 21), "written again later: not the one tried")
        XCTAssertNil(store.trial(.simple("Autre chose", from: start), today: start))
        let over = try XCTUnwrap(store.trial(habit, today: start + 14)), back = try XCTUnwrap(store.keep(over))
        XCTAssertNil(store.trial(habit, today: start + 14)); XCTAssertNil(self.store().trial(habit, today: start + 15), "kept in the file")
        back(); XCTAssertEqual(store.trial(habit, today: start + 14), over)
        let again = store.end(over)
        XCTAssertNil(store.trial(habit, today: start + 14)); again(); XCTAssertEqual(store.trial(habit, today: start + 14), over)
        let own = self.store(), had = PracticesLinks(createHabit: { _, _ in true }, hasHabit: { _ in true })
        own.stopTrying(todo, links: PracticesLinks(removeHabit: { _ in true }))
        own.startTrying(todo, links: had, now: noon)
        XCTAssertNil(own.trial(habit, today: start), "the member had it before")
    }

    /// « Arrêter » asks nothing any more, and erases nothing.
    func testAStoppedHabitKeepsItsDays() throws {
        let start = HabitDay(number: 20_000)
        var today = start + 14
        // The store follows no symbolic link, and `resolvingSymlinksInPath` leaves « /var » as it is.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let real = try XCTUnwrap(realpath(folder.path, nil)); defer { free(real) }
        let directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Habits")
        func center() -> HabitsCenter {
            HabitsCenter(store: .init(directory: directory, name: "habits"), clock: { today.start().addingTimeInterval(43_200) })
        }
        let habits = center(), habit = Habit.simple("Écrire la liste", from: start)
        XCTAssertTrue(habits.save(habit))
        habits.change { $0.set(habit.id, on: start, done: true); $0.set(habit.id, on: start + 1, done: true) }
        let hold = UntilLinks.holdRefusal
        defer { UntilLinks.holdRefusal = hold }
        UntilLinks.holdRefusal = { _, _ in "Une règle attend cette habitude." }
        XCTAssertFalse(habits.stop(habit.id)); XCTAssertEqual(habits.refusal, "Une règle attend cette habitude."); XCTAssertEqual(habits.habits.count, 1)
        UntilLinks.holdRefusal = nil
        var undone = false
        XCTAssertTrue(habits.stop(habit.id) { undone = true })
        XCTAssertTrue(habits.habits.isEmpty); XCTAssertEqual(habits.stoppedHabits.map(\.stopped), [start + 14])
        XCTAssertEqual(habits.rules.day.due, 0); XCTAssertEqual(habits.book.ticks(habit.id), [start, start + 1])
        XCTAssertEqual(center().stoppedHabits.map(\.id), [habit.id], "kept in the file")
        habits.undo?.restore()
        XCTAssertTrue(undone); XCTAssertEqual(habits.habits, [habit])
        XCTAssertTrue(habits.stop(habit.id))
        today = start + 20
        habits.refresh()
        XCTAssertTrue(habits.createSimple(name: "écrire la liste", moment: ""), "the same habit again, not a second one")
        XCTAssertEqual(habits.book.habits.count, 1)
        let back = try XCTUnwrap(habits.habits.first)
        XCTAssertFalse(habits.rules.isMiss(back, start + 16), "stopped that day: not missed")
        XCTAssertTrue(habits.rules.isMiss(back, start + 5)); XCTAssertTrue(habits.rules.isDue(back, start + 20))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(habit), as: UTF8.self).contains("stops"), "nothing more in the file of a habit never stopped")
    }

    /// Looking at the page writes nothing; an unreadable file is kept aside, never replaced.
    func testTheFileIsKeptWhateverItHolds() throws {
        XCTAssertEqual(store().state, PracticeState())
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let first = store()
        first.refuse(try practice("bed")); first.refuse(try practice("todo"))
        try Data("{ broken".utf8).write(to: fileURL)
        let damaged = store()
        XCTAssertEqual(damaged.notice, PracticeStore.damagedText)
        XCTAssertEqual(damaged.state.refused, ["bed"], "the copy before the last change")
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "{ broken", "reading writes nothing")
        damaged.refuse(try practice("internet"))
        XCTAssertEqual(store().state.refused, ["bed", "internet"])
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { (try? String(contentsOf: $0, encoding: .utf8)) == "{ broken" }
        XCTAssertEqual(kept.count, 1)
    }

    /// « Toi » exists for the steps only, and only with a real week of them.
    func testStepsNeedAWeekOfDays() throws {
        XCTAssertNil(PracticeSteps.average(of: Array(repeating: 9_000, count: 6)))
        XCTAssertEqual(PracticeSteps.average(of: Array(repeating: 5_432, count: 7)), 5_400)
        XCTAssertNil(PracticeSteps.average(root: folder, now: Date(timeIntervalSince1970: 1_800_000_000)))
        let store = store(), steps = try practice("steps")
        XCTAssertEqual(store.status(steps, links: PracticesLinks(), steps: 5_400), .none)
        XCTAssertEqual(store.status(steps, links: PracticesLinks(), steps: 7_000), .doing)
    }
}
#endif
