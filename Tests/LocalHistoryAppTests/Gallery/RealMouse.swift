#if os(macOS)
import AppKit
import SwiftUI

/// The system's own mouse and keyboard (CGEvent), for a throwaway Mac of GitHub only: refused anywhere else.
/// The events are posted from another thread, in real time; the main thread runs the app's event loop, like in the real app.
/// No dependency on the app: scripts/real_mouse_probe.sh builds this file alone, to prove the machine lets the events in.
@MainActor enum RealMouse {
    struct Step: @unchecked Sendable { let event: CGEvent; let wait: TimeInterval }
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock(); private var on = false
        var isOn: Bool { lock.lock(); defer { lock.unlock() }; return on }
        func set() { lock.lock(); on = true; lock.unlock() }
    }
    /// Never on a person's Mac.
    static var isAllowed: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["GITHUB_ACTIONS"] == "true" && env["RUNNER_ENVIRONMENT"] == "github-hosted" && env["GOALONG_TESTS_REAL_MOUSE"] == "1"
    }
    private static let source = CGEventSource(stateID: .hidSystemState)

    /// Cocoa's screen point (from the bottom) to the event's (from the top of the first screen).
    static func global(_ point: NSPoint) -> CGPoint { CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y) }

    private static func mouse(_ type: CGEventType, _ point: NSPoint, count: Int = 1, button: CGMouseButton = .left, wait: TimeInterval) -> Step? {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: global(point), mouseButton: button) else { return nil }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event.flags = []
        return Step(event: event, wait: wait)
    }
    static func move(to point: NSPoint) { play([mouse(.mouseMoved, point, count: 0, wait: 0.04)]) }
    /// `whileHeld` runs on the main thread, in the middle of the press.
    static func click(_ point: NSPoint, hold: TimeInterval = 0.06, count: Int = 1, whileHeld: (() -> Void)? = nil) {
        var steps = [mouse(.mouseMoved, NSPoint(x: point.x + 1, y: point.y), count: 0, wait: 0.02), mouse(.mouseMoved, point, count: 0, wait: 0.04)]
        for one in 1...count {
            steps.append(mouse(.leftMouseDown, point, count: one, wait: hold))
            steps.append(mouse(.leftMouseUp, point, count: one, wait: 0.05))
        }
        play(steps, after: whileHeld.map { (0.06 + hold / 2, $0) })
    }
    /// The button goes down, then the mouse leaves before it goes up: nothing is done.
    static func pressAndLeave(_ point: NSPoint, whileHeld: @escaping () -> Void) {
        let far = NSPoint(x: point.x + 400, y: point.y + 250)
        play([mouse(.mouseMoved, point, count: 0, wait: 0.06), mouse(.leftMouseDown, point, wait: 0.3), mouse(.leftMouseDragged, far, wait: 0.06), mouse(.leftMouseUp, far, wait: 0.05)], after: (0.2, whileHeld))
    }
    static func drag(_ from: NSPoint, _ to: NSPoint, steps count: Int = 12) {
        var steps = [mouse(.mouseMoved, from, count: 0, wait: 0.06), mouse(.leftMouseDown, from, wait: 0.12)]
        for one in 1...count {
            let part = CGFloat(one) / CGFloat(count)
            steps.append(mouse(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part), wait: 0.02))
        }
        steps += [mouse(.leftMouseDragged, to, wait: 0.12), mouse(.leftMouseUp, to, wait: 0.05)]
        play(steps)
    }
    static func wheel(_ point: NSPoint, lines: Int32) {
        move(to: point)
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) else { return }
        play([Step(event: event, wait: 0.1)])
    }
    static func key(_ code: CGKeyCode, text: String? = nil, flags: CGEventFlags = []) {
        play([true, false].map { down in
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return nil }
            if let text { let units = Array(text.utf16); event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }
            event.flags = flags
            return Step(event: event, wait: 0.03)
        })
    }
    /// Posts each event at its time while the app runs, then one more turn.
    private static func play(_ steps: [Step?], after: (TimeInterval, () -> Void)? = nil) {
        precondition(isAllowed, "the real mouse is for a throwaway Mac only")
        let steps = steps.compactMap { $0 }, done = Flag(), start = Date()
        var after = after
        Thread.detachNewThread {
            for step in steps { step.event.post(tap: .cghidEventTap); Thread.sleep(forTimeInterval: step.wait) }
            done.set()
        }
        while !done.isOn {
            turn(until: Date().addingTimeInterval(0.01))
            if let (time, act) = after, Date().timeIntervalSince(start) > time { after = nil; act() }
        }
        run(0.02)
    }
    private static func turn(until: Date) {
        autoreleasepool {
            if let event = NSApp.nextEvent(matching: .any, until: until, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        }
    }
    /// The app's event loop, for a time.
    static func run(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        repeat { turn(until: min(end, Date().addingTimeInterval(0.01))) } while Date() < end
    }

    /// The app in front with this window as the real key window. A refused activation is asked again with a click on the title bar.
    static func front(_ window: NSWindow) -> Bool {
        window.makeKeyAndOrderFront(nil)
        for attempt in 0..<4 where !(NSApp.isActive && window.isKeyWindow && NSApp.keyWindow === window) {
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); run(0.15)
            if attempt > 1, !NSApp.isActive { click(NSPoint(x: window.frame.midX, y: window.frame.maxY - 8)) }
        }
        return NSApp.isActive && NSApp.keyWindow === window
    }
    /// The window of this process or of another one that is really under the point, for the window server.
    static func owner(of point: NSPoint) -> Int { NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) }

    /// Known targets: what a real event reaches on this machine.
    static func calibrate() -> [String: Bool] {
        final class Hits: ObservableObject {
            var button = 0, tap = 0, twice = 0, drag = 0, moved: CGFloat = 0
            @Published var slider = 0.0
            @Published var text = ""
            @Published var redraw = 0
        }
        struct Targets: View {
            @ObservedObject var hits: Hits
            var body: some View {
                VStack(spacing: 0) {
                    Button { hits.button += 1 } label: { Color.red.frame(width: 300, height: 40) }.buttonStyle(.plain)
                    Color.blue.frame(width: 300, height: 40).contentShape(Rectangle()).onTapGesture { hits.tap += 1 }
                    Color.orange.frame(width: 300, height: 40).contentShape(Rectangle()).onTapGesture(count: 2) { hits.twice += 1 }
                    Color.green.frame(width: 300, height: 40).contentShape(Rectangle()).gesture(DragGesture().onChanged { hits.moved = $0.translation.width }.onEnded { _ in hits.drag += 1 })
                    Slider(value: $hits.slider).frame(width: 260, height: 40)
                    TextField("champ", text: $hits.text).textFieldStyle(.plain).padding(.horizontal, 12).frame(width: 300, height: 40).background(Color.white)
                    ScrollView { ForEach(0..<40, id: \.self) { Text(verbatim: "\($0) \(hits.redraw)").frame(width: 280, height: 20) } }.frame(width: 300, height: 100)
                }.frame(width: 300, height: 340)
            }
        }
        let hits = Hits()
        let window = NSWindow(contentRect: NSRect(x: 120, y: 160, width: 300, height: 340), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Targets(hits: hits))
        var found = ["devant": front(window)]
        run(0.3)
        let base = window.convertToScreen(window.contentView!.convert(window.contentView!.bounds, to: nil)).origin
        func at(_ x: CGFloat, _ fromTop: CGFloat) -> NSPoint { NSPoint(x: base.x + x, y: base.y + 340 - fromTop) }
        found["fenetre sous la souris"] = owner(of: at(150, 20)) == window.windowNumber
        click(at(150, 20)); run(0.2); found["bouton"] = hits.button == 1
        click(at(3, 20), hold: 0.3); run(0.2); found["bouton tenu 300 ms, au bord"] = hits.button == 2
        click(at(150, 20), hold: 0.2) { hits.redraw += 1 }; run(0.2); found["bouton pendant un redessin"] = hits.button == 3
        click(at(150, 60)); run(0.4); found["onTapGesture"] = hits.tap == 1
        click(at(150, 100), count: 2); run(0.4); found["double-clic"] = hits.twice == 1
        drag(at(60, 140), at(200, 140)); run(0.2); found["glisser"] = hits.drag == 1 && abs(hits.moved - 140) < 12
        drag(at(30, 180), at(200, 180)); run(0.2); found["curseur"] = hits.slider > 0.4
        click(at(150, 220)); run(0.2); found["champ, centre"] = window.firstResponder is NSText
        key(0, text: "a"); run(0.1); found["clavier"] = hits.text == "a"
        window.makeFirstResponder(nil); run(0.05)
        click(at(5, 220)); run(0.2)
        // The margin of a plain field is not the field: it tells how a margin answers, it is no proof about the mouse.
        found["(info) marge du champ simple"] = window.firstResponder is NSText
        let scroll = { () -> CGFloat in
            func first(_ view: NSView) -> NSScrollView? { (view as? NSScrollView) ?? view.subviews.lazy.compactMap(first).first }
            return window.contentView.flatMap(first)?.contentView.bounds.origin.y ?? -1
        }
        let was = scroll()
        wheel(at(150, 300), lines: -5); run(0.4); found["molette"] = scroll() != was
        window.orderOut(nil); window.contentView = nil; window.close()
        return found
    }
}
#endif
