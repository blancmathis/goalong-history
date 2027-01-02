#if os(macOS)
import SwiftUI

/// The app the cover offers to go back to: the last regular app in front that no list stopped (T-060 L1).
struct BlockingCoverReturn: Equatable {
    var bundleIdentifier: String
    var pid: Int32
}

/// What the cover over an app says: the app, the list, until when, and where to go back.
struct CoveredAppPresentation: Equatable {
    var appName: String
    var bundleIdentifier: String
    var listName: String
    var end: Date
    var lock: BlockLock
    /// Nil = no allowed app seen yet: the cover points to ⌘⇥.
    var returnName: String?
    /// T-063: the code field and the open buttons of the list.
    var screen = BlockScreenOffer()
}

/// T-060 L1 « Recouvrir sans fermer »: the app stays open and keeps its work; Goalong covers it and takes the
/// keyboard. The way out is another app, never a stop of the rule.
struct CoveredAppShield: View {
    let presentation: CoveredAppPresentation
    var onReturn: () -> Void = {}
    /// T-061: hide the app (default action). It keeps running and keeps its work.
    var onHide: () -> Void = {}
    /// T-061: the only way Goalong asks a blocked app to quit, on this click alone.
    var onQuit: () -> Void = {}
    /// T-063 point 2: one of the list's open buttons was clicked.
    var onOpen: (BlockOpenAction) -> Void = { _ in }
    /// T-063 point 3: the block's password for « 5 min », « 15 min » or « Désactiver cette fois ». Nil = no field.
    var release: BlockingCodeReleaseView.Release?
    /// Opens the routine that holds this list. The block stays.
    var onRoutine: (UUID) -> Void = { _ in }
    /// « C’est fait » and « Passer ». Nil: nothing could be written. The renders may open with an answer or with the question.
    var onAct: (BlockScreenAct) -> BlockScreenAnswer? = { _ in nil }
    @State var answer: BlockScreenAnswer? = nil
    @State var asksPass = false
    /// Renders only: the code field already open.
    var startsWithCode = false
    @State var codeOpen = false
    /// New interface: « Noter pour ce soir » (renders may open it).
    @State var note = BlockingCoverNote.Step.closed
    /// New interface: « Autres choix » (renders may open it).
    @State var othersOpen = false

    nonisolated static var keptLine: String { tu("L’app reste ouverte : rien n’est fermé, votre travail est gardé.") }
    nonisolated static var switchLine: String { tu("Passez à une autre app avec ⌘⇥.") }
    static func hideLabel(_ value: CoveredAppPresentation) -> String { "Masquer \(value.appName)" }
    static func quitLabel(_ value: CoveredAppPresentation) -> String { "Quitter \(value.appName)" }

    static func title(_ value: CoveredAppPresentation) -> String { "\(value.appName) est recouverte" }
    static func untilLine(_ value: CoveredAppPresentation) -> String {
        let until = BlockingFormat.isOpenEnded(value.end) ? tu("pendant votre travail") : "jusqu’à \(BlockingFormat.endTime(value.end))"
        return "\(value.listName), \(until)"
    }

    @ViewBuilder var body: some View {
        if GoalongNewInterface.current { newFace } else { oldFace }
    }

    private var oldFace: some View {
        ZStack {
            LHTheme.pageBackground.ignoresSafeArea()
            VStack(spacing: 22) {
                BlockingStruckIcon(item: .app(BlockAppRule(bundleIdentifier: presentation.bundleIdentifier, name: presentation.appName)), size: 64)
                VStack(spacing: 8) {
                    Text(Self.title(presentation)).font(LHTheme.pageTitleFont).tracking(LHTheme.pageTitleTracking)
                        .multilineTextAlignment(.center).lineLimit(2)
                    Label(Self.untilLine(presentation), systemImage: presentation.lock == .locked ? "lock.fill" : "rectangle.on.rectangle")
                        .font(.system(size: 15, weight: .medium))
                }
                Text(Self.keptLine).font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                VStack(spacing: 10) {
                    Button { onHide() } label: { Text(Self.hideLabel(presentation)).frame(minWidth: 180) }
                        .buttonStyle(LHPrimaryButtonStyle())
                        // With the code field open, Enter never hides the app by surprise.
                        .keyboardShortcut(showsCode ? nil : .defaultAction)
                        .accessibilityIdentifier("blocking-cover-hide")
                    Button { onQuit() } label: { Text(Self.quitLabel(presentation)).frame(minWidth: 180) }
                        .buttonStyle(LHSecondaryButtonStyle())
                        .accessibilityIdentifier("blocking-cover-quit")
                }
                if let name = presentation.returnName {
                    Button { onReturn() } label: { Text("Revenir à \(name)") }
                        .buttonStyle(.plain).foregroundStyle(LHTheme.secondaryText)
                        .accessibilityIdentifier("blocking-cover-return")
                } else {
                    Text(Self.switchLine).font(.system(size: 13, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                }
                BlockingOpenActionsRow(actions: presentation.screen.openActions, onOpen: onOpen)
                if presentation.screen.codeRelease, let release {
                    if showsCode {
                        BlockingCodeReleaseView(release: release, onCancel: { codeOpen = false })
                    } else {
                        Button { codeOpen = true } label: { Label(BlockingCodeReleaseView.openLabel, systemImage: "key") }
                            .buttonStyle(.plain).foregroundStyle(LHTheme.secondaryText)
                            .accessibilityIdentifier("blocking-cover-code")
                    }
                }
            }
            .padding(40)
            .frame(maxWidth: 520)
        }
        .foregroundStyle(LHTheme.text)
        .accessibilityElement(children: .contain)
    }

    var showsCode: Bool { codeOpen || startsWithCode }
}

/// T-063 point 2: the list's open buttons (« Ouvrir Context Room »). A click opens the app or the address; a target
/// still blocked by a rule stays blocked.
struct BlockingOpenActionsRow: View {
    let actions: [BlockOpenAction]
    var onOpen: (BlockOpenAction) -> Void

    var body: some View {
        if !actions.isEmpty {
            HStack(spacing: 8) {
                ForEach(actions) { action in
                    Button { onOpen(action) } label: {
                        Label(action.title, systemImage: action.url == nil ? "app" : "link").lineLimit(1)
                    }
                    .buttonStyle(LHSecondaryButtonStyle())
                    .accessibilityIdentifier("blocking-open-action")
                }
            }
        }
    }
}

/// T-063 point 3: the block's password typed on the block screen itself, like Screen Time's code. Same check as
/// « Arrêter avec le mot de passe… » (same tries, same waits). Enter is « Désactiver cette fois »,
/// the main button. No click is without an answer (D71).
@MainActor struct BlockingCodeReleaseView: View {
    typealias Release = (String, BlockingController.CodeRelease) async -> BlockingPasswordResult
    let release: Release
    var onCancel: () -> Void = {}
    var onDone: () -> Void = {}
    /// Renders only.
    var initialMessage: String?
    /// Renders only: Caps Lock shown on or off whatever the keyboard says.
    var capsLock: Bool?
    @State private var password = ""
    @State private var message: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    static let checking = "Vérification…"
    static let openLabel = "Saisir le code…"
    static let stopLabel = "Désactiver cette fois"
    static func minutesLabel(_ minutes: Int) -> String { "\(minutes) min" }

    /// Nil = done. Same words as the password sheet.
    static func message(_ result: BlockingPasswordResult) -> String? {
        switch result {
        case .ok: return nil
        case .wrong(let remaining): return BlockingPasswordSheet.wrongMessage(remaining: remaining, purpose: .create)
        case .wait(let until): return tu("Trop d’essais. Réessayez \(BlockingFormat.moment(until)).")
        case .refused(let reason): return reason
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            SecureField("Mot de passe de blocage", text: $password).withoutSavedPasswords()
                .textFieldStyle(GoalongFieldStyle()).focused($focused).frame(width: 280)
                .onSubmit { send(.stop) }
                .accessibilityLabel("Mot de passe de blocage")
                .accessibilityIdentifier("blocking-code-field")
            CapsLockNotice(fixed: capsLock).frame(width: 280)
            HStack(spacing: 8) {
                ForEach(BlockingController.codeReleaseMinutes, id: \.self) { minutes in
                    Button(Self.minutesLabel(minutes)) { send(.minutes(minutes)) }
                        .buttonStyle(LHSecondaryButtonStyle())
                        .accessibilityIdentifier("blocking-code-minutes-\(minutes)")
                }
                Button(Self.stopLabel) { send(.stop) }
                    .buttonStyle(LHPrimaryButtonStyle())
                    .accessibilityIdentifier("blocking-code-stop")
            }
            .disabled(busy)
            if busy {
                Text(Self.checking).foregroundStyle(LHTheme.secondaryText).accessibilityIdentifier("blocking-code-checking")
            } else if let words = message ?? initialMessage {
                GoalongNote(words, tone: .warning).frame(maxWidth: 360).accessibilityIdentifier("blocking-code-message")
            }
            Button("Annuler") { password = ""; message = nil; onCancel() }
                .buttonStyle(.plain).foregroundStyle(LHTheme.secondaryText)
                .keyboardShortcut(.cancelAction)
        }
        .font(.system(size: 13))
        .takesKeyboardWhenShown($focused)
    }

    private func send(_ what: BlockingController.CodeRelease) {
        guard !busy else { return }
        let typed = password
        // An empty field is never sent (no try counted): it says what is missing.
        guard !typed.isEmpty else { message = BlockingController.emptyPasswordText; focused = true; return }
        busy = true; message = nil
        Task { @MainActor in
            let result = await release(typed, what)
            busy = false; password = ""
            if let words = Self.message(result) { message = words; focused = true } else { message = nil; onDone() }
        }
    }
}
#endif
