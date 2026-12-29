#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What the screens of a blocked app or site say in the new interface (T-portage C7). Words only: who covers, when, and
/// what stops a rule are decided elsewhere (BlockingEnforcement, BlockingController).
enum BlockingCoverWords {
    static func name(_ item: BlockingItem) -> String { BlocageItemPill.name(item) }
    static func wait(_ name: String) -> String { "\(name) peut attendre" }

    /// « Bloqué jusqu’à 18:00 : encore 46 min. » A locked one says that nothing stops it, only when the screen itself
    /// offers no way (`exits`).
    static func when(end: Date, lock: BlockLock, app: Bool, exits: Bool, now: Date) -> String {
        if BlockingFormat.isOpenEnded(end) { return "Pendant ton travail." }
        let word = (lock == .locked ? "Verrouillé" : "Bloqué") + (app ? "e" : ""), until = "\(word) \(BlockingFormat.until(end, now: now))"
        return lock == .locked && !exits ? "\(until). Impossible de l’arrêter avant." : "\(until) : encore \(left(end, now: now))."
    }
    static func left(_ end: Date, now: Date) -> String { BlockingFormat.remaining(max(0, end.timeIntervalSince(now))) }

    /// The daily time of a list is used up.
    static func used(minutes: Int, list: String) -> String {
        minutes < 60 ? "\(list) : \(minutes == 1 ? "ta minute est finie" : "tes \(minutes) minutes sont finies")" : "\(list) : ton temps du jour est fini"
    }
    static func reopens(_ end: Date, now: Date) -> String {
        let moment = BlockingFormat.deadline(end, now: now)
        // Midnight belongs to the day before: the list opens again with the next day.
        return moment == "minuit" ? "Ça rouvre demain." : "Ça rouvre \(moment.contains(" à ") ? moment : "à \(moment)")."
    }

    static func hidden(browser: String, end: Date, now: Date) -> String {
        BlockingFormat.isOpenEnded(end) ? "\(browser) est masqué pendant ton travail" : "\(browser) est masqué \(BlockingFormat.until(end, now: now))"
    }
    static let browserReason = "Goalong ne voit pas quels sites y sont ouverts. Il le masque donc tant qu’une règle est active."
    static let browsers = "Safari, Chrome, Edge, Brave, Arc et Aside sont pris en charge."

    static func frozen(_ freeze: BlockFreeze, now: Date) -> String {
        let until = BlockingFormat.until(freeze.end, now: now)
        return freeze.allowedApps.isEmpty ? "Tout le Mac est bloqué \(until)" : "Que du travail \(until)"
    }
    static let keptApp = "App recouverte, pas fermée. Ton travail est toujours là."
    static let keptPage = "Page recouverte, pas fermée. Ton travail est toujours là."
    static let restart = "Éteindre le Mac reste possible. Au redémarrage, le blocage reprend."
}

/// Otto over the title, as in the mock-up: his face says why the screen is there. A drawing only.
struct BlockingCoverMark: View {
    let mood: OttoMask.Mood
    /// The block the screen speaks of, for the gesture of its first screen.
    var block: String?
    var body: some View {
        // 14 between him and the title; the ring of a slowed site keeps 24.
        OttoCoverMark(mood: mood, block: block).padding(.bottom, -10)
    }
    static func block(_ name: String, end: Date) -> String { "\(name)|\(end.timeIntervalSinceReferenceDate)" }
    /// How much of a block is behind, 0…1.
    static func done(start: Date, end: Date, now: Date) -> Double {
        let whole = end.timeIntervalSince(start)
        return whole > 0 ? min(1, max(0, now.timeIntervalSince(start) / whole)) : 0
    }
}

/// The column of every such screen: a sign, the title with its logo, when, the reason, then what can be done.
struct BlockingCoverColumn<Sign: View, Actions: View>: View {
    var item: BlockingItem?
    let title: String
    let line: String
    var reason: String?
    var note: String?
    @ViewBuilder let sign: Sign
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            sign.frame(minHeight: 83)
            HStack(spacing: 12) {
                if let item { BlockingIconStack(items: [item], size: 32) }
                Text(title).homeText(34, .semibold, tracking: -0.2, HomeTheme.ink).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            }
            .padding(.top, 24)
            Text(line).homeText(16, HomeTheme.soft).monospacedDigit().multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 12).accessibilityIdentifier("blocking-cover-when")
            if let reason {
                Text(reason).homeText(15, HomeTheme.ink).multilineTextAlignment(.center).lineSpacing(3)
                    .frame(maxWidth: 420).fixedSize(horizontal: false, vertical: true).padding(.top, 28)
                    .accessibilityIdentifier("blocking-veil-reason")
            }
            VStack(spacing: 14) { actions }.padding(.top, 30)
            if let note {
                Text(note).homeText(12, HomeTheme.muted).multilineTextAlignment(.center).frame(maxWidth: 460)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 26)
            }
        }
        .padding(32).frame(maxWidth: 760)
    }
}

/// 41 pt ink for the main action, 34 pt with a border for the others (41 beside a main one).
struct BlockingCoverButtonStyle: ButtonStyle {
    var main = false
    var tall = false
    func makeBody(configuration: Configuration) -> some View { Face(main: main, tall: main || tall, configuration: configuration) }
    private struct Face: View {
        let main: Bool
        let tall: Bool
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous), over = isEnabled && (hovered || configuration.isPressed)
            configuration.label.homeText(tall ? 14 : 13, .medium, !isEnabled ? HomeTheme.faint : main ? HomeTheme.onInk : HomeTheme.ink).lineLimit(1)
                .padding(.horizontal, tall ? 20 : 14).frame(height: tall ? 41 : 34)
                .background(shape.fill(main && isEnabled ? (over ? HomeTheme.inkHover : HomeTheme.ink) : over ? HomeTheme.hover : HomeTheme.card))
                .overlay(shape.strokeBorder(main && isEnabled ? .clear : HomeTheme.border, lineWidth: 1))
                .contentShape(shape).onHover { hovered = $0 }
        }
    }
}

/// Grey words that act: « Quitter Discord », « Saisir le code… ».
struct BlockingCoverLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false
        var body: some View {
            configuration.label.homeText(13, .medium, hovered || configuration.isPressed ? HomeTheme.ink : HomeTheme.soft).lineLimit(1)
                .padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle()).onHover { hovered = $0 }
        }
    }
}

// MARK: - A blocked site

extension BlockedSiteVeil {
    /// Something on this screen opens the page before the end: a pause, a grace, the password.
    private var exits: Bool {
        presentation.graceMinutes != nil || presentation.extraBreak || presentation.screen.codeRelease
            || (presentation.breakMinutes != nil && presentation.breaksLeft > 0)
    }

    @ViewBuilder var newFace: some View {
        if let now { face(at: now) } else {
            TimelineView(.periodic(from: GoalongToday.now, by: 15)) { context in face(at: GoalongToday.timeline(context.date)) }
        }
    }

    private func face(at now: Date) -> some View {
        let words = BlockingCoverWords.self, end = presentation.end
        let title: String, note: String?
        var line: String
        var used = false
        switch presentation.reason {
        case .site(let host):
            title = words.wait(words.name(.site(host)))
            line = words.when(end: end, lock: presentation.lock, app: false, exits: exits, now: now)
            note = presentation.keepsTab ? words.keptPage : nil
        case .quotaUsed(_, let minutes):
            title = words.used(minutes: minutes, list: presentation.listName)
            line = BlockingFormat.isOpenEnded(end) ? "Pendant ton travail." : words.reopens(end, now: now)
            note = presentation.keepsTab ? words.keptPage : nil
            used = true
        case .unsupportedBrowser(let name):
            title = words.hidden(browser: name, end: end, now: now); line = words.browserReason; note = words.browsers
        }
        let answer = BlockScreenAnswer.shown(self.answer, over: presentation.screen), screen = answer.screen, routine = screen.routine, until = screen.until
        // An unknown browser keeps its reason: what to do first is said under it.
        var first: String?
        if let words = routine?.line ?? until.map(BlockingUntilWords.line) {
            if case .unsupportedBrowser = presentation.reason { first = routine == nil ? words : nil } else { line = words }
        }
        return BlockingCoverColumn(item: newIcon, title: title, line: line, reason: presentation.feedback?.reasonLine, note: note) {
            BlockingCoverMark(mood: used ? .tired : .stop, block: self.now == nil ? BlockingCoverMark.block(presentation.listName, end: end) : nil)
        } actions: {
            if case .site = presentation.reason { small(detail) }
            if let routine { BlockingRoutineButton(offer: routine, now: now, onRoutine: onRoutine) }
            Group {
                if let first { Text(first).homeText(15, .medium, HomeTheme.ink).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
                if let until {
                    BlockingUntilSteps(offer: until, now: now, onAct: act, onRoutine: onRoutine)
                    BlockingUntilRoutineButton(offer: until, now: now, onRoutine: onRoutine)
                    BlockingUntilDoneButton(offer: until, now: now, main: true, onAct: act)
                }
                BlockingPassRow(pass: BlockingUntilWords.pass(screen), said: answer.said, asks: $asksPass, onAct: act)
            }
            if let counts = Self.countsLine(presentation.feedback) { small(counts).accessibilityIdentifier("blocking-veil-attempts") }
            grace
            pauses
            BlockingOpenActionsRow(actions: presentation.screen.openActions, onOpen: onOpen)
            if let onNote { Button(BlockingCoverNote.open, action: onNote).buttonStyle(BlockingCoverLinkStyle()).accessibilityIdentifier("blocking-veil-note") }
            if presentation.screen.codeRelease {
                Button(BlockingCodeReleaseView.openLabel, action: onCode).buttonStyle(BlockingCoverLinkStyle())
                    .accessibilityIdentifier("blocking-veil-code")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(HomeTheme.canvas)
        .accessibilityElement(children: .contain).accessibilityIdentifier("blocking-site-veil")
    }

    private func act(_ value: BlockScreenAct) {
        asksPass = false
        BlockScreenAnswer.ask(value, over: presentation.screen, onAct) { answer = $0 }
    }

    private var newIcon: BlockingItem {
        switch presentation.reason {
        case .site(let host), .quotaUsed(let host, _): return .site(host)
        case .unsupportedBrowser: return .symbol("globe")
        }
    }

    private func small(_ text: String) -> some View {
        Text(text).homeText(12, HomeTheme.muted).monospacedDigit().multilineTextAlignment(.center).frame(maxWidth: 460)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var grace: some View {
        if let minutes = presentation.graceMinutes {
            VStack(spacing: 6) {
                Button("Finir ça (+\(minutes) min)", action: onGrace).buttonStyle(BlockingCoverButtonStyle())
                    .accessibilityIdentifier("blocking-veil-grace")
                small("Une seule fois par jour.")
            }
        } else if presentation.graceSitesOnly {
            small("Sursis en cours : seuls certains sites restent ouverts.").accessibilityIdentifier("blocking-veil-grace-sites")
        }
    }

    /// Same cases and same order as the screen before it.
    @ViewBuilder private var pauses: some View {
        if let held = presentation.heldBy {
            Text(held).homeText(13, .medium, HomeTheme.ink).multilineTextAlignment(.center).frame(maxWidth: 420)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("blocking-veil-held")
        } else if let minutes = presentation.breakMinutes, presentation.breaksLeft > 0 {
            VStack(spacing: 6) {
                Button("Pause · \(minutes) min", action: onBreak).buttonStyle(BlockingCoverButtonStyle())
                    .accessibilityIdentifier("blocking-veil-break")
                small(Self.breakNote(presentation)).accessibilityIdentifier("blocking-veil-budget")
            }
        } else if presentation.breakMinutes != nil, presentation.extraBreak {
            VStack(spacing: 6) {
                Button("Pause supplémentaire…", action: onBreak).buttonStyle(BlockingCoverButtonStyle())
                    .accessibilityIdentifier("blocking-veil-extra-break")
                small(Self.breakNote(presentation))
            }
        } else if presentation.breakMinutes != nil {
            small(Self.breakNote(presentation)).accessibilityIdentifier("blocking-veil-no-break")
        }
    }
}

// MARK: - A covered app

extension CoveredAppShield {
    var newFace: some View {
        TimelineView(.periodic(from: GoalongToday.now, by: 15)) { context in face(at: GoalongToday.timeline(context.date)) }
    }

    private func face(at now: Date) -> some View {
        let value = presentation, code = value.screen.codeRelease && release != nil
        let answer = BlockScreenAnswer.shown(self.answer, over: value.screen), screen = answer.screen, routine = screen.routine, until = screen.until
        // A routine to finish leads; « C’est fait » does not: Return stays on « Masquer ».
        let leads = routine != nil || (until?.routineID != nil && until?.isMarked == false), isDefault = !(showsCode || note == .typing || asksPass)
        return BlockingCoverColumn(item: .app(BlockAppRule(bundleIdentifier: value.bundleIdentifier, name: value.appName)),
                                   title: BlockingCoverWords.wait(value.appName),
                                   line: routine?.line ?? until.map(BlockingUntilWords.line) ?? BlockingCoverWords.when(end: value.end, lock: value.lock, app: true, exits: code, now: now),
                                   note: BlockingCoverWords.keptApp) {
            BlockingCoverMark(mood: .stop, block: BlockingCoverMark.block(value.listName, end: value.end))
        } actions: {
            Text("Bloquée par la liste « \(value.listName) ».").homeText(12, HomeTheme.muted)
            if let routine { BlockingRoutineButton(offer: routine, now: now, isDefault: isDefault, onRoutine: onRoutine) }
            if let until { BlockingUntilRoutineButton(offer: until, now: now, isDefault: isDefault, onRoutine: onRoutine) }
            // « Masquer » first (after the routine to finish); an app quits on its own button only.
            Button(Self.hideLabel(value)) { onHide() }.buttonStyle(BlockingCoverButtonStyle(main: !leads))
                .keyboardShortcut(isDefault && !leads ? .defaultAction : nil).accessibilityIdentifier("blocking-cover-hide")
            Group {
                if let until {
                    BlockingUntilSteps(offer: until, now: now, onAct: act, onRoutine: onRoutine)
                    BlockingUntilDoneButton(offer: until, now: now, main: false, onAct: act)
                }
                BlockingPassRow(pass: BlockingUntilWords.pass(screen), said: answer.said, asks: $asksPass, onAct: act)
            }
            HStack(spacing: 8) {
                if let name = value.returnName {
                    Button("Revenir à \(name)") { onReturn() }.buttonStyle(BlockingCoverButtonStyle()).accessibilityIdentifier("blocking-cover-return")
                }
                Button(Self.quitLabel(value)) { onQuit() }.buttonStyle(BlockingCoverLinkStyle()).accessibilityIdentifier("blocking-cover-quit")
            }
            if value.returnName == nil { Text(Self.switchLine).homeText(13, HomeTheme.soft) }
            BlockingOpenActionsRow(actions: value.screen.openActions, onOpen: onOpen)
            BlockingCoverNote(notes: .current, step: $note)
            if value.screen.codeRelease, let release {
                if showsCode {
                    BlockingCodeReleaseView(release: release, onCancel: { codeOpen = false })
                } else {
                    Button(BlockingCodeReleaseView.openLabel) { codeOpen = true }.buttonStyle(BlockingCoverLinkStyle())
                        .accessibilityIdentifier("blocking-cover-code")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(HomeTheme.canvas.ignoresSafeArea())
        .accessibilityElement(children: .contain)
    }

    private func act(_ value: BlockScreenAct) {
        asksPass = false
        BlockScreenAnswer.ask(value, over: presentation.screen, onAct) { answer = $0 }
    }
}

// MARK: - The whole Mac

extension FrozenMacShield {
    static let appsPerRow = 5

    var newFace: some View {
        TimelineView(.periodic(from: GoalongToday.now, by: 1)) { context in face(at: self.now ?? GoalongToday.timeline(context.date)) }
    }

    private func face(at now: Date) -> some View {
        let left = "Encore \(BlockingCoverWords.left(freeze.end, now: now))."
        return BlockingCoverColumn(title: BlockingCoverWords.frozen(freeze, now: now),
                                   line: freeze.allowedApps.isEmpty ? left : "Tout le reste est masqué. \(left)", note: BlockingCoverWords.restart) {
            BlockingCoverMark(mood: .focus(done: BlockingCoverMark.done(start: freeze.start, end: freeze.end, now: now)))
        } actions: {
            ForEach(Array(stride(from: 0, to: freeze.allowedApps.count, by: Self.appsPerRow)), id: \.self) { start in
                HStack(spacing: 8) {
                    ForEach(freeze.allowedApps[start..<min(start + Self.appsPerRow, freeze.allowedApps.count)]) { app in
                        Button { onOpen(app) } label: {
                            HStack(spacing: 8) {
                                AppIconView(bundleIdentifier: app.bundleIdentifier, appName: app.name, size: 20)
                                Text(app.name).lineLimit(1)
                            }
                        }
                        .buttonStyle(AppButton()).accessibilityLabel("Ouvrir \(app.name)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(HomeTheme.canvas)
        .accessibilityElement(children: .contain).accessibilityIdentifier("blocking-freeze-shield")
    }

    private struct AppButton: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
        private struct Face: View {
            let configuration: ButtonStyleConfiguration
            @State private var hovered = false
            var body: some View {
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                configuration.label.homeText(13, .medium, HomeTheme.ink).padding(.horizontal, 18).frame(maxWidth: 170).frame(height: 44).fixedSize()
                    .background(shape.fill(hovered || configuration.isPressed ? HomeTheme.hover : HomeTheme.card))
                    .overlay(shape.strokeBorder(HomeTheme.border, lineWidth: 1)).contentShape(shape).onHover { hovered = $0 }
            }
        }
    }
}

// MARK: - A slowed site

extension SlowDownVeil {
    /// The wait and its end are those of `SlowDownCountdown` and `SlowDownActions`: only the drawing changes.
    var newFace: some View {
        BlockingCoverColumn(item: item, title: "Tu veux toujours ouvrir \(BlockingCoverWords.name(item)) ?",
                            line: SlowDownText.attempt(presentation.occurrence) + ".") {
            SlowDownCountdown(presentation: presentation, now: now, ring: true, ready: $ready)
        } actions: {
            SlowDownActions(presentation: presentation, now: now, ready: ready, name: BlockingCoverWords.name(item), cover: true,
                            onRenounce: onRenounce, onContinue: onContinue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(HomeTheme.canvas)
        .accessibilityElement(children: .contain).accessibilityIdentifier("slowdown-site-veil")
    }
}

/// The wait as a ring that fills, the seconds left inside.
struct SlowDownRing: View {
    let progress: Double
    let seconds: Int

    var body: some View {
        ZStack {
            Circle().stroke(HomeTheme.track, lineWidth: 6)
            Circle().trim(from: 0, to: progress).stroke(HomeTheme.ink, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
            if seconds > 0 { Text("\(seconds)").homeText(24, .semibold, HomeTheme.ink).monospacedDigit() }
            else { HomeIcon(path: HomeIcons.check, size: 26, stroke: 2).foregroundStyle(HomeTheme.ink) }
        }
        .frame(width: 78, height: 78).accessibilityElement(children: .ignore)
        .accessibilityLabel(seconds == 0 ? "Attente terminée" : "Attente : encore \(FrenchCount.count(seconds, "seconde", "secondes"))")
    }
}
#endif
