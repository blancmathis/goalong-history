#if os(macOS)
import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Sur plusieurs jours » (T-portage H1): the days of a round, its end, the next one, and its file.
@MainActor final class RoundsTests: XCTestCase {
    private var directory: URL!
    /// Friday 23 October 2026: the change of hour is on Sunday.
    private var now = HabitDay(key: "2026-10-23")!.start().addingTimeInterval(9 * 3_600)
    private var today: HabitDay { HabitDay(now) }

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("rounds-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Habits")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    private var file: URL { directory.appendingPathComponent("rounds.json") }
    private func center() -> RoundsCenter { RoundsCenter(store: .init(directory: directory, name: "rounds"), clock: { self.now }) }
    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() }
    private func rules(_ rounds: [Round], on day: HabitDay? = nil) -> RoundRules { RoundRules(book: RoundBook(rounds: rounds), today: day ?? today) }
    private func app(start: HabitDay, every: Int = 12, _ days: [Int?] = [1, 2, 5, nil, 12]) -> Round {
        Round(name: "Sortir une app", every: every, start: start, steps: days.enumerated().map { Round.Step(name: "Étape \($0.offset + 1)", day: $0.element) })
    }

    // MARK: The days

    func testTheStepsSpreadOverTheRound() {
        XCTAssertEqual(RoundRules.spread([nil, nil, nil, nil], every: 10), [1, 4, 7, 10]); XCTAssertEqual(RoundRules.spread([nil], every: 10), [1])
        XCTAssertEqual(RoundRules.spread([1, nil, nil, 7], every: 12), [1, 3, 5, 7]); XCTAssertEqual(RoundRules.spread([nil, 5, nil, nil], every: 9), [1, 5, 7, 9])
        XCTAssertEqual(RoundRules.spread([20, 3], every: 12), [12, 3]); XCTAssertEqual(RoundRules.spread([], every: 12), [])
        XCTAssertEqual(RoundRules.spread([3, nil], every: 12), [3, 12]); XCTAssertEqual(RoundRules.spread([nil, 4], every: 12), [1, 4])
    }

    func testWhatWaitsToday() {
        let round = app(start: today - 4), rules = rules([round]), look = rules.look(round)
        XCTAssertEqual(look.day, 5); XCTAssertEqual(look.items.map(\.at), [1, 2, 5, 9, 12]); XCTAssertEqual(look.todo.count, 3); XCTAssertEqual(look.end, today + 7)
        XCTAssertTrue(look.isDue); XCTAssertFalse(look.isMet); XCTAssertEqual(rules.days(round).map(\.mark).prefix(9), [.missed, .missed, .rest, .rest, .open, .rest, .rest, .rest, .ahead])
        XCTAssertEqual(RoundText.line(round, rules), "Tous les 12 jours · Jour 5 · Aujourd’hui : Étape 1")
        XCTAssertEqual(RoundText.status(round, rules), "1re fois · jour 5 sur 12 · finit le vendredi 30 octobre")
        let future = app(start: today + 1)
        XCTAssertEqual(RoundText.line(future, rules), "Tous les 12 jours · Commence demain"); XCTAssertFalse(rules.look(future).isDue)
        XCTAssertEqual(rules.look(app(start: today, [3, 5])).isDue, false, "nothing before day 3")
    }

    func testAStepTickedTodayCountsAndAnOldOneNoMore() {
        let center = center(), round = app(start: today, [1, 12])
        XCTAssertTrue(center.save(round))
        XCTAssertEqual(center.rules.count.due, 1); XCTAssertEqual(center.rules.count.done, 0)
        center.toggle(round.steps[0].id, in: round.id)
        XCTAssertEqual(center.rules.count.due, 1); XCTAssertEqual(center.rules.count.done, 1)
        XCTAssertEqual(RoundText.today(center.rounds[0], center.rules.look(center.rounds[0]), today), "Étape 1")
        now = now.addingTimeInterval(86_400); center.refresh()
        XCTAssertEqual(center.rules.count.due, 0, "tomorrow asks nothing")
        center.toggle(round.steps[0].id, in: round.id)
        XCTAssertEqual(center.rules.count.due, 1, "taken back")
    }

    /// The clock goes back on Sunday 25 October, and November follows a month of 31 days.
    func testTheChangeOfHourMidnightAndTheEndOfTheMonth() {
        let round = app(start: HabitDay(key: "2026-10-24")!, every: 10)
        var paris = Calendar(identifier: .gregorian); paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        func day(_ text: String, _ hour: Int, _ minute: Int) -> Int {
            let parts = text.split(separator: "-").compactMap { Int($0) }
            let date = paris.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: minute))!
            return rules([round], on: HabitDay(date, calendar: paris)).look(round).day
        }
        XCTAssertEqual(day("2026-10-24", 23, 59), 1); XCTAssertEqual(day("2026-10-25", 0, 0), 2); XCTAssertEqual(day("2026-10-25", 23, 59), 2)
        XCTAssertEqual(day("2026-10-26", 0, 0), 3); XCTAssertEqual(day("2026-11-01", 0, 1), 9); XCTAssertEqual(day("2026-11-02", 23, 59), 10)
        let late = rules([round], on: HabitDay(key: "2026-11-04")!)
        XCTAssertEqual(late.look(round).end.key, "2026-11-02"); XCTAssertEqual(late.look(round).again.key, "2026-11-03"); XCTAssertEqual(late.look(round).over, 2)
        XCTAssertEqual(RoundText.line(round, late), "Tous les 10 jours · 2 jours de retard · Aujourd’hui : Étape 1")
        XCTAssertEqual(RoundText.status(round, late), "1re fois · 2 jours de retard, 5 étapes restantes")
    }

    // MARK: The end of a round

    func testFinishedOnTimeTheNextOneKeepsItsDate() throws {
        let center = center(), round = app(start: today, every: 5, [1, 2])
        XCTAssertTrue(center.save(round))
        for step in round.steps { center.toggle(step.id, in: round.id) }
        XCTAssertEqual(center.rounds[0].closed, today); XCTAssertEqual(RoundText.line(center.rounds[0], center.rules), "Tous les 5 jours · Fait, prochain mercredi")
        now = (today + 4).start().addingTimeInterval(86_340); center.refresh()
        XCTAssertEqual(center.rounds[0].number, 1, "one minute before midnight")
        now = now.addingTimeInterval(60); center.refresh()
        let next = center.rounds[0]
        XCTAssertEqual(next.number, 2); XCTAssertEqual(next.start.key, "2026-10-28"); XCTAssertNil(next.closed); XCTAssertTrue(next.done.isEmpty)
        XCTAssertEqual(next.past.map(\.days), [1]); XCTAssertEqual(next.past[0].left, 0); XCTAssertEqual(next.steps.map(\.name), ["Étape 1", "Étape 2"])
        XCTAssertEqual(self.center().rounds, center.rounds, "it is written")
    }

    /// Late, the next one begins the day after the last step; nothing begins over a round that is not finished.
    func testFinishedLateTheNextOneStartsTheDayAfter() {
        let center = center(), round = app(start: today - 13, every: 12, [1, 12])
        XCTAssertTrue(center.save(round)); center.refresh()
        XCTAssertEqual(center.rounds[0].number, 1); XCTAssertEqual(center.rules.look(center.rounds[0]).over, 2)
        for step in round.steps { center.toggle(step.id, in: round.id) }
        XCTAssertEqual(center.rules.look(center.rounds[0]).again, today + 1); XCTAssertEqual(center.rounds[0].number, 1)
        XCTAssertEqual(RoundText.finished(center.rounds[0], today), "C’est fini, en 14 jours.")
        now = now.addingTimeInterval(9 * 86_400); center.refresh()
        XCTAssertEqual(center.rounds[0].number, 2); XCTAssertEqual(center.rules.look(center.rounds[0]).day, 9, "it began on its day, even with Goalong closed")
        XCTAssertEqual(Set(center.rounds[0].past[0].late), Set(round.steps.map(\.id)))
    }

    func testTheNextRoundByHandAndBack() {
        let center = center(), round = app(start: today - 13, every: 12, [1, 12])
        XCTAssertTrue(center.save(round)); center.toggle(round.steps[0].id, in: round.id); center.title(round.id, " Liste de lecture ")
        let before = center.rounds[0]
        center.begin(round.id)
        XCTAssertEqual(center.rounds[0].number, 2); XCTAssertEqual(center.rounds[0].start, today); XCTAssertEqual(center.rounds[0].past[0].left, 1)
        XCTAssertEqual(center.rounds[0].past[0].title, "Liste de lecture"); XCTAssertEqual(center.rounds[0].title, "")
        center.undo?.restore()
        XCTAssertEqual(center.rounds[0], before)
    }

    /// Without steps, the round counts from the last time.
    func testOneSingleThing() {
        let center = center(), round = Round(name: "Changer les draps", every: 14, start: today - 3)
        XCTAssertTrue(center.save(round))
        XCTAssertEqual(RoundText.line(round, center.rules), "Toutes les 2 semaines · Depuis le 20 oct.")
        XCTAssertEqual(center.rules.count.due, 1)
        center.toggle(round.id)
        XCTAssertEqual(center.rules.count.done, 1); XCTAssertEqual(center.rules.look(center.rounds[0]).again, today + 14)
        now = now.addingTimeInterval(86_400); center.refresh()
        XCTAssertEqual(center.rules.count.due, 0)
        now = now.addingTimeInterval(13 * 86_400); center.refresh()
        XCTAssertEqual(center.rounds[0].number, 2); XCTAssertEqual(center.rules.look(center.rounds[0]).day, 1); XCTAssertEqual(center.rules.count.due, 1)
    }

    // MARK: Changes

    /// What is done keeps its day and its verdict when the round changes.
    func testAChangeDoesNotRewriteWhatIsDone() throws {
        let center = center(), round = app(start: today - 4, [1, 2, 5, 9, 12])
        XCTAssertTrue(center.save(round))
        now = (today - 4).start().addingTimeInterval(36_000); center.toggle(round.steps[0].id, in: round.id)
        now = (today + 3).start().addingTimeInterval(36_000); center.toggle(round.steps[1].id, in: round.id)
        now = (today + 1).start().addingTimeInterval(36_000); center.refresh()
        func done() -> [String] { center.rules.look(center.rounds[0]).items.filter { $0.done != nil }.map { "\($0.step.name) \($0.done!.day.key) \($0.done!.due.key) \($0.isLate)" } }
        let before = done()
        XCTAssertEqual(before, ["Étape 1 2026-10-19 2026-10-19 false", "Étape 2 2026-10-22 2026-10-20 true"])
        var other = center.rounds[0]
        other.change(every: 24)
        XCTAssertEqual(other.steps.map(\.day), [1, 3, 9, 18, 24])
        XCTAssertTrue(center.save(other)); XCTAssertEqual(done(), before)
        XCTAssertTrue(center.save(round.steps[0].id, in: round.id, name: "Étape 1", day: 6, often: .all))
        XCTAssertEqual(Set(done()), Set(before))
        now = now.addingTimeInterval(86_400)
        for step in round.steps.dropFirst(2) { center.toggle(step.id, in: round.id) }
        let first = center.rounds[0]
        now = (center.rules.look(first).again).start().addingTimeInterval(60); center.refresh()
        let past = center.rounds[0].past
        XCTAssertEqual(past.count, 1); XCTAssertEqual(past[0].late, [round.steps[1].id])
        var again = center.rounds[0]
        again.name = "Autre"; again.change(every: 6); again.steps.removeLast()
        XCTAssertTrue(center.save(again)); XCTAssertEqual(center.rounds[0].past, past)
    }

    func testTheSheetOfAStep() {
        let center = center(), round = app(start: today, [1, 4, 8, 12])
        XCTAssertTrue(center.save(round))
        let ids = round.steps.map(\.id)
        XCTAssertTrue(center.save(ids[0], in: round.id, name: "Première", day: 9, often: .all))
        XCTAssertEqual(center.rounds[0].steps.map(\.name), ["Étape 2", "Étape 3", "Première", "Étape 4"], "in the order of the days")
        center.move(ids[0], in: round.id, by: -1)
        XCTAssertEqual(center.rounds[0].steps.map(\.name), ["Étape 2", "Première", "Étape 3", "Étape 4"]); XCTAssertEqual(center.rounds[0].steps.map(\.day), [4, 8, 9, 12])
        XCTAssertTrue(center.save(ids[1], in: round.id, name: "Étape 2", day: 4, often: .skipped))
        XCTAssertTrue(center.save(ids[2], in: round.id, name: "Étape 3", day: 9, often: .only))
        XCTAssertEqual(center.rules.look(center.rounds[0]).of, 3)
        center.toggle(ids[0], in: round.id); center.toggle(ids[2], in: round.id); center.toggle(ids[3], in: round.id)
        XCTAssertEqual(center.rounds[0].closed, today, "the one left out does not hold the round")
        center.remove(ids[3], from: round.id); XCTAssertEqual(center.rounds[0].steps.count, 3)
        center.undo?.restore(); XCTAssertEqual(center.rounds[0].steps.last?.id, ids[3]); XCTAssertNotNil(center.rounds[0].done[ids[3].uuidString])
        center.begin(round.id)
        XCTAssertEqual(center.rounds[0].steps.map(\.id), [ids[1], ids[0], ids[3]], "only that round had it"); XCTAssertTrue(center.rounds[0].skipped.isEmpty)
    }

    func testAPastedListIsSeveralSteps() {
        XCTAssertEqual(Round.lines("- choisir une idée\n2) Dessiner\n• construire \n\n3 personnes la testent"), ["Choisir une idée", "Dessiner", "Construire", "3 personnes la testent"])
        let center = center(), round = Round(name: "Vidéo", every: 9, start: today)
        XCTAssertTrue(center.save(round)); XCTAssertFalse(center.add(" \n", to: round.id)); XCTAssertTrue(center.add("a\nb\nc", to: round.id))
        XCTAssertEqual(center.rules.look(center.rounds[0]).items.map(\.at), [1, 5, 9])
    }

    func testAStepOftenLateIsOfferedOneDayEarlier() throws {
        let center = center()
        var round = app(start: today, [1, 6, 11, 12])
        let id = round.steps[2].id
        round.past = [1, 2, 3].map { .init(number: $0, title: "", start: today - 40 + 12 * $0, days: 12, left: 0, late: $0 < 3 ? [id] : []) }
        XCTAssertTrue(center.save(round))
        let late = try XCTUnwrap(center.rules.late(center.rounds[0]))
        XCTAssertEqual(late.times, 2); XCTAssertEqual(late.item.at, 11)
        center.earlier(late, in: round.id)
        XCTAssertEqual(center.rules.look(center.rounds[0]).items[2].at, 10); XCTAssertNil(center.rules.late(center.rounds[0]))
        center.undo?.restore(); XCTAssertEqual(center.rounds[0], round)
        center.leave(late, in: round.id); XCTAssertNil(center.rules.late(center.rounds[0]))
        round = center.rounds[0]; round.past[2].late = [id]
        XCTAssertEqual(rules([round]).late(round)?.times, 3, "late once more: it is said again")
    }

    // MARK: The file

    func testNothingIsWrittenBeforeTheFirstRoundNorInTheOtherFiles() throws {
        let center = center(); center.refresh()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path)); XCTAssertEqual(center.rules.count.due, 0)
        XCTAssertTrue(center.save(app(start: today)))
        XCTAssertEqual(try names(), ["rounds.json"])
        center.delete(center.rounds[0].id); XCTAssertTrue(self.center().rounds.isEmpty)
        center.undo?.restore(); XCTAssertEqual(self.center().rounds.map(\.name), ["Sortir une app"])
    }

    func testADamagedFileIsSetAsideAndALaterOneLeftAlone() throws {
        let center = center(); XCTAssertTrue(center.save(app(start: today)))
        let damaged = Data("{\"version\":1,".utf8)
        try damaged.write(to: file)
        let read = self.center()
        XCTAssertNotNil(read.notice); XCTAssertFalse(read.isReadOnly)
        let aside = try XCTUnwrap(names().first { $0.hasPrefix("rounds.damaged-") })
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(aside)), damaged)
        XCTAssertTrue(read.save(app(start: today))); XCTAssertTrue(try names().contains(aside))
        let later = Data("{\"version\":2}".utf8)
        try later.write(to: file)
        let newer = self.center()
        XCTAssertTrue(newer.isReadOnly); XCTAssertFalse(newer.save(app(start: today))); XCTAssertEqual(try Data(contentsOf: file), later)
    }

    /// « Nommer ces 10 jours »: Return leaves the field, and leaving it writes the name once.
    func testTheNameOfARoundIsWrittenWhenThePersonLeavesTheField() throws {
        final class Box: ObservableObject { @Published var text = "" ; var ends: [String] = [] }
        struct Host: View {
            @ObservedObject var box: Box
            var body: some View {
                PageLinesField(text: $box.text, label: "Nom", id: "round-title", onEnd: { box.ends.append(box.text) }) { box.text = $0 }.frame(width: 300, height: 24)
            }
        }
        let box = Box(), host = NSHostingView(rootView: Host(box: box))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.alphaValue = 0
        defer { window.close() }
        func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        host.layoutSubtreeIfNeeded(); spin()
        func field(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(field).first }
        XCTAssertTrue(window.makeFirstResponder(try XCTUnwrap(field(host)))); spin()
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.insertText("Liste de lecture", replacementRange: NSRange(location: 0, length: 0)); spin()
        XCTAssertEqual(box.ends, [])
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:))); spin()
        XCTAssertEqual(box.ends, ["Liste de lecture"])
        XCTAssertFalse(window.firstResponder is NSTextView)
    }

    /// D48: after « Ensuite : les étapes », the first step is what comes next. A round changed, or made elsewhere, asks for nothing.
    func testANewRoundIsReadyToBeWritten() {
        let center = center(), round = app(start: today, [])
        XCTAssertTrue(center.save(app(start: today))); XCTAssertNil(center.writing)
        XCTAssertTrue(center.saveThenWrite(round)); XCTAssertEqual(center.writing, round.id); XCTAssertEqual(center.unfolded, round.id)
        center.writing = nil
        XCTAssertTrue(center.saveThenWrite(round)); XCTAssertNil(center.writing, "a change, not a new one")
        XCTAssertTrue(center.make(.init(every: 12, name: "Trier"))); XCTAssertEqual(center.writing, center.rounds.last?.id)
        if let last = center.rounds.last { center.delete(last.id) }
        XCTAssertNil(center.writing)
    }

    func testTheFieldAskedForTakesTheKeyboardOnce() throws {
        final class Box: ObservableObject { @Published var asked = false; var taken = 0 }
        struct Host: View {
            @ObservedObject var box: Box
            var body: some View {
                PageLinesField(text: .constant(""), label: "Étape", id: "round-new-step", onKeyboard: box.asked ? { box.taken += 1; box.asked = false } : nil) { _ in }
                    .frame(width: 300, height: 24)
            }
        }
        let box = Box(), host = NSHostingView(rootView: Host(box: box))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.alphaValue = 0
        defer { window.close() }
        func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        host.layoutSubtreeIfNeeded(); spin()
        XCTAssertFalse(window.firstResponder is NSTextView); XCTAssertEqual(box.taken, 0)
        box.asked = true; spin()
        XCTAssertTrue(window.firstResponder is NSTextView); XCTAssertEqual(box.taken, 1)
    }
}
#endif
