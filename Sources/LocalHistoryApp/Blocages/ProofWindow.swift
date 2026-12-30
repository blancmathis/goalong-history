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
        _ = patiently { NSApplication.shared.runModal(for: panel) }
        panel.orderOut(nil)
        return passed
    }

    /// A macOS alert of the quit paths, with the same manners: left alone, it answers neither button.
    static func show(_ alert: NSAlert) -> NSApplication.ModalResponse {
        comeForward()
        return patiently { alert.runModal() }
    }

    private static func patiently(_ run: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse {
        guard !mayTakeKeyboard(askedByAnotherProgram: askedByAnotherProgram, isActive: NSApplication.shared.isActive) else { return run() }
        let timer = Timer(timeInterval: patience, repeats: false) { _ in
            // The member came to the window: it is theirs now.
            MainActor.assumeIsolated { if !NSApplication.shared.isActive { NSApplication.shared.abortModal() } }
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
