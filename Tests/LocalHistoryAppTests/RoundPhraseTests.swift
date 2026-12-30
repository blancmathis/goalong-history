#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Tous les 12 jours » (T-portage L3): the rhythm in a sentence, its days, and the first list of steps.
@MainActor final class RoundPhraseTests: XCTestCase {
    private var directory: URL!
    private var now = HabitDay(key: "2026-10-20")!.start().addingTimeInterval(9 * 3_600)
    private var today: HabitDay { HabitDay(now) }

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("phrases-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Habits")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
    private func center() -> RoundsCenter { RoundsCenter(store: .init(directory: directory, name: "rounds"), clock: { self.now }) }

    // MARK: The sentence

    func testTheRhythmIsReadWhereverItIs() {
        let known: [(String, Int, String)] = [
            ("sortir une app tous les 12 jours", 12, "Sortir une app"), ("Tous les 12 jours, je sors une app", 12, "Sors une app"),
            ("sortir tous les douze jours une app", 12, "Sortir une app"), ("Changer les draps toutes les 2 semaines", 14, "Changer les draps"),
            ("TOUTES LES TROIS SEMAINES : appeler", 21, "Appeler"), ("Payer le loyer tous les mois", 30, "Payer le loyer"),
            ("Écrire tous les dix-huit jours.", 18, "Écrire"), ("Courir un jour sur deux", 2, "Courir"), ("tous les 12 jours", 12, ""),
            ("Trier tous les 120 jours", 120, "Trier"), ("Trier tous les vingt et un jours", 21, "Trier"), ("Trier tous les trente-deux jours", 32, "Trier"),
            ("Trier tous les soixante et onze jours", 71, "Trier"), ("Trier tous les soixante-dix jours", 70, "Trier"), ("Courir un jour sur vingt-et-un", 21, "Courir"),
            ("Trier tous les quatre-vingt-dix jours", 90, "Trier"), ("Trier et ranger tous les deux jours", 2, "Trier et ranger"),
        ]
        for (text, every, name) in known { XCTAssertEqual(RoundPhrase.read(text), RoundPhrase.Found(every: every, name: name), text) }
    }
    func testWhatIsNotARhythmStaysAHabit() {
        for text in ["", "Lire", "Lire tous les jours", "Appeler toutes les semaines", "Lire tous les matins", "Marcher un jour sur un", "Faire 12 jours de sport",
                     "Tous les 0 jours", "Tous les quelques jours", "Relire tous les 12 journaux", "Voir tous les 1 jours"] {
            XCTAssertNil(RoundPhrase.read(text), text)
        }
    }
    func testTheFieldTakesANumberOrWords() {
        for (text, days) in [("12", 12), (" 12 jours ", 12), ("12j", 12), ("2 semaines", 14), ("douze", 12), ("1 mois", 30), ("tous les 9 jours", 9), ("1", 1), ("400", 400)] {
            XCTAssertEqual(RoundPhrase.days(text), days, text)
        }
        for text in ["", "souvent", "-3", "1,5", "12 heures"] { XCTAssertNil(RoundPhrase.days(text), text) }
    }
    func testASentenceMakesTheRoundOrTheSheetAsks() {
        let center = center()
        XCTAssertFalse(center.make(.init(every: 12, name: ""))); XCTAssertFalse(center.make(.init(every: 120, name: "Trier"))); XCTAssertTrue(center.rounds.isEmpty)
        XCTAssertTrue(center.make(.init(every: 12, name: "Sortir une app")))
        XCTAssertEqual(center.rounds.map(\.every), [12]); XCTAssertEqual(center.rounds[0].start, today); XCTAssertEqual(center.unfolded, center.rounds[0].id)
        XCTAssertEqual(self.center().rounds, center.rounds, "it is written")
    }

    // MARK: Every 12 days

    /// The hour goes back on 25 October 2026 and forward on 28 March 2027; months of 28, 29, 30 and 31 days, and a new year.
    func testTwelveDaysAreTwelveDaysWhateverTheClockAndTheMonth() throws {
        var paris = Calendar(identifier: .gregorian); paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        for (start, last, next) in [("2026-10-20", "2026-10-31", "2026-11-01"), ("2027-03-20", "2027-03-31", "2027-04-01"), ("2026-12-27", "2027-01-07", "2027-01-08"),
                                    ("2027-02-20", "2027-03-03", "2027-03-04"), ("2028-02-20", "2028-03-02", "2028-03-03")] {
            let round = Round(name: "Sortir une app", every: 12, start: HabitDay(key: start)!)
            let parts = start.split(separator: "-").compactMap { Int($0) }
            let midnight = try XCTUnwrap(paris.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])))
            for offset in 0..<12 {
                let day = try XCTUnwrap(paris.date(byAdding: .day, value: offset, to: midnight)), end = try XCTUnwrap(paris.date(byAdding: .day, value: offset + 1, to: midnight))
                for moment in [day, end.addingTimeInterval(-1)] {
                    let look = RoundRules(book: RoundBook(rounds: [round]), today: HabitDay(moment, calendar: paris)).look(round)
                    XCTAssertEqual(look.day, offset + 1, "\(start) + \(offset)"); XCTAssertEqual(look.end.key, last)
                }
            }
            XCTAssertEqual((round.start + 12).key, next)
        }
    }
    func testTheNextOneBeginsTwelveDaysLaterAcrossTheChangeOfHour() {
        let center = center()
        XCTAssertTrue(center.make(.init(every: 12, name: "Changer les draps")))
        center.toggle(center.rounds[0].id)
        now = HabitDay(key: "2026-10-31")!.start().addingTimeInterval(86_340); center.refresh()
        XCTAssertEqual(center.rounds[0].number, 1)
        now = now.addingTimeInterval(60); center.refresh()
        XCTAssertEqual(center.rounds[0].number, 2); XCTAssertEqual(center.rounds[0].start.key, "2026-11-01"); XCTAssertNil(center.rounds[0].closed)
    }

    // MARK: The first list

    func testAListIsOfferedOnlyForWhatItKnows() {
        for (name, what) in [("Sortir une app", "une app"), ("Publier une VIDÉO", "une vidéo"), ("Écrire l’article du mois", "un texte"), ("Jeux à finir", "une app")] {
            XCTAssertEqual(RoundReadyList.matching(name)?.what, what, name)
        }
        for name in ["Changer les draps", "Appeler", "Postuler", "Applaudir", ""] { XCTAssertNil(RoundReadyList.matching(name), name) }
        for list in RoundReadyList.all { XCTAssertEqual(Round.lines(list.steps.joined(separator: "\n")), list.steps, "each line is one step, as it is written") }
    }
    func testTheListIsAddedOnlyByThePersonAndRefusedForGood() throws {
        let center = center()
        XCTAssertTrue(center.make(.init(every: 12, name: "Sortir une app"))); XCTAssertTrue(center.make(.init(every: 9, name: "Publier une vidéo")))
        let app = center.rounds[0].id, video = center.rounds[1].id
        XCTAssertNotNil(RoundReadyList.offered(center.rounds[0])); XCTAssertTrue(center.rounds[0].steps.isEmpty)
        center.refuseList(video)
        let read = self.center()
        XCTAssertNil(RoundReadyList.offered(read.rounds[1])); XCTAssertNotNil(RoundReadyList.offered(read.rounds[0]))
        XCTAssertTrue(read.rounds[1].steps.isEmpty); XCTAssertTrue(read.rounds[1].isValid)
        let changed = Array(try XCTUnwrap(RoundReadyList.offered(read.rounds[0])).steps.dropLast()) + ["Me reposer"]
        XCTAssertTrue(read.add(changed.joined(separator: "\n"), to: app))
        XCTAssertEqual(read.rounds[0].steps.map(\.name), changed); XCTAssertNil(RoundReadyList.offered(read.rounds[0]))
        XCTAssertEqual(read.rules.look(read.rounds[0]).items.last?.at, 12)
    }
}
#endif
