#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// The click map with the system's own mouse (RealMouse), window visible and in front: what proves tap gestures, drags, sliders and
/// the edges of fields. On a throwaway Mac of GitHub only: scripts/real_clicks.sh, which starts it again after a crash. T-portage R15.
final class RealClickTests: XCTestCase {
    @MainActor private func onMap(_ body: (ClickMap, [GalleryEntry]) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["GOALONG_REAL_CLICKS"] else { throw XCTSkip("Opt-in real mouse: scripts/real_clicks.sh, on GitHub only") }
        guard RealMouse.isAllowed else { throw XCTSkip("The real mouse is for a throwaway Mac of GitHub only") }
        let until = Date(timeIntervalSince1970: env["GOALONG_CLICK_UNTIL"].flatMap(Double.init) ?? Date().timeIntervalSince1970 + 600)
        let only = (env["GOALONG_CLICK_ONLY"] ?? "").split(separator: ",").map(String.init)
        let traps = ClickTraps(), menus = MenuCloser(traps)
        defer { traps.restore(); menus.stop() }
        try GalleryRenderer.withPreparedApplication {
            let app = NSApplication.shared, enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
            app.setActivationPolicy(.regular); app.finishLaunching()
            app.accessibilitySetValue(true, forAttribute: enhanced)
            let map = try ClickMap(folder: out, shard: Int(env["GOALONG_CLICK_SHARD"] ?? "0") ?? 0, until: until, traps: traps)
            map.real = true
            // In the order asked; the narrow and wide twins of a screen come last.
            var entries: [GalleryEntry] = [], known = Set<String>()
            for prefix in only { for entry in GalleryCatalog.all where entry.id.hasPrefix(prefix) && known.insert(entry.id).inserted { entries.append(entry) } }
            try body(map, entries.filter { !ClickMap.isTwin($0.id) } + entries.filter { ClickMap.isTwin($0.id) })
        }
    }
    @MainActor func testEveryElementAnswersTheRealMouse() throws {
        try onMap { map, entries in
            let found = RealMouse.calibrate()
            map.line(["kind": "real", "found": found])
            for (name, good) in found where !name.hasPrefix("(info)") { XCTAssertTrue(good, "the mouse of this Mac does not reach: \(name)") }
            guard found["bouton"] == true else { return }
            for entry in entries { map.visitReal(entry) }
            map.finish(entries)
        }
    }
    @MainActor func testGestures() throws {
        try onMap { map, _ in for gesture in ClickMap.held + ClickMap.moves { map.play(gesture) } }
    }
}

/// A real click opens a real menu, and the app waits in it: it is counted, then closed.
@MainActor private final class MenuCloser {
    private var observer: NSObjectProtocol?
    init(_ traps: ClickTraps) {
        observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu, menu !== NSApp.mainMenu else { return }
                traps.count["menu", default: 0] += 1
                let timer = Timer(timeInterval: 0.25, repeats: false) { _ in MainActor.assumeIsolated { menu.cancelTrackingWithoutAnimation() } }
                RunLoop.main.add(timer, forMode: .eventTracking); RunLoop.main.add(timer, forMode: .common)
            }
        }
    }
    func stop() { observer.map(NotificationCenter.default.removeObserver); observer = nil }
}

extension ClickMap {
    struct NotInFront: Error, CustomStringConvertible { let description: String }
    /// One thing to do on one screen, and what must have changed: nothing changed is a defect.
    struct Gesture {
        let name, screen: String
        /// Where: the frame of a node, by its identifier, name or text.
        let place: @MainActor (KeyAudit.Node) -> Bool
        var act: Act = .click(.init(x: 0.5, y: 0.5))
        /// `redraw`: the page draws itself again while the button is down. `atOnce`: the click is there as soon as the page is.
        enum Act { case click(UnitPoint), twice(UnitPoint), drag(UnitPoint, CGSize), wheel(Int32), redraw, atOnce(TimeInterval) }
    }

    static func isTwin(_ id: String) -> Bool { id.range(of: "-(700|800|836|900|1000|1240|1480|1720|contraste|etroit)$", options: .regularExpression) != nil }
    /// One proof is enough for the same control in a list: its identifier, without numbers, else its name.
    static func family(_ node: KeyAudit.Node) -> String { plain(plain("\(node.role)|\(node.id.isEmpty ? node.name : node.id)", uuid), digits) }

    func others(_ screen: KeyAudit) -> [NSWindow] {
        let known = [screen.window] + (screen.window.childWindows ?? []) + [screen.window.attachedSheet].compactMap { $0 }
        return NSApp.windows.filter { window in
            guard window.isVisible, window.level == .normal, window.contentView != nil, window.parent == nil, window.sheetParent == nil else { return false }
            return !known.contains { $0 === window }
        }
    }
    func inFront(_ screen: KeyAudit) throws {
        let sight = NSScreen.main?.visibleFrame ?? .zero
        screen.window.setFrameOrigin(NSPoint(x: sight.minX, y: sight.maxY - screen.window.frame.height))
        guard RealMouse.front(screen.window) else { throw NotInFront(description: "the window does not come to the front (active: \(NSApp.isActive))") }
        RealMouse.run(0.05)
    }
    /// The window moves so that the point is well inside the screen; the point for the mouse.
    func aim(_ point: NSPoint, _ window: NSWindow) -> NSPoint {
        let sight = (NSScreen.main?.visibleFrame ?? .zero).insetBy(dx: 60, dy: 60), now = window.convertPoint(toScreen: point)
        guard !sight.contains(now) else { return now }
        let wanted = NSPoint(x: min(sight.maxX, max(sight.minX, now.x)), y: min(sight.maxY, max(sight.minY, now.y)))
        window.setFrameOrigin(NSPoint(x: window.frame.minX + wanted.x - now.x, y: window.frame.minY + wanted.y - now.y))
        RealMouse.run(0.06)
        return window.convertPoint(toScreen: point)
    }

    // MARK: One screen
    func visitReal(_ entry: GalleryEntry) {
        guard hasTime, !done.contains(entry.id) else { return }
        now("\(entry.id)\tpage")
        guard !skipped.contains("\(entry.id)\tpage") else { return }
        let start = Date()
        do {
            var new: [Target] = []
            try page(entry) { screen in
                let all = targets(screen)
                var seen = Set<String>()
                new = all.filter { $0.node.enabled && !good.contains(Self.family($0.node)) && tries[Self.family($0.node), default: 0] < 2 && seen.insert(Self.family($0.node)).inserted }
                line(["kind": "screen", "screen": entry.id, "elements": all.count, "off": all.filter { !$0.node.enabled }.count, "new": new.count, "noTab": [String]()])
            }
            for target in new {
                guard hasTime else { return }
                judgeReal(entry, target)
            }
            line(["kind": "time", "screen": entry.id, "s": [(Date().timeIntervalSince(start) * 10).rounded() / 10]])
        } catch { line(["kind": "error", "screen": entry.id, "what": "\(error)"]) }
        write("now", ""); append("done", entry.id)
    }
    /// Two opposite corners, well inside a rounded edge: two right clicks there prove the four sides.
    private static let corners: [(String, (NSRect) -> NSPoint)] = [
        ("haut gauche", { NSPoint(x: $0.minX + inset($0.width), y: $0.maxY - inset($0.height)) }),
        ("bas droite", { NSPoint(x: $0.maxX - inset($0.width), y: $0.minY + inset($0.height)) }),
    ]
    private static func inset(_ length: CGFloat) -> CGFloat { min(length > 36 ? 7 : 5, length / 4) }

    /// The effect of a real click on a new page; `drawn`: the picture changed while the button was down.
    private func really(_ entry: GalleryEntry, _ target: Target, _ place: String, hold: TimeInterval = 0.06, _ point: (NSRect) -> NSPoint) -> (effect: Set<String>, drawn: Bool, covered: Bool)? {
        let what = "\(entry.id)\t\(target.key)\t\(place)"
        guard !skipped.contains(what) else { return nil }
        now(what)
        return try? page(entry) { screen in
            guard let found = locate(target, screen) else { return nil }
            let at = point(found.frame), mouse = aim(at, screen.window)
            RealMouse.move(to: mouse); RealMouse.run(0.1)
            let covered = RealMouse.owner(of: mouse) != screen.window.windowNumber
            var drawn = false
            let rest = hold > 0.1 ? picture(found.frame, screen) : nil
            let done = effect(screen) {
                RealMouse.click(mouse, hold: hold, whileHeld: hold > 0.1 ? { drawn = Self.differ(rest, self.picture(found.frame, screen)) } : nil)
            }
            return (done, drawn, covered)
        }
    }
    private func judgeReal(_ entry: GalleryEntry, _ target: Target) {
        let node = target.node, name = (node.id + " " + node.name).lowercased(), family = Self.family(node)
        var drawn: [Point: Bool] = [:]
        func end(_ verdict: String, _ why: String = "", _ bad: [String] = []) {
            record(entry, target, drawn, min(node.frame.width, node.frame.height) < 24 && !node.role.hasPrefix("AXText"), verdict, why, bad)
            tries[family, default: 0] += 1
            if verdict == "bon" || verdict == "muet" && drawn[.centre] == true { good.insert(family) }
        }
        if node.role.hasPrefix("AXText") {
            try? page(entry) { screen in field(entry, target, screen) }
            tries[family, default: 0] += 1
            if good.contains(target.key) { good.insert(family) }
            return
        }
        if Self.careful.contains(where: name.contains) {
            // Pressed, then let go far away: it asks macOS for something, or leaves the app.
            now("\(entry.id)\t\(target.key)\tcareful")
            let shown: Bool? = try? page(entry) { screen in
                guard let found = locate(target, screen) else { return nil }
                let mouse = aim(Self.corners[0].1(found.frame), screen.window), rest = picture(found.frame, screen)
                var shown = false
                RealMouse.pressAndLeave(mouse) { shown = Self.differ(rest, self.picture(found.frame, screen)) }
                return shown
            }
            return end(shown == true ? "bon" : "à voir", "careful: pressed, not let go")
        }
        if node.role == "AXSlider" {
            now("\(entry.id)\t\(target.key)\tslider")
            let moved: [Set<String>]? = try? page(entry) { screen in
                guard let found = locate(target, screen) else { return nil }
                let frame = found.frame, tall = frame.height > frame.width * 1.5
                @MainActor func at(_ part: CGFloat) -> NSPoint { aim(tall ? NSPoint(x: frame.midX, y: frame.minY + frame.height * part) : NSPoint(x: frame.minX + frame.width * part, y: frame.midY), screen.window) }
                _ = at(0.5)
                return [effect(screen) { RealMouse.drag(at(0.3), at(0.8)) }, effect(screen) { RealMouse.click(at(0.15)) }]
            }
            guard let moved else { return end("sans preuve", "not found again") }
            let bad = [(moved[0], "glisser"), (moved[1], "clic")].filter { $0.0.isEmpty }.map(\.1)
            return end(bad.isEmpty ? "bon" : bad.count == 2 ? "mort" : "en partie mort", Self.short(moved[0]), bad)
        }
        let first = really(entry, target, Self.corners[0].0, Self.corners[0].1), second = really(entry, target, Self.corners[1].0, hold: 0.3, Self.corners[1].1)
        drawn[.centre] = second?.drawn
        if let first, let second, !first.effect.isEmpty, !second.effect.isEmpty, Self.alike(first.effect, second.effect) || node.isMenu { return end("bon", Self.short(first.effect)) }
        // Something is not right, or nothing shows: every side, against the centre and the press of accessibility.
        let press = pressed(entry, target) ?? [], middle = really(entry, target, "centre") { NSPoint(x: $0.midX, y: $0.midY) }
        guard let middle else { return end("sans preuve", "not found again") }
        if middle.covered { return end("sans preuve", "another window is over it") }
        if press.isEmpty, middle.effect.isEmpty, first?.effect.isEmpty ?? true, second?.effect.isEmpty ?? true { return end("muet", "nothing says it changed something", drawn[.centre] == true ? [] : ["pas de dessin enfoncé"]) }
        let right = middle.effect.isEmpty ? press : middle.effect
        var bad: [String] = [], other = ""
        for place in Point.allCases.filter({ $0 != .centre }) {
            guard let click = really(entry, target, place.rawValue, { Self.point(place, $0) }) else { continue }
            drawn[place] = !click.effect.isEmpty
            if click.effect.isEmpty { bad.append(place.rawValue) } else if !Self.alike(click.effect, right) { bad.append(place.rawValue + " (autre)"); other = Self.short(click.effect) }
        }
        for (place, click) in [("haut gauche", first), ("bas droite tenu", second)] {
            guard let click else { continue }
            if click.effect.isEmpty { bad.append(place) } else if !Self.alike(click.effect, right) { bad.append(place + " (autre)"); other = Self.short(click.effect) }
        }
        if middle.effect.isEmpty { return end(bad.count >= 6 ? "mort" : "en partie mort", "press: " + Self.short(press), ["centre"] + bad) }
        if bad.isEmpty { return end("bon", Self.short(middle.effect)) }
        end("en partie mort", other.isEmpty ? Self.short(right) : other, bad)
    }

    // MARK: Gestures
    // The held click lost twice by RuleRowClickTests, twenty times on a page that has just opened.
    static let held: [Gesture] = (1...20).map { at in
        Gesture(name: "Écran : clic tenu sur une règle dès l'ouverture, \(at)", screen: "accueil/page-ecran", place: { $0.id == "screen-rule-0" }, act: .atOnce(at % 2 == 0 ? 0.3 : 0.15))
    }
    static let moves: [Gesture] = [
        Gesture(name: "Écran : clic tenu sur une règle pendant un redessin", screen: "accueil/page-ecran", place: { $0.id == "screen-rule-0" }, act: .redraw),
        Gesture(name: "Écran : clic sur une règle dès l'ouverture", screen: "accueil/page-ecran", place: { $0.id == "screen-rule-0" }, act: .atOnce(0.06)),
        Gesture(name: "Blocage : clic pendant un redessin", screen: "accueil/blocage-choses-reunies", place: { $0.id == "blocages-new-rule" }, act: .redraw),
        Gesture(name: "Blocage : clic dès l'ouverture", screen: "accueil/blocage-choses-reunies", place: { $0.id == "blocages-new-rule" }, act: .atOnce(0.06)),
        Gesture(name: "Accueil : clic pendant un redessin", screen: "seance-notes/accueil-notes", place: { $0.id == "home-note-list" }, act: .redraw),
        Gesture(name: "Objectifs : clic dès l'ouverture", screen: "objectifs/liste", place: { $0.id == "goals-new" }, act: .atOnce(0.06)),
        Gesture(name: "Calendrier : glisser une plage vide", screen: "calendrier/semaine", place: { $0.id == "calendar-block" && $0.name.contains("Revue") }, act: .drag(UnitPoint(x: 0.5, y: 1.6), CGSize(width: 0, height: 60))),
        Gesture(name: "Calendrier : glisser un bloc d'une heure", screen: "calendrier/semaine", place: { $0.id == "calendar-block" && $0.name.contains("Revue") }, act: .drag(.center, CGSize(width: 0, height: 60))),
        Gesture(name: "Calendrier : glisser un bloc d'un jour", screen: "calendrier/semaine", place: { $0.id == "calendar-block" && $0.name.contains("Course") }, act: .drag(.center, CGSize(width: 160, height: 0))),
        Gesture(name: "Journal, tendances : toucher une date", screen: "journal/tendances", place: { $0.id.hasPrefix("trends-open-") }, act: .click(UnitPoint(x: 4, y: 0.5))),
        Gesture(name: "Écran : toucher le nom de la ligne", screen: "accueil/page-ecran", place: { $0.id == "screen-red" }, act: .click(UnitPoint(x: 0.05, y: 0.5))),
        Gesture(name: "Écran : molette", screen: "accueil/page-ecran", place: { $0.role == "AXScrollArea" }, act: .wheel(-6)),
        Gesture(name: "Séances préparées : double-clic", screen: "blocages/seances-preparees", place: { $0.id == "blocages-prepared-edit" }, act: .twice(UnitPoint(x: -2, y: 0.5))),
        Gesture(name: "Démarrage : glisser le début de la journée", screen: "onboarding/journee", place: { $0.name.contains("Début") && !$0.role.hasPrefix("AXText") }, act: .drag(.center, CGSize(width: 60, height: 0))),
    ]
    func play(_ gesture: Gesture) {
        now("geste\t\(gesture.name)")
        guard !skipped.contains("geste\t\(gesture.name)"), !read("gestes").contains(gesture.name + "\n") else { return }
        var why = "", verdict = "sans preuve", known: (Set<String>, NSPoint, NSPoint, TimeInterval)?
        do {
            guard let entry = GalleryCatalog.all.first(where: { $0.id == gesture.screen }) else { throw NotInFront(description: "no screen \(gesture.screen)") }
            try page(entry) { screen in
                guard let node = items(screen.window).map(\.node).first(where: { $0.frame.width > 0 && gesture.place($0) }) else {
                    why = "not found; there: " + items(screen.window).map(\.node).filter { !$0.id.isEmpty }.prefix(40).map { "\($0.role) \($0.id)" }.joined(separator: ", "); return
                }
                let frame = screen.window.convertFromScreen(node.frame)
                func at(_ unit: UnitPoint) -> NSPoint { NSPoint(x: frame.minX + frame.width * unit.x, y: frame.maxY - frame.height * unit.y) }
                let done: Set<String>
                switch gesture.act {
                case let .click(unit): let mouse = aim(at(unit), screen.window); done = effect(screen) { RealMouse.click(mouse) }
                case let .twice(unit): let mouse = aim(at(unit), screen.window); done = effect(screen) { RealMouse.click(mouse, count: 2) }
                case let .drag(unit, by): let mouse = aim(at(unit), screen.window); done = effect(screen) { RealMouse.drag(mouse, NSPoint(x: mouse.x + by.width, y: mouse.y - by.height)) }
                case .redraw:
                    let mouse = aim(at(.center), screen.window), size = screen.host.bounds.size
                    done = effect(screen) {
                        RealMouse.click(mouse, hold: 0.3) {
                            screen.window.setContentSize(NSSize(width: size.width + 1, height: size.height)); screen.host.layoutSubtreeIfNeeded()
                            screen.window.setContentSize(size); screen.host.layoutSubtreeIfNeeded()
                        }
                    }
                case let .atOnce(hold):
                    let mouse = aim(at(.center), screen.window)
                    known = (state(screen), mouse, screen.window.frame.origin, hold); done = []
                case let .wheel(lines):
                    let mouse = aim(at(.center), screen.window), was = scrolls(screen).map { $0.view.contentView.bounds.origin }
                    RealMouse.wheel(mouse, lines: lines); RealMouse.run(0.4)
                    done = scrolls(screen).map { $0.view.contentView.bounds.origin } != was ? ["+scrolled"] : []
                }
                verdict = done.isEmpty ? "mort" : "bon"; why = Self.short(done)
            }
            if let (before, mouse, origin, hold) = known {
                try page(entry) { screen in
                    screen.window.setFrameOrigin(origin)
                    RealMouse.click(mouse, hold: hold); RealMouse.run(0.6)
                    let done = Self.change(before, state(screen), [])
                    verdict = done.isEmpty ? "mort" : "bon"; why = Self.short(done)
                }
            }
        } catch { why = "\(error)" }
        line(["kind": "gesture", "name": gesture.name, "screen": gesture.screen, "verdict": verdict, "why": why])
        append("gestes", gesture.name); write("now", "")
    }
}
#endif
