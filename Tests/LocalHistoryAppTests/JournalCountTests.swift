#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Compte pour » in Journal › Jour: what a choice changes, and what it leaves alone.
@MainActor final class JournalCountTests: XCTestCase {
    private typealias Segment = GoalongLocalAnalytics.Segment
    private var calendar: Calendar { .current }
    private var midnight: Date { calendar.date(from: DateComponents(year: 2026, month: 7, day: 17))! }
    private var folder = URL(fileURLWithPath: "/dev/null")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("counts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func store() -> GoalongWorkStore {
        GoalongWorkStore(fileURL: folder.appendingPathComponent("work.json"), definition: { GoalongWorkDefinition(goals: "Atlas") }, committedTasks: { [] })
    }
    /// (application, site, window, minutes), one after the other from 09:00, classified by the store like the app does.
    private func day(_ visits: [(app: String, host: String?, key: String?, minutes: Double)], _ verdicts: GoalongWorkVerdicts) -> JournalDay {
        var minute = 540.0
        let segments = visits.map { visit -> Segment in
            defer { minute += visit.minutes }
            return Segment(start: midnight.addingTimeInterval(minute * 60), end: midnight.addingTimeInterval((minute + visit.minutes) * 60),
                           kind: .unclassified, application: visit.app, bundleIdentifier: "fixture." + visit.app, host: visit.host, contextKey: visit.key)
        }
        return JournalDay(GoalongLocalAnalytics.Day(date: midnight, end: midnight.addingTimeInterval(86_400), state: .ready, segments: segments,
                                                    eventCount: 1, classifierVersions: []).applying(verdicts))
    }
    private let visits: [(app: String, host: String?, key: String?, minutes: Double)] = [
        ("Figma", nil, "accueil", 20), ("Discord", nil, "salon", 2), ("Figma", nil, "bouton", 10), ("Finder", nil, "dossier", 0.5), ("Figma", nil, "accueil", 10),
        ("Notes", nil, "idees", 12), ("Safari", "exemple.fr", "revue", 14), ("Figma", nil, "autre", 15),
    ]
    private let answered = GoalongWorkVerdicts(["accueil": .init(verdict: .work, task: "Atlas"), "bouton": .init(verdict: .work, task: "Atlas"),
                                                "salon": .init(verdict: .other, byOwner: true), "autre": .init(verdict: .other)])

    func testARowChangesItsOwnWindowsAndNotItsDetours() throws {
        let day = day(visits, answered), block = try XCTUnwrap(day.blocks.blocks.first)
        XCTAssertEqual(block.task, "Atlas")
        let count = try XCTUnwrap(JournalCount(block, day: day, verdicts: answered))
        XCTAssertEqual(count.windows.map(\.key), ["accueil", "bouton"], "Neither Discord nor the few seconds lent by Finder")
        XCTAssertEqual(count.choice, .work(task: "Atlas"))
        XCTAssertEqual(count.place?.target, "fixture.figma"); XCTAssertEqual(count.place?.visits, 4)
        let discord = try XCTUnwrap(block.visits.first { $0.application == "Discord" })
        let one = try XCTUnwrap(JournalCount(discord, day: day))
        XCTAssertEqual(one.windows.map(\.key), ["salon"]); XCTAssertEqual(one.choice, .other)
    }

    /// « Classer » in the header, and « Classer ces apps… » in the menu of a row of several things.
    func testTheSheetIsOfferedWhileAnApplicationOrASiteIsLeft() throws {
        let short = ["Notes", "Mail", "Figma", "Finder"].map { (app: $0, host: String?.none, key: String?.some($0), minutes: 1.0) }
        let grey = day(short, .init()), row = try XCTUnwrap(grey.blocks.blocks.first(where: \.isMixed))
        XCTAssertNotNil(grey.toClassify)
        XCTAssertEqual(JournalCount(row, day: grey, verdicts: .init())?.isSeveralToClassify, true)

        let all = GoalongWorkVerdicts(["Notes": .init(verdict: .other, byOwner: true), "Mail": .init(verdict: .other, byOwner: true),
                                       "Figma": .init(verdict: .other, byOwner: true), "Finder": .init(verdict: .other, byOwner: true)])
        let done = day(short, all)
        XCTAssertNil(done.toClassify, "Nothing is left: no button")
        XCTAssertFalse(done.blocks.blocks.contains { JournalCount($0, day: done, verdicts: all)?.isSeveralToClassify == true })
        let one = day([("Notes", nil, "idees", 20)], .init()), only = try XCTUnwrap(one.blocks.blocks.first)
        XCTAssertNotNil(one.toClassify); XCTAssertEqual(JournalCount(only, day: one, verdicts: .init())?.isSeveralToClassify, false)
    }

    func testAChoiceReachesTheWindowsOfTheRowOnly() throws {
        let store = store(), day = day(visits, answered), block = try XCTUnwrap(day.blocks.blocks.first)
        try XCTUnwrap(JournalCount(block, day: day, verdicts: answered)).apply(.other, always: false, day: midnight, titles: ["accueil": "Accueil v3"], store: store)
        XCTAssertEqual(store.verdicts.contexts.mapValues(\.verdict), ["accueil": .other, "bouton": .other])
        XCTAssertTrue(store.verdicts.rules.isEmpty)
        XCTAssertEqual(store.corrections.map(\.label.title), ["Accueil v3", nil])
        XCTAssertEqual(self.store().verdicts, store.verdicts, "Kept on the disk")
    }

    func testAlwaysHoldsForEveryVisitOfTheApplicationEvenAnsweredOnes() throws {
        let store = store(), label = GoalongWorkContext.Label(application: "Figma", bundleIdentifier: "fixture.Figma", host: nil, title: nil)
        store.correct(key: "accueil", label: label, verdict: .work, task: "Atlas", day: "2026-07-16")
        store.correct(key: "autre", label: label, verdict: .other, task: nil, day: "2026-07-16")
        // « bouton » has no answer: only the rule can classify it.
        let before = day(visits, store.verdicts), block = try XCTUnwrap(before.blocks.blocks.first)
        let count = try XCTUnwrap(JournalCount(block, day: before, verdicts: store.verdicts))
        count.apply(.work(task: " Atlas "), always: true, day: midnight, titles: [:], store: store)
        XCTAssertTrue(count.hasRule(store.verdicts.rules))
        let after = day(visits, store.verdicts)
        let figma = after.blocks.blocks.flatMap(\.visits).filter { $0.application == "Figma" }
        XCTAssertEqual(figma.count, 4); XCTAssertTrue(figma.allSatisfy { $0.kind == .work && $0.task == "Atlas" })
        XCTAssertEqual(after.blocks.activeSeconds, before.blocks.activeSeconds, accuracy: 0.001)

        let again = try XCTUnwrap(JournalCount(try XCTUnwrap(after.blocks.blocks.first), day: after, verdicts: store.verdicts))
        again.stopAlways(day: midnight, titles: [:], store: store)
        XCTAssertFalse(again.hasRule(store.verdicts.rules))
        XCTAssertEqual(day(visits, store.verdicts).blocks.blocks.first?.task, "Atlas", "The row keeps what it counts for")
    }

    func testAnAnswerNeverReachesADetourOfTheSameKind() throws {
        let store = store(), day = day([("Figma", nil, "accueil", 20), ("Discord", nil, "salon", 2), ("Figma", nil, "bouton", 10)], .init())
        let count = try XCTUnwrap(JournalCount(try XCTUnwrap(day.blocks.blocks.first), day: day, verdicts: .init()))
        XCTAssertEqual(count.windows.map(\.key), ["accueil", "bouton"], "Nobody classified Discord either: it is still a detour")
        XCTAssertEqual(count.onlyPlace, "Figma"); XCTAssertEqual(JournalCountMenu.reach(count), "Vaut pour Figma seulement. Le reste du bloc ne change pas.")
        count.apply(.work(task: nil), always: false, day: midnight, titles: [:], store: store)
        XCTAssertEqual(Set(store.verdicts.contexts.keys), ["accueil", "bouton"])
    }

    func testAMixedRowAnswersForItsLongestPlaceOnly() throws {
        let day = day([("Mail", nil, "boite", 1), ("Mail", nil, "reponse", 0.9), ("Finder", nil, "dossier", 1), ("Notes", nil, "idees", 1.5)], .init())
        let block = try XCTUnwrap(day.blocks.blocks.first); XCTAssertTrue(block.isMixed)
        let count = try XCTUnwrap(JournalCount(block, day: day, verdicts: .init()))
        XCTAssertEqual(count.windows.map(\.key), ["boite", "reponse"]); XCTAssertEqual(count.onlyPlace, "Mail"); XCTAssertEqual(count.place?.target, "fixture.mail")
        let alone = try XCTUnwrap(JournalCount(try XCTUnwrap(block.visits.first), day: day)); XCTAssertNil(alone.onlyPlace)
    }

    func testAlwaysNamesItsPlaceAndCountsVisits() throws {
        let day = day([("Safari", "exemple.fr", "a", 10), ("Notes", nil, "b", 10), ("Safari", "exemple.fr", "c", 10)], .init())
        let place = try XCTUnwrap(JournalCount(try XCTUnwrap(day.blocks.blocks.first), day: day, verdicts: .init())?.place)
        XCTAssertEqual(JournalCountMenu.alwaysTitle(place), "Toujours pour exemple.fr")
        XCTAssertEqual(JournalCountMenu.alwaysNote(place, isToday: false), "\(GoalongUIFormat.count(2, "visite")) ce jour-là")
        XCTAssertTrue(JournalCountMenu.alwaysNote(place, isToday: true).hasSuffix("visites aujourd’hui"))
    }

    func testABrowserHasNoAlwaysButASiteHas() throws {
        let day = day([("Safari", "www.exemple.fr", "a", 10), ("Notes", nil, "b", 10), ("Safari", "exemple.fr", "c", 10), ("Mail", nil, "d", 10), ("Safari", nil, "e", 10)], .init())
        func place(_ key: String) throws -> JournalCount.Place? {
            try XCTUnwrap(JournalCount(try XCTUnwrap(day.blocks.blocks.flatMap(\.visits).first { $0.contextKey == key }), day: day)).place
        }
        XCTAssertEqual(try place("a")?.target, "exemple.fr"); XCTAssertEqual(try place("a")?.visits, 2); XCTAssertEqual(try place("a")?.scope, .site)
        XCTAssertNil(try place("e"), "« Toujours pour Safari » would decide for every site")
    }

    func testRowsToCheckGoRound() {
        let day = day(visits, answered), rows = JournalToCheck.rows(day)
        XCTAssertEqual(rows.count, 2); XCTAssertEqual(JournalToCheck.title(rows.count), "2 blocs à vérifier"); XCTAssertEqual(JournalToCheck.title(1), "1 bloc à vérifier")
        XCTAssertEqual(JournalToCheck.next(after: nil, in: rows), rows[0]); XCTAssertEqual(JournalToCheck.next(after: rows[0], in: rows), rows[1])
        XCTAssertEqual(JournalToCheck.next(after: rows[1], in: rows), rows[0])
        XCTAssertEqual(JournalToCheck.next(after: rows[0], in: [rows[1]]), rows[1], "The one just answered is gone")
        XCTAssertNil(JournalToCheck.next(after: rows[0], in: []))
        XCTAssertTrue(JournalToCheck.rows(self.day([("Notes", nil, nil, 10)], .init())).isEmpty, "A window without a name cannot be answered")
    }

    func testTheMenuKeepsTheCurrentTask() {
        let tasks = (1...12).map { "Tâche \($0)" }
        XCTAssertEqual(JournalCountMenu.shown(tasks, current: nil), Array(tasks.prefix(8)))
        XCTAssertEqual(JournalCountMenu.shown(tasks, current: "Tâche 12"), ["Tâche 12"] + tasks.prefix(7))
        XCTAssertEqual(JournalCountMenu.shown([], current: nil), [])
    }
}
#endif
