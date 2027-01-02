#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// Habits written in a sentence, one after the other, and counted by the person (T-portage R8a-1).
@MainActor final class HabitsWritingTests: XCTestCase {
    private var root: URL!
    private let today = HabitDay(key: "2027-01-02")!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("habits-writing-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    private func center() -> HabitsCenter {
        HabitsCenter(store: .init(directory: root.appendingPathComponent("Habits"), name: "habits"), clock: { self.today.start().addingTimeInterval(36_000) })
    }
    private func read(_ text: String) -> HabitPhrase.Found { HabitPhrase.read(text, today: today) }

    // MARK: Sentences

    func testASentenceSaysItsLengthItsDaysAndItsMoment() {
        XCTAssertEqual(read("lire 20 minutes chaque soir"), .init(name: "Lire", kind: .time, minutes: 20, anchor: "Le soir"))
        XCTAssertEqual(read("courir 3 fois par semaine"), .init(name: "Courir", kind: .count, times: 3, per: .week))
        XCTAssertEqual(read("je médite dix minutes tous les jours"), .init(name: "Médite", kind: .time, minutes: 10))
        XCTAssertEqual(read("piano 1 h 30 le lundi et le jeudi"), .init(name: "Piano", kind: .time, minutes: 90, weekdays: [1, 4]))
        XCTAssertEqual(read("marcher une demi-heure en semaine"), .init(name: "Marcher", kind: .time, minutes: 30, weekdays: Habit.workDays))
        XCTAssertEqual(read("boire de l’eau 8 fois par jour"), .init(name: "Boire de l’eau", kind: .count, times: 8, per: .day))
        XCTAssertEqual(read("appeler maman chaque semaine"), .init(name: "Appeler maman", kind: .count, times: 1, per: .week))
        XCTAssertEqual(read("yoga 2 jours par semaine"), .init(name: "Yoga", kind: .count, times: 2, per: .week))
        XCTAssertEqual(read("étirements tous les matins"), .init(name: "Étirements", anchor: "Le matin"))
        XCTAssertEqual(read("ranger le week-end"), .init(name: "Ranger", weekdays: [6, 7]))
    }
    func testWhatIsNotALengthStaysInTheName() {
        for text in ["Au lit à 23 h", "Pas de café après 14 h", "Moins de 2 h d’écran par semaine", "Marcher dehors", "Courir 5 km en 25 min"] {
            XCTAssertNil(read(text).minutes, text); XCTAssertEqual(read(text).name, text); XCTAssertEqual(read(text).kind, .simple, text)
        }
        XCTAssertEqual(read("Pas de café après 14 h").name, "Pas de café après 14 h")
        let sport = read("faire 20 minutes de sport")
        XCTAssertEqual(sport.minutes, 20); XCTAssertEqual(sport.name, "Faire 20 minutes de sport")
        XCTAssertEqual(read("20 minutes chaque soir").name, "20 minutes chaque soir", "it does not say what: nothing is lost")
    }
    func testAnAimWithItsDateIsNotAHabit() {
        XCTAssertEqual(read("courir 5 km dans 4 semaines"), .init(name: "Courir 5 km dans 4 semaines", isDated: true))
        XCTAssertFalse(read("courir 30 minutes tous les jours").isDated); XCTAssertFalse(read("marcher dehors").isDated)
    }

    // MARK: Counted by the person

    func testThePersonCountsTheirMinutes() throws {
        let center = center(), habit = try XCTUnwrap(HabitDraft(read("lire 20 minutes chaque soir")).habit(today: today))
        XCTAssertTrue(habit.isByPerson); XCTAssertEqual(habit.anchor, "Le soir"); XCTAssertTrue(center.save(habit))
        XCTAssertEqual(center.rules.mark(habit, today), .open, "never « not measured »"); XCTAssertEqual(center.digest.due, 1)
        center.setAmount(habit.id, to: 5); XCTAssertEqual(center.rules.mark(habit, today), .part(0.25))
        center.toggle(habit.id)
        XCTAssertEqual(center.book.amount(habit.id, on: today), 20); XCTAssertEqual(center.rules.mark(habit, today), .done); XCTAssertEqual(center.digest.done, 1)
        center.undo?.restore(); XCTAssertEqual(center.book.amount(habit.id, on: today), 5)
        // Written, read again, deleted and back.
        let again = self.center(); XCTAssertEqual(again.book, center.book); XCTAssertEqual(again.book.amount(habit.id, on: today), 5)
        again.delete(habit.id); XCTAssertNil(again.book.amounts); again.undo?.restore(); XCTAssertEqual(again.book, center.book)
    }
    func testThePersonCountsTheirTimes() throws {
        let center = center(), habit = try XCTUnwrap(HabitDraft(read("courir 3 fois par semaine")).habit(today: today))
        center.save(habit)
        center.toggle(habit.id); center.toggle(habit.id)
        XCTAssertEqual(center.rules.week(habit, of: today), HabitRules.Total(got: 2, aim: 3))
        center.toggle(habit.id); XCTAssertTrue(center.rules.circle(habit).done)
        center.toggle(habit.id); XCTAssertEqual(center.book.amount(habit.id, on: today), 2, "done: a click takes one back")
    }
    func testADayOffCountsAndTheDaysBeforeKeepTheirCounter() {
        // Saturday 2 January 2027.
        var habit = Habit.time("Lire", minutes: 20, days: Habit.workDays, by: .person, from: today - 5), book = HabitBook(habits: [habit])
        XCTAssertEqual(HabitRules(book: book, today: today).mark(habit, today), .rest); XCTAssertEqual(HabitRules(book: book, today: today).mark(habit, today - 1), .missed)
        book.setAmount(habit.id, on: today, 20)
        let rules = HabitRules(book: book, today: today)
        XCTAssertEqual(rules.mark(habit, today), .done); XCTAssertEqual(rules.week(habit, of: today), HabitRules.Total(got: 20, aim: 100))
        habit.aim(.init(from: today, weekdays: Habit.everyDay, minutes: 20)); book.habits = [habit]
        XCTAssertTrue(habit.isMeasured)
        XCTAssertEqual(HabitRules(book: book, today: today).mark(habit, today - 1), .missed, "still the person's day"); XCTAssertEqual(HabitRules(book: book, today: today).mark(habit, today), .unmeasured)
    }
    func testAFileWrittenBeforeIsStillMeasuredByGoalong() throws {
        let old = #"{"version":1,"habits":[{"id":"6F0B6C1E-5E0B-4B52-9F0E-0C5D0B9D7A11","name":"Travail","kind":"time","created":"2026-12-01","anchor":"","mini":"","targets":[{"from":"2026-12-01","weekdays":[1,2,3,4,5],"minutes":240}],"goalIDs":[]}],"checks":{},"refused":{}}"#
        let book = try JSONDecoder().decode(HabitBook.self, from: Data(old.utf8))
        XCTAssertTrue(book.isValid); XCTAssertTrue(book.habits[0].isMeasured); XCTAssertNil(book.amounts)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(book), as: UTF8.self).contains("amounts"), "nothing new in the file before the first count")
    }
    func testTheSheetSaysWhatIsTooLongAndReadsMinutes() {
        var draft = HabitDraft(new: String(repeating: "a", count: 60))
        XCTAssertEqual(draft.problem?.contains("Trop long de 6 lettres"), true); XCTAssertNil(draft.habit(today: today))
        draft.name = "Lire"; draft.kind = .time
        for (text, minutes) in [("20", 20), ("20 minutes", 20), ("90", 90), ("1 h 30", 90), ("2 heures", 120)] { draft.hours = text; XCTAssertEqual(draft.minutes, minutes, text) }
        draft.isByPerson = false; draft.hours = "4"; XCTAssertEqual(draft.minutes, 240)
        XCTAssertNil(draft.habit(today: today)?.target.by)
    }

    // MARK: The walk, with real clicks and real keys

    private func typed(_ walk: GalleryWalk) -> String? { (walk.window.firstResponder as? NSTextView)?.string }

    func testHabitsAreWrittenOneAfterTheOtherThenCounted() throws {
        try GalleryWalk.on("habitudes/vide") { walk in
            let center = HabitsCenter.current
            walk.click("habits-add-field"); walk.type("lire 20 minutes chaque soir")
            XCTAssertNotNil(walk.find("habit-understood"))
            walk.enter()
            XCTAssertEqual(center.habits.map(\.name), ["Lire"]); XCTAssertEqual(center.habits.first?.target.minutes, 20); XCTAssertEqual(typed(walk), "")
            // Without a click: the cursor stayed.
            walk.type("courir 3 fois par semaine"); walk.enter()
            XCTAssertEqual(center.habits.map(\.name), ["Lire", "Courir"])
            walk.type("appeler maman le dimanche"); walk.enter()
            XCTAssertEqual(center.habits.last?.target.weekdays, [7]); guard center.habits.count == 3 else { return XCTFail("three habits") }
            let read = center.habits[0].id, run = center.habits[1].id, today = center.rules.today

            walk.click("habit-check-\(read.uuidString)"); XCTAssertEqual(center.book.amount(read, on: today), 20, "one click adds what is missing")
            walk.click("habit-check-\(read.uuidString)"); XCTAssertEqual(center.book.amount(read, on: today), 0)
            walk.click("habit-open-\(read.uuidString)"); walk.click("habit-add-15"); XCTAssertEqual(center.book.amount(read, on: today), 15)
            walk.click("habit-total"); walk.type("12"); walk.enter(); XCTAssertEqual(center.book.amount(read, on: today), 12, "corrected")
            walk.click("habit-more-\(run.uuidString)"); walk.click("habit-more-\(run.uuidString)"); walk.click("habit-less-\(run.uuidString)")
            XCTAssertEqual(center.book.amount(run, on: today), 1)
        }
    }

    func testTheSheetKeepsItsTypesTheSentenceAndTheName() throws {
        try GalleryWalk.on("habitudes/vide") { walk in
            let center = HabitsCenter.current
            walk.click("habits-add-field"); walk.type("lire 20 minutes chaque soir"); walk.click("habit-details"); GalleryRenderer.pump(0.4)
            XCTAssertNotNil(walk.screen.window.attachedSheet)
            walk.click("habit-kind-round"); XCTAssertNotNil(walk.find("habit-every"))
            walk.click("habit-kind-time"); XCTAssertNotNil(walk.find("habit-hours"), "back to the other types")
            walk.click("blocage-fold-habit-source"); walk.click("habit-by-goalong"); walk.click("habit-by-person")
            walk.click("Annuler"); GalleryRenderer.pump(0.5)
            XCTAssertNil(walk.screen.window.attachedSheet); XCTAssertEqual(center.drafts.text(.new(under: nil)), "lire 20 minutes chaque soir"); XCTAssertTrue(center.habits.isEmpty)
            let left = walk.screen.nodes(in: walk.screen.window).filter { $0.id == "habit-name" || $0.id == "habit-save" }.count
            print("[D55] nodes of the closed sheet still in the page: \(left)")

            // D59: the first letter typed does not erase the name.
            walk.click("habits-add-submit"); guard let habit = center.habits.first else { return XCTFail("added") }
            walk.click("habit-row-\(habit.id.uuidString)"); GalleryRenderer.pump(0.6)
            walk.type("Z"); XCTAssertEqual(typed(walk), "LireZ")
        }
    }

    func testADatedAimBecomesAProgrammeAcceptedAtTheFoot() throws {
        try GalleryWalk.on("habitudes/vide") { walk in
            let center = HabitsCenter.current
            walk.click("habits-add-field"); walk.type("courir 5 km dans 4 semaines"); XCTAssertNotNil(walk.find("habit-dated"))
            walk.click("habit-dated-program"); GalleryRenderer.pump(0.5)
            walk.click("Course"); walk.click("program-proposal-see"); walk.click("program-proposal-accept"); walk.click("habit-save"); GalleryRenderer.pump(0.5)
            XCTAssertEqual(center.habits.first?.kind, .plan); XCTAssertEqual(center.drafts.text(.new(under: nil)), "")
        }
    }
}
#endif
