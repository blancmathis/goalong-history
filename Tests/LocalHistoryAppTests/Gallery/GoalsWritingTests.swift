#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// Writing one's goals of the year: the sentences, the lists, nothing lost, and the whole walk with real clicks and real keys.
@MainActor final class GoalsWritingTests: XCTestCase {
    private var root: URL!
    private let today = HabitDay(key: "2027-01-02")!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("goals-writing-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    private func center() -> GoalsCenter {
        GoalsCenter(store: .init(directory: root.appendingPathComponent("Goals"), name: "goals"), clock: { self.today.start().addingTimeInterval(36_000) })
    }

    // MARK: Sentences

    func testTheDatesOfAYearAreRead() {
        func check(_ text: String, _ due: String?, _ kind: Goal.Kind = .finish, target: Double? = nil, unit: String = "", line: UInt = #line) {
            let phrase = GoalPhrase.read(text, today: today)
            XCTAssertEqual(phrase.due?.key, due, text, line: line); XCTAssertEqual(phrase.kind, kind, text, line: line)
            XCTAssertEqual(phrase.target, target, text, line: line); XCTAssertEqual(phrase.unit, unit, text, line: line)
        }
        check("Lire 12 livres cette année", "2027-12-31", target: 12, unit: "livres")
        check("Apprendre l’italien en 2027", "2027-12-31"); check("Finir la maison d’ici fin 2027", "2027-12-31"); check("Vendre avant 2028", "2027-12-31")
        check("Finir avant la fin de l’année", "2027-12-31"); check("Voyager l’année prochaine", "2028-12-31"); check("Partir avant l’année prochaine", "2027-12-31")
        check("Perdre 5 kg avant l’été", "2027-06-20", target: 5, unit: "kg"); check("Nager cet été", "2027-09-21"); check("Courir un semi avant l’hiver 2028", "2028-12-20")
        check("Lancer le site au premier semestre", "2027-06-30"); check("Publier au 3e trimestre", "2027-09-30"); check("Publier avant le deuxième semestre", "2027-06-30")
        check("Finir avant la fin du premier semestre", "2027-06-30"); check("Publier au 1er trimestre 2028", "2028-03-31")
        check("Ranger avant la fin du mois", "2027-01-31"); check("Ranger le mois prochain", "2027-02-28"); check("Partir mi-juin", "2027-06-15")
        check("Finir avant Noël", "2027-12-24"); check("Être prêt pour la rentrée", "2027-08-31")
        check("Appeler ma sœur tous les mois", nil, .ongoing); check("Écrire chaque matin", nil, .ongoing); check("Courir tous les dimanches", nil, .ongoing)
        check("Mettre 200 € de côté par mois", nil, .ongoing, target: 200, unit: "€")
        XCTAssertEqual(GoalPhrase.read("Courir 3 fois par semaine cette année", today: today).kind, .ongoing)
        XCTAssertEqual(GoalPhrase.read("Courir 3 fois par semaine d’ici juin", today: today).kind, .finish, "an end was written")
        // Figures that count nothing.
        check("Mes résolutions 2027", nil); check("Me coucher avant 23 h tous les soirs", nil, .ongoing); check("Me lever à 7 h", nil); check("Finir 1er au tournoi", nil)
        check("Changer de métier", nil)
    }

    func testTheEndOfTheYear() {
        XCTAssertEqual(GoalPhrase.yearEnd(today).key, "2027-12-31"); XCTAssertEqual(GoalPhrase.yearEnd(HabitDay(key: "2027-11-30")!).key, "2027-12-31")
        XCTAssertEqual(GoalPhrase.yearEnd(HabitDay(key: "2026-12-28")!).key, "2027-12-31", "in December one writes the next year")
    }

    func testAListLosesItsMarksAndNothingElse() {
        XCTAssertEqual(GoalList.lines("- Lire 12 livres\r\n\n  • Courir\n3) Nager\n12. Dormir\n- [ ] 1. Ranger\n☐Écrire\n\t* Jouer\n3 repas par jour\n-5 kg"),
                       ["Lire 12 livres", "Courir", "Nager", "Dormir", "Ranger", "Écrire", "Jouer", "3 repas par jour", "-5 kg"])
        XCTAssertFalse(GoalList.isSeveral("Lire 12 livres")); XCTAssertTrue(GoalList.isSeveral("a\r\nb"))
    }

    // MARK: Nothing lost

    func testALongTextIsRefusedAndNeverCut() throws {
        let center = center(), long = String(repeating: "a", count: Goal.nameLimit + 1), id = try XCTUnwrap(center.add("Lire"))
        XCTAssertNil(center.add(long)); XCTAssertFalse(center.addAction(long, to: id)); XCTAssertFalse(center.addActions(["Bien", long], to: id))
        XCTAssertFalse(center.add([.init(title: "Nager", phrase: GoalPhrase(), side: .time), .init(title: long, phrase: GoalPhrase(), side: .time)]))
        XCTAssertEqual(center.book.goals.map(\.title), ["Lire"]); XCTAssertTrue(center.book.actions.isEmpty)
        XCTAssertNotNil(center.add(String(repeating: "b", count: Goal.nameLimit)))
        XCTAssertEqual(GoalText.over(" " + long + " "), 1); XCTAssertEqual(GoalText.tooLong(1), "Trop long de 1 lettre. Raccourcis un peu.")
    }

    func testAListIsAddedAtOnceAndTakenBackAtOnce() {
        let center = center()
        let lines = ["lire 12 livres cette année", "dormir tôt tous les soirs"]
        XCTAssertTrue(center.add(lines.map { .init(title: $0, phrase: GoalPhrase.read($0, today: today), side: .health) }))
        XCTAssertEqual(center.rules.tops.map(\.title), ["Lire 12 livres cette année", "Dormir tôt tous les soirs"]); XCTAssertEqual(center.undo?.text, "2 objectifs ajoutés.")
        XCTAssertEqual(center.book.goals.map(\.side), [.health, .health]); XCTAssertEqual(center.book.goals.map(\.kind), [.finish, .ongoing])
        center.undo?.restore()
        XCTAssertTrue(center.rules.tops.isEmpty); XCTAssertFalse(center.add([]))
    }

    func testATextBegunIsFoundAgain() throws {
        let first = center(), id = UUID()
        first.drafts.set("Apprendre le pi", for: .new(under: nil)); first.drafts.set("parce que", for: .why(id)); first.drafts.flush()
        let next = center()
        XCTAssertEqual(next.drafts.text(.new(under: nil)), "Apprendre le pi"); XCTAssertEqual(next.drafts.text(.why(id)), "parce que"); XCTAssertEqual(next.drafts.text(.doneWhen(id)), "")
        next.drafts.set("", for: .new(under: nil)); next.drafts.flush()
        XCTAssertEqual(center().drafts.text(.new(under: nil)), "")
        // A file of a later version is left alone.
        let file = root.appendingPathComponent("Goals/goals-draft.json"), later = Data("{\"version\":9}".utf8)
        try later.write(to: file)
        let locked = center(); locked.drafts.set("x", for: .action(id)); locked.drafts.flush()
        XCTAssertEqual(try Data(contentsOf: file), later); XCTAssertEqual(locked.drafts.text(.action(id)), "x")
    }

    func testThreeGoalsWithNothingToCountShareACard() throws {
        let center = center()
        for title in ["A", "B"] { center.add(title) }
        XCTAssertTrue(GoalsPage.plain(center.rules.tops, center.rules).isEmpty)
        let third = try XCTUnwrap(center.add("C"))
        center.add("Lire 12 livres", GoalPhrase.read("Lire 12 livres", today: today)); XCTAssertEqual(GoalsPage.plain(center.rules.tops, center.rules).count, 3)
        center.add("Sous C", under: third); XCTAssertTrue(GoalsPage.plain(center.rules.tops, center.rules).isEmpty, "C has its own card again")
    }

    // MARK: The walk, with real clicks and real keys

    private func walk(_ id: String, _ body: (Walk) throws -> Void) throws {
        try GallerySmokeTests.requireWindowServer()
        let entry = try XCTUnwrap(GalleryCatalog.all.first { $0.id == id })
        try GalleryRenderer.withPreparedApplication {
            try KeyAudit.withFullKeyboard {
                let ctx = GalleryContext()
                defer { ctx.finish() }
                try GalleryStateReset.all(home: ctx.home)
                let screen = try KeyAudit(entry, ctx: ctx)
                defer { screen.close() }
                // Nothing below the edge: a click must land.
                screen.window.setContentSize(NSSize(width: 1_240, height: 1_500)); GalleryRenderer.pump(0.3)
                KeyAudit.answersAsKey(screen.window)
                try body(Walk(screen: screen))
            }
        }
    }
    @MainActor private struct Walk {
        let screen: KeyAudit
        var window: NSWindow { screen.window.attachedSheet ?? screen.window }
        /// Nil after three seconds.
        func find(_ id: String) -> KeyAudit.Node? {
            let end = Date().addingTimeInterval(3)
            repeat {
                if let node = screen.nodes(in: window).first(where: { ($0.id == id || $0.label == id) && $0.frame.width > 0 }) { return node }
                GalleryRenderer.pump(0.05)
            } while Date() < end
            return nil
        }
        /// The accessibility tree only says where it is; the click is a real one.
        func click(_ id: String, line: UInt = #line) {
            guard let node = find(id) else { return XCTFail("\(id) is not on the screen", line: line) }
            let window = window, point = window.convertPoint(fromScreen: NSPoint(x: node.frame.midX, y: node.frame.midY))
            func event(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
            }
            guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return XCTFail("no event", line: line) }
            KeyAudit.answersAsKey(window)
            // A text field waits for the release inside the press: it is already in the queue then.
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(down)
            if let left = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) { window.sendEvent(left) }
            GalleryRenderer.pump(0.25)
        }
        func type(_ text: String) { for letter in text { screen.key(String(letter), 0, in: window) }; GalleryRenderer.pump(0.1) }
        func enter() { screen.key("\r", 36, in: window); GalleryRenderer.pump(0.25) }
        func escape() { screen.key("\u{1b}", 53, in: window); GalleryRenderer.pump(0.25) }
        /// What ⌘V does, without the clipboard of the person.
        func paste(_ text: String, line: UInt = #line) {
            guard let field = window.firstResponder as? NSTextView else { return XCTFail("no cursor", line: line) }
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            board.clearContents(); board.setString(text, forType: .string)
            XCTAssertTrue(field.readSelection(from: board), line: line); GalleryRenderer.pump(0.25)
        }
    }

    func testGoalsAreWrittenOneAfterTheOther() throws {
        try walk("objectifs/vide") { walk in
            let center = GoalsCenter.current, draft = { center.drafts.text(.new(under: nil)) }
            walk.click("goals-add-field")
            walk.type("lire 12 livres cette année"); XCTAssertEqual(draft(), "lire 12 livres cette année"); walk.enter()
            XCTAssertEqual(center.book.goals.map(\.title), ["Lire 12 livres cette année"]); XCTAssertEqual(draft(), "")
            XCTAssertNotNil(walk.find("goal-added"), "it is said")
            // Without a click: the cursor stayed.
            walk.type("nager"); walk.click("goal-year-end"); walk.click("goals-add-submit")
            XCTAssertEqual(center.book.goals.last?.title, "Nager"); XCTAssertEqual(center.book.goals.last?.due, GoalPhrase.yearEnd(center.today))
            walk.type("dormir tôt tous les soirs"); walk.enter()
            XCTAssertEqual(center.book.goals.map(\.title), ["Lire 12 livres cette année", "Nager", "Dormir tôt tous les soirs"]); XCTAssertEqual(center.book.goals.last?.kind, .ongoing)
            // A list: shown first, then added.
            walk.paste("- Ranger le garage\n- Apprendre l’italien en 2030\n- Nager\n")
            XCTAssertEqual(draft(), "Ranger le garage\nApprendre l’italien en 2030\nNager"); XCTAssertEqual(center.book.goals.count, 3)
            XCTAssertNotNil(walk.find("goal-list-count"))
            walk.click("goal-list-remove-0"); XCTAssertEqual(draft(), "Apprendre l’italien en 2030\nNager")
            walk.click("goal-list-add")
            XCTAssertEqual(center.book.goals.count, 4, "« Nager » was there already"); XCTAssertEqual(center.book.goals.last?.due?.key, "2030-12-31"); XCTAssertEqual(draft(), "")
            // Too long: kept whole, not added.
            let long = String(repeating: "très long ", count: 12)
            walk.click("goals-add-field"); walk.paste(long); walk.enter()
            XCTAssertEqual(draft(), long); XCTAssertEqual(center.book.goals.count, 4); XCTAssertNotNil(walk.find("goal-too-long"))
            // Another page and back, then Goalong closed and opened.
            center.open(center.book.goals[0].id); GalleryRenderer.pump(0.3); walk.click("goal-back")
            XCTAssertNotNil(walk.find("goals-add-field")); XCTAssertEqual(draft(), long)
            center.drafts.flush()
            let again = GoalsCenter(store: try GalleryGoals.store(), clock: { GalleryClock.now })
            XCTAssertEqual(again.book, center.book); XCTAssertEqual(again.drafts.text(.new(under: nil)), long)
        }
    }

    func testAGoalIsCompletedOnItsPage() throws {
        try walk("objectifs/resolutions") { walk in
            let center = GoalsCenter.current, id = try XCTUnwrap(GalleryGoals.id("Ranger le garage", in: center)), goal = { center.book.goal(id) }
            walk.click("goal-row-\(id.uuidString)"); XCTAssertEqual(center.opened, id)
            walk.click("goal-done-when"); walk.type("la voiture y rentre"); walk.enter(); XCTAssertEqual(goal()?.doneWhen, "la voiture y rentre")
            // Left without Return: saved all the same.
            walk.click("goal-why"); walk.type("je perds du temps"); XCTAssertNil(goal()?.why)
            walk.click("goal-back"); XCTAssertNil(center.opened); XCTAssertEqual(goal()?.why, "je perds du temps")
            walk.click("goal-row-\(id.uuidString)")
            walk.click("goal-foot-child"); walk.type("trier"); walk.enter(); walk.type("vendre le vélo"); walk.enter()
            XCTAssertEqual(center.rules.children(id).map(\.title), ["Trier", "Vendre le vélo"])
            walk.escape(); XCTAssertNotNil(walk.find("goal-add-child"), "Escape gives the field up")
            walk.click("goal-foot-action"); walk.type("acheter des bacs"); walk.enter(); walk.type("louer un camion"); walk.enter()
            XCTAssertEqual(center.rules.actions(id).map(\.title), ["acheter des bacs", "louer un camion"])
            // What is counted, then the value of today.
            walk.click("goal-foot-measure"); XCTAssertNotNil(walk.screen.window.attachedSheet)
            walk.type("Étagères"); walk.click("goal-edit-target"); walk.type("10"); walk.click("goal-edit-save")
            XCTAssertEqual(goal()?.measure?.target, 10); XCTAssertEqual(goal()?.measure?.name, "Étagères")
            walk.click("goal-value"); walk.type("3"); walk.enter(); XCTAssertEqual(center.book.values(id).map(\.value), [3])
            // The date, in two clicks.
            walk.click("goal-due"); walk.click("goal-edit-year-end"); walk.click("goal-edit-save"); XCTAssertEqual(goal()?.due, GoalPhrase.yearEnd(center.today))
            // Moved under another goal, and back to the top, in the window « Déplacer » itself. Its menu is not clicked: an open menu would be seen.
            let other = try XCTUnwrap(GalleryGoals.id("Changer de métier", in: center)), page = walk.screen.window
            for (place, parent) in [("Changer de métier", Optional(other)), ("Aucun autre objectif", nil)] {
                let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                panel.contentView = NSHostingView(rootView: GoalMoveSheet(goal: try XCTUnwrap(goal()), center: center) { page.endSheet(panel) })
                page.beginSheet(panel); GalleryRenderer.pump(0.4)
                XCTAssertNotNil(walk.find("goal-move-sheet")); walk.click(place)
                XCTAssertNil(page.attachedSheet, "the choice closes it"); XCTAssertEqual(center.rules.parent(try XCTUnwrap(goal()))?.id, parent)
                if page.attachedSheet != nil { page.endSheet(panel) }
            }
            // Ended, and taken back with a real click.
            for end in [center.finish, center.pause, center.drop] {
                end(id); GalleryRenderer.pump(0.4); XCTAssertNotEqual(goal()?.status, .active)
                walk.click("page-undo"); XCTAssertEqual(goal()?.status, .active)
            }
            XCTAssertEqual(GoalsCenter(store: try GalleryGoals.store(), clock: { GalleryClock.now }).book, center.book)
        }
    }
}
#endif
