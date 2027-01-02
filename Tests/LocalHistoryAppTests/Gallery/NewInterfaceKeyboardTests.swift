#if os(macOS)
import AppKit
import GoalongHeadlessTestSupport
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// Keyboard and VoiceOver audit of the new interface, on the gallery's screens, without a visible window (`make test-ui`).
/// `GOALONG_KEYBOARD_UI_TESTS`: folder for the survey (one JSON per screen). `GOALONG_KEYBOARD_ONLY`: some screens, by id.
final class NewInterfaceKeyboardTests: XCTestCase {
    /// Popovers, small panels and full-screen moments: they have no visible title to mark.
    static let untitled = ["accueil/reglages-verrouille-ferme", "accueil/respirer-par-regle", "accueil/sons-mini-lecteur", "accueil/sons-reglages", "calendrier/ajout",
                           "calendrier/modifier", "menubar-nouveau/menu-seance", "menubar-nouveau/seance", "seance-notes/panneau-seance", "routines/joue-coche",
                           "routines/joue-respirer", "routines/banniere", "pause-minuteur/panneau", "routine-bloque/reglage-demain"]
    /// Pages and sheets still made of the old interface's parts: a title is read, then the control that repeats it.
    static let readTwice = ["accueil/page-activite", "accueil/reglages-feuille-bilan-relu", "accueil/reglages-feuille-definition", "accueil/reglages-feuille-donnees-chatgpt",
                            "accueil/reglages-feuille-plan", "accueil/reglages-feuille-review", "accueil/reglages-feuille-start", "entrainement/feuille-reecrire"]

    /// Each control has a name and its state, Tab and Shift-Tab reach it with a visible focus, titles are titles, nothing is read twice.
    @MainActor func testEveryScreenIsNamedAndReachedWithTab() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["GOALONG_KEYBOARD_UI_TESTS"] else { throw XCTSkip("Opt-in keyboard and VoiceOver audit: make test-ui") }
        try GallerySmokeTests.requireWindowServer()
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let only = env["GOALONG_KEYBOARD_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        try GalleryRenderer.withPreparedApplication {
            try KeyAudit.withFullKeyboard {
                for entry in GalleryCatalog.all where only?.contains(entry.id) ?? true {
                    let ctx = GalleryContext()
                    try GalleryStateReset.all(home: ctx.home)
                    let start = Date()
                    do {
                        let screen = try KeyAudit(entry, ctx: ctx)
                        let nodes = screen.nodes(), stops = screen.walk(), back = screen.walk(back: true, shots: false)
                        for problem in KeyAudit.problems(entry.id, nodes: nodes, stops: stops, back: back) { XCTFail(problem) }
                        let json: [String: Any] = ["id": entry.id, "seconds": Date().timeIntervalSince(start), "nodes": nodes.map(\.json), "stops": stops.map(\.json)]
                        try JSONSerialization.data(withJSONObject: json).write(to: URL(fileURLWithPath: out + "/" + entry.id.replacingOccurrences(of: "/", with: "_") + ".json"))
                        screen.close()
                    } catch { XCTFail("\(entry.id): \(error)") }
                    ctx.finish()
                }
            }
        }
    }
}

/// Not in `make test-ui` yet: run it with `GOALONG_KEYBOARD_TRIPS=<folder> make check FILTER=NewInterfaceKeyboardTripTests`.
final class NewInterfaceKeyboardTripTests: XCTestCase {
    /// Drawn over the page by the page itself: Escape closes them like a sheet.
    static let overlays: Set = ["calendar-add", "calendar-when", "calendar-block", "Course au parc", "calendar-find", "calendar-row", "Revue de code",
                                "Atelier de lancement", "journal-date", "Compte pour"]
    /// A field that takes the place of its button: Escape gives it up, and the button comes back.
    static let fields: Set = ["home-note", "goal-add-action", "goal-foot-child", "journal-search-open", "journal-away-row"]
    /// The page itself changes (a line opens, another page, another room): Escape has nothing to close.
    static let unfolds: Set = ["routine-row-Matin", "goals-why", "goal-row", "journal-row", "training-day-6", "calendar-plan",
                               "blocking-list-more", "menubar-more", "menubar-note", "Lumière", "Sons"]
    // Not here: « checkin-open-… » opens over the window of the app (MomentStage), which the gallery does not have. By hand.
    /// What to press on each screen: an identifier or the start of a label; a longer path goes on in what opened.
    static let trips: [(String, [[String]])] = [
        ("seance-notes/accueil-notes", [["home-note-list"], ["home-note"]]),
        ("habitudes/accueil-semaine", [["home-score"]]),
        ("accueil/blocage-choses-reunies", [["blocages-new-rule"], ["blocking-new-list"], ["Échecs"], ["Désactiver Échecs cette fois"],
                                              ["YouTube", "blocage-limits-delete"], ["blocking-list-Soir*", "blocking-list-more", "Supprimer"]]),
        ("accueil/blocage-en-cours", [["Réseaux sociaux."], ["Désactiver Réseaux sociaux cette fois"]]),
        ("habitudes/semaine", [["habits-new"], ["habit-row"]]),
        ("routines/page", [["routine-row-Matin"], ["checkin-new-set"], ["checkin-answers-morning"]]),
        ("routines/a-soi-page", [["checkin-new-set"], ["checkin-edit-set"]]),
        ("routines/ouverte", [["+ Ajouter une étape"], ["Modifier"]]),
        ("tours/ouvert", [["round-edit"], ["round-step-Choisir"]]),
        ("objectifs/liste", [["goals-new"], ["goals-why"], ["goal-row"], ["goal-menu"]]),
        ("objectifs/chiffre", [["goal-due"], ["goal-done-when"], ["goal-add-action"], ["goal-add-habit"], ["goal-foot-child"]]),
        ("calendrier/semaine", [["calendar-add", "calendar-when"], ["calendar-block"], ["Course au parc"], ["calendar-plan"], ["calendar-find"]]),
        ("calendrier/jour", [["calendar-add"], ["calendar-row"]]),
        ("calendrier/mois", [["Revue de code"], ["Atelier de lancement"]]),
        ("journal/jour", [["journal-date"], ["Compte pour"], ["journal-row"], ["journal-search-open"], ["journal-share"]]),
        ("journal/trous", [["journal-away-row"]]),
        ("entrainement/a-faire", [["training-new"], ["training-edit"], ["training-day-6"]]),
        ("accueil/page-ecran", [["screen-new-rule"]]),
        ("accueil/respirer-fenetre", [["breathe-new-rule"]]),
        ("accueil/repas-fenetre", [["food-targets"]]),
        ("pratiques/pour-toi", [["practice-card-bed"]]),
        ("sources/page", [["sources-add"], ["sources-device-mac"], ["sources-add-device"], ["source-row-calendar"], ["source-row-health"]]),
        ("accueil/reglages-travail-ouvert", [["settings-work-definition"], ["settings-work-past"], ["settings-work-start"]]),
        ("accueil/reglages-volet-blocking", [["settings-work-jev"], ["settings-work-words"], ["settings-work-modules"]]),
        ("accueil/reglages-volet-records", [["settings-exclusions"], ["settings-details"], ["settings-privacy"]]),
        ("accueil/reglages-volet-mac", [["settings-account"], ["settings-tools"], ["settings-erase"], ["settings-permissions-open"]]),
        ("accueil/reglages-volet-leaves", [["settings-together-open"], ["settings-chatgpt-open"], ["settings-chatgpt-preview"]]),
        ("menubar-nouveau/repos", [["menubar-more"], ["menubar-note"], ["Lumière"], ["Sons"]]),
    ]

    /// Space opens, Escape closes what is on top and nothing else, and the focus comes back to what opened it.
    @MainActor func testWhatOpensClosesWithEscapeAndGivesTheFocusBack() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["GOALONG_KEYBOARD_TRIPS"] else { throw XCTSkip("Opt-in keyboard and VoiceOver trips") }
        try GallerySmokeTests.requireWindowServer()
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let only = env["GOALONG_KEYBOARD_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        var all: [[String: Any]] = []
        try GalleryRenderer.withPreparedApplication {
            try KeyAudit.withFullKeyboard {
                for (id, paths) in Self.trips where only?.contains(id) ?? true {
                    guard let entry = GalleryCatalog.all.first(where: { $0.id == id }) else { XCTFail("no screen \(id)"); continue }
                    for path in paths {
                        let ctx = GalleryContext()
                        try GalleryStateReset.all(home: ctx.home)
                        do {
                            let screen = try KeyAudit(entry, ctx: ctx)
                            try Data("\(id): \(path.joined(separator: " > "))\n".utf8).write(to: URL(fileURLWithPath: out + "/_now.txt"))
                            let found = screen.trip(id, path)
                            all += found.map(\.json)
                            for problem in found.compactMap(\.problem) { XCTFail(problem) }
                            // A rule with two lists: the question has three answers.
                            if path.last == "Supprimer" {
                                for answer in ["Annuler", "Supprimer toute la règle", "Supprimer cette liste seulement"] {
                                    XCTAssertTrue(found.last?.holds.contains("[\(answer)]") == true, "\(id): « \(answer) » is missing: \(found.last?.holds ?? "")")
                                }
                            }
                            if let sheet = screen.window.attachedSheet { screen.window.endSheet(sheet) }
                            screen.close()
                        } catch { XCTFail("\(id): \(error)") }
                        ctx.finish()
                        try JSONSerialization.data(withJSONObject: all, options: .prettyPrinted).write(to: URL(fileURLWithPath: out + "/_trips.json"))
                    }
                }
            }
        }
    }
}

/// Return, in the two sheets of Réglages where it became the default button. Same folder variable as the trips.
extension NewInterfaceKeyboardTripTests {
    @MainActor private func onScreen(_ id: String, _ body: (KeyAudit) throws -> Void) throws {
        guard ProcessInfo.processInfo.environment["GOALONG_KEYBOARD_TRIPS"] != nil else { throw XCTSkip("Opt-in keyboard and VoiceOver trips") }
        try GallerySmokeTests.requireWindowServer()
        let entry = try XCTUnwrap(GalleryCatalog.all.first { $0.id == id })
        try GalleryRenderer.withPreparedApplication {
            try KeyAudit.withFullKeyboard {
                let ctx = GalleryContext()
                defer { ctx.finish() }
                try GalleryStateReset.all(home: ctx.home)
                let screen = try KeyAudit(entry, ctx: ctx)
                defer { screen.close() }
                KeyAudit.answersAsKey(screen.window)
                try body(screen)
            }
        }
    }

    /// « Tes consignes »: in the text, Return starts a line and saves nothing; outside it, Return saves.
    @MainActor func testReturnInTheGuidanceStartsALineAndSavesNothing() throws {
        try onScreen("accueil/reglages-feuille-consignes") { screen in
            let before = GoalongAnalysisSelection.load(), text = try XCTUnwrap(screen.longText(), "no long text")
            screen.window.makeFirstResponder(text)
            text.insertText("a", replacementRange: text.selectedRange())
            GalleryRenderer.pump(0.3)
            let save = try XCTUnwrap(screen.nodes().first { $0.id == "settings-guidance-save" })
            XCTAssertTrue(save.enabled, "« Enregistrer » is off: Return would prove nothing")
            screen.key("\r", 36)
            GalleryRenderer.pump(0.3)
            XCTAssertEqual(text.string, "a\n", "Return in the text")
            XCTAssertEqual(GoalongAnalysisSelection.load().revision, before.revision, "Return in the text saved")
            // The same key outside the text: the button answers, so the silence above is the text's.
            screen.window.makeFirstResponder(nil)
            screen.key("\r", 36) { GoalongAnalysisSelection.load().revision != before.revision }
            GalleryRenderer.pump(0.3)
            XCTAssertEqual(GoalongAnalysisSelection.load().outputGuidance, "a", "Return outside the text does not save")
        }
    }

    /// « Exporter l'activité »: Return asks once where to write, from the sheet as it opens and from one of its choices.
    /// The save panel is answered « Annuler »: nothing is written.
    @MainActor func testReturnExportsOnce() throws {
        for tabs in [0, 3] {
            try onScreen("accueil/reglages-feuille-export") { screen in
                let panels = SavePanels()
                defer { panels.restore() }
                if tabs > 0 { for _ in 0..<tabs { screen.key("\t", 48) } }
                screen.key("\r", 36) { GalleryRenderer.pump(0.02); return panels.count > 0 || screen.shows("Lecture…") }
                let deadline = Date().addingTimeInterval(30)
                while panels.count == 0, Date() < deadline { GalleryRenderer.pump(0.05) }
                GalleryRenderer.pump(1)
                XCTAssertEqual(panels.count, 1, "after \(tabs) Tab, from \(screen.focusName(in: screen.window))")
                XCTAssertFalse(screen.shows("Lecture…"), "after \(tabs) Tab: still reading")
            }
        }
    }
}

/// Counts the file panels the app would run, and answers « Annuler » without showing them.
@MainActor private final class SavePanels {
    private(set) var count = 0
    private var undo: [() -> Void] = []

    init() {
        let panel: @convention(block) (AnyObject) -> Int = { [weak self] _ in
            MainActor.assumeIsolated { self?.count += 1 }
            return NSApplication.ModalResponse.cancel.rawValue
        }
        let modal: @convention(block) (AnyObject, NSWindow) -> Int = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.count += 1 }
            return NSApplication.ModalResponse.cancel.rawValue
        }
        replace(NSSavePanel.self, #selector(NSSavePanel.runModal), panel)
        replace(NSApplication.self, #selector(NSApplication.runModal(for:)), modal)
    }
    private func replace(_ type: AnyClass, _ selector: Selector, _ block: Any) {
        guard let method = class_getInstanceMethod(type, selector) else { return XCTFail("no \(selector)") }
        let was = method_setImplementation(method, imp_implementationWithBlock(block))
        undo.append { method_setImplementation(method, was) }
    }
    func restore() { undo.forEach { $0() }; undo = [] }
}

/// Ordered in only under the headless harness (alpha 0), and it answers as the key window: SwiftUI gives it the keyboard.
final class KeyAuditWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor final class KeyAudit {
    struct Node {
        let depth: Int
        let role, subrole, label, title, value, help, id, placeholder: String
        let frame: NSRect; let enabled, selected: Bool; let actions, custom: [String]; let leaf: Bool
        static let controls: Set<String> = ["AXButton", "AXCheckBox", "AXTextField", "AXTextArea", "AXPopUpButton", "AXSlider", "AXMenuButton", "AXRadioButton",
                                            "AXLink", "AXDisclosureTriangle", "AXIncrementor", "AXDateTimeArea"]
        var interacts: Bool { Self.controls.contains(role) }
        var name: String { [label, title, role.hasPrefix("AXText") ? placeholder : ""].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "" }
        var spoken: String { [label.isEmpty ? title : label, value].filter { !$0.isEmpty }.joined(separator: ", ") }
        var isMenu: Bool { role == "AXMenuButton" || role == "AXPopUpButton" }
        private var isPressable: Bool { interacts && enabled && frame.width > 0 }
        func isNamed(_ name: String) -> Bool { isPressable && (id == name || label == name || title == name) }
        /// « name* »: the start of an identifier.
        func answers(_ name: String) -> Bool {
            if name.hasSuffix("*") { return isPressable && id.hasPrefix(name.dropLast()) }
            return isPressable && (id == name || id.hasPrefix(name + "-") || label.hasPrefix(name) || title.hasPrefix(name))
        }
        var json: [String: Any] {
            ["d": depth, "r": role, "s": subrole, "l": label, "t": title, "v": value, "h": help, "i": id, "p": placeholder, "on": enabled, "sel": selected,
             "a": actions, "c": custom, "leaf": leaf, "f": [frame.minX, frame.minY, frame.width, frame.height].map { ($0.isFinite ? Double($0) : 0).rounded() }]
        }
    }
    struct Stop {
        let kind: String; let frame, shown: NSRect; let ring: String
        var json: [String: Any] { ["k": kind, "ring": ring, "f": [frame.minX, frame.minY, frame.width, frame.height].map { Double($0).rounded() }] }
    }
    let window: KeyAuditWindow, host: NSView
    private var origins: [ObjectIdentifier: NSPoint] = [:]

    /// What a press of Space opened, whether Escape closed it alone, and whether the focus came back to what opened it.
    struct Trip {
        var screen = "", path: [String] = [], reached = false, opened = "nothing", first = "", holds = "", stops = 0, alone = true, escapes = false, back = false, note = ""
        var json: [String: Any] { ["screen": screen, "path": path, "reached": reached, "opened": opened, "first": first, "holds": holds, "stops": stops,
                                   "alone": alone, "escapes": escapes, "back": back, "note": note] }
        var problem: String? {
            let name = "\(screen): \(path.joined(separator: " > "))"
            guard reached else { return "\(name): \(note)" }
            if opened == "nothing" { return "\(name): Space opens nothing" }
            // The menus are macOS's own, Escape and focus included: never opened here, their window would be a real one.
            if opened == "menu" { return nil }
            let last = path.last ?? "", isField = NewInterfaceKeyboardTripTests.fields.contains(last)
            if opened == "in the page", !isField, !NewInterfaceKeyboardTripTests.overlays.contains(last) {
                return NewInterfaceKeyboardTripTests.unfolds.contains(last) ? nil : "\(name): changes the page, and no list of the test says how (\(note))"
            }
            if !alone { return "\(name): one Escape closed it with what was above it" }
            if !escapes { return "\(name): Escape does not close it (\(note))" }
            if isField { return nil }
            return back ? nil : "\(name): the focus does not come back (\(note))"
        }
    }

    static func problems(_ id: String, nodes: [Node], stops: [Stop], back: [Stop]) -> [String] {
        var found: [String] = []
        let controls = nodes.filter { $0.interacts && $0.frame.width > 0 && $0.frame.height > 0 }
        // The arrows of a scroll bar and of a date field belong to macOS, which names them by their kind.
        for node in controls where node.name.isEmpty && !["AXIncrementPage", "AXDecrementPage", "AXIncrementArrow", "AXDecrementArrow"].contains(node.subrole) {
            found.append("no name: \(node.role) \(node.id) \(node.value) \(node.frame)")
        }
        for node in controls where ["AXCheckBox", "AXRadioButton", "AXSlider", "AXPopUpButton"].contains(node.role) && node.value.isEmpty { found.append("no state: \(node.role) \(node.name)") }
        for node in controls where node.enabled && !node.name.isEmpty {
            if !stops.contains(where: { Self.covers($0.frame, node.frame) }) { found.append("Tab never reaches: \(node.role) \(node.name)") }
        }
        if stops.count != back.count { found.append("Tab stops \(stops.count) times, Shift-Tab \(back.count) times") }
        // Type 0: macOS draws the ring itself, in the real key window only. A long text shows its caret.
        for stop in stops where stop.ring == "pixels 0 type 1" && !stop.kind.contains("Field") { found.append("no visible focus: \(stop.kind) \(stop.frame)") }
        if !nodes.contains(where: { $0.role == "AXHeading" }), !NewInterfaceKeyboardTests.untitled.contains(where: id.hasPrefix) { found.append("no title") }
        let read = nodes.filter { $0.leaf && !($0.name + $0.value).isEmpty }
        for (one, next) in zip(read, read.dropFirst()) where one.role == "AXStaticText" || next.role == "AXStaticText" {
            let text = one.name.isEmpty ? one.value : one.name
            if text.count > 2, text == (next.name.isEmpty ? next.value : next.name), !NewInterfaceKeyboardTests.readTwice.contains(id) { found.append("read twice: \(text)") }
        }
        return found.map { "\(id): \($0)" }
    }
    static func covers(_ stop: NSRect, _ control: NSRect) -> Bool {
        let both = stop.intersection(control)
        guard !both.isNull else { return false }
        return both.width * both.height > 0.5 * min(stop.width * stop.height, control.width * control.height) && stop.width * stop.height < 6 * control.width * control.height + 400
    }

    /// Follows `path`: each name (identifier, or start of a label) is reached with Tab and pressed with Space, then Escape walks back.
    func trip(_ screen: String, _ path: [String]) -> [Trip] { trip(screen, path[...], done: [], in: window) }

    private func trip(_ screen: String, _ path: ArraySlice<String>, done: [String], in window: NSWindow) -> [Trip] {
        guard let name = path.first else { return [] }
        var trip = Trip(screen: screen, path: done + [name])
        let all = nodes(in: window)
        guard let node = all.first(where: { $0.isNamed(name) }) ?? all.first(where: { $0.answers(name) }) else { trip.note = "absent"; return [trip] }
        guard let stop = walk(in: window, shots: false, until: { Self.same($0.frame, node.frame) }).last, Self.same(stop.frame, node.frame) else { trip.note = "not reached with Tab"; return [trip] }
        trip.reached = true
        if node.isMenu { trip.opened = "menu"; return [trip] }
        let responder = window.firstResponder, before = Set(nodes(in: window).map(\.spoken)), sheets = window.attachedSheet, children = window.childWindows ?? []
        key(" ", 49, in: window)
        GalleryRenderer.pump(0.5)
        var rest: [Trip] = []
        if let sheet = window.attachedSheet, sheet !== sheets {
            Self.answersAsKey(sheet)
            GalleryRenderer.pump(0.15)
            trip.opened = "sheet"; trip.first = focusName(in: sheet); trip.holds = Self.texts(sheet) + " " + nodes(in: sheet).filter { $0.role == "AXButton" }.map { "[\($0.name)]" }.joined(separator: " ")
            trip.stops = walk(in: sheet, shots: false).count
            rest = self.trip(screen, path.dropFirst(), done: trip.path, in: sheet)
            trip.alone = window.attachedSheet === sheet
            key("\u{1B}", 53, in: sheet)
            GalleryRenderer.pump(0.5)
            trip.escapes = window.attachedSheet == nil
            if !trip.escapes { trip.note = window.attachedSheet?.attachedSheet.map { "asks: \(Self.texts($0))" } ?? "stays" }
        } else if let popover = window.childWindows?.first(where: { !children.contains($0) }) {
            Self.answersAsKey(popover)
            GalleryRenderer.pump(0.15)
            trip.opened = "popover"; trip.first = focusName(in: popover)
            rest = self.trip(screen, path.dropFirst(), done: trip.path, in: popover)
            trip.alone = window.childWindows?.contains(popover) == true
            key("\u{1B}", 53, in: popover)
            GalleryRenderer.pump(0.5)
            trip.escapes = window.childWindows?.contains(popover) != true
            if !trip.escapes { trip.note = "stays" }
        } else {
            let after = Set(nodes(in: window).map(\.spoken)), new = after.subtracting(before)
            guard !new.isEmpty else { trip.note = "nothing new"; return [trip] }
            trip.opened = "in the page"; trip.first = focusName(in: window)
            trip.note = new.sorted().prefix(4).joined(separator: " | ")
            rest = self.trip(screen, path.dropFirst(), done: trip.path, in: window)
            if NewInterfaceKeyboardTripTests.unfolds.contains(name) { return [trip] + rest }
            trip.alone = !new.isDisjoint(with: Set(nodes(in: window).map(\.spoken)))
            key("\u{1B}", 53, in: window)
            GalleryRenderer.pump(0.5)
            trip.escapes = new.isDisjoint(with: Set(nodes(in: window).map(\.spoken)))
        }
        let now = self.stop(in: window, rest: nil, shots: false)
        trip.back = window.firstResponder === responder || now.map { Self.same($0.frame, stop.shown) } ?? false
        if !trip.back { trip.note += " -> focus: \(focusName(in: window))" }
        return [trip] + rest
    }

    static func same(_ a: NSRect, _ b: NSRect) -> Bool {
        let both = a.intersection(b)
        guard !both.isNull, both.width > 0, both.height > 0 else { return false }
        return both.width * both.height > 0.5 * max(1, min(a.width * a.height, b.width * b.height)) && max(a.width * a.height, b.width * b.height) < 6 * min(a.width * a.height, b.width * b.height) + 400
    }
    func focusName(in window: NSWindow) -> String {
        guard let stop = stop(in: window, rest: nil, shots: false) else { return "" }
        return nodes(in: window).filter { $0.interacts && Self.same($0.frame, stop.shown) }.min { $0.frame.width < $1.frame.width }?.spoken ?? "? \(stop.kind)"
    }
    static func texts(_ window: NSWindow) -> String {
        var found: [String] = []
        func visit(_ view: NSView) {
            if let field = view as? NSTextField { found.append(field.stringValue) } else if let button = view as? NSButton { found.append("[\(button.title)]") }
            view.subviews.forEach(visit)
        }
        window.contentView.map(visit)
        return found.filter { !$0.isEmpty }.prefix(6).joined(separator: " ")
    }
    func shows(_ name: String) -> Bool { nodes().contains { $0.name == name } }
    /// The text of several lines on the screen (not the editor of a field).
    func longText() -> NSTextView? {
        func find(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.isEditable, !text.isFieldEditor { return text }
            for child in view.subviews { if let text = find(child) { return text } }
            return nil
        }
        guard let root = window.contentView else { return nil }
        return find(root)
    }
    /// The harness never makes a window key: a sheet, still invisible, answers as if it were.
    static func answersAsKey(_ window: NSWindow) {
        keyWindow = window
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    }

    private static weak var keyWindow: NSWindow?
    private static var delivered = false
    /// During the audit the app names the invisible window under test as its key window, and says when a window got an event.
    private static func standIn() -> () -> Void {
        guard let key = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow)),
              let isKey = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.isKeyWindow)),
              let send = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.sendEvent(_:))) else { return {} }
        typealias Send = @convention(c) (NSWindow, Selector, NSEvent) -> Void
        let wasKey = method_getImplementation(key), wasIsKey = method_getImplementation(isKey), wasSend = method_getImplementation(send), original = unsafeBitCast(wasSend, to: Send.self)
        let answer: @convention(block) (NSApplication) -> NSWindow? = { _ in MainActor.assumeIsolated { keyWindow } }
        let holds: @convention(block) (NSWindow) -> Bool = { window in MainActor.assumeIsolated { window === keyWindow } }
        let deliver: @convention(block) (NSWindow, NSEvent) -> Void = { window, event in
            MainActor.assumeIsolated { delivered = true }
            original(window, #selector(NSWindow.sendEvent(_:)), event)
        }
        method_setImplementation(key, imp_implementationWithBlock(answer)); method_setImplementation(isKey, imp_implementationWithBlock(holds)); method_setImplementation(send, imp_implementationWithBlock(deliver))
        return { method_setImplementation(key, wasKey); method_setImplementation(isKey, wasIsKey); method_setImplementation(send, wasSend) }
    }

    static func withFullKeyboard(_ body: () throws -> Void) throws {
        let restore = standIn()
        defer { restore() }
        guard GoalongHeadlessSetKeyboardNavigation(true) else { throw XCTSkip("Keyboard navigation cannot be turned on for this process alone on this macOS") }
        let app = NSApplication.shared, enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let was = app.accessibilityAttributeValue(enhanced)
        app.accessibilitySetValue(true, forAttribute: enhanced)
        defer { _ = GoalongHeadlessSetKeyboardNavigation(false); app.accessibilitySetValue(was ?? false, forAttribute: enhanced) }
        XCTAssertTrue(app.isFullKeyboardAccessEnabled)
        try body()
    }

    init(_ entry: GalleryEntry, ctx: GalleryContext) throws {
        let size = entry.sizes[0], start: NSSize
        switch size {
        case let .fixed(width, height): start = NSSize(width: width, height: height)
        case let .fitWidth(width): start = NSSize(width: width, height: 900)
        case let .full(width): start = NSSize(width: width, height: 790)
        }
        window = KeyAuditWindow(contentRect: NSRect(origin: .zero, size: start), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        if entry.dashboardWindow { DashboardWindowController.configure(window) }
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 100, height: 100)
        window.appearance = GalleryTheme.light.appearance
        let whole: GallerySize = entry.dashboardWindow ? .full(start.width) : size
        let content = try GalleryRenderer.root(entry, ctx, size: whole)
        host = entry.dashboardWindow ? DashboardWindowContent(rootView: content, sizing: .standardBounds) : NSHostingView(rootView: content)
        window.contentView = host
        window.setContentSize(start)
        host.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(6)
        while let ready = entry.ready, !ready(ctx), Date() < deadline { GalleryRenderer.pump(0.02) }
        GalleryRenderer.pump(0.1)
        _ = GalleryRenderer.fitContent(whole, window: window, host: host, start: start)
        window.orderFront(nil)
        window.autorecalculatesKeyViewLoop = true
        GalleryRenderer.pump(0.15)
        window.recalculateKeyViewLoop()
    }

    func close() { window.orderOut(nil); window.contentView = nil; window.close() }

    func nodes(in window: NSWindow? = nil) -> [Node] {
        var found: [Node] = [], seen = Set<ObjectIdentifier>()
        func visit(_ value: Any, _ depth: Int) {
            guard let object = value as? NSObject, found.count < 20_000, seen.insert(ObjectIdentifier(object)).inserted else { return }
            let children = Self.get(object, "accessibilityChildren") as? [Any] ?? []
            let node = Self.node(object, depth, leaf: children.isEmpty)
            if !node.role.isEmpty { found.append(node) }
            for child in children { visit(child, depth + 1) }
        }
        if let root = (window ?? self.window).contentView { visit(root, 0) }
        return found
    }

    func shot() -> NSBitmapImageRep? {
        GalleryRenderer.markNeedsDisplay(host); host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }
    /// Changed pixels in a frame of the window, 12 pt around it.
    func changed(_ a: NSBitmapImageRep?, _ b: NSBitmapImageRep?, around frame: NSRect) -> Int {
        guard let a, let b, a.bytesPerRow == b.bytesPerRow, a.pixelsHigh == b.pixelsHigh, let x = a.bitmapData, let y = b.bitmapData else { return -1 }
        let scale = CGFloat(a.pixelsWide) / host.bounds.width, area = window.convertFromScreen(frame).insetBy(dx: -12, dy: -12)
        let top = max(0, Int((host.bounds.height - area.maxY) * scale)), bottom = min(a.pixelsHigh, Int((host.bounds.height - area.minY) * scale))
        let left = max(0, Int(area.minX * scale)), right = min(a.pixelsWide, Int(area.maxX * scale))
        // Outside of the picture: nothing to compare, and no range the wrong way round.
        guard top < bottom, left < right else { return -1 }
        let bytes = a.bitsPerPixel / 8
        var count = 0
        for row in top..<bottom { for column in left..<right {
            let at = row * a.bytesPerRow + column * bytes
            if x[at] != y[at] || x[at + 1] != y[at + 1] || x[at + 2] != y[at + 2] { count += 1 }
        } }
        return count
    }

    /// Tab, or Shift-Tab, from no focus until the first stop comes back.
    func walk(back: Bool = false, in window: NSWindow? = nil, shots: Bool = true, limit: Int = 400, until: (Stop) -> Bool = { _ in false }) -> [Stop] {
        let window = window ?? self.window
        window.makeFirstResponder(nil)
        origins = [:]
        func remember(_ view: NSView) {
            if let clip = view as? NSClipView { origins[ObjectIdentifier(clip)] = clip.bounds.origin }
            view.subviews.forEach(remember)
        }
        window.contentView.map(remember)
        let rest = shots ? shot() : nil
        var stops: [Stop] = []
        for _ in 0..<limit {
            key(back ? "\u{19}" : "\t", 48, back ? .shift : [], in: window)
            guard let stop = stop(in: window, rest: rest, shots: shots) else { break }
            if let first = stops.first, first.frame == stop.frame, first.kind == stop.kind { break }
            stops.append(stop)
            if until(stop) { break }
        }
        return stops
    }

    private func stop(in window: NSWindow, rest: NSBitmapImageRep?, shots: Bool) -> Stop? {
        guard let responder = window.firstResponder, responder !== window else { return nil }
        guard let view = ((responder as? NSText)?.delegate as? NSView) ?? responder as? NSView else { return nil }
        var frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        let shown = frame
        var parent = view.superview
        while let current = parent {
            if let clip = current as? NSClipView, let origin = origins[ObjectIdentifier(clip)] {
                frame.origin.x += clip.bounds.origin.x - origin.x
                frame.origin.y -= (clip.bounds.origin.y - origin.y) * (clip.isFlipped ? 1 : -1)
            }
            parent = current.superview
        }
        var ring = ""
        func rings(_ candidate: NSView) {
            if ring.isEmpty, String(describing: type(of: candidate)).contains("FocusRingView") {
                let other = window.convertToScreen(candidate.convert(candidate.bounds, to: nil))
                if abs(other.midX - shown.midX) < 3, abs(other.midY - shown.midY) < 3 { ring = "system" }
            }
            candidate.subviews.forEach(rings)
        }
        window.contentView.map(rings)
        if ring.isEmpty, shots { ring = "pixels \(changed(rest, shot(), around: shown)) type \(view.focusRingType.rawValue)" }
        return Stop(kind: String(describing: type(of: view)), frame: frame, shown: shown, ring: ring)
    }

    /// `acted`: the app already answered on its way to the window; the event is not sent a second time.
    func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow? = nil, acted: () -> Bool = { false }) {
        let window = window ?? self.window
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
            // Through the app first: its local monitors answer. Without a real key window it may stop there.
            Self.keyWindow = window; Self.delivered = false
            let hangs = window.sheetParent != nil
            NSApp.sendEvent(event)
            if !Self.delivered, !hangs || window.sheetParent != nil, !acted() { window.sendEvent(event) }
        }
        GalleryRenderer.pump(0.008)
    }

    private static func node(_ object: NSObject, _ depth: Int, leaf: Bool) -> Node {
        func text(_ name: String) -> String {
            guard let value = get(object, name) else { return "" }
            return (value as? String) ?? (value as? NSAttributedString)?.string ?? (value as? NSNumber)?.stringValue ?? ""
        }
        let custom = (get(object, "accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? []).map(\.name)
        let actions = (get(object, "accessibilityActionNames") as? [Any] ?? []).map { "\($0)" }
        return Node(depth: depth, role: text("accessibilityRole"), subrole: text("accessibilitySubrole"), label: text("accessibilityLabel"),
                    title: text("accessibilityTitle"), value: text("accessibilityValue"), help: text("accessibilityHelp"), id: text("accessibilityIdentifier"),
                    placeholder: text("accessibilityPlaceholderValue"), frame: frame(object), enabled: flag(object, "isAccessibilityEnabled"),
                    selected: flag(object, "isAccessibilitySelected"), actions: actions, custom: custom, leaf: leaf)
    }
    static func get(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector), let method = object.method(for: selector) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        return unsafeBitCast(method, to: Getter.self)(object, selector)?.takeUnretainedValue()
    }
    static func flag(_ object: NSObject, _ name: String) -> Bool {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector), let method = object.method(for: selector) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(method, to: Getter.self)(object, selector)
    }
    static func frame(_ object: NSObject) -> NSRect {
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector), let method = object.method(for: selector) else { return .zero }
        typealias Getter = @convention(c) (AnyObject, Selector) -> CGRect
        return unsafeBitCast(method, to: Getter.self)(object, selector)
    }
}
#endif
