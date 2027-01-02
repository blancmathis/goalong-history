#if os(macOS)
import AppKit
import Combine
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// Real mouse and keyboard events in a window that never shows. Accessibility only tells where a control is: pressed through
/// it, a dead window seems to work (D75).
@MainActor enum RealClick {
    final class Window: NSWindow {
        override var isKeyWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }

    static func window(_ root: some View, width: CGFloat, height: CGFloat = 700) -> NSWindow {
        let window = Window(contentRect: CGRect(x: 60, y: 60, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root.environment(\.goalongReduceMotion, true).goalongControls())
        window.orderFrontRegardless()
        pump(0.4)
        return window
    }
    static func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    /// True as soon as it holds, five seconds at most: a busy Mac answers late.
    static func wait(_ holds: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(5)
        while !holds(), Date() < end { pump(0.05) }
        return holds()
    }

    static func click(_ point: CGPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            window.sendEvent(event)
        }
    }
    /// A click in the middle of the control. False: it is not on the screen.
    @discardableResult static func press(_ id: String, in window: NSWindow, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        window.contentView?.layoutSubtreeIfNeeded()
        guard let frame = frame(id, in: window) else { XCTFail("\(id) is not on the screen", file: file, line: line); return false }
        let place = window.convertFromScreen(frame)
        click(CGPoint(x: place.midX, y: place.midY), in: window)
        pump(0.1)
        return true
    }
    static func type(_ text: String, code: UInt16 = 0, in window: NSWindow) {
        for character in text.map(String.init) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: character,
                                               charactersIgnoringModifiers: character, isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
        }
        pump(0.05)
    }
    static func enter(in window: NSWindow) { type("\r", code: 36, in: window); pump(0.1) }
    static func escape(in window: NSWindow) { type("\u{1b}", code: 53, in: window); pump(0.1) }
    /// The keys go in a field.
    static func hasField(_ window: NSWindow) -> Bool { window.firstResponder is NSTextView }

    private static func frame(_ id: String, in window: NSWindow) -> CGRect? {
        guard let view = window.contentView else { return nil }
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApplication.shared.accessibilityAttributeValue(enhanced)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(previous ?? false, forAttribute: enhanced) }
        var pending: [Any] = [view], seen = Set<ObjectIdentifier>()
        while let value = pending.popLast(), seen.count < 20_000 {
            guard let object = value as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else { continue }
            if KeyAudit.get(object, "accessibilityIdentifier") as? String == id { let frame = KeyAudit.frame(object); if frame.width > 0 { return frame } }
            pending.append(contentsOf: KeyAudit.get(object, "accessibilityChildren") as? [Any] ?? [])
            if let child = object as? NSView { pending.append(contentsOf: child.subviews) }
        }
        return nil
    }

    /// Opens a `ProofWindow` from a real click on a SwiftUI button, then plays `steps` in it. Nil: it never closed.
    static func openProof<Value>(_ open: @escaping @MainActor () -> Value, _ steps: [@MainActor (NSWindow) -> Void]) -> Value? {
        ProofWindow.opensInTests = true
        defer { ProofWindow.opensInTests = false }
        var value: Value?, left = steps
        let window = Self.window(Button { value = open() } label: { Color.gray.frame(width: 300, height: 200) }.buttonStyle(.plain), width: 300, height: 200)
        defer { window.orderOut(nil) }
        let timer = Timer(timeInterval: 0.3, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let asked = NSApplication.shared.modalWindow else { return }
                if left.isEmpty { NSApplication.shared.abortModal() } else { left.removeFirst()(asked) }
            }
        }
        RunLoop.main.add(timer, forMode: .common); RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        click(CGPoint(x: 150, y: 100), in: window)
        _ = wait { value != nil }
        return value
    }
}

/// Every way to give a password, one by one, with real clicks and keys: the first try is wrong, the second is right.
@MainActor final class PasswordClickTests: XCTestCase {
    private let password = "essai-fixe"
    private let now = ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!; return calendar
    }
    private func blocking(_ lists: [BlockList] = [], password: String? = "essai-fixe") -> BlockingController {
        let now = now
        var document = BlockingDocument(lists: lists)
        document.passwordLock = password.flatMap { BlockPasswordLock.make($0, at: now) }
        let value = BlockingController(document: document, clock: { now }, calendar: paris, continuous: { now.timeIntervalSince1970 }, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func list(_ name: String) -> BlockList {
        BlockList(name: name, sites: [BlockSiteRule(pattern: "\(name.lowercased()).example")],
                  program: BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .password)]))
    }
    private func grant(_ seen: @escaping @MainActor (String) -> Void = { _ in }) -> RuleStopGrant {
        let password = password
        return RuleStopGrant(verifyPassword: { seen($0); return $0 == password ? .ok : .wrong(remaining: 4) },
                             verifyProfile: { typed, _ in typed == "autre" ? .ok : .wrong(remaining: 4) })
    }

    // MARK: Change, weaken or delete a rule, turn a module off

    func testWeakeningARuleAsksOnceAndLetsTryAgain() {
        var tries: [String] = []
        let grant = grant { tries.append($0) }
        let passed = RealClick.openProof({ RuleStopGrant.confirm(.password, grant: grant) }, [
            { XCTAssertTrue(RealClick.hasField($0)); RealClick.type("faux", in: $0) }, { RealClick.enter(in: $0) },
            { XCTAssertTrue(RealClick.hasField($0), "ready for the second try"); RealClick.type(self.password, in: $0) },
            { RealClick.enter(in: $0) },
        ])
        XCTAssertEqual(passed, true); XCTAssertEqual(tries, ["faux", password])
        XCTAssertTrue(RuleStopGrant.confirm(.password, grant: grant), "the same change never asks it again")
        XCTAssertTrue(JevStopGate.isProved(.password, by: grant), "nor its surveillance")
        XCTAssertTrue(JevStopGate.isProved(.typing("abc"), by: grant))
        XCTAssertFalse(JevStopGate.isProved(.refused("non"), by: grant), "« Verrouillé » is never proved")
        grant.revoke()
        XCTAssertFalse(JevStopGate.isProved(.password, by: grant))
    }

    /// The password of a running range was checked after the window: a wrong one closed it, and everything was to do again.
    func testARunningRangeKeepsItsWindowAfterAWrongPassword() {
        let grant = grant()
        let given = RealClick.openProof({ RuleStopGrant.askPassword(action: "Modifier la règle", grant: grant) }, [
            { RealClick.type("faux", in: $0) }, { RealClick.enter(in: $0) },
            { RealClick.type(self.password, in: $0) }, { RealClick.enter(in: $0) },
        ])
        XCTAssertEqual(given, .some(password)); XCTAssertTrue(grant.covers(.password))
        grant.revoke()
        XCTAssertEqual(RealClick.openProof({ RuleStopGrant.askPassword(action: "Modifier la règle", grant: grant) }, [{ RealClick.escape(in: $0) }]), .some(nil))
        XCTAssertFalse(grant.covers(.password))
    }

    func testTwoPasswordsAreAskedInOneWindow() {
        let grant = grant(), other = UUID()
        let passed = RealClick.openProof({ RuleStopGrant.confirm(.password, keys: [nil, other], grant: grant) }, [
            { RealClick.type(self.password, in: $0) }, { RealClick.type("\t", code: 48, in: $0) },
            { RealClick.type("autre", in: $0) }, { RealClick.enter(in: $0) },
        ])
        XCTAssertEqual(passed, true); XCTAssertTrue(grant.covers(.password, keys: [nil, other]))
    }

    func testASurveillanceStopsWithThePassword() {
        let passed = RealClick.openProof({ JevStopGate.confirm(action: "Arrêter la séance", step: .password, verify: { $0 == self.password ? .ok : .wrong(remaining: 4) }) }, [
            { RealClick.type("faux", in: $0) }, { RealClick.enter(in: $0) }, { RealClick.type(self.password, in: $0) }, { RealClick.enter(in: $0) },
        ])
        XCTAssertEqual(passed, true)
    }

    // MARK: Quit

    private func proofPress(_ id: String) -> @MainActor (NSWindow) -> Void { { RealClick.press(id, in: $0) } }

    func testQuittingTakesASecondTryInTheSameWindow() {
        let value = blocking([list("Jeux")])
        let answer = RealClick.openProof({ QuitProof.ask(blocking: value, braise: nil, grant: self.grant()) }, [
            { RealClick.type("faux", in: $0) }, { RealClick.enter(in: $0) },
            { _ in XCTAssertFalse(value.consumeQuitAuthorization(), "a wrong password opens nothing") },
            { RealClick.type(self.password, in: $0) }, proofPress("proof-continue"),
        ])
        XCTAssertEqual(answer, .quit([nil])); XCTAssertTrue(value.consumeQuitAuthorization())
        XCTAssertEqual(value.activeBlocks.count, 1, "quitting ends no block")
    }

    func testQuittingCanBeCancelledOrEndTheBlocks() {
        let value = blocking([list("Jeux"), list("Vidéo")])
        XCTAssertEqual(RealClick.openProof({ QuitProof.ask(blocking: value, braise: nil, grant: self.grant()) }, [
            { RealClick.type(self.password, in: $0) }, proofPress("proof-cancel"),
        ]), .kept)
        XCTAssertFalse(value.consumeQuitAuthorization()); XCTAssertEqual(value.activeBlocks.count, 2)
        XCTAssertEqual(RealClick.openProof({ QuitProof.ask(blocking: value, braise: nil, grant: self.grant()) }, [
            { RealClick.type("faux", in: $0) }, proofPress("proof-other"), { _ in XCTAssertEqual(value.activeBlocks.count, 2) },
            { RealClick.type(self.password, in: $0) }, proofPress("proof-other"),
        ]), .ended)
        XCTAssertTrue(value.activeBlocks.isEmpty)
    }

    /// A rule that does not run now has its own password: one window for both, and no proof outlives « Annuler ».
    func testQuittingAsksTheRulesInTheSameWindow() {
        let value = blocking([list("Jeux")]), rule = UUID(), grant = grant()
        XCTAssertEqual(RealClick.openProof({ QuitProof.ask(blocking: value, braise: nil, ruleKeys: [nil, rule], grant: grant) }, [
            { RealClick.type(self.password, in: $0) }, { RealClick.type("\t", code: 48, in: $0) }, { RealClick.type("faux", in: $0) }, { RealClick.enter(in: $0) },
            { RealClick.escape(in: $0) },
        ]), .kept)
        XCTAssertFalse(value.consumeQuitAuthorization(), "the first password alone is no proof")
        XCTAssertEqual(RealClick.openProof({ QuitProof.ask(blocking: value, braise: nil, ruleKeys: [nil, rule], grant: grant) }, [
            { RealClick.type(self.password, in: $0) }, { RealClick.type("\t", code: 48, in: $0) }, { RealClick.type("autre", in: $0) }, { RealClick.enter(in: $0) },
        ]), .quit([nil, rule]))
        XCTAssertFalse(grant.covers(.password, keys: [rule]), "used once")
    }

    // MARK: « Désactiver cette fois », « Tout arrêter… », the block screen

    private func stopSheet(_ stop: BlocageStop, _ value: BlockingController) {
        var closed: [Bool] = []
        let window = RealClick.window(BlocageStopSheet(stop: stop, blocking: value, onClose: { closed.append($0) }), width: BlocageStopSheet.width)
        defer { window.orderOut(nil) }
        XCTAssertTrue(RealClick.wait { RealClick.hasField(window) }, "the field has the keyboard at once")
        let before = value.activeBlocks.count
        RealClick.type("faux", in: window); RealClick.press("blocking-password-prompt-submit", in: window)
        XCTAssertTrue(RealClick.wait { BlocageAX.read(window.contentView!).contains("blocking-password-prompt-message") })
        XCTAssertEqual(value.activeBlocks.count, before); XCTAssertEqual(closed, [])
        XCTAssertTrue(RealClick.wait { RealClick.hasField(window) }, "ready for the second try")
        RealClick.type(password, in: window); RealClick.press("blocking-password-prompt-submit", in: window)
        XCTAssertTrue(RealClick.wait { !closed.isEmpty }); XCTAssertEqual(closed, [true])
        XCTAssertTrue(value.activeBlocks.isEmpty)
    }

    func testARuleStopsForThisTime() throws {
        let value = blocking([list("Jeux")]), block = try XCTUnwrap(value.activeBlocks.first)
        stopSheet(try XCTUnwrap(BlocageStop.of(block, blocking: value, now: now, calendar: paris)), value)
    }

    func testEverythingStopsWithOnePassword() throws {
        let value = blocking([list("Jeux"), list("Vidéo")])
        stopSheet(try XCTUnwrap(BlocageStop.all(value, now: now)), value)
    }

    func testTheBlockScreenTakesASecondTry() {
        var given: [String] = [], done = false
        let window = RealClick.window(BlockingCodeReleaseView(release: { typed, _ in
            given.append(typed); return typed == self.password ? .ok : .wrong(remaining: 4)
        }, onDone: { done = true }), width: 520)
        defer { window.orderOut(nil) }
        XCTAssertTrue(RealClick.wait { RealClick.hasField(window) })
        RealClick.press("blocking-code-stop", in: window)
        XCTAssertEqual(given, [], "an empty field is no try")
        RealClick.type("faux", in: window); RealClick.press("blocking-code-stop", in: window)
        XCTAssertTrue(RealClick.wait { given.count == 1 && RealClick.hasField(window) })
        RealClick.pump(0.3)
        RealClick.type(password, in: window); RealClick.enter(in: window)
        XCTAssertTrue(RealClick.wait { done }); XCTAssertEqual(given, ["faux", password])
    }

    // MARK: Create, change, remove, rename

    private func passwordSheet(_ value: BlockingController, _ purpose: BlockingPasswordSheet.Purpose, _ steps: (NSWindow, () -> Bool) -> Void) {
        var closed = false
        let window = RealClick.window(BlockingPasswordSheet(controller: value, purpose: purpose) { closed = true }, width: 480)
        defer { window.orderOut(nil) }
        XCTAssertTrue(RealClick.wait { RealClick.hasField(window) }, "the field has the keyboard at once")
        steps(window) { RealClick.wait { closed } }
    }
    private func submit(_ window: NSWindow) { RealClick.press("blocking-password-submit", in: window); RealClick.pump(0.3) }

    func testCreatingSaysWhatIsMissing() {
        let value = blocking(password: nil)
        passwordSheet(value, .create) { window, closed in
            submit(window)
            XCTAssertTrue(BlocageAX.read(window.contentView!).contains("blocking-password-message"), "no click without an answer")
            RealClick.type("secret", in: window); submit(window)
            RealClick.type("autre7", in: window); submit(window)
            XCTAssertFalse(value.hasPassword, "the two are different")
            RealClick.type("secret", in: window); submit(window)
            XCTAssertTrue(closed())
        }
        XCTAssertTrue(value.hasPassword)
        XCTAssertEqual(value.verifyRedScreenPassword("secret"), .ok)
    }

    func testRemovingTakesASecondTry() {
        let value = blocking()
        passwordSheet(value, .remove) { window, closed in
            RealClick.type("faux", in: window); submit(window)
            XCTAssertTrue(RealClick.wait { BlocageAX.read(window.contentView!).contains("blocking-password-message") }); XCTAssertTrue(value.hasPassword)
            RealClick.type(self.password, in: window); submit(window)
            XCTAssertTrue(closed())
        }
        XCTAssertFalse(value.hasPassword)
    }

    func testChangingGoesFromFieldToField() {
        let value = blocking()
        passwordSheet(value, .change) { window, closed in
            RealClick.type(self.password, in: window); submit(window)
            RealClick.type("nouveau", in: window); submit(window)
            RealClick.type("nouveau", in: window); submit(window)
            XCTAssertTrue(closed())
        }
        XCTAssertEqual(value.verifyRedScreenPassword("nouveau"), .ok)
    }

    /// After one refusal (a name already used), the button stayed grey for ever.
    func testRenamingTakesASecondTry() throws {
        let value = blocking()
        _ = try XCTUnwrap(value.createPasswordProfile(name: "Travail", password: "travail-1"))
        let id = try XCTUnwrap(value.createPasswordProfile(name: "Soir", password: "soir-123"))
        func replace(_ text: String, in window: NSWindow) { (window.firstResponder as? NSTextView)?.selectAll(nil); RealClick.type(text, in: window) }
        passwordSheet(value, .renameProfile(id)) { window, closed in
            replace("Travail", in: window); submit(window)
            XCTAssertEqual(value.passwordProfileName(id), "Soir")
            replace("Nuit", in: window); submit(window)
            XCTAssertTrue(closed())
        }
        XCTAssertEqual(value.passwordProfileName(id), "Nuit")
    }

    // MARK: The whole class

    /// Goals/ and Welcome/ have their own owner.
    private func sources() throws -> [(name: String, code: String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LocalHistoryApp")
        let all = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        return try all.filter { $0.pathExtension == "swift" && !$0.path.contains("/Goals/") && !$0.path.contains("/Welcome/") }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// Run alone, an alert or a file window can hide under a block screen and hold Goalong.
    func testOnlyProofWindowRunsAModalWindow() throws {
        for (name, code) in try sources() where name != "ProofWindow.swift" {
            XCTAssertFalse(code.contains(".runModal("), "\(name): use runInSight()")
        }
    }

    func testNoSecretFieldOpensTheSavedPasswords() throws {
        for (name, code) in try sources() {
            let fields = code.components(separatedBy: " SecureField(").count - 1
            XCTAssertLessThanOrEqual(fields, code.components(separatedBy: ".withoutSavedPasswords()").count - 1, name)
        }
    }

    // MARK: Observed engines

    /// A change of the outer engine draws the innermost content: a stopped session stayed on the screen.
    func testAChangeOfAnyEngineDrawsTheInnermostContent() {
        final class Engine: ObservableObject { @Published var value = 0 }
        let outer = Engine(), inner = Engine()
        var drawn: [[Int]] = []
        struct Page: View {
            let outer: Engine, inner: Engine, note: ([Int]) -> Void
            var body: some View {
                ObservedOptional(object: outer) { outer in
                    ObservedOptional(object: Engine?.none) { _ in
                        ObservedOptional(object: inner) { inner in content([outer?.value ?? -1, inner?.value ?? -1]) }
                    }
                }
            }
            func content(_ values: [Int]) -> some View { note(values); return Text("\(values.count)") }
        }
        let window = RealClick.window(Page(outer: outer, inner: inner) { drawn.append($0) }, width: 200, height: 100)
        defer { window.orderOut(nil) }
        XCTAssertEqual(drawn.last, [0, 0])
        outer.value = 1
        XCTAssertTrue(RealClick.wait { drawn.last == [1, 0] }, "\(drawn)")
        inner.value = 2
        XCTAssertTrue(RealClick.wait { drawn.last == [1, 2] }, "\(drawn)")
    }
}
#endif
