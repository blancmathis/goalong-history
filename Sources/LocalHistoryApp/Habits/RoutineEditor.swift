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

    init(routine: Routine?, parked: ParkedRoutine? = nil, center: RoutinesCenter, onClose: @escaping () -> Void) {
        existing = routine; self.center = center; self.onClose = onClose
        let notices = MomentNoticeCenter.current
        self.notices = notices
        _notifies = State(initialValue: parked?.notifies ?? routine.map { notices.notifies($0.id.uuidString) } ?? true)
        let lists = RoutineBlockLinks.current.lists()
        first = routine.map { RoutineBlockSection.current($0, lists: lists) } ?? parked?.first ?? Routine(name: "", minute: 18 * 60 + 30, days: Habit.everyDay, steps: [], created: center.rules.today)
        _draft = State(initialValue: parked.map { RoutineBlockSection.current($0.draft, lists: lists) } ?? first)
    }

    private var wasNotifying: Bool { existing.map { notices.notifies($0.id.uuidString) } ?? true }
    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var problem: String? {
        if name.isEmpty { return "Donne un nom à ta routine." }
        if center.routines.contains(where: { $0.id != draft.id && $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) { return "Une autre routine a déjà ce nom." }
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
                            BlocageChip(title: template.name, selected: false) { if center.add(template, training: RoutinesCenter.hasTraining) { onClose() } else { refused = true } }
                                .accessibilityIdentifier("routine-template-\(template.rawValue)")
                        }
                    }
                }
            }
            RoutineLabelled(title: "Nom") {
                BlocageField(label: "Nom", placeholder: "Après le travail", text: $draft.name).accessibilityIdentifier("routine-name")
                    .onChange(of: draft.name) { if $0.count > Routine.nameLimit { draft.name = String($0.prefix(Routine.nameLimit)) } }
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
        value.name = name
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
    private let first: Routine.Step
    private static let lengths = [30, 60, 120, 180, 300, 480, 600, 900, 1_200]

    init(routineID: UUID, step: Routine.Step, center: RoutinesCenter, onClose: @escaping () -> Void) {
        self.routineID = routineID; self.center = center; self.onClose = onClose; first = step
        _draft = State(initialValue: step)
    }
    private var steps: [Routine.Step] { center.rules.routine(routineID)?.steps ?? [] }
    private var index: Int? { steps.firstIndex { $0.id == first.id } }
    private var lengths: [Int] { Self.lengths.contains(first.seconds) || first.seconds == 0 ? Self.lengths : (Self.lengths + [first.seconds]).sorted() }

    var body: some View {
        RoutineSheetFrame(title: first.name, id: "routine-step-editor", isDirty: draft != first, onClose: onClose) {
            RoutineLabelled(title: "Nom") {
                BlocageField(label: "Nom", placeholder: "Une étape", text: $draft.name).accessibilityIdentifier("routine-step-name")
                    .onChange(of: draft.name) { if $0.count > Routine.stepNameLimit { draft.name = String($0.prefix(Routine.stepNameLimit)) } }
            }
            if first.kind == .own {
                RoutineLabelled(title: "Phrase d’aide") {
                    BlocageField(label: "Phrase d’aide", placeholder: "Facultatif", text: Binding { draft.help ?? "" } set: { text in
                        draft.help = text.isEmpty ? nil : String(text.prefix(Routine.helpLimit))
                    }).accessibilityIdentifier("routine-step-help")
                }
            }
            if first.seconds > 0 {
                RoutineLabelled(title: "Durée") {
                    BlockingFlow(spacing: 8) {
                        ForEach(lengths, id: \.self) { value in BlocageChip(title: RoutineText.length(value), selected: draft.seconds == value) { draft.seconds = value } }
                    }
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
            .buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("routine-step-save")
        }
    }
}

private struct RoutineStepAdder: View {
    let routineID: UUID
    @ObservedObject var center: RoutinesCenter
    let onClose: () -> Void
    @State private var name = ""

    var body: some View {
        let routine = center.rules.routine(routineID)
        let there = Set(routine?.steps.map(\.name) ?? []), ideas = Routine.ideas(training: RoutinesCenter.hasTraining).filter { !there.contains($0.name) }
        RoutineSheetFrame(title: "Ajouter une étape", id: "routine-step-adder", isDirty: !name.isEmpty, onClose: onClose) {
            VStack(spacing: 0) {
                ForEach(Array(ideas.enumerated()), id: \.element.name) { index, step in
                    if index > 0 { HomeLine() }
                    Button { add(step) } label: {
                        HStack(spacing: 12) {
                            Text(step.name).homeText(13, HomeTheme.active)
                            Spacer(minLength: 8)
                            Text(step.seconds == 0 ? RoutineText.by(step) : "\(RoutineText.length(step.seconds)) · \(RoutineText.by(step))").homeText(12, HomeTheme.muted)
                        }.frame(height: 40)
                    }.buttonStyle(HomeRowButtonStyle(radius: 6, spread: 8)).accessibilityHint("Ajoute cette étape")
                }
            }
            RoutineLabelled(title: "Mon étape à moi") {
                HStack(spacing: 8) {
                    BlocageField(label: "Mon étape à moi", placeholder: "Arroser les plantes", text: $name).onSubmit(own).accessibilityIdentifier("routine-own-step")
                        .onChange(of: name) { if $0.count > Routine.stepNameLimit { name = String($0.prefix(Routine.stepNameLimit)) } }
                    Button("Ajouter", action: own).buttonStyle(HomeMainButtonStyle()).disabled(clean.isEmpty)
                }
            }
        } foot: {
            Spacer(minLength: 0)
            Button("Fermer", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
        }
    }
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func own() { if !clean.isEmpty { add(Routine.Step(name: clean, seconds: 120)) } }
    private func add(_ step: Routine.Step) { if center.add(step, to: routineID) { onClose() } }
}
#endif
