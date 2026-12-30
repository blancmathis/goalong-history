#if os(macOS)
import LocalHistoryCore
import SwiftUI

enum QuestionSheet: Identifiable {
    case new, edit(QuestionSet)
    var id: String { if case .edit(let set) = self { return set.id.uuidString }; return "new" }
}

/// « Nouvelles questions », « Modifier les questions ». Nothing changes before its button.
struct QuestionSetEditor: View {
    @ObservedObject var center: QuestionSetCenter
    let onClose: () -> Void
    private let existing: QuestionSet?
    private let first: QuestionSet
    @State private var draft: QuestionSet
    @State private var open: UUID?
    @State private var hourIsRight = true
    @State private var tried = false
    @State private var refused = false
    @ObservedObject private var notices: MomentNoticeCenter
    @State private var notifies: Bool

    init(sheet: QuestionSheet, center: QuestionSetCenter, open: UUID? = nil, onClose: @escaping () -> Void) {
        self.center = center; self.onClose = onClose
        let notices = MomentNoticeCenter.current
        self.notices = notices
        if case .edit(let set) = sheet {
            existing = set; first = set
            _open = State(initialValue: open)
            _notifies = State(initialValue: notices.notifies(set.id.uuidString))
        } else {
            let question = OwnQuestion()
            existing = nil; first = QuestionSet(name: "", questions: [question], created: center.today)
            _open = State(initialValue: question.id)
            _notifies = State(initialValue: true)
        }
        _draft = State(initialValue: first)
    }

    private var wasNotifying: Bool { existing.map { notices.notifies($0.id.uuidString) } ?? true }
    private var problem: String? { draft.when.hasHour && !hourIsRight ? "Écris une heure, par exemple 08:00." : draft.problem(among: center.sets) }

    private var message: String? {
        if tried, let problem { return problem }
        return refused ? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." : nil
    }

    var body: some View {
        RoutineSheetFrame(title: existing == nil ? "Nouvelles questions" : "Modifier les questions", id: "question-editor", isDirty: draft != first || notifies != wasNotifying, onClose: onClose) {
            RoutineLabelled(title: "Nom") {
                BlocageField(label: "Nom", placeholder: "Bilan de lecture", text: limited($draft.name, QuestionSet.nameLimit)).accessibilityIdentifier("question-set-name")
            }
            RoutineLabelled(title: "Quand") {
                BlockingFlow(spacing: 8) {
                    ForEach(QuestionSet.When.allCases, id: \.self) { value in
                        BlocageChip(title: value.title, selected: draft.when == value) { draft.when = value }.accessibilityIdentifier("question-when-\(value.rawValue)")
                    }
                }
                if draft.when.hasHour {
                    HStack(spacing: 10) {
                        Text(draft.when == .daily ? "Dès" : "À").homeText(13, HomeTheme.body)
                        BlocageHourField(title: "Heure", minute: $draft.minute) { hourIsRight = $0 }.accessibilityIdentifier("question-hour")
                    }.padding(.top, 6)
                }
            }
            if !notices.isReadOnly { MomentNoticeSwitch(isOn: $notifies, help: "Une petite bannière, en haut à droite.") }
            RoutineLabelled(title: "Questions") {
                BlocageFoldFrame {
                    ForEach(Array(draft.questions.enumerated()), id: \.element.id) { index, question in
                        if index > 0 { HomeLine() }
                        BlocageFoldRow(title: question.text.isEmpty ? "Question \(index + 1)" : question.text, value: question.kind.title, open: open == question.id,
                                       toggle: { open = open == question.id ? nil : question.id }, id: "question-\(index + 1)") {
                            OwnQuestionFields(question: binding(question.id), index: index, count: draft.questions.count, onMove: { move(question.id, $0) }, onRemove: { remove(question.id) })
                        }
                    }
                }
                Button("+ Nouvelle question") { let question = OwnQuestion(); draft.questions.append(question); open = question.id }.buttonStyle(HomeLinkButtonStyle()).padding(.top, 4)
                    .disabled(draft.questions.count >= QuestionSet.questionLimit).accessibilityIdentifier("question-add")
            }
        } foot: {
            VStack(alignment: .leading, spacing: 12) {
                // Beside the button, out of what scrolls: a refusal is seen where the click was.
                if let message { BlocageHelp(message, error: true).accessibilityIdentifier("question-problem") }
                HStack(spacing: 8) {
                    if let existing {
                        Button("Supprimer") { center.delete(existing.id); onClose() }.buttonStyle(HomeLinkButtonStyle()).help("Tu peux annuler juste après").accessibilityIdentifier("question-delete")
                    }
                    Spacer(minLength: 0)
                    Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                    Button(existing == nil ? "Ajouter ces questions" : "Enregistrer", action: save).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("question-save")
                }
            }
        }
    }

    private func binding(_ id: UUID) -> Binding<OwnQuestion> {
        Binding { draft.questions.first { $0.id == id } ?? OwnQuestion(id: id) } set: { value in
            if let index = draft.questions.firstIndex(where: { $0.id == id }) { draft.questions[index] = value }
        }
    }
    private func move(_ id: UUID, _ offset: Int) {
        guard let index = draft.questions.firstIndex(where: { $0.id == id }), draft.questions.indices.contains(index + offset) else { return }
        draft.questions.swapAt(index, index + offset)
    }
    private func remove(_ id: UUID) { draft.questions.removeAll { $0.id == id }; if open == id { open = nil } }

    private func save() {
        tried = true
        guard problem == nil else { return }
        // The setting first: refused, nothing is saved, and the sheet stays.
        refused = !(notifies == wasNotifying || notices.set(draft.id.uuidString, notifies: notifies)) || !center.save(draft)
        if !refused { onClose() }
    }
}

@MainActor private func limited(_ text: Binding<String>, _ limit: Int) -> Binding<String> {
    Binding { text.wrappedValue } set: { text.wrappedValue = String($0.prefix(limit)) }
}

/// One question open in the sheet.
private struct OwnQuestionFields: View {
    @Binding var question: OwnQuestion
    let index: Int
    let count: Int
    let onMove: (Int) -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RoutineLabelled(title: "Question") {
                BlocageField(label: "Question", placeholder: "Qu’est-ce que tu as lu ?", text: limited($question.text, OwnQuestion.textLimit)).accessibilityIdentifier("question-text")
            }
            RoutineLabelled(title: "Type de réponse") {
                BlocageMenu(title: question.kind.title, label: "Type de réponse") {
                    ForEach(OwnQuestion.Kind.allCases, id: \.self) { kind in Button(kind.title) { question.kind = kind } }
                }.accessibilityIdentifier("question-kind")
            }
            details
            RoutineLabelled(title: "Thème") {
                HStack(spacing: 8) { ForEach(OwnQuestion.Theme.allCases, id: \.self) { theme in BlocageChip(title: theme.title, selected: question.theme == theme) { question.theme = theme } } }
            }
            RoutineLabelled(title: "À quoi servira cette réponse ?") {
                BlocageField(label: "À quoi servira cette réponse ?", placeholder: "Facultatif", text: limited(text(\.why), OwnQuestion.whyLimit)).accessibilityIdentifier("question-why")
            }
            HStack(spacing: 14) {
                Button("Monter") { onMove(-1) }.disabled(index == 0).accessibilityIdentifier("question-up")
                Button("Descendre") { onMove(1) }.disabled(index >= count - 1).accessibilityIdentifier("question-down")
                Spacer(minLength: 0)
                Button("Retirer la question", action: onRemove).disabled(count < 2).accessibilityIdentifier("question-remove")
            }.buttonStyle(HomeLinkButtonStyle())
        }
    }

    private func text(_ key: WritableKeyPath<OwnQuestion, String?>) -> Binding<String> { Binding { question[keyPath: key] ?? "" } set: { question[keyPath: key] = $0 } }

    @ViewBuilder private var details: some View {
        switch question.kind {
        case .scale:
            RoutineLabelled(title: "Étendue de l’échelle") {
                HStack(spacing: 8) {
                    ForEach([5, 10], id: \.self) { steps in BlocageChip(title: "De 1 à \(steps)", selected: (question.steps ?? 5) == steps) { question.steps = steps } }
                }
            }
            RoutineLabelled(title: "Style de l’échelle") {
                HStack(spacing: 8) {
                    BlocageChip(title: "Jauges", selected: question.numbers != true) { question.numbers = false }
                    BlocageChip(title: "Chiffres", selected: question.numbers == true) { question.numbers = true }
                }
            }
            HStack(spacing: 10) {
                RoutineLabelled(title: "Libellé bas") { BlocageField(label: "Libellé bas", placeholder: "Bas", text: limited(text(\.low), OwnQuestion.wordLimit)) }
                RoutineLabelled(title: "Libellé haut") { BlocageField(label: "Libellé haut", placeholder: "Élevé", text: limited(text(\.high), OwnQuestion.wordLimit)) }
            }
        case .choice, .multi:
            RoutineLabelled(title: "Choix") {
                ForEach(options.indices, id: \.self) { index in
                    HStack(spacing: 6) {
                        BlocageField(label: "Choix \(index + 1)", placeholder: "Choix \(index + 1)", text: option(index)).accessibilityIdentifier("question-option-\(index + 1)")
                        if options.count > OwnQuestion.optionCount.lowerBound {
                            Button { var values = options; values.remove(at: index); question.options = values } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                                .buttonStyle(HomeIconButtonStyle()).accessibilityLabel("Retirer le choix \(index + 1)")
                        }
                    }
                }
                HStack(spacing: 14) {
                    Button("+ Ajouter un choix") { question.options = options + [""] }.buttonStyle(HomeLinkButtonStyle()).disabled(options.count >= OwnQuestion.optionCount.upperBound)
                        .accessibilityIdentifier("question-option-add")
                    if question.kind == .choice { BlocageChip(title: "Avec « Autre… »", selected: question.other == true) { question.other = question.other != true } }
                }.padding(.top, 2)
            }
        case .yesno: BlocageChip(title: "Avec « Je ne sais pas »", selected: question.maybe == true) { question.maybe = question.maybe != true }
        case .number:
            HStack(spacing: 10) {
                RoutineLabelled(title: "Unité") { BlocageField(label: "Unité", placeholder: "heures", text: limited(text(\.unit), OwnQuestion.unitLimit)) }
                RoutineLabelled(title: "Minimum") { OwnNumberField(label: "Minimum", value: number(\.min, 0)) }
                RoutineLabelled(title: "Maximum") { OwnNumberField(label: "Maximum", value: number(\.max, 100)) }
                RoutineLabelled(title: "Pas") { OwnNumberField(label: "Pas", value: number(\.step, 1)) }
            }
        case .text, .long, .time, .duration: EmptyView()
        }
    }
    private var options: [String] { question.options ?? ["", ""] }
    private func option(_ index: Int) -> Binding<String> {
        Binding { options.indices.contains(index) ? options[index] : "" } set: { value in
            var values = options
            guard values.indices.contains(index) else { return }
            values[index] = String(value.prefix(OwnQuestion.optionLimit)); question.options = values
        }
    }
    private func number(_ key: WritableKeyPath<OwnQuestion, Double?>, _ usual: Double) -> Binding<Double> { Binding { question[keyPath: key] ?? usual } set: { question[keyPath: key] = $0 } }
}

/// A number typed by hand, with a comma or a dot. What is not a number is said at the button.
private struct OwnNumberField: View {
    let label: String
    @Binding var value: Double
    @State private var text: String

    init(label: String, value: Binding<Double>) {
        self.label = label; _value = value
        _text = State(initialValue: value.wrappedValue.isFinite ? OwnQuestion.words(value.wrappedValue) : "")
    }
    var body: some View {
        BlocageField(label: label, placeholder: "0", text: $text).onChange(of: text) { value = OwnQuestion.number($0) ?? .nan }
    }
}
#endif
