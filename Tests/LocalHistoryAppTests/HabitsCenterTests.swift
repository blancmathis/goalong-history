#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The file of the habits and what writes it. Everything in a throwaway folder.
@MainActor final class HabitsCenterTests: XCTestCase {
    private var directory: URL!
    private var now = HabitDay(key: "2026-10-23")!.start().addingTimeInterval(9 * 3_600)
    private var today: HabitDay { HabitDay(now) }

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("habits-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The store follows no symbolic link: `/var` is one.
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Habits")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    private var store: PageFileStore<HabitBook> { .init(directory: directory, name: "habits") }
    private var file: URL { directory.appendingPathComponent("habits.json") }
    private func center(reader: HabitsCenter.Reader? = nil) -> HabitsCenter { HabitsCenter(store: store, reader: reader, clock: { self.now }) }
    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() }

    func testNothingIsWrittenBeforeTheFirstHabit() {
        XCTAssertTrue(center().habits.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testASimpleHabitFromAnotherPage() throws {
        let center = center()
        XCTAssertTrue(center.createSimple(name: " Marcher dehors ", moment: "Après le déjeuner"))
        XCTAssertTrue(center.createSimple(name: "marcher dehors", moment: ""), "already there: the answer is yes, and there is one")
        XCTAssertFalse(center.createSimple(name: "  ", moment: "Le soir"))
        XCTAssertEqual(center.habits.count, 1)
        let habit = try XCTUnwrap(self.center().habits.first)
        XCTAssertEqual(habit.name, "Marcher dehors"); XCTAssertEqual(habit.anchor, "Après le déjeuner")
        XCTAssertEqual(habit.kind, .simple); XCTAssertEqual(habit.target.weekdays, Habit.everyDay); XCTAssertEqual(habit.created, today)
        HabitsCenter.gallery = center; defer { HabitsCenter.gallery = nil }
        XCTAssertTrue(HabitsLinks.createSimple(nom: "Au lit à 23 h", moment: "Le soir")); XCTAssertTrue(HabitsLinks.exists(nom: "au lit à 23 h"))
    }

    func testATickIsSavedAndTakenBack() throws {
        let center = center(); _ = center.createSimple(name: "Lire", moment: "")
        let id = center.habits[0].id
        center.toggle(id)
        XCTAssertEqual(center.digest.done, 1); XCTAssertEqual(center.digest.series, 1); XCTAssertEqual(center.digest.today?.total, 100)
        XCTAssertEqual(self.center().book.ticks(id), [today])
        center.toggle(id)
        XCTAssertEqual(center.digest.done, 0); XCTAssertTrue(self.center().book.ticks(id).isEmpty)
    }

    func testAPlannedWorkoutTicksTheHabitOfItsName() {
        let center = center(); _ = center.createSimple(name: "Haut du corps", moment: "")
        let id = center.habits[0].id
        HabitsCenter.gallery = center; defer { HabitsCenter.gallery = nil }
        let done = TrainingLinks.shared.plannedWorkoutDone
        done?("Jambes", now)
        XCTAssertTrue(center.book.ticks(id).isEmpty, "another name ticks nothing")
        done?("haut du corps", now); done?("Haut du corps", now)
        XCTAssertEqual(center.book.ticks(id), [today], "ticked once, never taken back")
    }

    func testADeletedHabitComesBackWithItsDays() {
        let center = center()
        for name in ["A", "B", "C"] { _ = center.createSimple(name: name, moment: "") }
        let id = center.habits[1].id
        center.toggle(id); center.delete(id)
        XCTAssertEqual(center.habits.map(\.name), ["A", "C"]); XCTAssertEqual(center.undo?.text, "« B » : supprimée.")
        center.toggle(center.habits[0].id)
        center.undo?.restore()
        XCTAssertEqual(center.habits.map(\.name), ["A", "B", "C"]); XCTAssertEqual(center.book.ticks(id), [today])
        XCTAssertEqual(center.digest.done, 2, "what was ticked since then stays")
    }

    func testTheDayChangesAtMidnight() {
        let center = center(); _ = center.createSimple(name: "Lire", moment: "")
        center.toggle(center.habits[0].id)
        now = now.addingTimeInterval(86_400)
        center.refresh()
        XCTAssertEqual(center.rules.today, today); XCTAssertEqual(center.digest.done, 0); XCTAssertEqual(center.digest.series, 1); XCTAssertEqual(center.digest.week, 100)
    }

    // MARK: The file

    func testTheCopyBeforeStaysAndTheFileIsForTheOwnerOnly() throws {
        let center = center(); _ = center.createSimple(name: "A", moment: ""); _ = center.createSimple(name: "B", moment: "")
        XCTAssertEqual(try names(), ["habits.json", "habits.previous.json"])
        for (path, mode) in [(directory!, 0o700), (file, 0o600)] {
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int, mode)
        }
    }

    func testADamagedFileIsKeptAsideAndThePreviousCopyRead() throws {
        let center = center(); _ = center.createSimple(name: "A", moment: ""); _ = center.createSimple(name: "B", moment: "")
        let damaged = Data("{\"version\":1,\"habits\":[".utf8)
        try damaged.write(to: file)
        let read = self.center()
        XCTAssertEqual(read.habits.map(\.name), ["A"]); XCTAssertNotNil(read.notice)
        let aside = try XCTUnwrap(names().first { $0.hasPrefix("habits.damaged-") })
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(aside)), damaged)
        XCTAssertTrue(read.createSimple(name: "C", moment: ""))
        XCTAssertEqual(self.center().habits.map(\.name), ["A", "C"]); XCTAssertTrue(try names().contains(aside))
    }

    func testTwoDamagedFilesAreBothKept() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for _ in 0..<2 { try Data("non".utf8).write(to: file); XCTAssertTrue(center().habits.isEmpty) }
        XCTAssertEqual(try names().filter { $0.hasPrefix("habits.damaged-") }.count, 2)
    }

    func testAFileOfALaterVersionIsNeitherReadNorWrittenOver() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let later = Data("{\"version\":2,\"habits\":\"autrement\"}".utf8)
        try later.write(to: file)
        let center = center()
        XCTAssertTrue(center.isReadOnly); XCTAssertFalse(center.createSimple(name: "A", moment: "")); XCTAssertNotNil(center.notice)
        XCTAssertThrowsError(try store.save(HabitBook()))
        XCTAssertEqual(try Data(contentsOf: file), later); XCTAssertEqual(try names(), ["habits.json"])
    }

    func testAWriteThatFailsChangesNothingAndSaysIt() throws {
        let center = center(); _ = center.createSimple(name: "A", moment: "")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        XCTAssertFalse(center.createSimple(name: "B", moment: "")); XCTAssertEqual(center.habits.map(\.name), ["A"]); XCTAssertNotNil(center.notice)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        XCTAssertTrue(center.createSimple(name: "B", moment: "")); XCTAssertNil(center.notice)
    }

    func testAFileThatIsALinkIsNotFollowed() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let other = directory.deletingLastPathComponent().appendingPathComponent("autre.json")
        try Data("{}".utf8).write(to: other)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        let center = center()
        XCTAssertTrue(center.isReadOnly); XCTAssertEqual(try Data(contentsOf: other), Data("{}".utf8))
    }

    // MARK: Measures

    private func day(_ kinds: [(GoalongLocalAnalytics.Kind, Double)], state: GoalongLocalAnalytics.State = .ready) -> GoalongLocalAnalytics.Day {
        var cursor = today.start(), segments: [GoalongLocalAnalytics.Segment] = []
        for (kind, minutes) in kinds {
            segments.append(.init(start: cursor, end: cursor.addingTimeInterval(minutes * 60), kind: kind, application: nil, bundleIdentifier: nil, host: nil))
            cursor = cursor.addingTimeInterval(minutes * 60)
        }
        return .init(date: today.start(), end: cursor, state: state, segments: segments, eventCount: segments.count, classifierVersions: [])
    }

    func testWhatADayGives() {
        let worked = HabitsCenter.reading(day([(.work, 90), (.unclassified, 20), (.idle, 10)]), sessions: [], now: now)
        XCTAssertEqual(worked.work, .init(value: 90, unseen: 20)); XCTAssertEqual(worked.sessions, .init(value: 0))
        let nothing = HabitsCenter.reading(day([], state: .noSource), sessions: [], now: now)
        XCTAssertNil(nothing.work); XCTAssertNil(nothing.sessions, "Goalong was not there: no session is not zero")
        XCTAssertNil(HabitsCenter.reading(day([(.unobserved, 600)]), sessions: [], now: now).work)
        XCTAssertNil(HabitsCenter.reading(day([(.work, 90)]), sessions: nil, now: now).sessions, "an unreadable file")
    }

    /// A session counts from 15 minutes of work, its breaks left out.
    func testASessionCountsFromFifteenMinutes() {
        func session(_ minutes: Double) -> FocusSession {
            let start = today.start().addingTimeInterval(8 * 3_600)
            return FocusSession(intent: "Écrire", mode: FocusMode(kind: .free), startedAt: start,
                                events: [.init(kind: .start, at: start), .init(kind: .stop, at: start.addingTimeInterval(minutes * 60), reason: .member)])
        }
        XCTAssertEqual(HabitsCenter.reading(day([], state: .noSource), sessions: [session(14), session(15), session(50)], now: now).sessions, .init(value: 2))
    }

    func testAFinishedDayIsReadOnceAndNoHabitReadsNothing() async throws {
        actor Reads { var days: [HabitDay] = []; func add(_ day: HabitDay) { days.append(day) } }
        let reads = Reads()
        let center = center(reader: { day, _ in await reads.add(day); return .init(work: .init(value: 120), sessions: .init(value: 1)) })
        _ = center.createSimple(name: "Lire", moment: "")
        var count = await reads.days.count
        XCTAssertEqual(count, 0, "a ticked habit needs no measure")
        center.save(.time("Travail", minutes: 60, days: Habit.everyDay, from: today - 3))
        try await settle(center)
        count = await reads.days.count
        XCTAssertEqual(count, HabitsCenter.window)
        XCTAssertEqual(center.rules.streak(center.habits[1]), .init(days: 4))
        center.refresh(); try await settle(center)
        count = await reads.days.count
        XCTAssertEqual(count, HabitsCenter.window + 1, "only today again")
    }
    private func settle(_ center: HabitsCenter) async throws {
        for _ in 0..<400 where !center.rules.measures.isLoaded || HabitsCenter.inFlight > 0 { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(HabitsCenter.inFlight, 0)
    }

    // MARK: The app

    func testThePageExistsOnlyInTheNewInterface() throws {
        XCTAssertEqual(DashboardSection.habits.simpleTitle, "Habitudes"); XCTAssertEqual(DashboardSection.habits.sidebarParent, .habits)
        XCTAssertTrue(DashboardSection.habits.keepsPage); XCTAssertFalse(DashboardSection.habits.isSecondary)
        XCTAssertFalse(DashboardSection.sidebarSections(modules: Set(GoalongModule.allCases)).contains(.habits))
        XCTAssertEqual(GoalongNewInterface.resumed(.habits, on: false), .overview); XCTAssertEqual(GoalongNewInterface.resumed(.habits, on: true), .habits)
    }

    /// D24: the ideas leave as soon as the person writes their own words.
    func testTheIdeasAreForAnEmptyName() {
        XCTAssertTrue(HabitEditor.showsIdeas("")); XCTAssertTrue(HabitEditor.showsIdeas("  ")); XCTAssertTrue(HabitEditor.showsIdeas(HabitEditor.ideas[1]), "one idea can replace another")
        XCTAssertFalse(HabitEditor.showsIdeas("Lire 20 pages"))
    }
}
#endif
