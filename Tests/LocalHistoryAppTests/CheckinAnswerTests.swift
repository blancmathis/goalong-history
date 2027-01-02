#if os(macOS)
import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// R8c-2: the questions answered and written with a real mouse and a real keyboard; long answers; the lists of the morning and the evening.
@MainActor final class CheckinAnswerTests: XCTestCase {
    private var directory: URL!
    private let friday = HabitDay(key: "2026-10-23")!
    private var now = Date()
    private let long = String(repeating: "abcdefghi ", count: 38) + "fin"

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("answers-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Checkin")
        now = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: friday.start())!
    }
    override func tearDown() {
        CheckinCenter.gallery = nil
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
    }
    private func center() -> CheckinCenter { CheckinCenter(store: .init(directory: directory, name: "checkin"), clock: { self.now }, plan: { _, _ in }) }
    private func sets() -> QuestionSetCenter { QuestionSetCenter(store: .init(directory: directory, name: "sets"), clock: { self.now }, session: { nil }) }
    private func answer(_ center: CheckinCenter, _ kind: CheckinKind, _ values: [String: CheckinAnswer]) -> Bool {
        var run = center.run(kind)
        while !run.isOver { if let value = values[run.question.id] { run.give(value); run.next() } else { run.skip() } }
        return center.finish(run)
    }

    // MARK: Long answers

    func testALongAnswerIsKeptWholeAndTheFormerVersionsStillReadTheFile() throws {
        XCTAssertTrue(answer(center(), .evening, ["moved": .text(long), "day": .scale(4)]))
        let record = try XCTUnwrap(center().book.record(.evening, friday))
        XCTAssertEqual(record.full("moved"), .text(long)); XCTAssertEqual(center().run(.evening).answers["moved"], .text(long))
        guard case .text(let head)? = record.answers["moved"] else { return XCTFail("no short answer") }
        XCTAssertLessThanOrEqual(head.count, 160); XCTAssertTrue(long.hasPrefix(head)); XCTAssertTrue(CheckinDayCard.words(record).hasSuffix("fin"))
        // What a former version checks of each text: its own cut changes nothing.
        XCTAssertEqual(String(head.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160)), head)
    }
    func testAnAnswerChangedByAFormerVersionWins() throws {
        XCTAssertTrue(answer(center(), .evening, ["moved": .text(long)]))
        let file = directory.appendingPathComponent("checkin.json")
        var book = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]), records = try XCTUnwrap(book["records"] as? [[String: Any]])
        records[0]["answers"] = ["moved": ["text": "Changé ailleurs"]]; book["records"] = records
        try JSONSerialization.data(withJSONObject: book).write(to: file)
        XCTAssertEqual(center().book.record(.evening, friday)?.full("moved"), .text("Changé ailleurs"))
        records[0]["long"] = nil; book["records"] = records
        try JSONSerialization.data(withJSONObject: book).write(to: file)
        XCTAssertEqual(center().book.record(.evening, friday)?.full("moved"), .text("Changé ailleurs")); XCTAssertNil(center().notice)
    }
    /// The phone sends back the beginning it was given: the rest stays.
    func testTheBeginningSentBackByThePhoneErasesNothing() throws {
        let center = center(); XCTAssertTrue(answer(center, .evening, ["moved": .text(long)]))
        let head = try XCTUnwrap(center.book.record(.evening, friday)?.answers["moved"])
        var run = CheckinRun(.evening, without: ["energy", "tomorrow"]); run.give(.scale(5)); run.next(); run.give(head); run.next()
        XCTAssertTrue(center.finish(run, on: friday))
        XCTAssertEqual(center.book.record(.evening, friday)?.full("moved"), .text(long)); XCTAssertEqual(center.book.record(.evening, friday)?.answers["day"], .scale(5))
    }
    func testATextTooLongIsSaidAndNeverCut() {
        var run = CheckinRun(.morning, without: ["rest", "energy"], noted: ["one": .text("Lire")])
        run.give(.text(String(repeating: "a", count: 172)))
        XCTAssertFalse(run.canGoOn); XCTAssertEqual(CheckinLength.words(String(repeating: "a", count: 172), 160), "12 signes de trop")
        XCTAssertNil(CheckinLength.words("Lire", 160)); XCTAssertEqual(CheckinLength.words(String(repeating: "a", count: 159), 160), "Encore 1 signe")
        run.skip(); XCTAssertEqual(run.answers["one"], .text("Lire"), "« Passer » leaves what was there")
        let set = QuestionSet(name: String(repeating: "n", count: 90), questions: [.init(text: "Quoi ?")], created: friday)
        XCTAssertNotNil(set.problem()); XCTAssertFalse(sets().save(set))
    }
    func testTheFieldGrowsWithTheText() {
        func height(_ text: String) -> CGFloat { NSHostingView(rootView: CheckinField(label: "Q", text: .constant(text)).frame(width: 480)).fittingSize.height }
        XCTAssertEqual(height(""), CheckinRoom.field, accuracy: 1); XCTAssertGreaterThan(height(long), CheckinRoom.field + 60)
    }

    // MARK: One screen

    func testAClickAnswersAndGoesOnThenComesBack() {
        let center = center(); var closed = 0, home = 0
        let window = RealClick.window(CheckinPage(kind: .evening, center: center, onClose: { closed += 1 }, onHome: { home += 1 }, onJournal: { _ in }), width: 700)
        defer { window.orderOut(nil) }
        RealClick.press("checkin-scale-4", in: window); RealClick.pump(0.4)
        RealClick.press("checkin-back", in: window)
        RealClick.press("checkin-next", in: window); RealClick.pump(0.2)
        RealClick.press("checkin-back", in: window)
        RealClick.press("checkin-scale-2", in: window); RealClick.pump(0.4)
        RealClick.type("5", in: window); RealClick.pump(0.4)
        XCTAssertTrue(RealClick.wait { RealClick.hasField(window) }, "the third one is written")
        RealClick.type("La page", in: window); RealClick.enter(in: window); RealClick.pump(0.3)
        RealClick.press("checkin-skip", in: window)
        XCTAssertTrue(RealClick.wait { center.book.record(.evening, self.friday) != nil })
        XCTAssertEqual(center.book.record(.evening, friday)?.answers, ["energy": .scale(2), "day": .scale(5), "moved": .text("La page")])
        RealClick.press("checkin-end", in: window)
        XCTAssertEqual(closed, 1, "back to the page behind"); XCTAssertEqual(home, 0)
    }
    /// R10a: the page is freed once left. The answer begun is there when the person comes back the same day.
    func testAnAnswerBegunSurvivesAnotherPage() {
        let center = sets()
        XCTAssertTrue(center.save(QuestionSet(name: "Aide", questions: [.init(text: "Quoi ?"), .init(text: "Et après ?")], created: friday)))
        func page() -> NSWindow { RealClick.window(CheckinPage(set: center.sets[0], center: center, onHome: {}, onJournal: { _ in }), width: 700) }
        let first = page()
        XCTAssertTrue(RealClick.wait { RealClick.hasField(first) })
        RealClick.type("La page", in: first); RealClick.pump(0.2); first.orderOut(nil); first.contentView = nil
        let second = page()
        XCTAssertTrue(RealClick.wait { RealClick.hasField(second) })
        XCTAssertEqual((second.firstResponder as? NSTextView)?.string, "La page")
        RealClick.enter(in: second); RealClick.pump(0.3); RealClick.press("checkin-skip", in: second)
        XCTAssertTrue(RealClick.wait { !center.records(on: self.friday).isEmpty })
        XCTAssertEqual(center.records(on: friday).first?.entries.map(\.text), ["La page"]); second.orderOut(nil)
    }
    func testADigitAnswersAChoice() {
        let center = sets()
        let set = QuestionSet(name: "Aide", questions: [.init(text: "Quoi ?", kind: .choice, options: ["Un plan", "Le calme", "Une pause"], other: true), .init(text: "Fait ?", kind: .yesno)], created: friday)
        XCTAssertTrue(center.save(set))
        let window = RealClick.window(CheckinPage(set: center.sets[0], center: center, onHome: {}, onJournal: { _ in }), width: 700)
        defer { window.orderOut(nil) }
        RealClick.type("2", in: window); RealClick.pump(0.4); RealClick.type("1", in: window)
        XCTAssertTrue(RealClick.wait { !center.records(on: self.friday).isEmpty })
        XCTAssertEqual(center.records(on: friday).first?.entries.map(\.text), ["Le calme", "Oui"])
    }

    // MARK: Writing questions

    func testReturnGoesToTheNextQuestionAndNothingIsSavedBeforeTheButton() {
        let center = sets(); var closed = false
        let window = RealClick.window(QuestionSetEditor(sheet: .new, center: center) { closed = true }, width: 480, height: 900)
        defer { window.orderOut(nil) }
        XCTAssertTrue(RealClick.wait { RealClick.hasField(window) })
        RealClick.type("Lecture", in: window); RealClick.enter(in: window); RealClick.pump(0.3)
        RealClick.type("Quoi ?", in: window); RealClick.enter(in: window); RealClick.pump(0.5)
        XCTAssertTrue(center.sets.isEmpty); XCTAssertFalse(closed)
        RealClick.type("Combien ?", in: window); RealClick.enter(in: window); RealClick.pump(0.5)
        RealClick.press("question-save", in: window)
        XCTAssertTrue(RealClick.wait { closed })
        XCTAssertEqual(center.sets.first?.name, "Lecture"); XCTAssertEqual(center.sets.first?.questions.map(\.text), ["Quoi ?", "Combien ?"], "the blank one Return opened is not kept")
    }

    // MARK: The lists of the morning and of the evening

    func testTheListIsChangedAndTheFormerAnswersStayReadable() throws {
        XCTAssertTrue(answer(center(), .morning, ["rest": .scale(3), "one": .text("Lire")]))
        let own = OwnQuestion(text: "Tu as bu ?", kind: .scale, steps: 10), center = center()
        XCTAssertTrue(center.set([CheckinItem(own: own), CheckinItem(CheckinKind.morning.questions[1])], for: .morning))
        XCTAssertEqual(self.center().book.questions(.morning).map(\.title), ["Tu as bu ?", "Quel est ton niveau d’énergie ?"])
        XCTAssertEqual(CheckinDayCard.words(try XCTUnwrap(center.book.record(.morning, friday))), "Repos 3/5\nLa seule chose : Lire")
        XCTAssertFalse(center.set([], for: .morning)); XCTAssertFalse(center.set([CheckinItem(own: .init(text: " "))], for: .morning))
        now = now.addingTimeInterval(86_400)
        XCTAssertTrue(answer(center, .morning, [own.id.uuidString: .scale(8), "energy": .scale(4)]))
        let record = try XCTUnwrap(self.center().book.record(.morning, friday + 1))
        XCTAssertEqual(CheckinDayCard.words(record), "Énergie 4/5\nTu as bu ? 8/10"); XCTAssertEqual(self.center().run(.morning).answer, .scale(8))
        // A former version only knows 1 to 5 and short texts: one's own answers are words there.
        XCTAssertEqual(record.answers[own.id.uuidString], .text("8/10"))
        XCTAssertTrue(center.set(CheckinItem.standard(.morning), for: .morning)); XCTAssertNil(self.center().book.lists)
        XCTAssertEqual(CheckinDayCard.words(record), "Énergie 4/5\nTu as bu ? 8/10")
    }
    func testAQuestionIsTakenOutWithRealClicks() {
        let center = center(); CheckinCenter.gallery = center; var closed = false
        let window = RealClick.window(QuestionSetEditor(sheet: .checkin(.evening), center: sets()) { closed = true }, width: 480, height: 900)
        defer { window.orderOut(nil) }
        RealClick.press("blocage-fold-checkin-1", in: window); RealClick.pump(0.3); RealClick.press("question-remove", in: window)
        RealClick.press("checkin-save", in: window)
        XCTAssertTrue(RealClick.wait { closed }); XCTAssertEqual(center.book.questions(.evening).map(\.id), ["day", "moved", "tomorrow"])
    }
}
#endif
