#if os(macOS)
import BraiseCore
import LocalHistoryCore
import SwiftUI

/// « Écran » of the new interface (T-portage C2a): red light, brightness limit, keyboard limit, and their rules.
/// Opening it turns nothing on. The engine starts only to read rules already saved.
@MainActor struct ScreenPage: View {
    @ObservedObject private var runtime = BraiseRuntime.shared
    @ObservedObject private var blocks = BlockingRuntime.shared
    @ObservedObject private var modules = GoalongModuleStore.shared

    var body: some View {
        ScreenPageContent(braise: runtime.controller, blocking: modules.isEnabled(.blocking) ? blocks.controller : nil,
                          failure: runtime.error, storedIntensity: runtime.neverSetIntensity ? nil : runtime.redScreen.intensity,
                          keyboardAvailable: KeyboardBacklightLimiter.running?.isAvailable,
                          prepare: { runtime.prepareScreen() }, retry: { runtime.retry() })
            .onAppearWhenShown { runtime.showSavedRules() }
    }
}

extension BraiseRuntime {
    static let firstIntensity = 0.8
    /// The first action of « Écran »: the engine starts, everything off. The first level is 80 %, not full red.
    func prepareScreen() -> BraiseController? {
        let first = controller == nil && neverSetIntensity
        let value = ensureController()
        if first, let value, value.preferences.mode != .on, value.preferences.intensity == 1 { value.update { $0.intensity = Self.firstIntensity } }
        return value
    }
}

/// Values in, so renders and tests can show every state.
@MainActor struct ScreenPageContent: View {
    enum Sheet: Identifiable {
        case newRule, rule(BlockRule), copy(BlockRule), keyboard
        var id: String {
            switch self {
            case .newRule: return "new"
            case .rule(let rule): return "rule-\(rule.id)"
            case .copy(let rule): return "copy-\(rule.id)"
            case .keyboard: return "keyboard"
            }
        }
    }
    typealias Keyboard = KeyboardBacklightLimit
    /// The brightness chosen while the limit is off.
    static let brightnessLevelKey = "goalong.screen.brightnessLevel"
    static let redHintKey = "goalong.screen.redHintShown"
    /// One start for all: a new one at each redraw started the clock of the page again.
    private static let ticks = Date() // wall: display tick
    static let redHint = "Trop rouge ? Appuie sur ⌃⌥⌘R sur le Mac."

    /// Nil = never used: the page keeps its shape, everything off.
    let braise: BraiseController?
    var blocking: BlockingController?
    var failure: String?
    var storedIntensity: Double?
    var now: Date?
    var prepare: () -> BraiseController? = { nil }
    var retry: () -> Void = {}
    /// Nil = not known (gallery, tests): no warning.
    var keyboardAvailable: Bool?
    @AppStorage(Keyboard.enabledKey) private var keyboardOn = false
    @AppStorage(Keyboard.maximumKey) private var keyboardMaximum = Keyboard.defaultMaximum
    @AppStorage(Keyboard.scheduledKey) private var keyboardScheduled = false
    @AppStorage(Keyboard.startMinuteKey) private var keyboardStart = Keyboard.defaultStartMinute
    @AppStorage(Keyboard.endMinuteKey) private var keyboardEnd = Keyboard.defaultEndMinute
    @AppStorage(ScreenPageContent.brightnessLevelKey) private var brightnessLevel = 0.8
    @AppStorage(ScreenPageContent.redHintKey) private var redHintShown = false
    @State private var sheet: Sheet?
    @State private var stop: BlocageRuleStops.Request?
    @State private var refusal: String?
    @State private var deletingKeyboard = false

    init(braise: BraiseController?, blocking: BlockingController? = nil, failure: String? = nil, storedIntensity: Double? = nil,
         now: Date? = nil, keyboardAvailable: Bool? = nil, sheet: Sheet? = nil,
         prepare: @escaping () -> BraiseController? = { nil }, retry: @escaping () -> Void = {}) {
        (self.braise, self.blocking, self.failure, self.storedIntensity) = (braise, blocking, failure, storedIntensity)
        (self.now, self.keyboardAvailable, self.prepare, self.retry) = (now, keyboardAvailable, prepare, retry)
        _sheet = State(initialValue: sheet)
    }

    private var limit: Keyboard {
        Keyboard(enabled: keyboardOn, maximum: keyboardMaximum, scheduled: keyboardScheduled, startMinute: keyboardStart, endMinute: keyboardEnd)
    }

    var body: some View {
        TimelineView(.periodic(from: Self.ticks, by: 30)) { context in
            let now = self.now ?? GoalongToday.timeline(context.date)
            GeometryReader { area in
                ScrollView {
                    ObservedOptional(object: braise) { braise in
                        ObservedOptional(object: blocking) { blocking in content(width: area.size.width, now: now, braise: braise, blocking: blocking) }
                    }
                }
            }
        }
        .background(HomeTheme.canvas)
        .background { if let braise { BraisePageContent(controller: braise, showsTitle: false, part: .listener) } }
        .modifier(BlocageRuleStops(request: $stop, blocking: blocking, braise: braise) { refusal = $0 })
        .accessibilityIdentifier("screen-page")
        .sheet(item: $sheet) { value in editor(value).goalongControls() }
        .alert("Supprimer cette règle ?", isPresented: $deletingKeyboard) {
            Button("Supprimer", role: .destructive) { writeKeyboard(nil) }
            Button("Annuler", role: .cancel) {}
        } message: { Text(ScreenRuleEdit(action: .keyboard).deleteMessage) }
    }

    // MARK: Layout

    /// The margin of every page: the title does not move from one to the next.
    static func margin(_ page: CGFloat) -> CGFloat { HomeLayout(width: page).margin }
    static func contentWidth(_ page: CGFloat) -> CGFloat { max(0, min(1_024, page - 2 * margin(page))) }
    /// One column in a window under 860 (the menu is then 64 wide).
    static func stacks(_ page: CGFloat) -> Bool { page < 860 - HomeShellLayout.narrow }

    private func content(width page: CGFloat, now: Date, braise: BraiseController?, blocking: BlockingController?) -> some View {
        let width = Self.contentWidth(page), notices = notices(braise)
        return VStack(alignment: .leading, spacing: 20) {
            header(braise, now: now)
            if !notices.isEmpty { VStack(spacing: 10) { ForEach(notices) { BlocageNoticeCard(notice: $0) } } }
            card(width: width, stacked: Self.stacks(page), now: now, braise: braise)
            rulesSection(now: now, braise: braise, blocking: blocking).padding(.top, 8)
        }
        .frame(width: width, alignment: .leading).padding(.top, HomeLayout(width: page).top).padding(.bottom, 56).frame(maxWidth: .infinity)
    }

    private func header(_ braise: BraiseController?, now: Date) -> some View {
        HStack(spacing: 14) {
            Text(GoalongPageName.screen).homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let braise {
                if braise.isPaused, let end = braise.preferences.pauseUntil {
                    let minutes = max(1, Int((end.timeIntervalSince(max(now, braise.now)) / 60).rounded(.up)))
                    Text("En pause, retour dans \(minutes) min").homeText(13, HomeTheme.muted).monospacedDigit()
                    Button("Reprendre") { braise.resume() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("screen-resume")
                } else if braise.active {
                    Button("Pause 15 min") { braise.pause() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("screen-pause")
                }
            }
        }
        .frame(height: 34)
    }

    /// What went wrong stays in view until it is over.
    private func notices(_ braise: BraiseController?) -> [BlocageNotice] {
        var values: [BlocageNotice] = []
        if let failure { values.append(.init(id: "screen-failure", text: failure, action: "Réessayer", perform: retry)) }
        if let refusal { values.append(.init(id: "screen-refusal", text: refusal, onClose: { self.refusal = nil })) }
        if let notice = braise?.recoveryNotice { values.append(.init(id: "screen-recovery", text: tu(notice))) }
        if let error = braise?.errorMessage { values.append(.init(id: "screen-error", text: tu(error))) }
        return values
    }

    private func card(width: CGFloat, stacked: Bool, now: Date, braise: BraiseController?) -> some View {
        let shape = RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous)
        let red = RedRow(braise, stored: storedIntensity), light = BrightnessRow(braise, stored: brightnessLevel)
        let caption = Self.previewCaption(red: red, light: light, paused: braise?.isPaused == true)
        // The line keeps its place when it is empty: the card does not move at a click.
        let preview = VStack(spacing: 14) {
            ScreenPreview(red: red.on ? 0 : red.level, brightness: light.on ? 1 : light.level, keyboard: limit.maximum)
            Text(caption ?? " ").homeText(12, HomeTheme.muted).accessibilityHidden(caption == nil).accessibilityIdentifier("screen-preview-caption")
        }
        let rows = VStack(spacing: 0) {
            redRow(red, braise: braise)
            HomeLine()
            brightnessRow(light, braise: braise)
            HomeLine()
            keyboardRow(now: now)
        }
        .padding(.vertical, 6).padding(.horizontal, 24)
        return Group {
            if stacked {
                VStack(spacing: 0) {
                    preview.padding(28).frame(maxWidth: .infinity).background(HomeTheme.well)
                    HomeLine()
                    rows
                }
            } else {
                HStack(spacing: 0) {
                    preview.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(HomeTheme.well)
                        .overlay(alignment: .trailing) { Rectangle().fill(HomeTheme.hairline).frame(width: 1) }
                        .frame(width: (width / 2.15).rounded())
                    rows.frame(maxWidth: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .clipShape(shape).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("screen-card")
    }

    /// The drawing shows what is not on yet: the real screen already shows the rest.
    static func previewCaption(red: RedRow, light: BrightnessRow, paused: Bool) -> String? {
        let redWaits = !red.on && red.level > 0, lightWaits = !light.on && light.level < 1
        if paused, redWaits { return "Aperçu, en pause" }
        if !red.on, !light.on { return "Aperçu, pas encore allumé" }
        return redWaits ? "Aperçu de la lumière rouge, pas encore allumée" : lightWaits ? "Aperçu de la luminosité, pas encore allumée" : nil
    }

    // MARK: Red

    /// What the red row shows, read from the engine. A pause shows the switch off: the colors are back.
    struct RedRow {
        var on = false
        var level: Double
        /// The range or session that reddens now, the strongest first.
        var window: RedScreenWindow?
        var isRule = true

        @MainActor init(_ braise: BraiseController?, stored: Double?) {
            level = stored ?? BraiseRuntime.firstIntensity
            guard let braise else { return }
            let shown = braise.windows.filter { $0.intensity > 0 && (!braise.isPaused || $0.isProtected) }
            window = RedScreenRules.strongest(shown) ?? shown.max { $0.intensity < $1.intensity }
            on = (braise.preferences.mode == .on && !braise.isPaused) || window != nil
            level = on ? braise.appliedIntensity : braise.preferences.intensity
            isRule = window.map { window in braise.ranges.program.ranges.contains { $0.id == window.rangeID } } ?? true
        }
    }

    private func redRow(_ row: RedRow, braise: BraiseController?) -> some View {
        let percent = ScreenRuleAction.red.percent(row.level)
        let shortcut = braise?.shortcutAvailable == false && braise != nil
        let protected = row.window?.isProtected == true
        let note: String
        if let notice = braise?.sliderNotice { note = tu(notice) }
        else if let window = row.window {
            let held = ScreenWords.held(ScreenRuleAction.red.percent(window.intensity), by: window, isRule: row.isRule)
            note = protected || shortcut ? held : "\(held) ⌃⌥⌘R l’arrête pendant 15 min."
        } else {
            note = shortcut ? "Le raccourci ⌃⌥⌘R est pris par une autre app. Cet interrupteur ramène les couleurs."
                : "⌃⌥⌘R ramène les couleurs pendant 15 min."
        }
        return ScreenControlRow(title: "Lumière rouge", isOn: Binding(get: { row.on }, set: { setRed($0) }), locked: protected,
                                value: Binding(get: { row.level }, set: { setRedLevel($0) }), range: 0...1, step: 0.05,
                                shown: percent, spoken: "Lumière rouge, intensité", note: note, id: "red") {
            if let braise, braise.pendingStop != nil, braise.protectedWindow != nil {
                pending("Cette commande attend l’arrêt de la règle en cours.", stop: "Arrêter la règle…", id: "red") {
                    let action = braise.pendingStop
                    braise.cancelStop()
                    // The listener opens the stop sheet on a new request.
                    if let action { DispatchQueue.main.async { braise.guardWeakening(action) } }
                } cancel: { braise.cancelStop() }
            } else if let braise, let window = row.window, protected, window.lock != .locked {
                Button("Arrêter la règle…") { braise.setManual(false) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("screen-stop-range")
            }
        }
    }

    private func setRed(_ on: Bool) {
        guard let braise = braise ?? (on ? prepare() : nil) else { return }
        braise.setManual(on)
        if on, braise.active, !redHintShown {
            redHintShown = true
            if braise.shortcutAvailable { GoalongToastCenter.shared.show(Self.redHint, symbol: "keyboard") }
        }
    }
    private func setRedLevel(_ value: Double) { (braise ?? prepare())?.slideIntensity(value) }

    // MARK: Brightness

    struct BrightnessRow {
        var on = false
        var level: Double
        var lock: BrightnessLockState?
        var window: RedScreenWindow?
        var isRule = true
        var unavailable: String?

        @MainActor init(_ braise: BraiseController?, stored: Double) {
            level = BrightnessLockRules.clamp(stored)
            guard let braise else { return }
            lock = braise.brightnessLock
            let shown = braise.windows.filter { $0.brightness != nil && (!braise.isPaused || $0.isProtected) }
            window = RedScreenRules.strongest(shown) ?? shown.min { ($0.brightness ?? 1) < ($1.brightness ?? 1) }
            on = lock != nil || window != nil
            level = lock?.level ?? window?.brightness ?? level
            isRule = window.map { window in braise.ranges.program.ranges.contains { $0.id == window.rangeID } } ?? true
            if !braise.canControlBrightness {
                unavailable = braise.brightnessDisplays.isEmpty ? "Goalong ne trouve aucun écran dont il peut régler la luminosité."
                    : "Goalong ne peut régler la luminosité d’aucun de ces écrans. Les écrans externes ne se règlent en général pas depuis le Mac."
            }
        }
    }

    private func brightnessRow(_ row: BrightnessRow, braise: BraiseController?) -> some View {
        let held = braise?.brightnessProtection
        var note: String?
        if let notice = braise?.brightnessNotice { note = tu(notice) }
        else if let held { note = "Protégé jusqu’à \(BlocageWords.end(held.end)) · \(BlocageWords.level(held.lock))." }
        else if let window = row.window {
            note = ScreenWords.held(ScreenRuleAction.brightness.percent(window.brightness ?? row.level), by: window, isRule: row.isRule)
        } else { note = row.on ? nil : row.unavailable }
        let protected = row.window?.isProtected == true
        return ScreenControlRow(title: "Limite de luminosité", isOn: Binding(get: { row.on }, set: { setBrightness($0) }),
                                locked: protected || held != nil || (row.unavailable != nil && !row.on),
                                value: Binding(get: { row.level }, set: { setBrightnessLevel($0) }), range: BrightnessLockRules.levelRange, step: 0.05,
                                // A rule alone holds its own level: it changes in the rule.
                                sliderOff: (row.unavailable != nil && !row.on) || (row.lock == nil && row.window != nil),
                                shown: ScreenRuleAction.brightness.percent(row.level),
                                spoken: "Limite de luminosité, niveau", note: note, id: "brightness") {
            if let braise, braise.pendingBrightness != nil, let held {
                pending("Ce changement attend l’arrêt de la protection.", stop: "Arrêter la protection…", id: "brightness") {
                    let change = braise.pendingBrightness
                    braise.cancelBrightnessStop()
                    guard held.lock != .locked else { return }
                    DispatchQueue.main.async {
                        if case .set(let value)? = change { _ = try? braise.setBrightnessLock(value) } else { _ = try? braise.setBrightnessLock(nil) }
                    }
                } cancel: { braise.cancelBrightnessStop() }
            } else if let braise, let held, held.lock != .locked {
                Button("Arrêter…") { _ = try? braise.setBrightnessLock(nil) }.buttonStyle(HomeLinkButtonStyle())
                    .accessibilityIdentifier("screen-stop-brightness")
            } else if let braise, let window = row.window, protected, window.lock != .locked, window.intensity == 0 {
                Button("Arrêter la règle…") { braise.setManual(false) }.buttonStyle(HomeLinkButtonStyle())
                    .accessibilityIdentifier("screen-stop-brightness-range")
            }
        }
    }

    private func setBrightness(_ on: Bool) {
        guard let braise = braise ?? (on ? prepare() : nil) else { return }
        do {
            if on {
                try braise.setBrightnessLock(BrightnessLockState(level: BrightnessLockRules.clamp(brightnessLevel)))
            } else {
                if let level = braise.brightnessLock?.level { brightnessLevel = level }
                if braise.brightnessLock != nil, try braise.setBrightnessLock(nil) != .applied { return }
                // Free ranges in progress: stopped for this time, like the red ones. A protected one refuses.
                for window in braise.windows where window.brightness != nil && !window.isProtected { _ = braise.stopRange(window.rangeID, password: "") }
            }
            refusal = nil
        } catch { refusal = tu(error.localizedDescription) }
    }
    private func setBrightnessLevel(_ value: Double) {
        if let braise, braise.brightnessLock != nil {
            braise.slideBrightnessLock(value)
            if let level = braise.brightnessLock?.level { brightnessLevel = level }
        } else { brightnessLevel = BrightnessLockRules.clamp(value) }
    }

    // MARK: Keyboard

    private func keyboardRow(now: Date) -> some View {
        let limit = limit, runs = limit.isActive(at: now), missing = keyboardAvailable == false
        var note: String?
        if missing { note = "Aucun clavier rétroéclairé réglable n’a été trouvé sur ce Mac." }
        else if limit.scheduled {
            note = runs ? "Activé par une règle, à \(ScreenRuleAction.keyboard.percent(limit.maximum))." : "Suit sa règle, plus bas."
        }
        return ScreenControlRow(title: "Lumière du clavier, au plus", isOn: Binding(get: { runs }, set: { keyboardOn = $0 }),
                                locked: missing || limit.scheduled,
                                value: Binding(get: { limit.maximum }, set: { keyboardMaximum = Keyboard.clampedMaximum($0) }), range: Keyboard.range,
                                step: Keyboard.step, snaps: true, sliderOff: missing, shown: ScreenRuleAction.keyboard.percent(limit.maximum),
                                spoken: "Lumière du clavier, niveau au plus", note: note, id: "keyboard") { EmptyView() }
    }

    /// The keyboard has one maximum and one range. Nil removes the range.
    private func writeKeyboard(_ next: Keyboard?) {
        guard let next else { keyboardScheduled = false; keyboardOn = false; return }
        keyboardMaximum = next.maximum
        keyboardStart = next.startMinute; keyboardEnd = next.endMinute
        keyboardScheduled = next.scheduled; keyboardOn = next.enabled
    }

    private func pending(_ text: String, stop: String, id: String, perform: @escaping () -> Void, cancel: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).homeText(12, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(stop, action: perform).buttonStyle(HomeSecondaryButtonStyle())
                Button("Annuler", action: cancel).buttonStyle(HomeLinkButtonStyle())
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("screen-pending-\(id)")
    }

    // MARK: Rules

    private func rulesSection(now: Date, braise: BraiseController?, blocking: BlockingController?) -> some View {
        let rules = BlockRules.current(blocking: blocking, braise: braise, now: now).filter { $0.red != nil }
        let lists = blocking?.lists ?? [], keyboard = limit.scheduled ? limit : nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Règles").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("+ Nouvelle règle") { open(.newRule) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("screen-new-rule")
            }
            .frame(height: 27)
            if rules.isEmpty, keyboard == nil {
                Text("Aucune règle pour l’instant. Tu changes l’écran avec les réglages du dessus.").homeText(13, HomeTheme.muted).accessibilityIdentifier("screen-no-rule")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                        if index > 0 { HomeLine() }
                        row(rule, index: index, lists: lists, braise: braise, blocking: blocking, now: now)
                    }
                    if let keyboard {
                        if !rules.isEmpty { HomeLine() }
                        Button { open(.keyboard) } label: {
                            ScreenRuleLine(phrase: ScreenWords.keyboardPhrase(keyboard), state: ScreenWords.keyboardState(keyboard, now: now))
                        }
                        .buttonStyle(HomeRowButtonStyle(radius: 0)).accessibilityHint("Ouvre la règle")
                        .accessibilityIdentifier("screen-rule-keyboard")
                        .contextMenu {
                            Button("Modifier…") { open(.keyboard) }
                            Button(keyboard.enabled ? "Arrêter" : "Allumer") { keyboardOn = !keyboard.enabled }
                            Divider()
                            Button("Supprimer…", role: .destructive) { deletingKeyboard = true }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous)).homeCard(shadow: true)
            }
        }
    }

    private func row(_ rule: BlockRule, index: Int, lists: [BlockList], braise: BraiseController?, blocking: BlockingController?,
                     now: Date) -> some View {
        let state = BlockRuleSwitch.of(rule, canVerifyPassword: blocking != nil)
        // The stop as it was chosen: without any password, `rule.lock` says « Verrouillé ».
        let chosen = rule.key.lock, level = chosen == .free ? "" : " Arrêt : \(BlocageWords.level(chosen))."
        let phrase = ScreenWords.phrase(rule, lists: lists), words = ScreenWords.state(rule, paused: braise?.isPaused == true, now: now)
        return Button { open(.rule(rule)) } label: {
            ScreenRuleLine(phrase: phrase, state: words)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 0))
        .accessibilityLabel("\(phrase). \(words).\(level)").accessibilityHint("Ouvre la règle").accessibilityIdentifier("screen-rule-\(index)")
        .contextMenu {
            Button("Modifier…") { open(.rule(rule)) }
            Button("Dupliquer…") { open(.copy(rule)) }
            if state != .hidden { Button(state == .off ? "Allumer" : "Arrêter…") { stop = state == .off ? .turnOn(rule) : .turnOff(rule) } }
            Divider()
            Button("Supprimer…", role: .destructive) { stop = .delete(rule) }
        }
    }

    /// A rule needs the engine to be checked and saved: it starts here, with nothing on.
    private func open(_ value: Sheet) {
        if braise == nil, prepare() == nil { return }
        sheet = value
    }

    @ViewBuilder private func editor(_ value: Sheet) -> some View {
        let edit = ScreenRuleEdit(action: .red, maximum: limit.maximum, keyboardTaken: limit.scheduled)
        switch value {
        case .newRule: sheet(.preset(ScreenRuleEdit.newRule), edit)
        case .copy(let rule): sheet(.preset(BlockRulePreset(copying: rule)), screen(rule, edit))
        case .rule(let rule): sheet(.rule(rule), screen(rule, edit))
        case .keyboard: sheet(.preset(ScreenRuleEdit.keyboardRule(limit)), ScreenRuleEdit(action: .keyboard, maximum: limit.maximum, keyboard: limit))
        }
    }
    /// A rule that also blocks something opens with its whole sheet, as in Blocage.
    private func screen(_ rule: BlockRule, _ edit: ScreenRuleEdit) -> ScreenRuleEdit? {
        guard rule.isRedOnly, rule.jev == nil else { return nil }
        var edit = edit; edit.action = ScreenRuleEdit.action(of: rule)
        return edit
    }
    private func sheet(_ subject: BlockRuleEditor.Subject, _ edit: ScreenRuleEdit?) -> some View {
        BlockRuleEditor(subject: subject, blocking: blocking, braise: braise, focus: nil, now: now, screen: edit,
                        onKeyboard: { writeKeyboard($0) }, onClose: { sheet = nil })
    }
}

/// One line of the card: the name and its switch, the slider and its value, then a note.
struct ScreenControlRow<Extra: View>: View {
    let title: String
    @Binding var isOn: Bool
    var locked = false
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var snaps = false
    var sliderOff = false
    let shown: String
    let spoken: String
    var note: String?
    let id: String
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(title).homeText(13, .medium, HomeTheme.ink).accessibilityHidden(true)
                Spacer(minLength: 0)
                Toggle(title, isOn: $isOn).toggleStyle(.goalongSwitchOnly).disabled(locked).accessibilityIdentifier("screen-\(id)")
            }
            .frame(height: 20).contentShape(Rectangle()).onTapGesture { if !locked { isOn.toggle() } }
            HStack(spacing: 14) {
                HomeSlider(value: $value, range: range, step: step, snaps: snaps, label: spoken, spoken: shown, id: "screen-\(id)-level")
                    .disabled(sliderOff)
                Text(shown).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).frame(width: 48, alignment: .trailing).accessibilityHidden(true)
            }
            .padding(.top, 10)
            if let note {
                Text(note).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    .accessibilityIdentifier("screen-\(id)-note")
            }
            extra().padding(.top, 6)
        }
        .padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// « Luminosité du filtre »: the filter's own comfort, not the brightness of the screen. It lives in Réglages.
struct ScreenFilterRow: View {
    @ObservedObject var controller: BraiseController

    var body: some View {
        let shown = GoalongUIFormat.percent(controller.preferences.brightness * 100)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Luminosité du filtre").homeText(13, .medium, HomeTheme.ink)
                Spacer(minLength: 0)
                Text(shown).homeText(12, HomeTheme.muted).monospacedDigit()
            }.accessibilityHidden(true)
            HomeSlider(value: Binding(get: { controller.preferences.brightness }, set: { value in controller.update { $0.brightness = value } }),
                       range: 0.2...1, step: 0.05, snaps: false, label: "Luminosité du filtre", spoken: shown, id: "screen-filter-brightness")
            Text("Assombrit l’image quand l’écran est rouge. La luminosité du Mac ne change pas.").homeText(12, HomeTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A rule in one line: the sentence, then its state.
private struct ScreenRuleLine: View {
    let phrase: String
    let state: String

    var body: some View {
        HStack(spacing: 18) {
            Text(phrase).homeText(13, HomeTheme.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(state).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize()
        }
        .padding(.vertical, 14).padding(.horizontal, 24)
    }
}
#endif
