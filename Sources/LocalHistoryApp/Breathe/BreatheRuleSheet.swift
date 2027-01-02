#if os(macOS)
import SwiftUI

/// « Nouvelle règle » and « Modifier la règle » of « Respirer »: one sentence, a reason, and the same buttons as in Blocage.
@MainActor struct BreatheRuleSheet: View {
    @ObservedObject var store: BreatheRuleStore
    let onClose: () -> Void
    private let known: Bool
    @State private var initial: BreatheRule
    @State private var draft: BreatheRule
    @State private var hourReadable = true
    @State private var reasonOpen: Bool
    @State private var refused = false
    @State private var confirmingDelete = false

    /// Nil = a new rule.
    init(rule: BreatheRule?, store: BreatheRuleStore, reasonOpen: Bool = false, onClose: @escaping () -> Void) {
        (self.store, self.onClose, known) = (store, onClose, rule != nil)
        // One value for both: a new rule has its own id.
        let start = rule ?? BreatheRule()
        (_initial, _draft) = (State(initialValue: start), State(initialValue: start))
        _reasonOpen = State(initialValue: reasonOpen)
    }

    private var problem: String? { draft.moment == .schedule && !hourReadable ? "Écris l’heure comme 09:00." : draft.problem }

    var body: some View {
        VStack(spacing: 0) {
            BlocageSheetHeader(title: known ? "Modifier la règle" : "Nouvelle règle", onClose: onClose)
                .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 16) { sentence; reason }.padding(.horizontal, 24).padding(.bottom, 20)
            if refused {
                BlocageHelp(BreatheRuleStore.unsaved, error: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.vertical, 10).background(HomeTheme.errorGround).accessibilityIdentifier("breathe-rule-refusal")
            }
            HomeLine()
            footer
        }
        .frame(width: BlockRuleEditor.sheetWidth).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .alert("Supprimer cette règle ?", isPresented: $confirmingDelete) {
            Button("Supprimer", role: .destructive) { if store.delete(draft.id) { onClose() } else { refused = true } }
            Button("Annuler", role: .cancel) {}
        }
        .goalongDismissOnOutsideClick(isDirty: { draft != initial || !hourReadable }, onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier("breathe-rule-sheet")
    }

    private var sentence: some View {
        VStack(alignment: .leading, spacing: 8) {
            BlockingFlow(spacing: 8) {
                Text("Lancer Respirer").homeText(14, .medium, HomeTheme.ink).frame(height: 33)
                BlocageMenu(title: draft.pattern.title, label: "Rythme") {
                    ForEach(BreathePattern.allCases) { pattern in choice(pattern.title, draft.pattern == pattern) { draft.pattern = pattern } }
                }
                .accessibilityIdentifier("breathe-rule-pattern")
                Text("pendant").homeText(14, HomeTheme.muted).frame(height: 33)
                BlocageMenu(title: "\(draft.minutes) min", label: "Durée") {
                    ForEach(BreathePlan.minuteChoices, id: \.self) { minutes in choice("\(minutes) min", draft.minutes == minutes) { draft.minutes = minutes } }
                }
                .accessibilityIdentifier("breathe-rule-minutes")
                BlocageMenu(title: draft.moment.title, label: "Moment") {
                    ForEach(BreatheRule.Moment.allCases, id: \.self) { moment in choice(moment.title, draft.moment == moment) { draft.moment = moment } }
                }
                .accessibilityIdentifier("breathe-rule-moment")
                if draft.moment == .work {
                    BlocageMenu(title: BreatheRule.slice(draft.every), label: "Tranche") {
                        ForEach(BreatheRule.everyChoices, id: \.self) { every in choice(BreatheRule.slice(every), draft.every == every) { draft.every = every } }
                    }
                    .accessibilityIdentifier("breathe-rule-every")
                    Text("de concentration").homeText(14, HomeTheme.muted).frame(height: 33)
                }
            }
            if draft.moment == .schedule { hours }
            if draft.moment == .session { BlocageHelp("La respiration passe d’abord à l’écran. Le temps et les blocages de la séance ont déjà commencé.") }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.well))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityIdentifier("breathe-rule-sentence")
    }

    private func choice(_ title: String, _ on: Bool, _ choose: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { on }, set: { _ in choose() }))
    }

    private var hours: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(1...7, id: \.self) { day in
                    let on = draft.weekdays.contains(day)
                    Button { if on { draft.weekdays.remove(day) } else { draft.weekdays.insert(day) } } label: {
                        Text(["L", "M", "M", "J", "V", "S", "D"][day - 1]).homeText(12, .medium, on ? HomeTheme.onInk : HomeTheme.muted)
                            .frame(width: 28, height: 27)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? HomeTheme.ink : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(BlockingFormat.weekdayShort[day - 1])
                    .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("breathe-rule-day-\(day)")
                }
            }
            Text("à").homeText(13, HomeTheme.muted)
            BlocageHourField(title: "Heure", minute: $draft.minute) { hourReadable = $0 }.accessibilityIdentifier("breathe-rule-hour")
        }
        .accessibilityElement(children: .contain)
    }

    private var reason: some View {
        BlocageFoldFrame {
            BlocageFoldRow(title: "Pourquoi", value: draft.why ?? "Ajouter une raison", open: reasonOpen, toggle: { reasonOpen.toggle() }, id: "breathe-reason") {
                BlocageField(label: "Pourquoi", placeholder: "Une phrase avec tes mots",
                             text: Binding(get: { draft.why ?? "" }, set: { draft.why = $0.isEmpty ? nil : String($0.prefix(140)) }))
                    .accessibilityIdentifier("breathe-rule-reason")
                BlocageHelp("Tu la reliras si tu veux arrêter ou changer la règle.")
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if known { Button("Supprimer") { confirmingDelete = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("breathe-rule-delete") }
            Spacer(minLength: 0)
            if let problem { Text(problem).homeText(12, HomeTheme.muted).lineLimit(1).accessibilityIdentifier("breathe-rule-hint") }
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("breathe-rule-cancel")
            Button("Enregistrer la règle") {
                draft.why = draft.why.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
                if store.save(draft) { onClose() } else { refused = true }
            }
            .buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
            .disabled(problem != nil).accessibilityIdentifier("breathe-rule-save")
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 18)
    }
}
#endif
