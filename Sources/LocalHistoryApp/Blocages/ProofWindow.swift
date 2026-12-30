#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// The window that asks the proof of a protected rule where the caller needs the answer at once (quit, pause, weaken a
/// rule). It replaces the macOS alert: it cut the text to retype with hyphens that are not part of it.
@MainActor enum ProofWindow {
    enum Proof: Equatable {
        /// Nothing can open it: the reason and « Fermer ».
        case none
        case text(String)
        /// One field per password (nil = the blocking password).
        case passwords([UUID?])
    }
    struct Answer { var typed = ""; var passwords: [UUID?: String] = [:] }

    /// True while a program, not the member, asks Goalong to quit (an install, a script). A window may then show, but it
    /// never takes the keyboard: the keys typed in another app went into it (seen 2026-12-30).
    static var askedByAnotherProgram = false
    /// Then, left alone this long, the window closes and nothing changes.
    static let patience: TimeInterval = 60

    static func mayTakeKeyboard(askedByAnotherProgram: Bool, isActive: Bool) -> Bool { !askedByAnotherProgram || isActive }

    /// In front with the keyboard, when the member asked.
    static func comeForward() {
        guard mayTakeKeyboard(askedByAnotherProgram: askedByAnotherProgram, isActive: NSApplication.shared.isActive) else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// `check` receives the proof: nil = passed, words = a refusal shown in the window, which stays open.
    /// Tests never show it (nor take focus): no proof = refused.
    static func ask(title: String, words: String, proof: Proof, check: @escaping @MainActor (Answer) -> String? = { _ in nil }) -> Bool {
        if NSClassFromString("XCTestCase") != nil { return false }
        comeForward()
        var passed = false
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: ProofSheet.width, height: 300),
                             styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true; panel.isMovableByWindowBackground = true
        panel.title = title; panel.isReleasedWhenClosed = false; panel.animationBehavior = .alertPanel
        // A panel hides with its app by default: asked by another program, Goalong is not in front.
        panel.hidesOnDeactivate = false
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(button)?.isHidden = true }
        let host = NSHostingController(rootView: AnyView(ProofSheet(title: title, words: words, proof: proof, check: check) { done in
            passed = done
            NSApplication.shared.stopModal()
            // Pressed through accessibility, no event follows: the modal loop needs one to end.
            if let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                             context: nil, subtype: 0, data1: 0, data2: 0) { NSApplication.shared.postEvent(wake, atStart: false) }
        }.ignoresSafeArea().frame(maxHeight: .infinity, alignment: .top).background(HomeTheme.card)
            .tint(LHTheme.accent).accentColor(LHTheme.accent).goalongControls()))
        host.sizingOptions = [.preferredContentSize]
        // The hidden title bar counts in the height otherwise: an empty strip under the buttons.
        if #available(macOS 13.3, *) { host.safeAreaRegions = [] }
        panel.contentViewController = host
        panel.setContentSize(host.view.fittingSize)
        place(panel)
        panel.orderFrontRegardless()
        _ = inSight(panel) { NSApplication.shared.runModal(for: panel) }
        panel.orderOut(nil)
        return passed
    }

    /// A macOS alert of the quit paths, with the same manners: left alone, it answers neither button.
    static func show(_ alert: NSAlert) -> NSApplication.ModalResponse {
        comeForward()
        return inSight(alert.window) { alert.runModal() }
    }

    // MARK: In sight

    /// A modal window takes every click of Goalong. Under the block screen (which is higher), or put aside with Goalong by
    /// Stage Manager, nobody sees it and nothing answers any more, the password of the block included (2026-12-30, D68). So it
    /// stays over the block screen, on every Space and beside every app, as long as it is asked.
    static func keepInSight(_ window: NSWindow) {
        window.hidesOnDeactivate = false
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if #available(macOS 13.0, *) { behavior.insert(.canJoinAllApplications) }
        if window.collectionBehavior != behavior { window.collectionBehavior = behavior }
        let over = NSApplication.shared.windows.filter { $0 !== window && $0.isVisible && hidesOthers($0.frame.size, screen: ($0.screen ?? NSScreen.main)?.frame.size) }
        let level = NSWindow.Level(rawValue: level(over: over.map(\.level.rawValue)))
        if window.level != level { window.level = level }
        window.orderFrontRegardless()
    }
    /// Just over the highest block screen, never under the usual level of an alert. Pure.
    static func level(over screens: [Int]) -> Int { max(NSWindow.Level.modalPanel.rawValue, (screens.max() ?? 0) + 1) }
    /// Half of the screen or more each way: a block screen or the veil of a page, never a bubble or the menu bar. Pure.
    static func hidesOthers(_ size: CGSize, screen: CGSize?) -> Bool {
        guard let screen, screen.width > 0, screen.height > 0 else { return false }
        return size.width >= screen.width / 2 && size.height >= screen.height / 2
    }

    /// Runs the modal window and looks at it twice a second. Left alone for `patience` with another app in front, it closes and
    /// answers no button: Goalong never stays held by a question nobody reads.
    private static func inSight(_ window: NSWindow, _ run: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse {
        var aloneSince: TimeInterval?
        let timer = Timer(timeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard NSApplication.shared.modalWindow === window else { return }
                keepInSight(window)
                let now = ProcessInfo.processInfo.systemUptime
                aloneSince = NSApplication.shared.isActive ? nil : aloneSince ?? now
                if let since = aloneSince, now - since >= patience { NSApplication.shared.abortModal() }
            }
        }
        RunLoop.main.add(timer, forMode: .common); RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        return run()
    }

    /// Over the Goalong window when it is there, else in the middle of the screen.
    private static func place(_ panel: NSPanel) {
        guard let home = NSApplication.shared.windows.first(where: { $0.isVisible && $0.canBecomeMain && $0 !== panel && !($0 is NSPanel) }) else {
            panel.center(); return
        }
        panel.setFrameOrigin(NSPoint(x: home.frame.midX - panel.frame.width / 2, y: home.frame.midY - panel.frame.height / 2))
    }

    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}

extension NSAlert {
    /// `runModal`, but the window never hides under a block screen (`ProofWindow.keepInSight`).
    @discardableResult func runInSight() -> NSApplication.ModalResponse { MainActor.assumeIsolated { ProofWindow.show(self) } }
}

@MainActor struct ProofSheet: View {
    let title: String
    let words: String
    let proof: ProofWindow.Proof
    /// Renders only.
    var capsLock: Bool?
    let check: @MainActor (ProofWindow.Answer) -> String?
    let onDone: (Bool) -> Void
    @State private var answer = ProofWindow.Answer()
    @State private var refusal: String?
    @FocusState private var focused: Field?

    enum Field: Hashable { case text, password(UUID?) }
    static let width: CGFloat = 460
    static var retypeWords: String { tu("Recopiez ce texte pour continuer. Le collage est refusé.") }

    static func isReady(_ proof: ProofWindow.Proof, _ answer: ProofWindow.Answer) -> Bool {
        switch proof {
        case .none: return false
        case .text(let text): return StrictRetype.isDone(answer.typed, of: text)
        case .passwords(let keys): return keys.allSatisfy { !(answer.passwords[$0] ?? "").isEmpty }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: title) { onDone(false) }.padding(.bottom, 14)
            Text(words).homeText(14, .medium, HomeTheme.ink).fixedSize(horizontal: false, vertical: true).padding(.bottom, 18)
                .accessibilityIdentifier("proof-words")
            switch proof {
            case .none: EmptyView()
            case .text(let text):
                StrictRetypeField(text: text, words: Self.retypeWords, typed: $answer.typed, focus: $focused, field: Field.text).padding(.bottom, 12)
                CapsLockNotice(fixed: capsLock)
            case .passwords(let keys):
                ForEach(keys, id: \.self) { key in field(key).padding(.bottom, 12) }
                CapsLockNotice(fixed: capsLock)
            }
            if let refusal { BlocageHelp(refusal, error: true).padding(.bottom, 12).accessibilityIdentifier("proof-refusal") }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if proof == .none {
                    Button("Fermer") { onDone(false) }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("proof-close")
                } else {
                    Button("Annuler") { onDone(false) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction).accessibilityIdentifier("proof-cancel")
                    Button("Continuer", action: send).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                        .disabled(!Self.isReady(proof, answer)).accessibilityIdentifier("proof-continue")
                }
            }
            .padding(.top, 6)
        }
        .padding(24).frame(width: Self.width).fixedSize(horizontal: false, vertical: true).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        // Asked during the first layout, the focus is dropped: one turn later (D5). By the run loop: a caller inside a
        // main-queue block (a task, the SIGTERM source) keeps that queue still while this window is open.
        .onAppear { AppDelegate.onMainRunLoop { MainActor.assumeIsolated { focused = first } } } // own layout: its own window, on no page
        .accessibilityElement(children: .contain).accessibilityIdentifier("proof-sheet")
    }

    private var first: Field? {
        switch proof {
        case .none: return nil
        case .text: return .text
        case .passwords(let keys): return keys.first.map(Field.password)
        }
    }

    private func field(_ key: UUID?) -> some View {
        let name = key.map { RuleStopGrant.profileName($0).map { "Mot de passe « \($0) »" } ?? "Mot de passe de cette règle" } ?? "Mot de passe de blocage"
        return VStack(alignment: .leading, spacing: 6) {
            Text(name).homeText(12, .medium, HomeTheme.muted).accessibilityHidden(true)
            SecureField("", text: Binding(get: { answer.passwords[key] ?? "" }, set: { answer.passwords[key] = $0; refusal = nil }))
                .textFieldStyle(.plain).homeText(14, HomeTheme.ink).focused($focused, equals: .password(key))
                .padding(.horizontal, 12).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(focused == .password(key) ? HomeTheme.lineStrong : HomeTheme.border, lineWidth: 1))
                .accessibilityLabel(name).accessibilityIdentifier("proof-password")
        }
    }

    private func send() {
        guard Self.isReady(proof, answer) else { return }
        let given = answer
        // A password never waits in the window: one more try is typed again.
        answer.passwords = [:]
        guard let words = check(given) else { onDone(true); return }
        refusal = words; focused = first
    }
}
#endif
