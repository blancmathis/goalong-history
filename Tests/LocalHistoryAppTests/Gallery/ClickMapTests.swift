#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// The click map: on every screen of the gallery, each active element gets real clicks (centre, then near its edges), a size,
/// Tab and Space. Right = the same effect as its accessibility press on a new page. Opt-in: scripts/click_map.sh, which starts
/// it again after a crash or a hang and sums up. T-portage R12.
final class ClickMapTests: XCTestCase {
    @MainActor func testEverythingThatShowsAnswersAClick() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["GOALONG_CLICK_MAP"] else { throw XCTSkip("Opt-in click map: scripts/click_map.sh") }
        try GallerySmokeTests.requireWindowServer()
        let shard = (env["GOALONG_CLICK_SHARD"] ?? "0/1").split(separator: "/").compactMap { Int($0) }
        let until = Date(timeIntervalSince1970: env["GOALONG_CLICK_UNTIL"].flatMap(Double.init) ?? Date().timeIntervalSince1970 + 600)
        let only = env["GOALONG_CLICK_ONLY"].flatMap { $0.isEmpty ? nil : $0.split(separator: ",").map(String.init) }
        let traps = ClickTraps()
        defer { traps.restore() }
        try GalleryRenderer.withPreparedApplication {
            try KeyAudit.withFullKeyboard {
                let map = try ClickMap(folder: out, shard: shard[0], until: until, traps: traps)
                map.calibrate()
                let entries = ClickMap.entries(shard: shard[0], of: shard[1]).filter { entry in only?.contains { entry.id.hasPrefix($0) } ?? true }
                for entry in entries { map.visit(entry) }
                map.keyboard(entries)
                map.finish(entries)
            }
        }
    }
}

/// Nothing of the system opens: file panels, alerts, menus and « Quitter » are counted and answered « Annuler ».
@MainActor final class ClickTraps {
    private(set) var count: [String: Int] = [:]
    private var undo: [() -> Void] = []

    init() {
        let cancel: @convention(block) (AnyObject) -> Int = { [weak self] _ in
            MainActor.assumeIsolated { self?.count["panel", default: 0] += 1 }
            return NSApplication.ModalResponse.cancel.rawValue
        }
        let alert: @convention(block) (AnyObject) -> Int = { [weak self] _ in
            MainActor.assumeIsolated { self?.count["alert", default: 0] += 1 }
            return NSApplication.ModalResponse.alertSecondButtonReturn.rawValue
        }
        let modal: @convention(block) (AnyObject, AnyObject?) -> Int = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.count["modal", default: 0] += 1 }
            return NSApplication.ModalResponse.cancel.rawValue
        }
        let quit: @convention(block) (AnyObject, AnyObject?) -> Void = { [weak self] _, _ in MainActor.assumeIsolated { self?.count["quit", default: 0] += 1 } }
        let menu: @convention(block) (AnyObject, AnyObject?, NSPoint, AnyObject?) -> Bool = { [weak self] _, _, _, _ in
            MainActor.assumeIsolated { self?.count["menu", default: 0] += 1 }
            return true
        }
        let context: @convention(block) (AnyObject, AnyObject?, AnyObject?, AnyObject?) -> Void = { [weak self] _, _, _, _ in
            MainActor.assumeIsolated { self?.count["menu", default: 0] += 1 }
        }
        replace(class_getInstanceMethod(NSSavePanel.self, #selector(NSSavePanel.runModal)), cancel)
        replace(class_getInstanceMethod(NSAlert.self, #selector(NSAlert.runModal)), alert)
        replace(class_getInstanceMethod(NSApplication.self, #selector(NSApplication.runModal(for:))), modal)
        replace(class_getInstanceMethod(NSApplication.self, #selector(NSApplication.terminate(_:))), quit)
        replace(class_getInstanceMethod(NSMenu.self, #selector(NSMenu.popUp(positioning:at:in:))), menu)
        replace(class_getClassMethod(NSMenu.self, NSSelectorFromString("popUpContextMenu:withEvent:forView:")), context)
    }
    private func replace(_ method: Method?, _ block: Any) {
        guard let method else { return }
        let was = method_setImplementation(method, imp_implementationWithBlock(block))
        undo.append { method_setImplementation(method, was) }
    }
    func restore() { undo.forEach { $0() }; undo = [] }
}

/// Leaves the process when nothing moved for 45 s: the script starts it again after the element that stopped it.
private final class ClickWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date(), what = ""
    func beat(_ now: String) { lock.lock(); last = Date(); what = now; lock.unlock() }
    private func stuck() -> String? { lock.lock(); defer { lock.unlock() }; return Date().timeIntervalSince(last) > 45 ? what : nil }
    func start() {
        Thread.detachNewThread { [self] in
            while true {
                Thread.sleep(forTimeInterval: 2)
                if let what = stuck() {
                    FileHandle.standardError.write(Data("[clics] STUCK \(what)\n".utf8))
                    _exit(9)
                }
            }
        }
    }
}

@MainActor final class ClickMap {
    struct Item { let node: KeyAudit.Node; let object: NSObject }
    /// An element, found again on a new page: what it is, and which one of its twins.
    struct Target {
        let key: String, nth: Int, node: KeyAudit.Node
        var label: String { "\(node.role) \(node.id.isEmpty ? node.name : node.id + " « \(node.name) »")" }
    }
    enum Point: String, CaseIterable { case centre, gauche, droite, haut, bas }
    /// Never done for good, only pressed without letting go: they ask macOS for something, or leave the app.
    private static let careful = ["autoriser", "réglages système", "réglages de macos", "ouvrir macos", "quitter", "redémarr", "relancer", "désinstall", "se connecter", "connexion",
                                  "installer", "mettre à jour", "permission"]
    /// Screens of the interface before T-portage: last, if there is time.
    private static let old: Set = ["programme", "blocages", "activite", "settings", "historique", "concentration", "concentration-panneaux", "concentration-maintenant",
                                   "concentration-engagements", "concentration-distractions", "agenda", "ambiance", "braise", "mon-travail", "modules", "telephone", "temps-ecran",
                                   "distractions", "menubar-menu", "menubar", "menubar-bouton", "temoin", "toast", "conversations-ia", "terminal", "support", "fenetre", "bandeau", "sante"]

    private let folder: String, shard: Int, until: Date, traps: ClickTraps, watch = ClickWatch()
    private var done: Set<String> = [], good: Set<String> = [], tries: [String: Int] = [:], skipped: Set<String> = [], apart = true, clicks = 0
    private var presses: [(entry: GalleryEntry, target: Target, effect: Set<String>)] = []

    init(folder: String, shard: Int, until: Date, traps: ClickTraps) throws {
        self.folder = folder; self.shard = shard; self.until = until; self.traps = traps
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // What stopped the process before this one is left out.
        let now = read("now")
        if !now.isEmpty { append("skip", now); line(["kind": "stop", "what": now]); write("now", "") }
        skipped = Set(read("skip").split(separator: "\n").map(String.init))
        done = Set(read("done").split(separator: "\n").map(String.init))
        for text in read("map").split(separator: "\n") {
            guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], json["kind"] as? String == "element", let key = json["key"] as? String else { continue }
            tries[key, default: 0] += 1
            if json["verdict"] as? String == "bon" { good.insert(key) }
        }
        watch.start()
    }
    static func entries(shard: Int, of count: Int) -> [GalleryEntry] {
        var rank: [String: Int] = [:]
        let ranked = GalleryCatalog.all.map { entry -> (GalleryEntry, Int) in
            rank[entry.surface, default: 0] += 1
            let late = old.contains(entry.surface) || entry.id.hasPrefix("accueil/habit-")
            return (entry, rank[entry.surface]! + (late ? 1_000 : 0))
        }
        return ranked.filter { GalleryEntry.shard(of: $0.0.id, count: count) == shard }.sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }.map(\.0)
    }

    // MARK: Files
    private func path(_ name: String) -> String { "\(folder)/\(name)-\(shard)" }
    private func read(_ name: String) -> String { (try? String(contentsOfFile: path(name), encoding: .utf8)) ?? "" }
    private func write(_ name: String, _ text: String) { try? text.write(toFile: path(name), atomically: false, encoding: .utf8) }
    private func append(_ name: String, _ text: String) {
        if !FileManager.default.fileExists(atPath: path(name)) { write(name, "") }
        guard let file = FileHandle(forWritingAtPath: path(name)) else { return }
        file.seekToEndOfFile(); file.write(Data((text + "\n").utf8)); try? file.close()
    }
    private func line(_ json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json, options: .sortedKeys) else { return }
        append("map", String(decoding: data, as: UTF8.self))
    }
    private func now(_ what: String) { watch.beat(what); write("now", what) }
    private var hasTime: Bool { Date() < until }

    // MARK: Pages
    /// A new page, with its own state, closed after.
    private func page<T>(_ entry: GalleryEntry, _ body: (KeyAudit) throws -> T) throws -> T {
        let ctx = GalleryContext()
        defer { ctx.finish() }
        try GalleryStateReset.all(home: ctx.home)
        let screen = try KeyAudit(entry, ctx: ctx)
        defer {
            var window: NSWindow? = screen.window
            while let one = window?.attachedSheet { window?.endSheet(one); window = one }
            screen.window.childWindows?.forEach { screen.window.removeChildWindow($0); $0.orderOut(nil) }
            screen.close(); GalleryRenderer.pump(0.01)
        }
        KeyAudit.answersAsKey(screen.window)
        return try body(screen)
    }
    private func items(_ window: NSWindow) -> [Item] {
        var found: [Item] = [], seen = Set<ObjectIdentifier>()
        func visit(_ value: Any, _ depth: Int) {
            guard let object = value as? NSObject, found.count < 20_000, seen.insert(ObjectIdentifier(object)).inserted else { return }
            let children = KeyAudit.get(object, "accessibilityChildren") as? [Any] ?? []
            let node = KeyAudit.node(object, depth, leaf: children.isEmpty)
            if !node.role.isEmpty { found.append(Item(node: node, object: object)) }
            for child in children { visit(child, depth + 1) }
        }
        if let root = window.contentView { visit(root, 0) }
        return found
    }
    private static func key(_ node: KeyAudit.Node) -> String { "\(node.role)|\(node.id)|\(node.name)" }
    private static func acts(_ node: KeyAudit.Node) -> Bool {
        node.interacts && node.frame.width > 0 && node.frame.height > 0
            && !["AXIncrementPage", "AXDecrementPage", "AXIncrementArrow", "AXDecrementArrow"].contains(node.subrole)
    }
    private func targets(_ screen: KeyAudit) -> [Target] {
        var count: [String: Int] = [:]
        return items(screen.window).map(\.node).filter(Self.acts).map { node in
            let key = Self.key(node), nth = count[key, default: 0]
            count[key] = nth + 1
            return Target(key: key, nth: nth, node: node)
        }
    }
    /// The element on this page, scrolled into sight: its frame is in the window.
    private func locate(_ target: Target, _ screen: KeyAudit) -> (item: Item, frame: NSRect)? {
        func find() -> Item? {
            let twins = items(screen.window).filter { Self.acts($0.node) && Self.key($0.node) == target.key }
            return twins.indices.contains(target.nth) ? twins[target.nth] : nil
        }
        guard var item = find() else { return nil }
        for _ in 0..<2 {
            let frame = screen.window.convertFromScreen(item.node.frame), middle = NSPoint(x: frame.midX, y: frame.midY)
            guard let scroll = scrolls(screen).first(where: { $0.document.contains(middle) && !$0.clip.insetBy(dx: 0, dy: 2).contains(middle) }), let document = scroll.view.documentView else { break }
            document.scrollToVisible(document.convert(frame, from: nil).insetBy(dx: 0, dy: -30))
            scroll.view.reflectScrolledClipView(scroll.view.contentView)
            GalleryRenderer.pump(0.05)
            guard let again = find() else { return nil }
            item = again
        }
        let frame = screen.window.convertFromScreen(item.node.frame)
        guard let content = screen.window.contentView, content.bounds.contains(NSPoint(x: frame.midX, y: frame.midY)) else { return nil }
        return (item, frame)
    }
    private func scrolls(_ screen: KeyAudit) -> [(view: NSScrollView, document: NSRect, clip: NSRect)] {
        var found: [(NSScrollView, NSRect, NSRect)] = []
        func visit(_ view: NSView) {
            if let scroll = view as? NSScrollView, let document = scroll.documentView {
                found.append((scroll, document.convert(document.bounds, to: nil), scroll.contentView.convert(scroll.contentView.bounds, to: nil)))
            }
            view.subviews.forEach(visit)
        }
        screen.window.contentView.map(visit)
        return found
    }
    private static func point(_ place: Point, _ frame: NSRect) -> NSPoint {
        let x = min(4, frame.width / 4), y = min(3, frame.height / 4)
        switch place {
        case .centre: return NSPoint(x: frame.midX, y: frame.midY)
        case .gauche: return NSPoint(x: frame.minX + x, y: frame.midY)
        case .droite: return NSPoint(x: frame.maxX - x, y: frame.midY)
        case .haut: return NSPoint(x: frame.midX, y: frame.maxY - y)
        case .bas: return NSPoint(x: frame.midX, y: frame.minY + y)
        }
    }

    // MARK: Events
    private func event(_ type: NSEvent.EventType, _ point: NSPoint, _ window: NSWindow) -> NSEvent? {
        clicks += 1
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                  context: nil, eventNumber: clicks, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
    }
    /// The AppKit control under a point, if it is one: it follows the mouse itself, the release must already wait in the queue.
    private func control(_ point: NSPoint, _ window: NSWindow) -> NSView? {
        guard let content = window.contentView, let above = content.superview else { return nil }
        var view = content.hitTest(above.convert(point, from: nil))
        while let one = view, one !== content { if one is NSControl || one is NSTextView { return one }; view = one.superview }
        return nil
    }
    private func click(_ point: NSPoint, _ window: NSWindow, apart: Bool? = nil) {
        KeyAudit.answersAsKey(window)
        if control(point, window) == nil, apart ?? self.apart {
            if let down = event(.leftMouseDown, point, window) { window.sendEvent(down) }
            GalleryRenderer.pump(0.03)
            if let up = event(.leftMouseUp, point, window) { window.sendEvent(up) }
        } else if let down = event(.leftMouseDown, point, window), let up = event(.leftMouseUp, point, window) {
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(down)
            if let left = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) { window.sendEvent(left) }
        }
    }
    /// What a synthetic click reaches, on three known targets. It says what « dead » can mean.
    func calibrate() {
        final class Hits { var button = 0, tap = 0, drag = 0 }
        for apart in [true, false] {
            let hits = Hits()
            let view = VStack(spacing: 0) {
                Button { hits.button += 1 } label: { Color.red.frame(width: 100, height: 40) }.buttonStyle(.plain)
                Color.blue.frame(width: 100, height: 40).contentShape(Rectangle()).onTapGesture { hits.tap += 1 }
                Color.green.frame(width: 100, height: 40).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onEnded { _ in hits.drag += 1 })
            }
            let window = KeyAuditWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 120), styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.orderFront(nil); GalleryRenderer.pump(0.2)
            for y in [100.0, 60, 20] { click(NSPoint(x: 50, y: y), window, apart: apart); GalleryRenderer.pump(0.5) }
            line(["kind": "calibration", "apart": apart, "button": hits.button, "tap": hits.tap, "drag": hits.drag])
            XCTAssertTrue(hits.button > 0 || !apart, "a synthetic click reaches no button: the map would prove nothing")
            if apart, hits.button == 0 { self.apart = false }
            window.orderOut(nil); window.contentView = nil; window.close()
        }
    }

    // MARK: What happened
    private static let uuid = try! NSRegularExpression(pattern: "[0-9A-Fa-f]{8}-[0-9A-Fa-f-]{27}")
    private static let digits = try! NSRegularExpression(pattern: "[0-9]+")
    private static func plain(_ text: String, _ expression: NSRegularExpression) -> String {
        expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "#")
    }
    /// Everything the page says: its elements, what is open above it, its preferences, and what asked for the system.
    private func state(_ screen: KeyAudit) -> Set<String> {
        var count: [String: Int] = [:], found = Set<String>()
        func add(_ text: String) {
            let text = Self.plain(String(text.prefix(220)), Self.uuid)
            count[text, default: 0] += 1
            found.insert(text + (count[text]! > 1 ? " ×\(count[text]!)" : ""))
        }
        func visit(_ window: NSWindow, _ place: String) {
            for node in items(window).map(\.node) where !(node.label + node.title + node.value + node.id).isEmpty || node.interacts {
                add("\(place)\(node.role)|\(node.id)|\(node.label)|\(node.title)|\(node.value)|\(node.enabled)|\(node.selected)")
            }
            if let sheet = window.attachedSheet { visit(sheet, place + "sheet>") }
            for child in window.childWindows ?? [] where child !== window.attachedSheet { visit(child, place + "window>") }
        }
        visit(screen.window, "")
        for (name, value) in traps.count { add("trap|\(name)=\(value)") }
        return found
    }
    /// What changed between before and after, without what changes by itself.
    private func effect(_ screen: KeyAudit, _ act: () -> Void) -> Set<String> {
        let first = state(screen)
        GalleryRenderer.pump(0.12)
        let before = state(screen), noise = Set(first.symmetricDifference(before).map { Self.plain($0, Self.digits) })
        act()
        GalleryRenderer.pump(0.3)
        let after = state(screen)
        return Set(after.subtracting(before).map { "+" + $0 } + before.subtracting(after).map { "-" + $0 }).filter { !noise.contains(Self.plain(String($0.dropFirst()), Self.digits)) }
    }
    private static func alike(_ one: Set<String>, _ other: Set<String>) -> Bool {
        let all = one.union(other).count
        return all > 0 && Double(one.intersection(other).count) >= 0.5 * Double(all)
    }
    private static func short(_ effect: Set<String>) -> String { effect.sorted().prefix(3).map { String($0.prefix(110)) }.joined(separator: " ; ") }

    private func press(_ object: NSObject) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector), let method = object.method(for: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(method, to: Press.self)(object, selector)
    }
    private func pressed(_ entry: GalleryEntry, _ target: Target) -> Set<String>? {
        now("\(entry.id)\t\(target.key)\tpress")
        return try? page(entry) { screen in
            guard let found = locate(target, screen) else { return nil }
            return effect(screen) { _ = press(found.item.object) }
        }
    }
    private func clicked(_ entry: GalleryEntry, _ target: Target, _ place: Point) -> Set<String>? {
        now("\(entry.id)\t\(target.key)\t\(place.rawValue)")
        return try? page(entry) { screen in
            guard let found = locate(target, screen) else { return nil }
            return effect(screen) { click(Self.point(place, found.frame), screen.window) }
        }
    }

    // MARK: Pressed, not let go
    private func picture(_ area: NSRect, _ screen: KeyAudit) -> NSBitmapImageRep? {
        let host = screen.host, rect = host.convert(area, from: nil).intersection(host.bounds).integral
        guard rect.width > 1, rect.height > 1 else { return nil }
        func mark(_ view: NSView) {
            guard view.convert(view.bounds, to: host).intersects(rect) else { return }
            view.needsDisplay = true
            view.subviews.forEach(mark)
        }
        host.layoutSubtreeIfNeeded(); mark(host); host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        host.cacheDisplay(in: rect, to: rep)
        return rep
    }
    private static func differ(_ a: NSBitmapImageRep?, _ b: NSBitmapImageRep?) -> Bool {
        guard let a, let b, let x = a.bitmapData, let y = b.bitmapData, a.bytesPerRow == b.bytesPerRow, a.pixelsHigh == b.pixelsHigh else { return false }
        var count = 0
        for at in 0..<(a.bytesPerRow * a.pixelsHigh) where abs(Int(x[at]) - Int(y[at])) > 6 { count += 1 }
        return count > 8
    }
    /// Does the element draw itself pressed when the mouse goes down at this point? The release is far away: nothing is done.
    private func shows(_ point: NSPoint, _ frame: NSRect, _ screen: KeyAudit) -> Bool {
        let window = screen.window, far = NSPoint(x: -4_000, y: -4_000)
        let rest = picture(frame, screen)
        guard let down = event(.leftMouseDown, point, window) else { return false }
        window.sendEvent(down); GalleryRenderer.pump(0.03)
        let held = picture(frame, screen)
        if let drag = event(.leftMouseDragged, far, window) { window.sendEvent(drag) }
        if let up = event(.leftMouseUp, far, window) { window.sendEvent(up) }
        GalleryRenderer.pump(0.03)
        return Self.differ(rest, held)
    }

    // MARK: One screen
    func visit(_ entry: GalleryEntry) {
        guard hasTime, !done.contains(entry.id) else { return }
        do {
            now("\(entry.id)\tpage")
            guard !skipped.contains("\(entry.id)\tpage") else { return }
            var all: [Target] = [], held: [(Target, [Point: Bool], Bool)] = []
            try page(entry) { screen in
                all = targets(screen)
                let stops = screen.walk(shots: false)
                let missed = all.filter { target in target.node.enabled && !target.node.name.isEmpty && !stops.contains { KeyAudit.covers($0.frame, target.node.frame) } }
                line(["kind": "screen", "screen": entry.id, "elements": all.count, "off": all.filter { !$0.node.enabled }.count, "stops": stops.count, "height": Int(screen.host.bounds.height),
                      "scrolls": scrolls(screen).count, "noTab": missed.map(\.label)])
                screen.window.makeFirstResponder(nil)
                for target in all where target.node.enabled && !good.contains(target.key) && tries[target.key, default: 0] < 3 {
                    watch.beat("\(entry.id)\t\(target.key)\thold")
                    guard !skipped.contains("\(entry.id)\t\(target.key)\thold"), let (_, frame) = locate(target, screen) else {
                        line(["kind": "unseen", "screen": entry.id, "key": target.key]); continue
                    }
                    let (answers, small) = hold(target, frame, all, screen)
                    held.append((target, answers, small))
                }
            }
            for (target, answers, small) in held {
                // The time is over: not done, so the count says so.
                guard hasTime else { return }
                judge(entry, target, answers, small)
            }
            if entry.dashboardWindow || entry.surface.contains("sheet") || entry.id.contains("feuille") { edges(entry) }
            write("now", ""); append("done", entry.id)
        } catch {
            line(["kind": "error", "screen": entry.id, "what": "\(error)"]); write("now", ""); append("done", entry.id)
        }
    }
    /// The points where the element is the one that answers, without doing anything; whether it is under 24 points, hit zone included.
    private func hold(_ target: Target, _ frame: NSRect, _ all: [Target], _ screen: KeyAudit) -> ([Point: Bool], Bool) {
        let node = target.node, window = screen.window
        var answers: [Point: Bool] = [:], small = false
        // Inside another button, the picture also changes for the other one: the clicks tell them apart.
        let inside = all.contains { $0.key != target.key && !$0.node.role.hasPrefix("AXText") && $0.node.frame.insetBy(dx: -1, dy: -1).contains(node.frame) && $0.node.frame != node.frame }
        for place in Point.allCases {
            let point = Self.point(place, frame)
            if let control = control(point, window) {
                answers[place] = KeyAudit.same(window.convertToScreen(control.convert(control.bounds, to: nil)), window.convertToScreen(frame))
            } else if !inside, !node.isMenu, !["AXSlider", "AXDateTimeArea", "AXTextField", "AXTextArea"].contains(node.role) {
                answers[place] = shows(point, frame, screen)
            }
        }
        if min(frame.width, frame.height) < 24, !node.role.hasPrefix("AXText") {
            small = true
            // The zone may be larger than what is drawn.
            if answers[.centre] == true, control(Self.point(.centre, frame), window) == nil {
                let wide = frame.width < 24, high = frame.height < 24
                let corners = [wide ? NSPoint(x: frame.midX - 11, y: frame.midY) : nil, wide ? NSPoint(x: frame.midX + 11, y: frame.midY) : nil,
                               high ? NSPoint(x: frame.midX, y: frame.midY - 11) : nil, high ? NSPoint(x: frame.midX, y: frame.midY + 11) : nil].compactMap { $0 }
                small = !corners.allSatisfy { shows($0, frame, screen) }
            }
        }
        return (answers, small)
    }
    /// The verdict: the click against the press of accessibility, each on a new page.
    private func judge(_ entry: GalleryEntry, _ target: Target, _ held: [Point: Bool], _ small: Bool) {
        let node = target.node, name = (node.id + " " + node.name).lowercased()
        tries[target.key, default: 0] += 1
        var json: [String: Any] = ["kind": "element", "screen": entry.id, "key": target.key, "label": target.label, "w": Int(node.frame.width), "h": Int(node.frame.height), "small": small,
                                   "held": Dictionary(uniqueKeysWithValues: held.map { ($0.key.rawValue, $0.value) })]
        func end(_ verdict: String, _ why: String = "", _ bad: [String] = []) {
            json["verdict"] = verdict; json["why"] = why; json["bad"] = bad
            if verdict == "bon" { good.insert(target.key) }
            line(json); write("now", "")
        }
        func reached(_ verdict: String, _ why: String) {
            let dead = Point.allCases.filter { held[$0] == false }.map(\.rawValue)
            held.values.contains(true) ? end(dead.isEmpty ? verdict : "à voir", why, dead) : end("sans preuve", why)
        }
        if node.isMenu || node.role == "AXDateTimeArea" { return reached("bon", "menu or date of macOS: reached, not opened") }
        if Self.careful.contains(where: name.contains) { return reached("bon", "careful: reached, not done") }
        if node.role.hasPrefix("AXText") { return field(entry, target, end) }
        for act in ["press", "centre", "gauche", "droite"] where skipped.contains("\(entry.id)\t\(target.key)\t\(act)") { return end("arrêt", "the process stopped on « \(act) »") }
        if node.role == "AXSlider" {
            guard let moved = clicked(entry, target, .gauche) else { return end("sans preuve", "not found again") }
            return end(moved.isEmpty ? "mort" : "bon", Self.short(moved))
        }
        guard let press = pressed(entry, target) else { return end("sans preuve", "not found again") }
        if press.isEmpty { return reached("muet", "its press changes nothing on this screen") }
        presses.append((entry, target, press))
        guard let centre = clicked(entry, target, .centre) else { return end("sans preuve", "not found again") }
        json["press"] = Self.short(press)
        // The edges: those that stayed still when held, or all when holding shows nothing.
        let knows = held[.centre] == true
        let doubtful = Point.allCases.filter { $0 != .centre && (knows ? held[$0] == false : [.gauche, .droite].contains($0)) }
        var bad: [String] = [], other = ""
        for place in doubtful {
            guard let click = clicked(entry, target, place) else { continue }
            if click.isEmpty { bad.append(place.rawValue) } else if !Self.alike(click, press) { bad.append(place.rawValue + " (autre)"); other = Self.short(click) }
        }
        if centre.isEmpty { return end(bad.count < doubtful.count ? "en partie mort" : "mort", other, ["centre"] + bad) }
        if !Self.alike(centre, press) { return end("couvert", Self.short(centre), ["centre"] + bad) }
        end(bad.isEmpty ? "bon" : "en partie mort", other, bad)
    }
    /// A field: a click gives it the cursor. Just outside its text, the drawn box should too.
    private func field(_ entry: GalleryEntry, _ target: Target, _ end: (String, String, [String]) -> Void) {
        now("\(entry.id)\t\(target.key)\tfield")
        guard !skipped.contains("\(entry.id)\t\(target.key)\tfield") else { return end("arrêt", "the process stopped on it", []) }
        let found: ([String], [String])? = try? page(entry) { screen in
            guard let (_, frame) = locate(target, screen) else { return nil }
            @MainActor func takes(_ point: NSPoint) -> Bool {
                screen.window.makeFirstResponder(nil); GalleryRenderer.pump(0.02)
                click(point, screen.window); GalleryRenderer.pump(0.15)
                let text = screen.window.firstResponder as? NSText
                guard let view = (text?.delegate as? NSView) ?? text else { return false }
                return screen.window.convertFromScreen(screen.window.convertToScreen(view.convert(view.bounds, to: nil))).intersects(frame)
            }
            let bad = [Point.centre, .gauche, .droite].filter { !takes(Self.point($0, frame)) }.map(\.rawValue)
            let around = frame.height >= 24 ? [] : [("dessus", NSPoint(x: frame.midX, y: frame.maxY + 5)), ("dessous", NSPoint(x: frame.midX, y: frame.minY - 5)),
                                                    ("avant", NSPoint(x: frame.minX - 6, y: frame.midY))].filter { !takes($0.1) }.map(\.0)
            return (bad, around)
        }
        guard let found else { return end("sans preuve", "not found again", []) }
        end(found.0.isEmpty ? "bon" : found.0.count == 3 ? "mort" : "en partie mort", found.1.isEmpty ? "" : "cadre sans curseur : " + found.1.joined(separator: ", "), found.0)
    }
    /// At 900 × 650, what can no longer be reached: out of the window, and in nothing that scrolls.
    private func edges(_ entry: GalleryEntry) {
        now("\(entry.id)\tedges")
        guard !skipped.contains("\(entry.id)\tedges") else { return }
        var entry = entry
        let window = entry.dashboardWindow
        if window { entry.sizes = [.fixed(900, 650)] }
        try? page(entry) { screen in
            let tall = Int(screen.host.bounds.height)
            if window || tall > 650 { screen.window.setContentSize(NSSize(width: window ? 900 : screen.host.bounds.width, height: 650)); GalleryRenderer.pump(0.15) }
            let sight = NSRect(origin: .zero, size: screen.host.bounds.size).insetBy(dx: -1, dy: -1), lists = scrolls(screen)
            let lost = items(screen.window).map(\.node).filter(Self.acts).filter { node in
                let frame = screen.window.convertFromScreen(node.frame), middle = NSPoint(x: frame.midX, y: frame.midY)
                if sight.contains(frame) { return false }
                let sideways = frame.minX < sight.minX || frame.maxX > sight.maxX
                return !lists.contains { $0.document.contains(middle) && (!sideways || $0.document.width > $0.clip.width + 2 && $0.view.hasHorizontalScroller) }
            }
            line(["kind": "edges", "screen": entry.id, "height": tall, "lost": lost.map { "\($0.role) \($0.id) \($0.name)" }])
        }
    }

    // MARK: Keyboard
    /// Tab up to the element, then Space: the same effect as the press. Return too on one element in six, for the record.
    func keyboard(_ entries: [GalleryEntry]) {
        for (index, one) in presses.enumerated() {
            for (name, text, code) in [("space", " ", UInt16(49))] + (index % 6 == 0 ? [("return", "\r", UInt16(36))] : []) {
                guard hasTime else { return }
                let what = "\(one.entry.id)\t\(one.target.key)\t\(name)"
                guard !skipped.contains(what) else { continue }
                now(what)
                let found: String? = try? page(one.entry) { screen in
                    guard let (item, _) = locate(one.target, screen) else { return nil }
                    guard let stop = screen.walk(shots: false, until: { KeyAudit.covers($0.frame, item.node.frame) }).last, KeyAudit.covers(stop.frame, item.node.frame) else { return "sans Tab" }
                    let done = effect(screen) { screen.key(text, code) }
                    return done.isEmpty ? "mort" : Self.alike(done, one.effect) ? "bon" : "autre : " + Self.short(done)
                }
                line(["kind": "key", "key": name, "screen": one.entry.id, "label": one.target.label, "verdict": found ?? "sans preuve"])
                write("now", "")
            }
        }
    }
    func finish(_ entries: [GalleryEntry]) {
        let seen = Set(read("done").split(separator: "\n").map(String.init))
        line(["kind": "end", "screens": entries.count, "visited": entries.filter { seen.contains($0.id) }.count, "missed": entries.map(\.id).filter { !seen.contains($0) }])
        write("now", "")
    }
}
#endif
