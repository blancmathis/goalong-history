#if os(macOS)
import Ambiance
import SwiftUI

/// The panel of the new interface (T-portage C7): one thing to do, its button, then the sound and two dials. A click
/// opens a room in its place. Same model, same calls as the panel before it (MenuBarPanelView).
struct MenuBarNewPanel: View {
    @ObservedObject var model: MenuBarPanelModel
    /// Past it the whole content scrolls (a short screen).
    var maxHeight: CGFloat?
    @State private var natural: CGFloat = 0

    static let margin: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            GoalongDevBanner()
            if let maxHeight, natural > maxHeight {
                ScrollView(.vertical, showsIndicators: true) { content.measured { natural = $0 } }
                    .frame(height: maxHeight).accessibilityIdentifier("menubar-scroll")
            } else {
                content.measured { natural = $0 }
            }
        }
        // ⌘O works whatever the room, as with the button of the former footer.
        .background {
            Button("Ouvrir Goalong", action: model.openApp).keyboardShortcut("o", modifiers: .command)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var content: some View {
        if let review = model.review {
            FocusReviewPanelView(intent: review.intent, seconds: review.seconds, facts: review.facts, initialNote: review.note, inline: true,
                                 onAnswer: { outcome, note in model.answerReview(outcome, note: note) }, onClose: model.closeReview)
                .padding(EdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12))
                .id(review.sessionID)
        } else {
            Group {
                switch model.room {
                case .main: MenuBarMainRoom(model: model, store: model.prepared)
                case .session: MenuBarSessionRoom(model: model, store: model.prepared)
                case .sounds: MenuBarSoundsRoom(model: model)
                case .light: MenuBarLightRoom(model: model)
                case .today: MenuBarTodayRoom(model: model)
                case .note: MenuBarNoteRoom(model: model, notes: .current)
                case .ask: MenuBarAskRoom(model: model, center: .current)
                case .routine: MenuBarRoutineRoom(model: model)
                }
            }
            .modifier(MenuBarTurn(from: model.turn))
            .id(model.room)
        }
    }
}

/// A room arrives from the side, 14 pt. The one it replaces goes at once: two rooms never add their heights.
private struct MenuBarTurn: ViewModifier {
    let from: CGFloat
    @State private var here: Bool
    @Environment(\.goalongReduceMotion) private var reduceMotion

    init(from: CGFloat) {
        self.from = from
        _here = State(initialValue: from == 0)
    }

    func body(content: Content) -> some View {
        let shown = here || reduceMotion
        content.opacity(shown ? 1 : 0).offset(x: shown ? 0 : from)
            .onAppearWhenShown {
                guard !here else { return }
                withAnimation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.38)) { here = true }
            }
    }
}

// MARK: - Pieces

/// The drawings the panel adds to HomeIcons.
enum MenuBarIcons {
    static let more = HomePathData.path("M5.5 12h.01M12 12h.01M18.5 12h.01")
    static let light = HomePathData.path("M16 12a4 4 0 1 1-8 0a4 4 0 1 1 8 0zM12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6L7 7M17 17l1.4 1.4M18.4 5.6L17 7M7 17l-1.4 1.4")
    static let keys = HomePathData.path("M6 10h.01M9 10h.01M12 10h.01M15 10h.01M18 10h.01M8 14h8", rect: CGRect(x: 2.5, y: 6.5, width: 19, height: 11), radius: 2.5)
    static let glow = HomePathData.path("M12 3.5c2.5 3.2 5.5 5.9 5.5 10a5.5 5.5 0 0 1-11 0c0-1.9 0.9-3.3 2-4.6 0.4 1.4 1.2 2.2 2 2.6-0.3-3 0.2-5.7 1.5-8z")
    static let today = HomePathData.path("M4.5 12.5L9.5 17.5L19.5 7")
    static let hold = HomePathData.path("M9 6v12M15 6v12")
    static let back = HomePathData.path("M14.5 5.5L8 12l6.5 6.5")
    static let quiet = HomePathData.path("M4 10v4h3.5L12 18V6L7.5 10zM16 9.5a4 4 0 0 1 0 5M18.5 7a7.5 7.5 0 0 1 0 10")
    static let lock = HomePathData.path("M8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5", rect: CGRect(x: 5.5, y: 10.5, width: 13, height: 9.5), radius: 2.5)
    static let previous = HomePathData.path("M12 6.2v11.6a0.7 0.7 0 0 1-1.1 0.6L3 12.6a0.7 0.7 0 0 1 0-1.2l7.9-5.8a0.7 0.7 0 0 1 1.1 0.6zM21.3 6.2v11.6a0.7 0.7 0 0 1-1.1 0.6l-7.9-5.8a0.7 0.7 0 0 1 0-1.2l7.9-5.8a0.7 0.7 0 0 1 1.1 0.6z")
    static let skip = HomePathData.path("M12 6.2v11.6a0.7 0.7 0 0 0 1.1 0.6l7.9-5.8a0.7 0.7 0 0 0 0-1.2l-7.9-5.8a0.7 0.7 0 0 0-1.1 0.6zM2.7 6.2v11.6a0.7 0.7 0 0 0 1.1 0.6l7.9-5.8a0.7 0.7 0 0 0 0-1.2L3.8 5.6a0.7 0.7 0 0 0-1.1 0.6z")
}

/// A filled drawing of the 24-point box.
struct MenuBarSolid: View {
    let path: Path
    let size: CGFloat
    var body: some View {
        path.applying(CGAffineTransform(scaleX: size / 24, y: size / 24)).fill().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Hover and press for the styles below.
private struct MenuBarFeel<Content: View>: View {
    let configuration: ButtonStyleConfiguration
    @ViewBuilder let content: (Bool, Bool) -> Content
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false
    var body: some View { content(hovered && isEnabled, isEnabled).onHover { hovered = $0 } }
}

/// The full-width button, 48 pt: ink, or soft for a second choice.
struct MenuBarBigButtonStyle: ButtonStyle {
    var soft = false
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        MenuBarFeel(configuration: configuration) { hovered, enabled in
            configuration.label.homeText(15, .medium, !enabled ? HomeTheme.faint : soft ? HomeTheme.ink : HomeTheme.onInk).lineLimit(1)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(shape.fill(!enabled ? HomeTheme.ink.opacity(0.08) : soft ? HomeTheme.ink.opacity(hovered ? 0.14 : 0.08)
                    : hovered ? HomeTheme.inkHover : HomeTheme.ink))
                .contentShape(shape).scaleEffect(configuration.isPressed ? 0.985 : 1)
        }
    }
}

/// A small soft button: « Reprendre », « Lancer ».
struct MenuBarSoftButtonStyle: ButtonStyle {
    var height: CGFloat = 36
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        MenuBarFeel(configuration: configuration) { hovered, enabled in
            configuration.label.homeText(height < 34 ? 12 : 13, .medium, enabled ? HomeTheme.ink : HomeTheme.faint).lineLimit(1).fixedSize()
                .padding(.horizontal, height < 34 ? 11 : 14).frame(height: height)
                .background(shape.fill(HomeTheme.ink.opacity(hovered || configuration.isPressed ? 0.14 : 0.08))).contentShape(shape)
        }
    }
}

/// A round icon button, 32 pt: the head, the back arrow.
struct MenuBarRoundButtonStyle: ButtonStyle {
    var lit = false
    var size: CGFloat = 32
    func makeBody(configuration: Configuration) -> some View {
        MenuBarFeel(configuration: configuration) { hovered, enabled in
            configuration.label.foregroundStyle(hovered || lit ? HomeTheme.ink : enabled ? HomeTheme.soft : HomeTheme.faint)
                .frame(width: size, height: size)
                .background(Circle().fill(HomeTheme.ink.opacity(hovered || lit ? 0.08 : 0))).contentShape(Circle())
        }
    }
}

/// Grey text that opens something.
struct MenuBarHushButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuBarFeel(configuration: configuration) { hovered, _ in
            configuration.label.homeText(13, hovered || configuration.isPressed ? HomeTheme.ink : HomeTheme.soft).lineLimit(1)
                .padding(.horizontal, 8).frame(minHeight: 24).contentShape(Rectangle())
        }
    }
}

/// A line that opens something: only its text and its arrow answer.
struct MenuBarLineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuBarFeel(configuration: configuration) { hovered, _ in
            configuration.label.contentShape(Rectangle()).opacity(hovered || configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// A block under the button: 28 pt, a hairline, then its content.
struct MenuBarBlock<Content: View>: View {
    var gap: CGFloat = 26
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(HomeTheme.ink.opacity(0.08)).frame(height: 1).accessibilityHidden(true)
            content.padding(.top, gap)
        }
        .padding(.top, 28)
    }
}

struct MenuBarChevron: View {
    var body: some View { HomeIcon(path: HomeIcons.chevron, size: 16).foregroundStyle(HomeTheme.faint) }
}

/// A title and a grey line, with a chevron: an agent's question, a prepared session that runs.
struct MenuBarDoor: View {
    let title: String
    let detail: String
    let id: String
    let action: () -> Void
    var body: some View {
        MenuBarBlock(gap: 22) {
            Button(action: action) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).homeText(14, .semibold, HomeTheme.ink).lineLimit(1)
                        Text(detail).homeText(13, HomeTheme.soft).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    MenuBarChevron()
                }
            }
            .buttonStyle(MenuBarLineButtonStyle()).accessibilityElement(children: .combine).accessibilityIdentifier(id)
        }
    }
}

// MARK: - The main room

private struct MenuBarMainRoom: View {
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject var store: PreparedSessionStore
    @ObservedObject private var questions = OttoQuestions.current
    @ObservedObject private var routines = RoutinesCenter.current

    private var hasPrepared: Bool { store.document.last != nil || !store.document.sessions.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let run = model.focusRun {
                head(model.eyebrow(of: run))
                MenuBarRunning(run: run, model: model)
            } else {
                let face = model.face
                head(face.eyebrow)
                if let due = MenuBarRoutine.due(face, model, routines.rules) { MenuBarRoutineProposal(next: due, model: model) } else {
                    MenuBarProposal(face: face, model: model, hasPrepared: hasPrepared)
                }
            }
            if let calm = model.calm { MenuBarCalmRow(calm: calm, now: model.now, perform: model.perform, pause: model.pause) }
            if let question = model.question { MenuBarAskedRow(question: question) { model.show(.ask) } }
            if let line = model.inboxLine { MenuBarDoor(title: "En parallèle", detail: line, id: "menubar-process-inbox", action: model.openDayPlan) }
            if let blocks = model.blocksNow { MenuBarDoor(title: blocks.title, detail: blocks.detail, id: "menubar-blocks-now") { model.show(.today) } }
            if model.ambianceEnabled { MenuBarSong(model: model) }
            if model.focusRun == nil { MenuBarDials(model: model) }
        }
        .padding(MenuBarNewPanel.margin)
        // The menu hangs in the panel: a short panel makes room for it.
        .frame(minHeight: model.menuOpen ? MenuBarMenu.height(of: entries) + 66 + 16 : nil, alignment: .top)
        .overlay(alignment: .topTrailing) {
            if model.menuOpen {
                ZStack(alignment: .topTrailing) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { model.menuOpen = false }.accessibilityHidden(true)
                    MenuBarMenu(entries: entries).padding(EdgeInsets(top: 66, leading: 0, bottom: 0, trailing: 20))
                }
            }
        }
    }

    private func head(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).homeText(13, HomeTheme.soft).monospacedDigit().lineLimit(1).accessibilityIdentifier("menubar-eyebrow")
            Spacer(minLength: 8)
            Button { model.show(.note) } label: { HomeIcon(path: HomeIcons.pencil, size: 16) }
                .buttonStyle(MenuBarRoundButtonStyle()).help("Note rapide").accessibilityLabel("Note rapide").accessibilityIdentifier("menubar-note")
            Button { model.menuOpen.toggle() } label: { HomeIcon(path: MenuBarIcons.more, size: 17, stroke: 2.6) }
                .buttonStyle(MenuBarRoundButtonStyle(lit: model.menuOpen)).help("Plus").accessibilityLabel("Plus")
                .accessibilityIdentifier("menubar-more").padding(.trailing, -8)
        }
        .frame(minHeight: 28)
    }

    private var entries: [MenuBarMenu.Entry] {
        var values: [MenuBarMenu.Entry] = []
        // A session keeps the panel to itself: what the dials open is here meanwhile.
        if model.focusRun != nil {
            values.append(.init(id: "today", title: "Aujourd’hui") { model.show(.today) })
            if model.hasLight { values.append(.init(id: "light", title: "Lumière") { model.show(.light) }) }
            // « Fait » ticks the action; this one only stops, and asks how it went.
            if model.focusRun?.lockedLine == nil { values.append(.init(id: "stop", title: "Arrêter sans finir") { model.menuOpen = false; model.stopFocus() }) }
        }
        if hasPrepared, model.focusRun != nil || model.dayAction?.isRoutine == true || !model.concentrationEnabled || model.face.act == .recap {
            values.append(.init(id: "prepared", title: "Séances préparées") { model.show(.session) })
        }
        if !values.isEmpty { values.append(.line("line-room")) }
        values.append(.init(id: "open", title: "Ouvrir Goalong", hint: "⌘O") { close(model.openApp) })
        values.append(.init(id: "settings", title: "Réglages") { close(model.openSettings) })
        if canPause { values.append(.init(id: "pause", title: pauseTitle, hint: "1 h") { model.menuOpen = false; model.pause(.hour) }) }
        else { values.append(.init(id: "pause", title: pauseTitle) { close(model.togglePause) }) }
        if !model.ambianceEnabled { values.append(.init(id: "sounds", title: "Activer les sons…") { close(model.enableAmbiance) }) }
        values.append(.init(id: "report", title: "Signaler un problème…") { close(model.onReport) })
        values.append(.init(id: "options", title: "Plus d’options…") { close(model.showClassicMenu) })
        values.append(.line("line-quit"))
        values.append(.init(id: "quit", title: "Quitter Goalong") { close(model.onQuit) })
        return values
    }
    /// Recording: one click suspends for an hour, and the line under the button gives the other lengths.
    private var canPause: Bool {
        if model.globalPaused || model.consentOff { return false }
        if case .paused = model.tracking { return false }
        return true
    }
    private var pauseTitle: String {
        if model.globalPaused || model.consentOff { return model.headerActionLabel }
        if case .paused = model.tracking { return "Reprendre l’enregistrement" }
        return "Suspendre l’enregistrement"
    }
    private func close(_ action: () -> Void) { model.menuOpen = false; action() }
}

/// ··· : drawn in the panel, so nothing opens over it and Esc closes it first.
struct MenuBarMenu: View {
    struct Entry: Identifiable {
        let id: String
        var title = ""
        var hint: String?
        var action: (() -> Void)?
        static func line(_ id: String) -> Entry { Entry(id: id) }
        init(id: String, title: String = "", hint: String? = nil, action: (() -> Void)? = nil) {
            self.id = id; self.title = title; self.hint = hint; self.action = action
        }
    }
    let entries: [Entry]

    static func height(of entries: [Entry]) -> CGFloat { entries.reduce(12) { $0 + ($1.action == nil ? 13 : 36) } }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 0) {
            ForEach(entries) { entry in
                if let action = entry.action {
                    Button(action: action) {
                        HStack(spacing: 8) {
                            Text(entry.title).homeText(13, .medium, HomeTheme.ink).lineLimit(1).minimumScaleFactor(0.85)
                            Spacer(minLength: 0)
                            if let hint = entry.hint { Text(hint).homeText(12, HomeTheme.faint) }
                        }
                        .padding(.horizontal, 12).frame(height: 36)
                    }
                    .buttonStyle(Row()).accessibilityIdentifier("menubar-menu-\(entry.id)")
                } else {
                    HomeLine().padding(.vertical, 6).padding(.horizontal, 12)
                }
            }
        }
        .padding(6).frame(width: 226)
        .background(shape.fill(HomeTheme.card).shadow(color: .black.opacity(0.16), radius: 18, y: 10))
        .overlay(shape.strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityLabel("Plus")
    }

    private struct Row: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            MenuBarFeel(configuration: configuration) { hovered, _ in
                configuration.label.contentShape(Rectangle())
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HomeTheme.ink.opacity(hovered || configuration.isPressed ? 0.07 : 0)))
            }
        }
    }
}

/// The task and its button.
private struct MenuBarProposal: View {
    let face: MenuBarFace
    @ObservedObject var model: MenuBarPanelModel
    let hasPrepared: Bool

    private var blocked: Bool { face.act == .start && model.focusStartBlocked }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The mock-up's font is wider than the system's: its -0.8 is -0.1 here for the same line.
            Text(face.title).homeText(27, .semibold, tracking: -0.1, HomeTheme.ink).lineLimit(3).lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("menubar-title")
            if let step = face.step {
                Text(step).homeText(14, HomeTheme.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            Button { model.performMain(face.act) } label: {
                HStack(spacing: 9) {
                    if face.act == .start || face.act == .startRoutine { SoundGlyph(pause: false).frame(width: 12, height: 12).accessibilityHidden(true) }
                    Text(face.button)
                }
            }
            .buttonStyle(MenuBarBigButtonStyle()).keyboardShortcut(.defaultAction).disabled(blocked).padding(.top, 26)
            .accessibilityIdentifier("menubar-main-action")
            under
        }
    }

    @ViewBuilder private var under: some View {
        switch face.act {
        case .start:
            if blocked, let reason = model.focusBlockedReason {
                VStack(spacing: 6) {
                    Text(tu(reason)).homeText(13, HomeTheme.soft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    if let fix = model.focusBlockedFix {
                        Button(fix.label) { model.perform(fix) }.buttonStyle(MenuBarHushButtonStyle()).accessibilityIdentifier("menubar-focus-fix")
                    }
                }
                .frame(maxWidth: .infinity).padding(.top, 16)
            }
            hush(model.sessionLine, help: "Choisir la séance").padding(.top, blocked ? 6 : 12)
        case .recap: hush("Se concentrer encore", help: "Choisir la séance").padding(.top, 12)
        case .modules:
            Text("Séances libres ou Pomodoro, avec blocage.").homeText(13, HomeTheme.soft).frame(maxWidth: .infinity).padding(.top, 16)
        case .startRoutine, .finishRoutine: EmptyView()
        }
    }

    private func hush(_ text: String, help: String) -> some View {
        Button(text) { model.show(.session) }.buttonStyle(MenuBarHushButtonStyle()).help(help).accessibilityHint(help)
            .accessibilityIdentifier("menubar-session-line").frame(maxWidth: .infinity)
    }
}

/// The timer, the task, how far it is, and its stop.
private struct MenuBarRunning: View {
    let run: MenuBarPanelModel.FocusRun
    @ObservedObject var model: MenuBarPanelModel
    @Environment(\.goalongReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Text(clockText(run.remaining ?? run.elapsed)).homeText(76, .semibold, tracking: -1.8, HomeTheme.ink).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6).goalongNumericTransition().padding(.top, 14)
                .accessibilityLabel("\(run.remaining == nil ? "Temps écoulé" : "Temps restant") : \(clockText(run.remaining ?? run.elapsed))")
            VStack(spacing: 4) {
                if let intent = FocusDayUI.clean(run.intent) {
                    Text(intent).homeText(17, .semibold, tracking: -0.2, HomeTheme.ink).lineLimit(2).multilineTextAlignment(.center)
                }
                if let step = FocusDayUI.clean(run.nextAction) {
                    Text(step).homeText(13, HomeTheme.soft).lineLimit(2).multilineTextAlignment(.center)
                }
            }
            .fixedSize(horizontal: false, vertical: true).padding(.top, 8).accessibilityIdentifier("menubar-running-action")
            if let blocks = model.sessionBlocks {
                Text(blocks).homeText(13, HomeTheme.soft).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4).accessibilityIdentifier("menubar-session-blocks")
            }
            if let progress = run.progress {
                GeometryReader { area in
                    ZStack(alignment: .leading) {
                        Capsule().fill(HomeTheme.ink.opacity(0.08))
                        Capsule().fill(HomeTheme.lime).frame(width: max(6, area.size.width * min(1, max(0, progress))))
                    }
                }
                .frame(height: 6).padding(.top, 26).accessibilityHidden(true)
                .animation(reduceMotion ? nil : .linear(duration: 1), value: progress)
            }
            buttons(model.sessionControls ?? FocusSessionControls())
            if let answer = model.sessionAnswer {
                Text(answer.text).homeText(13, HomeTheme.soft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14).accessibilityIdentifier("menubar-session-answer")
            }
            if let line = run.lockedLine {
                HStack(spacing: 7) {
                    HomeIcon(path: MenuBarIcons.lock, size: 14, stroke: 1.8)
                    Text(line)
                }
                .homeText(13, HomeTheme.soft).padding(.top, 20).accessibilityElement(children: .combine).accessibilityIdentifier("menubar-focus-locked")
            }
            if let line = model.cycleLine(of: run) {
                Text(line).homeText(13, HomeTheme.soft).monospacedDigit().padding(.top, run.lockedLine == nil ? 16 : 8)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Two at most side by side, « + 15 min » and « Arrêter » under them. Locked: the pause of the engine and more time, never a stop.
    @ViewBuilder private func buttons(_ controls: FocusSessionControls) -> some View {
        let locked = run.lockedLine != nil
        if controls.resting != nil || controls.pause != nil || !locked || controls.canExtend {
            HStack(spacing: 8) {
                if controls.resting != nil {
                    if !locked { stop }
                    Button("Continuer", action: model.resumeSession).buttonStyle(MenuBarBigButtonStyle()).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("menubar-resume")
                } else {
                    if controls.pause != nil {
                        Button(controls.pauseTitle, action: model.pauseSession).buttonStyle(MenuBarBigButtonStyle(soft: true)).help(controls.pauseHelp)
                            .accessibilityHint(controls.pauseHelp).accessibilityIdentifier("menubar-pause")
                    }
                    if !locked { stop } else if controls.canExtend { more.buttonStyle(MenuBarBigButtonStyle(soft: true)) }
                }
            }
            .padding(.top, 26)
        }
        if !locked {
            HStack(spacing: 4) {
                if controls.resting == nil, controls.canExtend { more }
                // « Fait » ticks the action; this one only stops, and asks how it went.
                Button("Arrêter", action: model.stopFocus).help("Arrête la séance sans cocher son action")
                    .accessibilityHint("Arrête la séance sans cocher son action").accessibilityIdentifier("menubar-stop")
            }
            .buttonStyle(MenuBarHushButtonStyle()).padding(.top, 12)
        }
        if let text = controls.restingText {
            Text(controls.stopsTimer ? text : "La séance continue pendant la pause.").homeText(13, HomeTheme.soft).padding(.top, 14)
        }
    }
    private var stop: some View {
        Button("Fait", action: model.finishFocus).buttonStyle(MenuBarBigButtonStyle(soft: true)).help("Termine la séance et coche son action")
            .accessibilityHint("Termine la séance et coche son action").accessibilityIdentifier("menubar-done")
    }
    private var more: some View {
        Button("+ 15 min", action: model.extendFocus).help("La séance finit 15 minutes plus tard").accessibilityLabel("Prolonger de 15 minutes")
            .accessibilityIdentifier("menubar-extend")
    }
}

private struct MenuBarCalmRow: View {
    let calm: MenuBarCalm
    let now: Date
    let perform: (MenuBarCalm.Act) -> Void
    let pause: (RecordingPauseLength) -> Void

    var body: some View {
        MenuBarBlock(gap: 22) {
            if calm.kind == .access { access } else {
                VStack(alignment: .leading, spacing: 10) {
                    line
                    if !calm.lengths.isEmpty { lengths }
                }
            }
        }
    }

    /// « Ce soir », « Demain matin »: the pause already on takes this end.
    private var lengths: some View {
        HStack(spacing: 2) {
            ForEach(calm.lengths) { length in
                Button(length.short(now: now)) { pause(length) }.buttonStyle(MenuBarHushButtonStyle())
                    .accessibilityLabel(length.title(now: now)).accessibilityIdentifier("menubar-pause-\(length.rawValue)")
            }
        }
        .fixedSize().padding(.leading, 42)
    }

    /// What stops the recording takes a step more: a sign, the cause, then its repair.
    private var access: some View {
        VStack(alignment: .leading, spacing: 0) {
            HomeIcon(path: HomeIcons.eyeOff, size: 19).foregroundStyle(HomeTheme.onInk).frame(width: 36, height: 36)
                .background(Circle().fill(HomeTheme.ink))
            VStack(alignment: .leading, spacing: 4) {
                Text(calm.title).homeText(15, .semibold, HomeTheme.ink)
                Text(calm.detail).homeText(13, HomeTheme.soft)
            }
            .fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine).padding(.top, 10)
            button.padding(.top, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var line: some View {
        HStack(spacing: 14) {
            HomeIcon(path: calm.kind == .paused ? MenuBarIcons.hold : HomeIcons.arrow, size: 18).foregroundStyle(HomeTheme.ink)
                .rotationEffect(.degrees(calm.kind == .update ? 90 : 0)).frame(width: 36, height: 36)
                .background(Circle().fill(HomeTheme.ink.opacity(0.08)))
            VStack(alignment: .leading, spacing: 3) {
                Text(calm.title).homeText(14, .semibold, HomeTheme.ink).lineLimit(1).minimumScaleFactor(0.85)
                Text(calm.detail).homeText(13, HomeTheme.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            button
        }
    }

    @ViewBuilder private var button: some View {
        if let title = calm.button, let act = calm.act {
            Button(title) { perform(act) }.buttonStyle(MenuBarSoftButtonStyle()).accessibilityIdentifier("menubar-attention-fix")
        }
    }
}

/// The sound: play, its name, its wave. The rest of the line opens the room « Sons ».
private struct MenuBarSong: View {
    @ObservedObject var model: MenuBarPanelModel

    var body: some View {
        let source = model.ambianceCurrent
        MenuBarBlock {
            HStack(spacing: 16) {
                Button { source == nil ? model.show(.sounds) : model.togglePlay() } label: {
                    SoundGlyph(pause: model.ambiancePlaying).frame(width: 18, height: 18).foregroundStyle(HomeTheme.ink)
                }
                .buttonStyle(SoundRoundButtonStyle(size: 52, ground: HomeTheme.ink.opacity(0.08), hover: HomeTheme.ink.opacity(0.14)))
                .help(MenuBarSoundWords.play(model)).accessibilityLabel(MenuBarSoundWords.play(model)).accessibilityIdentifier("menubar-sound-play")
                Button { model.show(.sounds) } label: {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source.map { SoundsCatalog.name(of: $0) } ?? GoalongPageName.sounds).homeText(16, .semibold, tracking: -0.2, HomeTheme.ink)
                            Text(MenuBarSoundWords.kind(model)).homeText(13, HomeTheme.soft)
                        }
                        .lineLimit(1).layoutPriority(1)
                        Spacer(minLength: 0)
                        if let source { wave(source) }
                        MenuBarChevron()
                    }
                    .frame(height: 52)
                }
                .buttonStyle(MenuBarLineButtonStyle()).help("Choisir un son").accessibilityElement(children: .combine).accessibilityHint("Choisir un son")
                .accessibilityIdentifier("menubar-ambiance-expand")
            }
            MenuBarSoundError(model: model).padding(.top, model.ambianceError == nil ? 0 : 10)
        }
    }

    @ViewBuilder private func wave(_ source: AmbianceSource) -> some View {
        if model.ambiancePlaying {
            SoundWaveLine(id: source.id, playing: true, tone: SoundsCatalog.tone(source.kind)).frame(height: 40).frame(maxWidth: 136)
        } else {
            SoundWaveStill(id: source.id, kind: source.kind).foregroundStyle(HomeTheme.faint).frame(height: 32).frame(maxWidth: 136)
        }
    }
}

@MainActor enum MenuBarSoundWords {
    static func play(_ model: MenuBarPanelModel) -> String {
        guard let source = model.ambianceCurrent else { return "Choisir un son" }
        return model.ambiancePlaying ? "Arrêter le son" : "Lancer \(SoundsCatalog.name(of: source))"
    }
    static func kind(_ model: MenuBarPanelModel) -> String {
        if model.ambianceLoading { return "Chargement du son…" }
        return model.ambianceCurrent.map { SoundsCatalog.kindName($0.kind) } ?? "Choisir un son"
    }
}

struct MenuBarSoundError: View {
    @ObservedObject var model: MenuBarPanelModel
    var body: some View {
        if let error = model.ambianceError {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(tu(error.replacingOccurrences(of: " Réessayez.", with: ""))).homeText(13, HomeTheme.error).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let current = model.ambianceCurrent { Button("Réessayer") { model.play(current) }.buttonStyle(MenuBarSoftButtonStyle(height: 30)) }
            }
        }
    }
}

/// Lumière, the next routine, Entraînement and Aujourd’hui: a round button and its name.
private struct MenuBarDials: View {
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject private var routines = RoutinesCenter.current

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if model.hasLight { dial("Lumière", MenuBarIcons.light, lit: model.redScreen.on, id: "menubar-light") { model.show(.light) } }
            if let next = routines.rules.next {
                dial(next.routine.name, MenuBarRoutine.icon(next.routine), lit: next.isLive, value: next.isLive ? "En cours" : "", id: "menubar-routine") { model.show(.routine) }
            }
            if RoutinesCenter.hasTraining { dial("Entraînement", HomeIcons.training, lit: false, value: "", id: "menubar-training") { model.openTraining() } }
            dial("Aujourd’hui", MenuBarIcons.today, lit: false, id: "menubar-today") { model.show(.today) }
        }
        .padding(.top, 28)
    }

    private func dial(_ title: String, _ path: Path, lit: Bool, value: String? = nil, id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { HomeIcon(path: path, size: 23) }
            .buttonStyle(Dial(title: title, lit: lit)).accessibilityLabel(title).accessibilityValue(value ?? (lit ? "Écran rouge allumé" : ""))
            .accessibilityIdentifier(id).frame(maxWidth: .infinity)
    }

    private struct Dial: ButtonStyle {
        let title: String
        let lit: Bool
        func makeBody(configuration: Configuration) -> some View {
            MenuBarFeel(configuration: configuration) { hovered, _ in
                VStack(spacing: 9) {
                    configuration.label.foregroundStyle(lit ? HomeTheme.onInk : HomeTheme.ink).frame(width: 58, height: 58)
                        .background(Circle().fill(lit ? HomeTheme.ink : HomeTheme.ink.opacity(hovered || configuration.isPressed ? 0.13 : 0.07)))
                    Text(title).homeText(12, .medium, HomeTheme.ink).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
        }
    }
}
#endif
