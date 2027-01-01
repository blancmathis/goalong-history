#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// Walk of 2026-12-30: the text of a « Strict » stop shows whole (D33), its window replaces the macOS alert and never takes
/// the keyboard when a program asks to quit (D34). Opening Goalong shows its window (D1). One column on every page (D35, D43).
@MainActor final class ProofWindowTests: XCTestCase {
    private let text = String(repeating: "aB3kZ", count: 24)
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/LocalHistoryApp/\(path)"), encoding: .utf8)
    }

    // MARK: Retype

    func testTheSpacesOfTheGroupsMayBeTypedOrNot() {
        for typing in [text, StrictRetype.groups(text, matched: 0).characters.map(String.init).joined()] {
            var typed = ""
            for character in typing { if let next = StrictRetype.accept(typed + String(character), over: typed) { typed = next } }
            XCTAssertEqual(typed, text); XCTAssertTrue(StrictRetype.isDone(typed, of: text))
        }
        XCTAssertFalse(StrictRetype.isDone("", of: ""), "No text yet is not a proof")
    }

    func testAPasteIsStillRefused() {
        XCTAssertNil(StrictRetype.accept(text, over: ""))
        XCTAssertNil(StrictRetype.accept("aB3 kZ", over: "aB3"))
        XCTAssertEqual(StrictRetype.accept("a", over: "aB3"), "a", "Erasing is free")
        XCTAssertFalse(StrictRetype.isDone(String(text.dropLast()), of: text))
        XCTAssertFalse(StrictRetype.isDone(text.lowercased(), of: text))
    }

    func testTheFieldSaysWhereItStandsAndHowToGetBack() {
        XCTAssertEqual(StrictRetype.status("", of: text), "0 sur 120")
        XCTAssertEqual(StrictRetype.status("aB3k", of: text), "4 sur 120")
        XCTAssertEqual(StrictRetype.status("aB3x", of: text), "Faute : efface la dernière lettre")
        XCTAssertEqual(StrictRetype.status("aBxkZ", of: text), "Faute : efface 3 lettres")
    }

    /// The window is sized before the text is there: it had the height of one line, and the three others did not show.
    func testTheFourLinesShowFromTheFirstLayout() {
        struct Holder: View {
            let text: String
            @State var typed = ""
            @FocusState var focus: Int?
            var body: some View { StrictRetypeField(text: text, words: "Recopie", typed: $typed, focus: $focus, field: 1).frame(width: 412) }
        }
        let empty = NSHostingView(rootView: Holder(text: "")).fittingSize.height, full = NSHostingView(rootView: Holder(text: text)).fittingSize.height
        XCTAssertEqual(empty, full, accuracy: 1)
        XCTAssertGreaterThan(full, 4 * 17 + 36, "Four lines and the field")
        XCTAssertEqual(StrictRetype.groups(text, matched: 0).characters.filter { $0 == "\n" }.count, 3)
    }

    // MARK: Window

    private func sheet(_ proof: ProofWindow.Proof) -> NSHostingView<ProofSheet> {
        NSHostingView(rootView: ProofSheet(title: "Quitter Goalong", words: "Une règle est protégée (« Strict »).", proof: proof, check: { _ in nil }, onDone: { _ in }))
    }

    func testTheWindowOpensAtItsFullHeight() {
        XCTAssertEqual(sheet(.text(text)).fittingSize.width, ProofSheet.width, accuracy: 1)
        XCTAssertGreaterThan(sheet(.text(text)).fittingSize.height, sheet(.none).fittingSize.height + 150)
        XCTAssertGreaterThan(sheet(.passwords([nil, UUID()])).fittingSize.height, sheet(.passwords([nil])).fittingSize.height + 50)
    }

    func testNothingPassesWithoutItsWholeProof() {
        typealias Answer = ProofWindow.Answer
        let profile = UUID()
        XCTAssertFalse(ProofSheet.isReady(.none, Answer(typed: text)))
        XCTAssertFalse(ProofSheet.isReady(.text(text), Answer(typed: String(text.dropLast()))))
        XCTAssertTrue(ProofSheet.isReady(.text(text), Answer(typed: text)))
        XCTAssertFalse(ProofSheet.isReady(.passwords([nil, profile]), Answer(passwords: [nil: "a"])))
        XCTAssertTrue(ProofSheet.isReady(.passwords([nil, profile]), Answer(passwords: [nil: "a", profile: "b"])))
        XCTAssertFalse(ProofWindow.ask(title: "Quitter Goalong", words: "", proof: .text(text)), "tests never show it: refused")
    }

    func testNoMacOSAlertAsksATextAnymore() throws {
        for file in ["Blocages/RuleStopGrant.swift", "JevStopGate.swift"] {
            let code = try source(file)
            XCTAssertFalse(code.contains("NSAlert"), file)
            XCTAssertFalse(code.contains("activate(ignoringOtherApps"), "\(file): only ProofWindow decides who gets the keyboard")
        }
    }

    // MARK: Keyboard

    func testOnlyTheMemberGivesTheKeyboardToGoalong() {
        XCTAssertTrue(ProofWindow.mayTakeKeyboard(askedByAnotherProgram: false, isActive: false))
        XCTAssertTrue(ProofWindow.mayTakeKeyboard(askedByAnotherProgram: true, isActive: true))
        XCTAssertFalse(ProofWindow.mayTakeKeyboard(askedByAnotherProgram: true, isActive: false))
    }

    func testAScriptAskingToQuitIsNotTheMember() {
        XCTAssertFalse(AppDelegate.quitComesFromAnotherProgram(senderPID: nil, senderID: nil, ownPID: 10), "Goalong's own menu")
        XCTAssertFalse(AppDelegate.quitComesFromAnotherProgram(senderPID: 10, senderID: nil, ownPID: 10))
        XCTAssertFalse(AppDelegate.quitComesFromAnotherProgram(senderPID: 11, senderID: "com.apple.dock", ownPID: 10))
        XCTAssertTrue(AppDelegate.quitComesFromAnotherProgram(senderPID: 11, senderID: nil, ownPID: 10), "osascript, a script")
        XCTAssertTrue(AppDelegate.quitComesFromAnotherProgram(senderPID: 11, senderID: "com.apple.Terminal", ownPID: 10))
    }

    /// Every window of the quit paths goes through the one place that decides.
    func testTheQuitPathsNeverTakeTheKeyboardThemselves() throws {
        let code = try source("AppDelegate.swift")
        let start = try XCTUnwrap(code.range(of: "private func requestUserQuit()")), end = try XCTUnwrap(code.range(of: "private func askQuitForInstall()"))
        let quit = code[start.lowerBound..<end.lowerBound]
        XCTAssertFalse(quit.contains("activate(ignoringOtherApps"))
        XCTAssertFalse(quit.contains(".runModal()"))
    }

    // MARK: In sight (D68)

    /// 2026-12-30: the password window was behind the block screen, whose own buttons were dead: the whole Mac was held.
    func testAQuestionStandsOverTheBlockScreen() {
        XCTAssertEqual(ProofWindow.level(over: []), NSWindow.Level.modalPanel.rawValue)
        XCTAssertEqual(ProofWindow.level(over: [0, 3]), NSWindow.Level.modalPanel.rawValue)
        XCTAssertEqual(ProofWindow.level(over: [23, 4]), 24)
        let screen = CGSize(width: 1_512, height: 982)
        XCTAssertTrue(ProofWindow.hidesOthers(screen, screen: screen))
        XCTAssertFalse(ProofWindow.hidesOthers(CGSize(width: 1_512, height: 32), screen: screen), "the menu bar")
        XCTAssertFalse(ProofWindow.hidesOthers(CGSize(width: 320, height: 200), screen: screen)); XCTAssertFalse(ProofWindow.hidesOthers(screen, screen: nil))
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        ProofWindow.keepInSight(window)
        XCTAssertFalse(window.hidesOnDeactivate); XCTAssertTrue(window.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertGreaterThanOrEqual(window.level.rawValue, NSWindow.Level.modalPanel.rawValue)
        window.orderOut(nil)
    }

    /// The real thing: a block screen covers the display, then an alert opens. It must come over it by itself.
    func testAnAlertOpenedUnderABlockScreenComesOverIt() throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let cover = BlockingFreezePanel(contentRect: screen, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false; cover.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
        cover.orderFrontRegardless()
        defer { cover.orderOut(nil) }
        let alert = NSAlert(); alert.messageText = "Mot de passe de blocage exigé"; alert.addButton(withTitle: "Quitter")
        var seen: (over: Bool, visible: Bool, coverAnswers: Bool)?
        let look = Timer(timeInterval: 1.2, repeats: false) { _ in
            MainActor.assumeIsolated {
                seen = (alert.window.level > cover.level, alert.window.isVisible, cover.worksWhenModal)
                NSApplication.shared.abortModal()
            }
        }
        RunLoop.main.add(look, forMode: .modalPanel)
        _ = ProofWindow.show(alert)
        alert.window.orderOut(nil)
        XCTAssertEqual(seen?.over, true); XCTAssertEqual(seen?.visible, true); XCTAssertEqual(seen?.coverAnswers, true)
    }

    // MARK: Opened by a real click (D75)

    /// Opens the window from a real click on a SwiftUI button, then plays `steps` in it, one every 0.3 s.
    private func openByAClick(check: @escaping @MainActor (ProofWindow.Answer) -> String?, _ steps: [@MainActor (NSWindow) -> Void]) throws -> Bool? {
        final class Window: NSWindow { override var isKeyWindow: Bool { true } }
        ProofWindow.opensInTests = true
        defer { ProofWindow.opensInTests = false }
        var passed: Bool?, left = steps
        let window = Window(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Button {
            passed = ProofWindow.ask(title: "Affaiblir la règle", words: "Une règle est protégée.", proof: .passwords([nil]), check: check)
        } label: { Color.gray.frame(width: 300, height: 200) }.buttonStyle(.plain))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let timer = Timer(timeInterval: 0.3, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let asked = NSApplication.shared.modalWindow else { return }
                if left.isEmpty { NSApplication.shared.abortModal() } else { left.removeFirst()(asked) }
            }
        }
        RunLoop.main.add(timer, forMode: .common); RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        click(CGPoint(x: 150, y: 100), in: window)
        let end = Date().addingTimeInterval(5)
        while passed == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        return passed
    }
    private func click(_ point: CGPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            window.sendEvent(event)
        }
    }
    private func press(_ identifier: String, in window: NSWindow) {
        func find(_ view: NSView) -> NSView? { view.accessibilityIdentifier() == identifier ? view : view.subviews.lazy.compactMap(find).first }
        guard let view = window.contentView.flatMap(find) else { return XCTFail("\(identifier) not found") }
        click(view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil), in: window)
    }
    private func type(_ text: String, code: UInt16 = 0, in window: NSWindow) {
        for character in text.map(String.init) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: character,
                                               charactersIgnoringModifiers: character, isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
        }
    }

    /// 2027-01-01: opened by a real click on « Enregistrer la règle », the window took the letters, but « Continuer », « Annuler »
    /// and Return did nothing, and the field had no keyboard. It must answer without one SwiftUI action.
    func testTheWindowOpenedByARealClickTakesThePassword() throws {
        var given: [String] = []
        let passed = try openByAClick(check: { given.append($0.passwords[nil] ?? ""); return given.count == 1 ? "Mot de passe incorrect." : nil }, [
            { XCTAssertTrue($0.firstResponder is NSTextView, "the field has the keyboard at once"); self.type("faux", in: $0) },
            { self.press("proof-continue", in: $0) },
            { XCTAssertTrue($0.firstResponder is NSTextView, "one more try"); self.type("juste", in: $0) },
            { self.type("\r", code: 36, in: $0) },
        ])
        XCTAssertEqual(given, ["faux", "juste"]); XCTAssertEqual(passed, true)
    }

    func testTheWindowOpenedByARealClickCloses() throws {
        XCTAssertEqual(try openByAClick(check: { _ in nil }, [{ self.type("abc", in: $0) }, { self.press("proof-cancel", in: $0) }, { _ in XCTFail("« Annuler » did nothing") }]), false)
        XCTAssertEqual(try openByAClick(check: { _ in nil }, [{ self.type("\u{1b}", code: 53, in: $0) }, { _ in XCTFail("Escape did nothing") }]), false)
        // An empty field sends nothing.
        XCTAssertEqual(try openByAClick(check: { _ in XCTFail("nothing was typed"); return nil }, [{ self.press("proof-continue", in: $0) }, { self.type("\r", code: 36, in: $0) }]), false)
    }

    func testTheBlockScreenAnswersDuringAQuestion() {
        for panel in [BlockingPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true),
                      BlockingFreezePanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)] as [NSPanel] {
            panel.isReleasedWhenClosed = false
            XCTAssertTrue(panel.worksWhenModal)
        }
    }

    /// An alert run alone can hide under the block screen and hold Goalong: only ProofWindow runs one.
    func testNoAlertOfTheAppRunsByItself() throws {
        for file in ["AppDelegate.swift", "MenuBarController.swift", "ApplicationMenuController.swift", "SoftwareUpdateManager.swift"] {
            XCTAssertFalse(try source(file).contains(".runModal()"), file)
        }
    }

    // MARK: Launch

    func testOpeningGoalongShowsItsWindowAndAQuietStartDoesNot() {
        XCTAssertTrue(AppDelegate.mayShowWindowAtLaunch(loginItem: false, guardRelaunch: false, quietUntil: 0, now: 100))
        XCTAssertFalse(AppDelegate.mayShowWindowAtLaunch(loginItem: true, guardRelaunch: false, quietUntil: 0, now: 100))
        XCTAssertFalse(AppDelegate.mayShowWindowAtLaunch(loginItem: false, guardRelaunch: true, quietUntil: 0, now: 100))
        XCTAssertFalse(AppDelegate.mayShowWindowAtLaunch(loginItem: false, guardRelaunch: false, quietUntil: 150, now: 100), "an update without a window")
        XCTAssertTrue(AppDelegate.mayShowWindowAtLaunch(loginItem: false, guardRelaunch: false, quietUntil: 50, now: 100))
        XCTAssertFalse(AppDelegate.mayShowWindowAtLaunch(loginItem: false, guardRelaunch: false, hidden: true, quietUntil: 0, now: 100), "open -g -j")
        XCTAssertFalse(AppDelegate.mayShowWindowAtLaunch(loginItem: false, guardRelaunch: false, sessionAge: 20, quietUntil: 0, now: 100), "the session just began")
        XCTAssertTrue(AppDelegate.mayShowWindowAtLaunch(loginItem: false, guardRelaunch: false, sessionAge: 61, quietUntil: 0, now: 100))
    }

    /// macOS never activates an app of the menu bar at its launch: a window that waits for it never comes (D1, second pass).
    func testTheFirstWindowDoesNotWaitForAnActivation() throws {
        let code = try source("AppDelegate.swift")
        let start = try XCTUnwrap(code.range(of: "private func showDashboardWhenOpenedByTheMember()")), end = try XCTUnwrap(code.range(of: "static let quietRelaunchKey"))
        let body = code[start.lowerBound..<end.lowerBound]
        XCTAssertFalse(body.contains("isActive")); XCTAssertFalse(body.contains("didBecomeActive"))
        XCTAssertTrue(body.contains("show(section: nil)"))
    }

    func testAStartAtLoginIsRecognised() {
        func launch(_ data: OSType?) -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil,
                                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            if let data { event.setParam(NSAppleEventDescriptor(enumCode: data), forKeyword: AEKeyword(keyAEPropData)) }
            return event
        }
        XCTAssertTrue(AppDelegate.isLoginItemLaunch(launch(OSType(keyAELaunchedAsLogInItem))))
        XCTAssertFalse(AppDelegate.isLoginItemLaunch(launch(nil)))
        XCTAssertFalse(AppDelegate.isLoginItemLaunch(nil))
    }

    // MARK: Pages

    func testEveryPageHasTheSameColumnAndTitleRow() throws {
        XCTAssertEqual(HomeLayout(width: 836).margin, BlocagePageNew.margin(836)); XCTAssertEqual(HomeLayout(width: 1_000).margin, BlocagePageNew.margin(1_000))
        for file in ["HomePage.swift", "JournalHeader.swift", "Calendar/CalendarPage.swift", "Blocages/BlocagePageNew.swift", "Training/TrainingPage.swift",
                     "Practices/PracticesPage.swift", "Sources/SourcesPage.swift"] {
            XCTAssertTrue(try source(file).contains("HomeLayout.titleHeight"), file)
        }
        XCTAssertFalse(try source("HomePage.swift").contains("1_280"))
    }
}
#endif
