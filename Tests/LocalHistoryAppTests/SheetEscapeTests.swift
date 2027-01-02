#if os(macOS)
import AppKit
import BraiseCore
import LocalHistoryCore
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// R9a: Escape in a sheet with something written asks first, and the key never reaches the sheet behind the question.
/// Real key events through `NSApp.sendEvent`, windows kept at alpha 0 by the headless support.
@MainActor final class SheetEscapeTests: XCTestCase {
    /// Counts the keys the monitor let through.
    private final class SpyWindow: NSWindow {
        var keys = 0
        override var canBecomeKey: Bool { true }
        override func sendEvent(_ event: NSEvent) { if event.type == .keyDown { keys += 1 }; super.sendEvent(event) }
    }
    private final class Count { var closed = 0 }

    private func open(_ root: some View) -> (parent: NSWindow, sheet: SpyWindow) {
        let parent = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 700, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false; parent.orderFrontRegardless()
        let sheet = SpyWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = NSHostingView(rootView: root.environment(\.goalongReduceMotion, true).goalongControls())
        parent.beginSheet(sheet)
        _ = RealClick.wait { sheet.sheetParent === parent }
        RealClick.pump(0.3)
        addTeardownBlock { @MainActor in
            if let alert = sheet.attachedSheet { sheet.endSheet(alert); alert.orderOut(nil) }
            if sheet.sheetParent != nil { parent.endSheet(sheet) }
            sheet.close(); parent.close()
        }
        return (parent, sheet)
    }
    private func escape(_ window: NSWindow, _ flags: NSEvent.ModifierFlags = []) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                                   charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        NSApp.sendEvent(event); RealClick.pump(0.1)
    }
    private func form(_ count: Count, dirty: Bool) -> some View {
        VStack { Text("Feuille"); Button("Annuler") { count.closed += 1 }.keyboardShortcut(.cancelAction) }.frame(width: 300, height: 200)
            .goalongDismissOnOutsideClick(isDirty: { dirty }, onCancel: { count.closed += 1 })
    }

    func testEscapeWithSomethingWrittenAsksAndStopsThere() throws {
        let count = Count(), (_, sheet) = open(form(count, dirty: true))
        try escape(sheet)
        XCTAssertEqual(sheet.keys, 0, "« Annuler » is behind the question: it must not get the key too")
        XCTAssertTrue(RealClick.wait { sheet.attachedSheet != nil }, "« Abandonner les modifications ? »")
        XCTAssertEqual(count.closed, 0)
    }

    func testEscapeWithNothingWrittenClosesOnce() throws {
        let count = Count(), (_, sheet) = open(form(count, dirty: false))
        try escape(sheet, .capsLock)
        XCTAssertEqual(count.closed, 1, "once, caps lock or not"); XCTAssertEqual(sheet.keys, 0)
    }

    func testTheBreatheRuleAsksAfterARealChange() throws {
        let folder = URL(fileURLWithPath: "/private/tmp/goalong-escape-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        var rule = BreatheRule(); rule.moment = .schedule; rule.weekdays = [1, 2]
        let count = Count(), store = BreatheRuleStore(folder: folder)
        let (_, sheet) = open(BreatheRuleSheet(rule: rule, store: store) { count.closed += 1 })
        RealClick.press("breathe-rule-day-5", in: sheet)
        try escape(sheet)
        XCTAssertTrue(RealClick.wait { sheet.attachedSheet != nil }); XCTAssertEqual(count.closed, 0)
    }

    /// The ghost of « Écran » and « Tes consignes »: a SwiftUI sheet, Escape, « Abandonner », and no window is left.
    func testAbandoningLeavesNoWindowBehind() throws {
        struct Page: View {
            @State var shown = true
            var body: some View {
                Color.clear.frame(width: 600, height: 500).sheet(isPresented: $shown) {
                    VStack { Text("Feuille"); Button("Annuler") { shown = false }.keyboardShortcut(.cancelAction) }.frame(width: 300, height: 200)
                        .goalongDismissOnOutsideClick(isDirty: { true }, onCancel: { shown = false })
                }
            }
        }
        let window = RealClick.window(Page(), width: 600, height: 500)
        defer { window.orderOut(nil) }
        XCTAssertTrue(RealClick.wait { window.attachedSheet != nil })
        let sheet = try XCTUnwrap(window.attachedSheet); RealClick.pump(0.4)
        try escape(sheet)
        XCTAssertTrue(RealClick.wait { sheet.attachedSheet != nil }, "the question")
        XCTAssertTrue(window.attachedSheet === sheet, "the sheet waits for the answer")
        func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons) }
        let abandon = try XCTUnwrap(sheet.attachedSheet?.contentView.flatMap { buttons($0).first { $0.title == "Abandonner" } })
        abandon.performClick(nil)
        XCTAssertTrue(RealClick.wait { window.attachedSheet == nil && !sheet.isVisible }, "no window left behind")
    }

    // MARK: An hour that does not exist

    func testAnImpossibleHourStaysAndIsSaid() {
        final class Box { var minute = 1_290; var right = true }
        let box = Box()
        let window = RealClick.window(BlocageHourField(title: "Début", minute: Binding(get: { box.minute }, set: { box.minute = $0 })) { box.right = $0 }
            .accessibilityIdentifier("hour").padding(40), width: 300, height: 120)
        defer { window.orderOut(nil) }
        RealClick.press("hour", in: window)
        XCTAssertTrue(RealClick.wait { RealClick.hasField(window) })
        (window.firstResponder as? NSTextView)?.selectAll(nil)
        RealClick.type("25:99", in: window); RealClick.enter(in: window)
        XCTAssertFalse(box.right, "the sheet says how to write an hour, and does not save")
    }
}

/// R9a: a rule's line in « Écran » and « Respirer » opens with a real click.
@MainActor final class RuleRowClickTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!
    private func folder() throws -> URL {
        let url = URL(fileURLWithPath: "/private/tmp/goalong-rule-row-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func range(_ lock: BlockLock) -> BlockProgramRange {
        BlockProgramRange(weekdays: Set(1...7), startMinute: 1_290, endMinute: 420, lock: lock)
    }
    private func braise(_ ranges: [BlockProgramRange]) throws -> BraiseController {
        let now = now, root = try folder()
        let store = BraiseStore(directory: root.appendingPathComponent("Braise", isDirectory: true), legacySettings: root.appendingPathComponent("missing"))
        let value = try BraiseController(store: store, gamma: BraiseTestGamma(), runsTimers: false, clock: { now }, brightness: FakeBrightness(),
                                         hasPassword: { true }, verifyPassword: { _ in .wrong(remaining: 3) })
        for range in value.ranges.program.ranges { try value.deleteRange(range.id) }
        for range in ranges { try value.saveRanges([.init(range: range, intensity: 0.8, brightness: .some(nil), ramp: .some(nil))]) }
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func close(_ window: NSWindow) {
        if let sheet = window.attachedSheet { window.endSheet(sheet); sheet.orderOut(nil) }
        window.orderOut(nil)
    }

    func testTheLineOfAScreenRuleOpensIt() throws {
        let window = RealClick.window(ScreenPageContent(braise: try braise([range(.free)]), now: now), width: 1_000, height: 1_000)
        defer { close(window) }
        RealClick.press("screen-rule-0", in: window)
        XCTAssertTrue(RealClick.wait { window.attachedSheet != nil }, "« Modifier la règle »")
    }

    func testTheLineOfABreatheRuleOpensIt() throws {
        let store = BreatheRuleStore(folder: try folder())
        var rule = BreatheRule(); rule.moment = .schedule; XCTAssertTrue(store.save(rule))
        let window = RealClick.window(BreathePageContent(store: store, now: now), width: 1_000, height: 1_000)
        defer { close(window) }
        RealClick.press("breathe-rule-0", in: window)
        XCTAssertTrue(RealClick.wait { window.attachedSheet != nil }, "« Modifier la règle »")
    }

    /// Which part of the old line ate the click: printed, not judged.
    func testWhatTheOldLineDidWithAClick() {
        func clicked(_ name: String, _ row: @escaping (@escaping () -> Void) -> AnyView) {
            var clicks = 0
            let window = RealClick.window(ScrollView { VStack(spacing: 0) { row { clicks += 1 } } }, width: 600, height: 200)
            defer { window.orderOut(nil) }
            RealClick.press("probe", in: window)
            print("[R9a row] \(name): \(clicks) click(s)")
        }
        func line(_ action: @escaping () -> Void) -> some View {
            Button(action: action) { Text("Ligne").frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14) }.buttonStyle(HomeRowButtonStyle(radius: 0))
        }
        clicked("plain") { AnyView(line($0).accessibilityIdentifier("probe")) }
        clicked("combine") { AnyView(line($0).accessibilityElement(children: .combine).accessibilityIdentifier("probe")) }
        clicked("menu") { AnyView(line($0).accessibilityIdentifier("probe").contextMenu { Button("Modifier…") {} }) }
        clicked("combine + menu") {
            AnyView(line($0).accessibilityElement(children: .combine).accessibilityIdentifier("probe").contextMenu { Button("Modifier…") {} })
        }
        clicked("combine + menu + card") {
            AnyView(line($0).accessibilityElement(children: .combine).accessibilityIdentifier("probe").contextMenu { Button("Modifier…") {} }
                .clipShape(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous)).homeCard(shadow: true))
        }
    }

    /// Nearer to a hand than `RealClick.press`: the pointer arrives, the button stays down 150 ms. `key`: false = Goalong is
    /// not in front, as when the click is the one that brings it back. Gives what is under the pointer.
    private func heldClick(_ id: String, in window: NSWindow, during: () -> Void = {}) throws -> String {
        window.contentView?.layoutSubtreeIfNeeded()
        let frame = window.convertFromScreen(try XCTUnwrap(RealClick.frame(id, in: window), id)), point = CGPoint(x: frame.midX, y: frame.midY)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1,
                                             pressure: type == .leftMouseDown ? 1 : 0))
        }
        let down = try event(.leftMouseDown), root = window.contentView
        let hit = root?.hitTest(root?.superview?.convert(point, from: nil) ?? point)
        let moved = try event(.mouseMoved)
        hit?.mouseMoved(with: moved); RealClick.pump(0.1)
        window.sendEvent(down); RealClick.pump(0.05); during(); RealClick.pump(0.1)
        // Where the line is when the button goes up: a line that left the pointer loses the click.
        let after = RealClick.frame(id, in: window).map { window.convertFromScreen($0) }
        window.sendEvent(try event(.leftMouseUp)); RealClick.pump(0.2)
        return "\(after == frame ? "still" : "moved from \(frame) to \(String(describing: after))"), \(hit.map { String(describing: type(of: $0)).prefix(60) } ?? "nothing"), first mouse \(hit?.acceptsFirstMouse(for: down) ?? false)"
    }
    private func background(_ root: some View) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 1_000, height: 1_000), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root.environment(\.goalongReduceMotion, true).goalongControls())
        window.orderFrontRegardless(); RealClick.pump(0.4)
        return window
    }

    func testAHeldClickOpensTheRuleOnBothPages() throws {
        let store = BreatheRuleStore(folder: try folder())
        var rule = BreatheRule(); rule.moment = .schedule; XCTAssertTrue(store.save(rule))
        let engine = try braise([range(.free)])
        let pages: [(String, String, () -> AnyView)] = [
            ("screen-rule-0", "screen-new-rule", { AnyView(ScreenPageContent(braise: engine, now: self.now)) }),
            ("breathe-rule-0", "breathe-new-rule", { AnyView(BreathePageContent(store: store, now: self.now)) }),
        ]
        for (row, link, page) in pages {
            let front = RealClick.window(page(), width: 1_000, height: 1_000)
            let seen = try heldClick(row, in: front)
            XCTAssertTrue(RealClick.wait { front.attachedSheet != nil }, "\(row): \(seen)"); close(front)
            for id in [row, link] {
                let back = background(page())
                if RealClick.frame(id, in: back) == nil { print("[R9a back] \(id): not found") } else {
                    let under = try heldClick(id, in: back)
                    print("[R9a back] \(id): \(back.attachedSheet != nil ? "opens" : "nothing"), \(under)")
                }
                close(back)
            }
        }
    }

    /// The page draws itself again while the button is down: the engine speaks, the window changes by a point.
    func testARedrawDuringTheHoldKeepsTheClick() throws {
        let engine = try braise([range(.free)])
        let window = RealClick.window(ScreenPageContent(braise: engine, now: now), width: 1_000, height: 1_000)
        defer { close(window) }
        let seen = try heldClick("screen-rule-0", in: window) {
            engine.objectWillChange.send()
            window.setContentSize(NSSize(width: 1_001, height: 1_000))
        }
        XCTAssertTrue(RealClick.wait { window.attachedSheet != nil }, seen)
    }

    private final class Holder: ObservableObject { @Published var engine: BraiseController? }
    private struct HolderView: View {
        @ObservedObject var holder: Holder
        let action: () -> Void
        var body: some View {
            ObservedOptional(object: holder.engine) { _ in
                Button(action: action) { Text("Ligne").frame(width: 300, height: 60) }.buttonStyle(HomeRowButtonStyle()).accessibilityIdentifier("probe")
            }
        }
    }
    /// The engine arrives while the button is down: the line under the pointer is still the same one.
    func testTheEngineArrivingDuringTheHoldKeepsTheClick() throws {
        let engine = try braise([]), holder = Holder()
        var clicks = 0
        let window = RealClick.window(HolderView(holder: holder) { clicks += 1 }, width: 400, height: 200)
        defer { close(window) }
        let seen = try heldClick("probe", in: window) { holder.engine = engine }
        XCTAssertTrue(RealClick.wait { clicks == 1 }, "\(clicks) click(s), \(seen)")
    }

    // MARK: The run of « Respirer » and the saved rules of « Écran »

    func testLeavingBreatheKeepsTheRun() throws {
        let session = BreatheSession(plan: BreathePlan(pattern: .calm, minutes: 1), runsTimers: false)
        let window = RealClick.window(BreathePageContent(store: BreatheRuleStore(folder: try folder()), now: now, session: session), width: 1_000, height: 900)
        defer { window.orderOut(nil) }
        session.start(); RealClick.pump(0.1)
        window.contentView = NSView(); RealClick.pump(0.2)
        XCTAssertTrue(session.isRunning)
    }

    func testSavedRulesShowEvenWhenAllAreOff() throws {
        let made = try braise([range(.free)]), id = try XCTUnwrap(made.ranges.program.ranges.first?.id)
        try made.setRangeEnabled(id, false)
        func runtime(saved: Bool) throws -> BraiseRuntime {
            let name = "goalong-rule-row-" + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: name))
            addTeardownBlock { defaults.removePersistentDomain(forName: name) }
            return BraiseRuntime(registersShortcut: false, defaults: defaults, hasSavedRules: { saved }, factory: { made })
        }
        let empty = try runtime(saved: false); empty.start(); empty.showSavedRules()
        XCTAssertEqual(empty.factoryCalls, 0, "a page never used starts nothing")
        let kept = try runtime(saved: true); kept.start(); XCTAssertNil(kept.controller)
        kept.showSavedRules()
        XCTAssertEqual(kept.controller?.ranges.program.ranges.count, 1); XCTAssertEqual(kept.controller?.active, false)
    }

    func testWhatCountsAsSavedRules() throws {
        let url = try folder().appendingPathComponent("ranges.json")
        XCTAssertFalse(BraiseStore.hasRanges(url))
        var value = RedScreenProgram()
        try JSONEncoder().encode(value).write(to: url); XCTAssertFalse(BraiseStore.hasRanges(url))
        value.program.ranges = [range(.password)]
        try JSONEncoder().encode(value).write(to: url); XCTAssertTrue(BraiseStore.hasRanges(url))
        try Data("{".utf8).write(to: url); XCTAssertTrue(BraiseStore.hasRanges(url), "damaged: the engine says it")
    }

    // MARK: Quit

    func testQuitAsksNothingOnlyForARuleSwitchedOffForGood() {
        let rule = range(.password); var value = RedScreenProgram(); value.program.ranges = [rule]
        func asks() -> Bool { !BlockingRuntime.stoppedByQuit(value).isEmpty }
        XCTAssertTrue(asks(), "not begun")
        value.skips[rule.id] = now.addingTimeInterval(3_600); XCTAssertTrue(asks(), "« cette fois » comes back by itself")
        value.disabled = [rule.id]; XCTAssertFalse(asks(), "switched off: nothing to stop")
        value.holds[rule.id] = .init(end: now, lock: .password, intensity: 1); XCTAssertTrue(asks(), "a protected window is kept")
        value.holds[rule.id] = .init(end: now, lock: .free, intensity: 1); XCTAssertFalse(asks())
        value.program.lockedUntil = now; XCTAssertTrue(asks(), "a locked program keeps everything")
        XCTAssertTrue(BlockingRuntime.stoppedByQuit(nil).isEmpty)
    }

    func testTheQuitWindowNamesTheRule() throws {
        let braise = try braise([range(.password)])
        let names = BlockingRuntime.ruleNames(BlockRules.current(blocking: nil, braise: braise, now: now), lists: [], stop: .password)
        XCTAssertEqual(names.count, 1); XCTAssertTrue(names[0].contains("en rouge"), names[0])
        XCTAssertEqual(RuleStopGrant.namesText(names), "\nRègle : \(names[0]).")
        XCTAssertEqual(RuleStopGrant.namesText([]), ""); XCTAssertTrue(RuleStopGrant.namesText(["a", "b", "c"]).hasSuffix("et 1 de plus."))
        XCTAssertTrue(BlockingRuntime.ruleNames(BlockRules.current(blocking: nil, braise: braise, now: now), lists: [], stop: nil).isEmpty)
    }
}
#endif
