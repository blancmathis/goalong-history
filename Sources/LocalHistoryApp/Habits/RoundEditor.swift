#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The sheets of the rounds: a round, a step. Nothing changes before their button.
struct RoundSheetView: View {
    let sheet: RoundSheet
    @ObservedObject var center: RoundsCenter
    let habits: HabitsCenter
    let onClose: () -> Void

    var body: some View {
        switch sheet {
        case .new(let name, let goalID): RoundEditor(round: nil, name: name, goalID: goalID, center: center, habits: habits, onClose: onClose)
        case .edit(let round): RoundEditor(round: round, name: "", goalID: nil, center: center, habits: habits, onClose: onClose)
        case .step(let id, let step):
            if let round = center.rules.round(id), let item = center.rules.look(round).items.first(where: { $0.id == step }) {
                RoundStepEditor(round: round, item: item, center: center, onClose: onClose)
            }
        case .ready(let id):
            if let round = center.rules.round(id), let list = RoundReadyList.matching(round.name) {
                RoundReadySheet(round: round, list: list, center: center, onClose: onClose)
            }
        }
    }
}

struct RoundEditor: View {
    let existing: Round?
    @ObservedObject var center: RoundsCenter
    @ObservedObject var habits: HabitsCenter
    let onClose: () -> Void
    @State private var name: String
    @State private var every: String
    @State private var start: HabitDay
    @State private var goalID: UUID?
    @State private var tried = false
    @State private var refused = false
    /// The rhythm last read in the sentence: one typed by hand in its own field stays.
    @State private var understood: Int?
    @FocusState private var nameFocused: Bool
    @FocusState private var everyFocused: Bool
    private let first: Round

    init(round: Round?, name: String, goalID: UUID?, center: RoundsCenter, habits: HabitsCenter, onClose: @escaping () -> Void) {
        existing = round; self.center = center; self.habits = habits; self.onClose = onClose
        // « Sortir une app tous les 12 jours », written on the page: each part goes to its field.
        let found = round == nil ? RoundPhrase.read(name) : nil
        first = round ?? Round(name: found?.name ?? name, every: found?.every ?? 14, goalID: goalID, start: center.rules.today)
        _name = State(initialValue: first.name); _every = State(initialValue: "\(first.every)")
        _start = State(initialValue: first.start); _goalID = State(initialValue: first.goalID)
    }

    private var clean: String { (existing == nil ? RoundPhrase.read(name)?.name : nil) ?? name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var rhythm: Int? { RoundPhrase.days(every).flatMap { Round.rhythms.contains($0) ? $0 : nil } }
    /// What is done keeps its day: the round cannot begin after it.
    private var firstDone: HabitDay? { (first.done.values.map(\.day) + [first.closed].compactMap { $0 }).min() }
    private var problem: String? {
        if clean.isEmpty { return "Écris ce que tu veux faire." }
        if rhythm == nil { return "Écris un nombre de jours, de \(Round.rhythms.lowerBound) à \(Round.rhythms.upperBound)." }
        if let firstDone, start > firstDone { return "Une étape est faite le \(firstDone.text("d MMMM")). Choisis ce jour, ou un jour avant." }
        return nil
    }
    private var message: String? {
        if tried, let problem { return problem }
        return refused ? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." : nil
    }
    private var isDirty: Bool { name != first.name || every != "\(first.every)" || start != first.start || goalID != first.goalID }

    var body: some View {
        RoutineSheetFrame(title: existing?.name ?? "Sur plusieurs jours", id: "round-editor", isDirty: isDirty, message: message, messageID: "round-problem", onClose: onClose) {
            RoutineLabelled(title: "Je veux") {
                BlocageField(label: "Je veux", placeholder: "Sortir une app", text: $name).accessibilityIdentifier("round-name")
                    .focused($nameFocused).takesKeyboardWhenShown($nameFocused, if: existing == nil && first.name.isEmpty)
                    .onChange(of: name) { text in
                        if text.count > Round.nameLimit { name = String(text.prefix(Round.nameLimit)) }
                        guard existing == nil, let found = RoundPhrase.read(text)?.every, found != understood else { return }
                        understood = found; every = "\(found)"
                    }
            }
            HStack(alignment: .top, spacing: 28) {
                RoutineLabelled(title: "Tous les") {
                    HStack(spacing: 8) {
                        BlocageField(label: "Tous les, en jours", placeholder: "14", text: $every).frame(width: 64).accessibilityIdentifier("round-every")
                            .focused($everyFocused).takesKeyboardWhenShown($everyFocused, if: existing == nil && !first.name.isEmpty)
                        Text("jours").homeText(13, HomeTheme.body)
                    }
                }
                RoutineLabelled(title: existing == nil ? "Premier jour" : "Premier jour, cette fois") {
                    DatePicker("Premier jour", selection: Binding(get: { start.start() }, set: { start = HabitDay($0) }), displayedComponents: .date)
                        .goalongDateField().frame(height: 34).accessibilityIdentifier("round-start")
                }
            }
            if !habits.goalChoices.isEmpty {
                RoutineLabelled(title: "Pour") {
                    BlocageMenu(title: habits.goalChoices.first { $0.id == goalID }?.name ?? "Aucun objectif", label: "Pour") {
                        Button("Aucun objectif") { goalID = nil }
                        ForEach(habits.goalChoices) { goal in Button(goal.name) { goalID = goal.id } }
                    }
                }
            }
        } foot: {
            if let existing {
                Button("Supprimer") { center.delete(existing.id); onClose() }.buttonStyle(HomeLinkButtonStyle()).help("Tu peux annuler juste après").accessibilityIdentifier("round-delete")
            }
            Spacer(minLength: 0)
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
            Button(existing == nil ? "Ensuite : les étapes" : "Enregistrer", action: save).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("round-save")
        }
    }

    private func save() {
        tried = true
        guard problem == nil, let rhythm else { return }
        // The round as it is now: a step can have been ticked under the sheet.
        var value = center.rules.round(first.id) ?? first
        value.name = clean; value.change(every: rhythm); value.start = start; value.goalID = goalID
        refused = !center.saveThenWrite(value)
        if !refused { onClose() }
    }
}

struct RoundStepEditor: View {
    let round: Round
    let item: RoundRules.Item
    @ObservedObject var center: RoundsCenter
    let onClose: () -> Void
    @State private var name: String
    @State private var day: Int
    @State private var often: RoundsCenter.Often
    @State private var refused = false
    private let firstOften: RoundsCenter.Often

    init(round: Round, item: RoundRules.Item, center: RoundsCenter, onClose: @escaping () -> Void) {
        self.round = round; self.item = item; self.center = center; self.onClose = onClose
        firstOften = item.isSkipped ? .skipped : item.step.only != nil ? .only : .all
        _name = State(initialValue: item.step.name); _day = State(initialValue: item.at); _often = State(initialValue: firstOften)
    }
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isDirty: Bool { name != item.step.name || day != item.at || often != firstOften }
    private func save() -> Bool { !isDirty || center.save(item.id, in: round.id, name: clean, day: day, often: often) }
    /// What was changed above is kept with the move.
    private func move(by offset: Int) {
        refused = clean.isEmpty || !save()
        if !refused { center.move(item.id, in: round.id, by: offset); onClose() }
    }
    private func title(_ day: Int) -> String { "Jour \(day) · \((round.start + (day - 1)).text("EEEE d MMMM"))" }

    var body: some View {
        let steps = center.rules.round(round.id)?.steps ?? [], index = steps.firstIndex { $0.id == item.id } ?? 0
        RoutineSheetFrame(title: item.step.name, id: "round-step-editor", isDirty: isDirty, message: refused ? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." : nil, onClose: onClose) {
            RoutineLabelled(title: "Nom") {
                BlocageField(label: "Nom", placeholder: "Une étape", text: $name).accessibilityIdentifier("round-step-name")
                    .onChange(of: name) { if $0.count > Round.stepNameLimit { name = String($0.prefix(Round.stepNameLimit)) } }
            }
            RoutineLabelled(title: "Jour") {
                BlocageMenu(title: title(day), label: "Jour") { ForEach(1...round.every, id: \.self) { value in Button(title(value)) { day = value } } }
                    .accessibilityIdentifier("round-step-day")
                if item.done != nil, day != item.at { BlocageHelp("Cette étape est faite : le nouveau jour compte la prochaine fois.") }
            }
            RoutineLabelled(title: "Quand") {
                BlockingFlow(spacing: 8) { choice(.all, "Chaque fois"); choice(.only, "Seulement cette fois"); choice(.skipped, "Pas cette fois") }
            }
            HStack(spacing: 14) {
                Button("Monter") { move(by: -1) }.disabled(index == 0).accessibilityIdentifier("round-step-up")
                Button("Descendre") { move(by: 1) }.disabled(index >= steps.count - 1).accessibilityIdentifier("round-step-down")
                Text("Étape \(index + 1) sur \(steps.count)").homeText(12, HomeTheme.muted).monospacedDigit()
            }.buttonStyle(HomeSecondaryButtonStyle())
        } foot: {
            Button("Retirer") { center.remove(item.id, from: round.id); onClose() }.buttonStyle(HomeLinkButtonStyle()).help("Tu peux annuler juste après")
                .accessibilityIdentifier("round-step-remove")
            Spacer(minLength: 0)
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
            Button("Enregistrer") {
                refused = !save()
                if !refused { onClose() }
            }
            .buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).disabled(clean.isEmpty).accessibilityIdentifier("round-step-save")
        }
    }
    private func choice(_ value: RoundsCenter.Often, _ title: String) -> some View { BlocageChip(title: title, selected: often == value) { often = value } }
}
#endif
