#if os(macOS)
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage K1: the questions a person writes. A throwaway folder.
@MainActor final class QuestionSetTests: XCTestCase {
    private var directory: URL!
    private let friday = HabitDay(key: "2026-10-23")!
    private var now = Date()
    private var ended: EndedSession?

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("sets-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Checkin")
        now = at(9); ended = nil
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: (friday + day).start())! }
    private func center() -> QuestionSetCenter { QuestionSetCenter(store: .init(directory: directory, name: "sets"), clock: { self.now }, session: { self.ended }) }
    private func one(_ name: String, _ when: QuestionSet.When = .daily, minute: Int = 480) -> QuestionSet {
        QuestionSet(name: name, when: when, minute: minute, questions: [.init(text: "Qu’est-ce que tu as lu ?")], created: friday)
    }
    private func asks(_ name: String, _ questions: [OwnQuestion]) -> QuestionSet { QuestionSet(name: name, questions: questions, created: friday) }
    private func answer(_ center: QuestionSetCenter, _ set: QuestionSet, _ values: [CheckinAnswer?]) -> Bool {
        var run = center.run(set)
        for value in values { if let value { run.give(value); run.next() } else { run.skip() } }
        return center.finish(run)
    }

    func testASetIsWrittenChangedPausedAndDeleted() throws {
        let center = center(); var set = one("  Lecture ")
        XCTAssertTrue(center.save(set)); XCTAssertEqual(self.center().sets.map(\.name), ["Lecture"])
        set.name = "Lecture du soir"; set.when = .last
        XCTAssertTrue(center.save(set)); XCTAssertEqual(self.center().sets.map(\.name), ["Lecture du soir"])
        XCTAssertNil(center.asked(dayIsOver: false)); now = at(19); XCTAssertEqual(center.asked(dayIsOver: false)?.set.id, set.id)
        center.pause(set.id, true); XCTAssertNil(self.center().asked(dayIsOver: false)); center.pause(set.id, false)
        XCTAssertTrue(answer(center, set, [.text("Un roman")]))
        center.delete(set.id); XCTAssertTrue(self.center().sets.isEmpty)
        XCTAssertEqual(self.center().records(on: friday).map(\.words), ["Qu’est-ce que tu as lu ? Un roman"], "the answers stay in the Journal")
        try XCTUnwrap(center.undo).restore(); XCTAssertEqual(self.center().sets.map(\.name), ["Lecture du soir"])
    }
    func testWhatIsNotAQuestionIsRefused() {
        let center = center()
        XCTAssertTrue(center.save(one("Lecture")))
        for (set, why) in [
            (one(" "), "no name"), (one("lecture"), "the name of another"), (one("Questions du matin"), "the name of Goalong’s own"), (asks("A", []), "no question"),
            (asks("A", [.init(text: " ")]), "no text"), (asks("A", [.init(text: "Où ?", kind: .choice, options: ["Ici", " "])]), "one choice"),
            (asks("A", [.init(text: "Où ?", kind: .multi, options: ["Ici", "ici"])]), "twice the same"),
            (asks("A", [.init(text: "Où ?", kind: .choice, options: ["Ici", "autre…"], other: true)]), "the choice « Autre… »"),
            (asks("A", [.init(text: "Combien ?", kind: .number, min: 5, max: 5)]), "no room"), (asks("A", [.init(text: "Combien ?", kind: .number, min: 0, max: 5, step: 0)]), "no step"),
            (asks("A", [.init(text: "Combien ?", kind: .number, min: .nan)]), "not a number"),
        ] {
            XCTAssertNotNil(set.problem(among: center.sets), why); XCTAssertFalse(center.save(set), why)
        }
        XCTAssertEqual(self.center().sets.count, 1); XCTAssertNil(center.notice)
    }
    func testEachKindOfAnswer() {
        func words(_ question: OwnQuestion, _ answer: CheckinAnswer) -> String? { question.clean.entry(answer)?.text }
        let scale = OwnQuestion(text: "Énergie", kind: .scale), ten = OwnQuestion(text: "Énergie", kind: .scale, steps: 10)
        XCTAssertEqual(words(scale, .scale(4)), "4/5"); XCTAssertNil(words(scale, .scale(6))); XCTAssertEqual(words(ten, .scale(6)), "6/10")
        let choice = OwnQuestion(text: "Où", kind: .choice, options: ["Maison", "Bureau"]), other = OwnQuestion(text: "Où", kind: .choice, options: ["Maison", "Bureau"], other: true)
        XCTAssertEqual(words(choice, .text("Bureau")), "Bureau"); XCTAssertNil(words(choice, .text("Train"))); XCTAssertEqual(words(other, .text(" Train ")), "Train"); XCTAssertNil(words(other, .text("")))
        let multi = OwnQuestion(text: "Quoi", kind: .multi, options: ["Bruit", "Fatigue", "Messages"])
        XCTAssertEqual(words(multi, .picks(["Messages", "Bruit", "Rien"])), "Bruit, Messages"); XCTAssertNil(words(multi, .picks([])))
        XCTAssertNil(words(.init(text: "Repos", kind: .yesno), .text("Je ne sais pas"))); XCTAssertEqual(words(.init(text: "Repos", kind: .yesno, maybe: true), .text("Je ne sais pas")), "Je ne sais pas")
        let number = OwnQuestion(text: "Sommeil", kind: .number, unit: "heures", min: 0, max: 24, step: 0.5)
        XCTAssertEqual(words(number, .text("7.5")), "7,5 heures"); XCTAssertNil(words(number, .text("7,2"))); XCTAssertNil(words(number, .text("25"))); XCTAssertNil(words(number, .text("sept")))
        XCTAssertEqual(words(.init(text: "Réveil", kind: .time), .text("7h30")), "07:30"); XCTAssertNil(words(.init(text: "Réveil", kind: .time), .text("30:00")))
        XCTAssertEqual(words(.init(text: "Lu", kind: .duration), .text("45")), "45 min"); XCTAssertNil(words(.init(text: "Lu", kind: .duration), .text("-3")))
        for kind in [OwnQuestion.Kind.text, .long] {
            XCTAssertEqual(words(.init(text: "Long", kind: kind), .text(String(repeating: "a", count: 1_600)))?.count, 1_600)
            XCTAssertNil(words(.init(text: "Long", kind: kind), .text(String(repeating: "a", count: 1_601))), "too long is refused, never cut")
        }
    }
    func testWhatChangesLaterDoesNotChangeTheAnswers() throws {
        let center = center(); var set = asks("Eau", [.init(text: "Combien ?", kind: .number, unit: "litres", min: 0, max: 5, step: 0.5), .init(text: "Une remarque")])
        XCTAssertTrue(center.save(set)); XCTAssertTrue(answer(center, set, [.text("1,5"), nil]))
        set.name = "Boire"; set.questions = [.init(text: "Autre question")]
        XCTAssertTrue(center.save(set))
        let record = try XCTUnwrap(self.center().records(on: friday).first)
        XCTAssertEqual(record.name, "Eau"); XCTAssertEqual(record.words, "Combien ? 1,5 litres")
    }
    func testNothingIsWrittenWithoutAnAnswerAndTheSameDayIsKeptOnce() {
        let center = center(), set = one("Lecture"); XCTAssertTrue(center.save(set))
        XCTAssertTrue(answer(center, set, [nil])); XCTAssertTrue(center.records(on: friday).isEmpty); XCTAssertNotNil(center.asked(dayIsOver: false))
        XCTAssertTrue(answer(center, set, [.text("Un")])); XCTAssertNil(center.asked(dayIsOver: false)); XCTAssertTrue(answer(center, set, [.text("Deux")]))
        XCTAssertEqual(center.records(on: friday).map(\.words), ["Qu’est-ce que tu as lu ? Deux"])
        now = at(9, day: 1); XCTAssertNotNil(center.asked(dayIsOver: false), "asked again the day after")
    }
    /// Opened again, each kind of question shows what was answered, and « Passer » leaves it.
    func testAnsweredQuestionsOpenWithTheirAnswers() {
        let values: [(OwnQuestion, CheckinAnswer)] = [
            (.init(text: "Forme ?", kind: .scale, steps: 10), .scale(7)), (.init(text: "Où ?", kind: .choice, options: ["Ici", "Là"], other: true), .text("Ailleurs")),
            (.init(text: "Quoi ?", kind: .multi, options: ["Un", "Deux, trois", "Trois"]), .picks(["Un", "Deux, trois"])), (.init(text: "Fait ?", kind: .yesno), .text(OwnQuestion.yes)),
            (.init(text: "Combien ?", kind: .number, unit: "km", min: 0, max: 20, step: 0.5), .text("7,5")), (.init(text: "Un mot ?"), .text("Bien")),
            (.init(text: "Raconte", kind: .long), .text("Une ligne\nDeux lignes")), (.init(text: "Quand ?", kind: .time), .text("7:30")), (.init(text: "Combien de temps ?", kind: .duration), .text("45")),
        ]
        let center = center(); XCTAssertTrue(center.save(asks("Tout", values.map(\.0)))); let set = center.sets[0]
        XCTAssertNil(center.run(set).answer); XCTAssertTrue(answer(center, set, values.map(\.1)))
        let kept = center.records(on: friday), run = center.run(set)
        XCTAssertEqual(kept.first?.entries.count, values.count)
        for (own, value) in values { XCTAssertEqual(run.answers[own.id.uuidString], own.clean(value), own.text) }
        XCTAssertTrue(answer(center, set, values.map { _ in nil })); XCTAssertEqual(center.records(on: friday), kept)
        now = at(9, day: 1); XCTAssertNil(center.run(set).answer, "another day starts empty")
    }
    func testTheMomentOfEachSet() {
        let center = center(), daily = one("Matin", minute: 540), week = one("Semaine", .weekdays, minute: 600), focus = one("Séance", .focus), last = one("Fin", .last)
        for set in [daily, week, focus, last] { XCTAssertTrue(center.save(set)) }
        func asked(_ over: Bool = false) -> [String] { QuestionSetRules.due(center.book, now: now, dayIsOver: over, session: ended).map(\.set.name) }
        now = at(8, 59); XCTAssertEqual(asked(), []); now = at(9); XCTAssertEqual(asked(), ["Matin"]); now = at(10); XCTAssertEqual(asked(), ["Matin", "Semaine"])
        now = at(10, day: 1); XCTAssertEqual(asked(), ["Matin"], "a Saturday")
        now = at(15); XCTAssertEqual(asked(true), ["Matin", "Semaine", "Fin"]); XCTAssertFalse(asked().contains("Fin"))
        ended = EndedSession(id: UUID(), end: at(14, 50)); XCTAssertEqual(asked(), ["Matin", "Semaine", "Séance"])
        XCTAssertTrue(answer(center, focus, [.text("Bien")])); XCTAssertFalse(asked().contains("Séance"))
        ended = EndedSession(id: UUID(), end: at(14, 55)); XCTAssertTrue(asked().contains("Séance"), "each session is asked for")
        XCTAssertTrue(answer(center, focus, [.text("Mal")])); XCTAssertEqual(center.records(on: friday).count, 2)
        now = at(1, day: 1); XCTAssertEqual(center.day(last), friday, "after midnight, the evening is the day that ends")
    }
    func testOnlyARealSessionIsAskedAbout() {
        func session(_ minutes: Double, _ reason: FocusSession.Event.Reason?) -> FocusSession {
            var value = FocusSession(intent: "Écrire", mode: .init(kind: .free), startedAt: at(9))
            value.events = [.init(kind: .start, at: at(9))]
            if let reason { value.events.append(.init(kind: .stop, at: at(9).addingTimeInterval(minutes * 60), reason: reason)) }
            return value
        }
        XCTAssertNil(EndedSession.last([session(30, nil)])); XCTAssertNil(EndedSession.last([session(3, .member)])); XCTAssertNil(EndedSession.last([session(30, .appClosed)]))
        XCTAssertEqual(EndedSession.last([session(30, .completed), session(20, .member)])?.end, at(9, 30))
    }
    /// Invariant 1: the answers of Goalong’s own questions are read as before, and their file is not touched.
    func testTheFileOfTheOtherQuestionsDoesNotChange() throws {
        let checkin = CheckinCenter(store: .init(directory: directory, name: "checkin"), clock: { self.now }, plan: { _, _ in })
        var run = CheckinRun(.morning); run.give(.scale(2)); run.next(); run.skip(); run.give(.text("Lire")); run.next()
        XCTAssertTrue(checkin.finish(run))
        let file = directory.appendingPathComponent("checkin.json"), before = try Data(contentsOf: file)
        let center = center(), set = one("Lecture"); XCTAssertTrue(center.save(set)); XCTAssertTrue(answer(center, set, [.text("Un")])); center.delete(set.id)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertFalse(checkin.finish(center.run(set)), "a set is never written there")
        XCTAssertEqual(try Data(contentsOf: file), before)
        let newer = Data("{\"version\":99}".utf8), sets = directory.appendingPathComponent("sets.json"); try newer.write(to: sets)
        let other = self.center(); XCTAssertTrue(other.isReadOnly); XCTAssertFalse(other.save(set)); XCTAssertEqual(try Data(contentsOf: sets), newer)
    }
    func testAccueilAsksGoalongsQuestionsFirst() {
        let checkin = CheckinCenter(store: .init(directory: directory, name: "checkin"), clock: { self.now }, plan: { _, _ in })
        let center = center(); XCTAssertTrue(center.save(one("Lecture")))
        func moment() -> HomeMoment? { HomeMoment.now(checkin: checkin, routines: RoutineRules(book: .init(), today: HabitDay(now), minute: 0), today: nil, sets: center) }
        XCTAssertEqual(moment(), .questions(.morning)); checkin.pause(.morning, true)
        XCTAssertEqual(moment(), .set(center.sets[0])); center.pause(center.sets[0].id, true); XCTAssertNil(moment())
    }
    func testTheirBanner() {
        let daily = one("Lecture", minute: 540); var focus = one("Séance", .focus); focus.since = at(9)
        let book = QuestionSetBook(sets: [daily, focus]), session = EndedSession(id: UUID(), end: at(9, 40))
        func all(_ session: EndedSession?) -> [MomentNotice] {
            MomentNoticeRules.all(at: now, calendar: .current, routines: RoutineRules(book: .init(), today: HabitDay(now), minute: 0), checkin: nil, opened: [:], sets: book, session: session) { _ in nil }.filter { $0.day == friday }
        }
        XCTAssertEqual(all(nil).map(\.title), ["Lecture"]); XCTAssertEqual(all(nil).map(\.due), [at(9)]); XCTAssertEqual(all(session).map(\.due), [at(9), at(9, 40)])
        XCTAssertEqual(all(EndedSession(id: UUID(), end: at(8, 50))).map(\.title), ["Lecture"], "over before the questions were written")
        XCTAssertNotEqual(all(session).last?.key, all(EndedSession(id: UUID(), end: at(9, 40))).last?.key)
    }
}
#endif
