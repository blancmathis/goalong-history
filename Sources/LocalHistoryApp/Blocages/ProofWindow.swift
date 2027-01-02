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
    /// `other`: sent by the second action (`Other`), not by the main button.
    struct Answer { var typed = ""; var passwords: [UUID?: String] = [:]; var other = false }
    /// A second action on the same proof (« Arrêter le blocage » beside « Quitter »): one window, one typing.
    /// `keys`: the passwords it needs, when the main button needs more.
    struct Other: Equatable { let title: String; let keys: [UUID?] }

    /// True while a program, not the member, asks Goalong to quit (an install, a script). A window may then show, but it
    /// never takes the keyboard: the keys typed in another app went into it (seen 2026-12-30).
    static var askedByAnotherProgram = false
    /// Then, left alone this long, the window closes and nothing changes.
    static let patience: TimeInterval = 60
    /// A file is often looked for in another app first.
    static let filePatience: TimeInterval = 600

    static func mayTakeKeyboard(askedByAnotherProgram: Bool, isActive: Bool) -> Bool { !askedByAnotherProgram || isActive }

    /// In front with the keyboard, when the member asked.
    static func comeForward() {
        guard mayTakeKeyboard(askedByAnotherProgram: askedByAnotherProgram, isActive: NSApplication.shared.isActive) else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// One test opens the window, hidden, to click in it.
    static var opensInTests = false

    /// `check` receives the proof: nil = passed, words = a refusal shown in the window, which stays open.
    /// Tests never show it (nor take focus): no proof = refused.
    static func ask(title: String, words: String, proof: Proof, confirm: String = "Continuer", other: Other? = nil, check: @escaping @MainActor (Answer) -> String? = { _ in nil }) -> Bool {
        if NSClassFromString("XCTestCase") != nil, !opensInTests { return false }
        comeForward()
        var passed = false
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: ProofSheet.width, height: 300),
                             styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true; panel.isMovableByWindowBackground = true
        panel.title = title; panel.isReleasedWhenClosed = false; panel.animationBehavior = .alertPanel
        // A panel hides with its app by default: asked by another program, Goalong is not in front.
        panel.hidesOnDeactivate = false
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(button)?.isHidden = true }
        let sheet = ProofSheet(title: title, words: words, proof: proof, confirm: confirm, other: other, check: check) { done in
            passed = done
            NSApplication.shared.stopModal()
            // Pressed through accessibility, no event follows: the modal loop needs one to end.
            if let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                             context: nil, subtype: 0, data1: 0, data2: 0) { NSApplication.shared.postEvent(wake, atStart: false) }
        }
        let form = sheet.form
        panel.onReturn = { form.send() }
        panel.onEscape = { form.onDone(false) }
        let host = NSHostingController(rootView: AnyView(sheet.ignoresSafeArea().frame(maxHeight: .infinity, alignment: .top).background(HomeTheme.card)
            .tint(LHTheme.accent).accentColor(LHTheme.accent).goalongControls()))
        host.sizingOptions = [.preferredContentSize]
        // The hidden title bar counts in the height otherwise: an empty strip under the buttons.
        if #available(macOS 13.3, *) { host.safeAreaRegions = [] }
        panel.contentViewController = host
        panel.setContentSize(host.view.fittingSize)
        place(panel)
        panel.orderFrontRegardless()
        // The keyboard goes to the first field from here, never from `onAppear` (see `ModalPress`). By the run loop: a caller
        // inside a main-queue block (a task, the SIGTERM source) keeps that queue still while this window is open.
        let focus = { [weak panel] in
            AppDelegate.onMainRunLoop { MainActor.assumeIsolated {
                guard let panel, panel.isVisible else { return }
                panel.makeFirstResponder(nil)
                panel.contentView?.layoutSubtreeIfNeeded()
                GoalongSheetDismissal.focusFirstField(in: panel)
            } }
        }
        form.onRefused = focus
        focus()
        _ = inSight(panel) { NSApplication.shared.runModal(for: panel) }
        panel.orderOut(nil)
        return passed
    }

    /// A macOS alert of the quit paths, with the same manners: left alone, it answers neither button.
    static func show(_ alert: NSAlert) -> NSApplication.ModalResponse {
        comeForward()
        return inSight(alert.window) { alert.runModal() }
    }
    /// « Ouvrir » and « Enregistrer » of macOS, with the same manners.
    static func show(_ panel: NSSavePanel) -> NSApplication.ModalResponse {
        comeForward()
        return inSight(panel, patience: filePatience) { panel.runModal() }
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
    private static func inSight(_ window: NSWindow, patience: TimeInterval = ProofWindow.patience, _ run: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse {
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

    /// Takes Return and Escape itself: a SwiftUI shortcut can stay without effect here (see `ModalPress`).
    final class KeyPanel: NSPanel {
        var onReturn: (() -> Void)?
        var onEscape: (() -> Void)?
        override var canBecomeKey: Bool { true }
        override func sendEvent(_ event: NSEvent) {
            let composing = (firstResponder as? NSTextView)?.hasMarkedText() == true
            if event.type == .keyDown, !composing, event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                switch event.keyCode {
                case 36, 76: if let onReturn { onReturn(); return }
                case 53: if let onEscape { onEscape(); return }
                default: break
                }
            }
            super.sendEvent(event)
        }
    }
}

/// The click of a button in a window held by `runModal`.
///
/// Opened by a real click or Return on a SwiftUI button (« Enregistrer la règle »), the modal loop runs inside that action.
/// SwiftUI then keeps every other action for after it: buttons, shortcuts, `onAppear`, the focus. The window drew itself and
/// took the letters, but no button answered (2027-01-01, D75). Opened through accessibility it worked, so no trial had seen it.
/// AppKit still delivers its events: this view, over the drawn button, takes the click and speaks for it to VoiceOver.
private struct ModalPress: NSViewRepresentable {
    let label: String
    /// Empty: the drawn button already speaks.
    var identifier = ""
    var isEnabled = true
    let action: () -> Void

    final class PressView: NSView {
        var isEnabled = true
        var action: () -> Void = {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        // Kept here: else the window moves (`isMovableByWindowBackground`).
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) {
            if isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
        }
        override func isAccessibilityElement() -> Bool { !accessibilityIdentifier().isEmpty }
        override func accessibilityRole() -> NSAccessibility.Role? { .button }
        override func isAccessibilityEnabled() -> Bool { isEnabled }
        override func accessibilityPerformPress() -> Bool {
            guard isEnabled else { return false }
            action(); return true
        }
    }

    func makeNSView(context: Context) -> PressView { let view = PressView(); update(view); return view }
    func updateNSView(_ view: PressView, context: Context) { update(view) }
    private func update(_ view: PressView) {
        view.isEnabled = isEnabled; view.action = action
        view.setAccessibilityLabel(label); view.setAccessibilityIdentifier(identifier)
    }
}

extension View {
    /// Every secret field of Goalong: the saved passwords of macOS have nothing to do here, and their list covered the
    /// buttons (D75).
    @ViewBuilder func withoutSavedPasswords() -> some View {
        if #available(macOS 14.0, *) { textContentType(.newPassword) } else { self }
    }
}

/// What the member typed in the window, and its answer. Out of the view: the panel sends it too (Return).
@MainActor final class ProofForm: ObservableObject {
    @Published var answer = ProofWindow.Answer()
    @Published var refusal: String?
    let proof: ProofWindow.Proof
    let check: @MainActor (ProofWindow.Answer) -> String?
    let onDone: (Bool) -> Void
    var onRefused: () -> Void = {}

    init(proof: ProofWindow.Proof, check: @escaping @MainActor (ProofWindow.Answer) -> String?, onDone: @escaping (Bool) -> Void) {
        self.proof = proof; self.check = check; self.onDone = onDone
    }

    func type(_ password: String, for key: UUID?) {
        guard (answer.passwords[key] ?? "") != password else { return }
        answer.passwords[key] = password
        // The field emptied by `send` keeps the words of the refusal.
        if !password.isEmpty { refusal = nil }
    }

    /// `other`: the second action, with the passwords it needs.
    func send(other: ProofWindow.Other? = nil) {
        if proof == .none { onDone(false); return }
        guard ProofSheet.isReady(other.map { .passwords($0.keys) } ?? proof, answer) else {
            // No click is without an answer (D71).
            if case .passwords = proof { refusal = BlockingController.emptyPasswordText; onRefused() }
            return
        }
        var given = answer
        given.other = other != nil
        // A password never waits in the window: one more try is typed again.
        answer.passwords = [:]
        guard let words = check(given) else { onDone(true); return }
        refusal = words; onRefused()
    }
}

extension NSAlert {
    /// `runModal`, but the window never hides under a block screen (`ProofWindow.keepInSight`).
    @discardableResult func runInSight() -> NSApplication.ModalResponse { MainActor.assumeIsolated { ProofWindow.show(self) } }
}
extension NSSavePanel {
    /// `runModal` for « Ouvrir » and « Enregistrer » (`NSOpenPanel` too), never under a block screen.
    @discardableResult func runInSight() -> NSApplication.ModalResponse { MainActor.assumeIsolated { ProofWindow.show(self) } }
}

@MainActor struct ProofSheet: View {
    let title: String
    let words: String
    let proof: ProofWindow.Proof
    let confirm: String
    let other: ProofWindow.Other?
    /// Renders only.
    let capsLock: Bool?
    @ObservedObject var form: ProofForm
    @FocusState private var focused: Field?

    init(title: String, words: String, proof: ProofWindow.Proof, confirm: String = "Continuer", other: ProofWindow.Other? = nil, capsLock: Bool? = nil,
         check: @escaping @MainActor (ProofWindow.Answer) -> String?, onDone: @escaping (Bool) -> Void) {
        self.title = title; self.words = words; self.proof = proof; self.capsLock = capsLock
        self.confirm = confirm; self.other = other
        form = ProofForm(proof: proof, check: check, onDone: onDone)
    }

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
            BlocageSheetHeader(title: title) { form.onDone(false) }
                .overlay(alignment: .trailing) { ModalPress(label: "Fermer") { form.onDone(false) }.frame(width: 26, height: 26) }
                .padding(.bottom, 14)
            Text(words).homeText(14, .medium, HomeTheme.ink).fixedSize(horizontal: false, vertical: true).padding(.bottom, 18)
                .accessibilityIdentifier("proof-words")
            switch proof {
            case .none: EmptyView()
            case .text(let text):
                StrictRetypeField(text: text, words: Self.retypeWords, typed: $form.answer.typed, focus: $focused, field: Field.text).padding(.bottom, 12)
                CapsLockNotice(fixed: capsLock)
            case .passwords(let keys):
                ForEach(keys, id: \.self) { key in field(key).padding(.bottom, 12) }
                CapsLockNotice(fixed: capsLock)
            }
            if let refusal = form.refusal {
                BlocageHelp(refusal, error: true).padding(.bottom, 12).accessibilityIdentifier("proof-refusal")
                if case .passwords = proof { BlocageHelp(BlockingPasswordHelp.forgotten).padding(.bottom, 12).accessibilityIdentifier("proof-forgotten") }
            }
            HStack(spacing: 8) {
                if let other {
                    Button(other.title) { form.send(other: other) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityHidden(true)
                        .overlay { ModalPress(label: other.title, identifier: "proof-other") { form.send(other: other) } }
                }
                Spacer(minLength: 0)
                if proof == .none {
                    Button("Fermer") { form.onDone(false) }.buttonStyle(HomeMainButtonStyle()).accessibilityHidden(true)
                        .overlay { ModalPress(label: "Fermer", identifier: "proof-close") { form.onDone(false) } }
                } else {
                    Button("Annuler") { form.onDone(false) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityHidden(true)
                        .overlay { ModalPress(label: "Annuler", identifier: "proof-cancel") { form.onDone(false) } }
                    let ready = Self.isReady(proof, form.answer)
                    Button(confirm) { form.send() }.buttonStyle(HomeMainButtonStyle()).disabled(!ready).accessibilityHidden(true)
                        .overlay { ModalPress(label: confirm, identifier: "proof-continue", isEnabled: ready) { form.send() } }
                }
            }
            .padding(.top, 6)
        }
        .padding(24).frame(width: Self.width).fixedSize(horizontal: false, vertical: true).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .accessibilityElement(children: .contain).accessibilityIdentifier("proof-sheet")
    }

    private func field(_ key: UUID?) -> some View {
        let name = key.map { RuleStopGrant.profileName($0).map { "Mot de passe « \($0) »" } ?? "Mot de passe de cette règle" } ?? "Mot de passe de blocage"
        return VStack(alignment: .leading, spacing: 6) {
            Text(name).homeText(12, .medium, HomeTheme.muted).accessibilityHidden(true)
            SecureField("", text: Binding(get: { form.answer.passwords[key] ?? "" }, set: { form.type($0, for: key) }))
                .withoutSavedPasswords()
                .textFieldStyle(.plain).homeText(14, HomeTheme.ink).focused($focused, equals: .password(key))
                .padding(.horizontal, 12).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(focused == .password(key) ? HomeTheme.lineStrong : HomeTheme.border, lineWidth: 1))
                .accessibilityLabel(name).accessibilityIdentifier("proof-password")
        }
    }
}
#endif
