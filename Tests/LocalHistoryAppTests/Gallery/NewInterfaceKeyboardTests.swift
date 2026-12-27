#if os(macOS)
import AppKit
import GoalongHeadlessTestSupport
import SwiftUI
import XCTest
@testable import LocalHistoryApp

final class NewInterfaceKeyboardTests: XCTestCase {
    @MainActor func testProbe() throws {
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
                        let nodes = screen.nodes(), stops = screen.walk()
                        let json: [String: Any] = ["id": entry.id, "seconds": Date().timeIntervalSince(start), "nodes": nodes.map(\.json), "stops": stops.map(\.json)]
                        try JSONSerialization.data(withJSONObject: json).write(to: URL(fileURLWithPath: out + "/" + entry.id.replacingOccurrences(of: "/", with: "_") + ".json"))
                        screen.close()
                    } catch { print("KEYAUDIT failed \(entry.id): \(error)") }
                    ctx.finish()
                }
            }
        }
    }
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
        var json: [String: Any] {
            ["d": depth, "r": role, "s": subrole, "l": label, "t": title, "v": value, "h": help, "i": id, "p": placeholder, "on": enabled, "sel": selected,
             "a": actions, "c": custom, "leaf": leaf, "f": [frame.minX, frame.minY, frame.width, frame.height].map { ($0.isFinite ? Double($0) : 0).rounded() }]
        }
    }
    struct Stop {
        let kind: String; let frame: NSRect; let ring: String
        var json: [String: Any] { ["k": kind, "ring": ring, "f": [frame.minX, frame.minY, frame.width, frame.height].map { Double($0).rounded() }] }
    }
    let window: KeyAuditWindow, host: NSView
    private var origins: [ObjectIdentifier: NSPoint] = [:]

    static func withFullKeyboard(_ body: () throws -> Void) throws {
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

    func nodes() -> [Node] {
        var found: [Node] = [], seen = Set<ObjectIdentifier>()
        func visit(_ value: Any, _ depth: Int) {
            guard let object = value as? NSObject, found.count < 20_000, seen.insert(ObjectIdentifier(object)).inserted else { return }
            let children = Self.get(object, "accessibilityChildren") as? [Any] ?? []
            let node = Self.node(object, depth, leaf: children.isEmpty)
            if !node.role.isEmpty { found.append(node) }
            for child in children { visit(child, depth + 1) }
        }
        visit(host, 0)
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
        let rows = max(0, Int((host.bounds.height - area.maxY) * scale))..<max(1, min(a.pixelsHigh, Int((host.bounds.height - area.minY) * scale)))
        let columns = max(0, Int(area.minX * scale))..<max(1, min(a.pixelsWide, Int(area.maxX * scale)))
        let bytes = a.bitsPerPixel / 8
        var count = 0
        guard rows.lowerBound < rows.upperBound else { return -1 }
        for row in rows { for column in columns {
            let at = row * a.bytesPerRow + column * bytes
            if x[at] != y[at] || x[at + 1] != y[at + 1] || x[at + 2] != y[at + 2] { count += 1 }
        } }
        return count
    }

    /// Tab, or Shift-Tab, from no focus until the first stop comes back.
    func walk(back: Bool = false, limit: Int = 400) -> [Stop] {
        window.makeFirstResponder(nil)
        origins = [:]
        func remember(_ view: NSView) {
            if let clip = view as? NSClipView { origins[ObjectIdentifier(clip)] = clip.bounds.origin }
            view.subviews.forEach(remember)
        }
        remember(host)
        let rest = shot()
        var stops: [Stop] = []
        for _ in 0..<limit {
            key("\t", 48, back ? .shift : [])
            guard let stop = stop(rest: rest) else { break }
            if let first = stops.first, first.frame == stop.frame, first.kind == stop.kind { break }
            stops.append(stop)
        }
        return stops
    }

    private func stop(rest: NSBitmapImageRep?) -> Stop? {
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
        rings(host)
        if ring.isEmpty { ring = "pixels \(changed(rest, shot(), around: shown)) type \(view.focusRingType.rawValue)" }
        return Stop(kind: String(describing: type(of: view)), frame: frame, ring: ring)
    }

    func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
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
