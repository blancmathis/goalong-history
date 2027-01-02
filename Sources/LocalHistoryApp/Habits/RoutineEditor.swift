#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The sheets of the routines: a routine, a step, a new step. Nothing changes before their button.
struct RoutineSheetView: View {
    let sheet: RoutineSheet
    @ObservedObject var center: RoutinesCenter
    let onClose: () -> Void

    var body: some View {
        switch sheet {
        case .new: RoutineEditor(routine: nil, center: center, onClose: onClose)
        case .edit(let routine): RoutineEditor(routine: routine, center: center, onClose: onClose)
        case .resume(let parked): RoutineEditor(routine: parked.isNew ? nil : center.rules.routine(parked.draft.id), parked: parked, center: center, onClose: onClose)
        case .step(let id, let step): RoutineStepEditor(routineID: id, step: step, center: center, onClose: onClose)
        case .addStep(let id): RoutineStepAdder(routineID: id, center: center, onClose: onClose)
        }
    }
}

struct RoutineSheetFrame<Content: View, Foot: View>: View {
    let title: String
    let id: String
    let isDirty: Bool
    /// Why it was not saved, beside the button and out of what scrolls: a refusal is seen where the click was.
    var message: String?
    var messageID = ""
    let onClose: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let foot: Foot
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: title, onClose: onClose).padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            GoalongSheetScroll(cap: 540) {
                VStack(alignment: .leading, spacing: 18) { content }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 20)
            }
            HomeLine()
            if let message {
                BlocageHelp(message, error: true).accessibilityIdentifier(messageID).padding(.horizontal, 24).padding(.top, 14)
            }
            HStack(spacing: 8) { foot }.padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: 480).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(isDirty: { isDirty }, onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }
}
struct RoutineLabelled<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).homeText(12, .medium, HomeTheme.soft).accessibilityHidden(true)
            content
        }
    }
}

/// Any length from 1 to 180 minutes, typed.
private struct RoutineMinutes: View {
    @Binding var seconds: Int
    /// False while what is typed is no length.
    @Binding var isRight: Bool
    let id: String
    @State private var text: String

    init(seconds: Binding<Int>, isRight: Binding<Bool>, id: String) {
        _seconds = seconds; _isRight = isRight; self.id = id
        _text = State(initialValue: Self.text(seconds.wrappedValue))
    }
    private static func text(_ seconds: Int) -> String { seconds % 60 == 0 ? "\(seconds / 60)" : "" }
    var body: some View {
        HStack(spacing: 8) {
            BlocageField(label: "Durée en minutes", placeholder: "12", text: $text).frame(width: 60).accessibilityIdentifier(id)
            Text("min").homeText(13, HomeTheme.body)
        }
        .onChange(of: text) { value in
            if let minutes = RoutineText.minutes(value) { seconds = minutes * 60; isRight = true } else { isRight = value.isEmpty && seconds % 60 != 0 }
        }
        .onChange(of: seconds) { value in if RoutineText.minutes(text).map({ $0 * 60 }) != value { text = Self.text(value); isRight = true } }
    }
}

struct RoutineEditor: View {
    let existing: Routine?
    @ObservedObject var center: RoutinesCenter
    let onClose: () -> Void
    @State private var draft: Routine
    private let first: Routine
    @State private var hourIsRight = true
    @State private var limitIsRight = true
    @State private var tried = false
    @State private var refused = false
    @ObservedObject private var notices: MomentNoticeCenter
    /// « Me prévenir à l’heure », kept beside the routines.
    @State private var notifies: Bool
    /// The ready routine that fills this sheet. Nothing is added before « Ajouter la routine ».
    @State private var template: Routine.Template?

    init(routine: Routine?, parked: ParkedRoutine? = nil, center: RoutinesCenter, onClose: @escaping () -> Void) {
        existing = routine; self.center = center; self.onClose = onClose
        let notices = MomentNoticeCenter.current
        self.notices = notices
        _notifies = State(initialValue: parked?.notifies ?? routine.map { notices.notifies($0.id.uuidString) } ?? true)
        let lists = RoutineBlockLinks.current.lists()
        // The name written is the name shown: « Matin » is « Routine du matin » everywhere.
        var known = routine
        known?.name = routine.map { RoutineText.title($0) } ?? ""
        first = known.map { RoutineBlockSection.current($0, lists: lists) } ?? parked?.first ?? Routine(name: "", minute: 18 * 60 + 30, days: Habit.everyDay, steps: [], created: center.rules.today)
        _draft = State(initialValue: parked.map { RoutineBlockSection.current($0.draft, lists: lists) } ?? first)
    }

    private var wasNotifying: Bool { existing.map { notices.notifies($0.id.uuidString) } ?? true }
    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var problem: String? {
        if name.isEmpty { return "Donne un nom à ta routine." }
        if let long = RoutineText.tooLong(name, Routine.nameLimit) { return long }
        if center.routines.contains(where: { $0.id != draft.id && RoutineText.title($0).compare(RoutineText.title(name), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) { return "Une autre routine a déjà ce nom." }
        if draft.start != .mac, !hourIsRight { return "Écris une heure, par exemple 18:30." }
        return draft.days.isEmpty ? "Choisis au moins un jour." : RoutineBlockSection.problem(draft, hourIsRight: limitIsRight)
    }
    private var message: String? {
        if tried, let problem { return problem }
        return refused ? center.refusal ?? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." : nil
    }

    var body: some View {
        RoutineSheetFrame(title: existing.map { RoutineText.title($0) } ?? "Nouvelle routine", id: "routine-editor", isDirty: draft != first || notifies != wasNotifying,
                          message: message, messageID: "routine-problem", onClose: onClose) {
            if existing == nil, !center.templates.isEmpty {
                RoutineLabelled(title: "Prêt à l’emploi") {
                    HStack(spacing: 8) {
                        ForEach(center.templates) { template in
                            BlocageChip(title: template.name, selected: self.template == template) { fill(template) }
                                .accessibilityIdentifier("routine-template-\(template.rawValue)")
                        }
                    }
                    if !draft.steps.isEmpty {
                        BlocageHelp("\(RoutineText.size(draft)) : \(draft.steps.map(\.name).joined(separator: ", ")).").accessibilityIdentifier("routine-template-steps")
                    }
                }
            }
            RoutineLabelled(title: "Nom") {
                BlocageField(label: "Nom", placeholder: "Après le travail", text: $draft.name).accessibilityIdentifier("routine-name")
                if let long = RoutineText.tooLong(draft.name, Routine.nameLimit) { BlocageHelp(long, error: true) }
            }
            RoutineLabelled(title: "Commence quand") {
                HStack(spacing: 8) {
                    start(.time, "C’est l’heure"); start(.wake, "Je me réveille"); start(.mac, "J’ouvre mon Mac")
                }
                if draft.start != .mac {
                    HStack(spacing: 10) {
                        Text(draft.start == .wake ? "Vers" : "À").homeText(13, HomeTheme.body)
                        BlocageHourField(title: "Heure", minute: $draft.minute) { hourIsRight = $0 }.accessibilityIdentifier("routine-hour")
                    }.padding(.top, 6)
                }
            }
            RoutineLabelled(title: "Jours") { days }
            RoutineLabelled(title: "Entre deux étapes") {
                HStack(spacing: 8) { cue(.chime, "Son doux"); cue(.voice, "Voix"); cue(.none, "Rien") }
            }
            if !notices.isReadOnly { MomentNoticeSwitch(isOn: $notifies, help: MomentNoticeSwitch.help(draft)) }
            RoutineBlockSection(draft: $draft, center: center, hourIsRight: $limitIsRight, onClose: {
                // Only « Ouvrir Blocage → » closes from there: the sheet comes back with the page.
                center.parked = ParkedRoutine(isNew: existing == nil, first: first, draft: draft, notifies: notifies)
                onClose()
            })
            if let existing {
                let isDirty = draft != first || notifies != wasNotifying
                UntilRuleLinks(kind: .routine, id: existing.id, onClose: {
                    if isDirty { center.parked = ParkedRoutine(isNew: false, first: first, draft: draft, notifies: notifies) }
                    onClose()
                })
            }
        } foot: {
            if let existing {
                Button("Supprimer") { if center.delete(existing.id) { onClose() } else { refused = true } }.buttonStyle(HomeLinkButtonStyle()).help("Tu peux annuler juste après").accessibilityIdentifier("routine-delete")
            }
            Spacer(minLength: 0)
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
            Button(existing == nil ? "Ajouter la routine" : "Enregistrer", action: save).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("routine-save")
        }
    }

    /// A second click empties it again. What the person wrote stays.
    private func fill(_ value: Routine.Template) {
        func ready(_ template: Routine.Template?) -> Routine {
            guard let template else { return first }
            var routine = Routine.ready(template, training: RoutinesCenter.hasTraining, today: center.rules.today)
            routine.name = RoutineText.title(routine)
            return routine
        }
        let before = ready(template)
        template = template == value ? nil : value
        draft.fill(from: ready(template), over: before)
    }
    private func start(_ value: Routine.Start, _ title: String) -> some View {
        BlocageChip(title: title, selected: draft.start == value) { draft.start = value }.accessibilityIdentifier("routine-start-\(value.rawValue)")
    }
    private func cue(_ value: Routine.Cue, _ title: String) -> some View {
        BlocageChip(title: title, selected: draft.cue == value) {
            draft.cue = value
            RoutineSound.play(value, next: draft.steps.first?.name ?? "la première étape")
        }.accessibilityIdentifier("routine-cue-\(value.rawValue)")
    }
    private var days: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { day in
                let on = draft.days.contains(day)
                Button { draft.days = on ? draft.days.filter { $0 != day } : (draft.days + [day]).sorted() } label: {
                    Text(HabitDay.letters[day - 1]).homeText(12, .medium, on ? HomeTheme.onInk : HomeTheme.ink).frame(width: 30, height: 28)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? HomeTheme.ink : HomeTheme.card))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(on ? HomeTheme.ink : HomeTheme.border, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(HabitDay(number: 3 + day).text("EEEE")).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func save() {
        tried = true
        guard problem == nil else { return }
        var value = draft
        value.name = RoutineText.title(name)
        // The setting first: refused, the routine is not saved, and the sheet stays.
        refused = !(notifies == wasNotifying || notices.set(value.id.uuidString, notifies: notifies)) || !center.save(value)
        guard !refused else { return }
        if existing == nil { center.unfolded = value.id }
        onClose()
    }
}

private struct RoutineStepEditor: View {
    let routineID: UUID
    @ObservedObject var center: RoutinesCenter
    let onClose: () -> Void
    @State private var draft: Routine.Step
    @State private var refused = false
    @State private var lengthIsRight = true
    private let first: Routine.Step
    private static let lengths = [30, 60, 120, 180, 300, 480, 600, 900, 1_200]

    init(routineID: UUID, step: Routine.Step, center: RoutinesCenter, onClose: @escaping () -> Void) {
        self.routineID = routineID; self.center = center; self.onClose = onClose; first = step
        _draft = State(initialValue: step)
    }
    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && lengthIsRight
            && RoutineText.tooLong(draft.name, Routine.stepNameLimit) == nil && RoutineText.tooLong(draft.help ?? "", Routine.helpLimit) == nil
    }
    private var steps: [Routine.Step] { center.rules.routine(routineID)?.steps ?? [] }
    private var index: Int? { steps.firstIndex { $0.id == first.id } }
    private var lengths: [Int] { Self.lengths.contains(first.seconds) || first.seconds == 0 ? Self.lengths : (Self.lengths + [first.seconds]).sorted() }

    var body: some View {
        RoutineSheetFrame(title: first.name, id: "routine-step-editor", isDirty: draft != first, onClose: onClose) {
            RoutineLabelled(title: "Nom") {
                BlocageField(label: "Nom", placeholder: "Une étape", text: $draft.name).accessibilityIdentifier("routine-step-name")
                if let long = RoutineText.tooLong(draft.name, Routine.stepNameLimit) { BlocageHelp(long, error: true) }
            }
            if first.kind == .own {
                RoutineLabelled(title: "Phrase d’aide") {
                    BlocageField(label: "Phrase d’aide", placeholder: "Facultatif", text: Binding { draft.help ?? "" } set: { text in
                        draft.help = text.isEmpty ? nil : text
                    }).accessibilityIdentifier("routine-step-help")
                    if let long = RoutineText.tooLong(draft.help ?? "", Routine.helpLimit) { BlocageHelp(long, error: true) }
                }
            }
            if first.seconds > 0 {
                RoutineLabelled(title: "Durée") {
                    BlockingFlow(spacing: 8) {
                        ForEach(lengths, id: \.self) { value in BlocageChip(title: RoutineText.length(value), selected: lengthIsRight && draft.seconds == value) { draft.seconds = value; lengthIsRight = true } }
                    }
                    HStack(spacing: 10) {
                        Text("Ou").homeText(13, HomeTheme.body)
                        RoutineMinutes(seconds: $draft.seconds, isRight: $lengthIsRight, id: "routine-step-minutes")
                    }.padding(.top, 2)
                    if !lengthIsRight { BlocageHelp("Écris un nombre de minutes, de 1 à 180.", error: true) }
                }
            }
            RoutineLabelled(title: "Comment c’est validé") {
                if first.kind == .own {
                    HStack(spacing: 8) {
                        BlocageChip(title: "J’appuie sur Fait", selected: draft.check == .tap) { draft.check = .tap }
                        BlocageChip(title: "Le minuteur arrive au bout", selected: draft.check == .timer) { draft.check = .timer }
                    }
                } else { Text("Cette étape se valide toute seule.").homeText(13, HomeTheme.body) }
            }
            HStack(spacing: 14) {
                Button("Monter") { center.move(first.id, in: routineID, by: -1) }.disabled((index ?? 0) == 0).accessibilityIdentifier("routine-step-up")
                Button("Descendre") { center.move(first.id, in: routineID, by: 1) }.disabled((index ?? 0) >= steps.count - 1).accessibilityIdentifier("routine-step-down")
                if let index { Text("Étape \(index + 1) sur \(steps.count)").homeText(12, HomeTheme.muted).monospacedDigit() }
            }.buttonStyle(HomeSecondaryButtonStyle())
            if refused { BlocageHelp(center.refusal ?? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie.", error: true) }
        } foot: {
            Button("Retirer") { if center.remove(first.id, from: routineID) { onClose() } else { refused = true } }.buttonStyle(HomeLinkButtonStyle()).help("Tu peux annuler juste après")
                .accessibilityIdentifier("routine-step-remove")
            Spacer(minLength: 0)
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
            Button("Enregistrer") {
                var value = draft
                value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let help = value.help?.trimmingCharacters(in: .whitespacesAndNewlines)
                value.help = help?.isEmpty == false ? help : nil
                refused = value.name.isEmpty || !center.save(value, in: routineID)
                if !refused { onClose() }
            }
            .buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).disabled(!canSave)
            .accessibilityIdentifier("routine-step-save")
        }
    }
}

/// Several steps one after the other: the sheet stays, and the field keeps the keyboard.
private struct RoutineStepAdder: View {
    let routineID: UUID
    @ObservedObject var center: RoutinesCenter
    let onClose: () -> Void
    @State private var name = ""
    @State private var seconds = 120
    @State private var lengthIsRight = true
    @State private var added: [String] = []
    @State private var refused = false
    /// The ones to offer, as they were when the sheet opened: no row moves under the pointer.
    @State private var ideas: [Routine.Step]
    @FocusState private var writes: Bool

    init(routineID: UUID, center: RoutinesCenter, onClose: @escaping () -> Void) {
        self.routineID = routineID; self.center = center; self.onClose = onClose
        let there = Set(center.rules.routine(routineID)?.steps.map(\.name) ?? [])
        _ideas = State(initialValue: Routine.ideas(training: RoutinesCenter.hasTraining).filter { !there.contains($0.name) })
    }

    var body: some View {
        let steps = center.rules.routine(routineID)?.steps ?? [], there = Set(steps.map(\.name)), isFull = steps.count >= Routine.stepLimit
        RoutineSheetFrame(title: "Ajouter des étapes", id: "routine-step-adder", isDirty: !name.isEmpty, message: problem(isFull), messageID: "routine-step-problem", onClose: onClose) {
            RoutineLabelled(title: "Mon étape à moi") {
                HStack(spacing: 8) {
                    BlocageField(label: "Mon étape à moi", placeholder: "Arroser les plantes", text: $name).focused($writes).onSubmit(own)
                        .takesKeyboardWhenShown($writes).accessibilityIdentifier("routine-own-step")
                    RoutineMinutes(seconds: $seconds, isRight: $lengthIsRight, id: "routine-own-minutes")
                    Button("Ajouter", action: own).buttonStyle(HomeMainButtonStyle()).disabled(!canAdd || isFull).accessibilityIdentifier("routine-own-add")
                }
                BlocageHelp(added.isEmpty ? "Entrée l’ajoute, et tu peux écrire la suivante." : "Ajouté : \(added.joined(separator: ", ")).").accessibilityIdentifier("routine-added")
            }
            if !ideas.isEmpty { RoutineLabelled(title: "Ou choisis") {
                VStack(spacing: 0) {
                    ForEach(Array(ideas.enumerated()), id: \.element.name) { index, step in
                        let isIn = there.contains(step.name)
                        if index > 0 { HomeLine() }
                        Button { add(step) } label: {
                            HStack(spacing: 12) {
                                Text(step.name).homeText(13, isIn ? HomeTheme.muted : HomeTheme.active)
                                Spacer(minLength: 8)
                                Text(isIn ? "Ajouté" : step.seconds == 0 ? RoutineText.by(step) : "\(RoutineText.length(step.seconds)) · \(RoutineText.by(step))").homeText(12, HomeTheme.muted)
                            }.frame(height: 40)
                        }.buttonStyle(HomeRowButtonStyle(radius: 6, spread: 8)).disabled(isIn || isFull).accessibilityHint("Ajoute cette étape")
                    }
                }
            } }
        } foot: {
            Spacer(minLength: 0)
            Button("Terminé", action: finish).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction).accessibilityIdentifier("routine-step-finish")
        }
    }
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canAdd: Bool { !clean.isEmpty && lengthIsRight && RoutineText.tooLong(name, Routine.stepNameLimit) == nil }
    private func problem(_ isFull: Bool) -> String? {
        if let long = RoutineText.tooLong(name, Routine.stepNameLimit) { return long }
        if !lengthIsRight { return "Écris un nombre de minutes, de 1 à 180." }
        if isFull { return "\(Routine.stepLimit) étapes au plus." }
        return refused ? center.refusal ?? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." : nil
    }
    private func own() {
        if canAdd, add(Routine.Step(name: clean, seconds: seconds)) { name = "" }
        writes = true
    }
    /// What is still typed is added too: nothing written is lost.
    private func finish() { if clean.isEmpty || canAdd && add(Routine.Step(name: clean, seconds: seconds)) { onClose() } }
    @discardableResult private func add(_ step: Routine.Step) -> Bool {
        let count = center.rules.routine(routineID)?.steps.count ?? 0
        refused = !center.add(step, to: routineID) || center.rules.routine(routineID)?.steps.count == count
        if !refused { added.append(step.name) }
        return !refused
    }
}
#endif
