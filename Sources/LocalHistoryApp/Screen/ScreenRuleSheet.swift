#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The rule sheet of « Écran »: the sentence without a list, then what is optional.
extension BlockRuleEditor {
    /// The rule had red and a brightness when it opened, or was gradual: both stay in the form.
    private var holdsBoth: Bool { initial.draft.red && initial.draft.brightness != nil || draft.red && draft.brightness != nil }

    @ViewBuilder func screenForm(_ screen: ScreenRuleEdit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BlockingFlow(spacing: 8) {
                if shownRamp != nil { Text("Adoucir l’écran").homeText(14, .medium, HomeTheme.ink).frame(height: 33) } else { atOncePart(screen) }
                momentMenu
            }
            if trigger == .schedule { hoursRow }
            if trigger == .schedule, screen.action != .keyboard { rampChoice }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.well))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityIdentifier("block-rule-sentence")
        if let ramp = shownRamp {
            if rule == nil, draft.red, draft.brightness != nil {
                BlocageHelp("« Petit à petit » change le rouge et la lumière. Tu peux arrêter l’un des deux juste dessous.")
                    .accessibilityIdentifier("block-rule-gradual-note")
            }
            rampCard(ramp)
        }
        BlocageFoldFrame {
            if shownRamp == nil, screen.action == .red, holdsBoth {
                BlocageFoldRow(title: "Luminosité", value: draft.brightness.map { GoalongUIFormat.percent($0 * 100) } ?? "Non",
                               open: openFold == .screen, toggle: toggle(.screen), id: "screen") { brightnessPart }
                HomeLine()
            }
            if screen.action == .keyboard {
                BlocageFoldRow(title: "Pour l’arrêter", value: BlocageWords.level(.free), id: "stop")
            } else { stopRow }
        }
        if let note = screenNote(screen) { BlocageHelp(note).accessibilityIdentifier("block-rule-screen-note") }
        if let notice = braise?.previewNotice { BlocageHelp(notice).accessibilityIdentifier("block-rule-preview-notice") }
        if rule != nil {
            Toggle("Désactiver la règle", isOn: $draft.paused).toggleStyle(.goalongSwitchInline).accessibilityIdentifier("block-rule-paused")
        }
    }

    /// « Passer l’écran en rouge » « à 80 % »: one action, applied at the rule's start.
    @ViewBuilder private func atOncePart(_ screen: ScreenRuleEdit) -> some View {
        BlocageMenu(title: screen.action.title, label: "Action") {
            ForEach(actions(screen), id: \.self) { action in
                Toggle(action.title, isOn: Binding(get: { screen.action == action }, set: { _ in setScreenAction(action) }))
                    .disabled(action != screen.action && (action == .keyboard ? screen.keyboardTaken : action == .brightness && !brightnessWorks))
            }
        }
        .accessibilityIdentifier("block-rule-action")
        HStack(spacing: 8) {
            Text("à").homeText(14, HomeTheme.muted)
            BlocageMenu(title: screen.action.percent(screenLevel(screen)), label: "Niveau") {
                ForEach(screen.action.levels, id: \.self) { level in Button(screen.action.percent(level)) { setScreenLevel(level) } }
            }
            .accessibilityIdentifier("block-rule-level")
        }
        .frame(height: 33)
    }

    private var brightnessWorks: Bool { braise?.canControlBrightness != false }

    /// A saved rule stays in its engine: the keyboard's rule is another one.
    private func actions(_ screen: ScreenRuleEdit) -> [ScreenRuleAction] {
        if screen.keyboard != nil { return [.keyboard] }
        return rule == nil ? ScreenRuleAction.allCases : [.red, .brightness]
    }

    private func screenNote(_ screen: ScreenRuleEdit) -> String? {
        if screen.action == .keyboard { return "Le clavier a un seul maximum : cette règle change aussi celui de la page." }
        if rule == nil, screen.keyboardTaken { return "Le clavier a déjà sa règle. Ouvre-la pour la changer." }
        return nil
    }

    private func screenLevel(_ screen: ScreenRuleEdit) -> Double {
        switch screen.action {
        case .red: return draft.intensity
        case .brightness: return draft.brightness ?? 0.4
        case .keyboard: return screen.maximum
        }
    }

    private func setScreenAction(_ action: ScreenRuleAction) {
        guard action != screen?.action else { return }
        screen?.action = action
        switch action {
        case .red: draft.red = true; draft.brightness = holdsBoth ? initial.draft.brightness : nil
        case .brightness: draft.red = false; draft.brightness = initial.draft.brightness ?? 0.4
        case .keyboard: break
        }
        braise?.endPreview()
    }

    private func setScreenLevel(_ level: Double) {
        switch screen?.action {
        case .red: draft.intensity = level; braise?.showPreview(red: level, holding: false)
        case .brightness: draft.brightness = level; braise?.showPreview(brightness: level, holding: false)
        case .keyboard: screen?.maximum = level
        case nil: break
        }
    }

    /// The keyboard's rule as it is stored: one range, no days. Equal hours = the whole day.
    func keyboardLimit(_ screen: ScreenRuleEdit) -> KeyboardBacklightLimit {
        let always = trigger == .always
        return KeyboardBacklightLimit(enabled: screen.keyboard?.enabled ?? true, maximum: KeyboardBacklightLimit.clampedMaximum(screen.maximum),
                                      scheduled: true, startMinute: always ? 0 : draft.startMinute,
                                      endMinute: always ? 0 : draft.endMinute % 1_440)
    }
}

extension ScreenRuleEdit {
    /// What « Supprimer » does, before the click.
    var deleteMessage: String {
        action == .keyboard ? "macOS reprend la main sur le rétroéclairage." : "L’écran ne changera plus à ces heures."
    }
}
#endif
