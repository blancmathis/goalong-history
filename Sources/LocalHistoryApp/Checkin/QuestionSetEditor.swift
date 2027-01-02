#if os(macOS)
import LocalHistoryCore
import SwiftUI

enum QuestionSheet: Identifiable {
    case new, edit(QuestionSet)
    /// The list of the morning or of the evening.
    case checkin(CheckinKind)
    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let set): return set.id.uuidString
        case .checkin(let kind): return kind.rawValue
        }
    }
}

/// Where the keyboard is in the sheet: the text of a question, or one of its choices.
private enum QuestionField: Hashable { case text(UUID), option(UUID, Int) }

/// A field that cuts nothing: near its limit it says what is left, then what is too much; the button then says it too.
private struct LimitedField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    let limit: Int
    var id = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageField(label: label, placeholder: placeholder, text: $text).accessibilityIdentifier(id)
            CheckinLengthLine(text: text, limit: limit)
        }
    }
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
    private let kind: CheckinKind?
    @FocusState private var nameFocused: Bool
    @FocusState private var field: QuestionField?
    /// The question that takes the keyboard when it opens.
    @State private var typing: UUID?

    init(sheet: QuestionSheet, center: QuestionSetCenter, open: UUID? = nil, onClose: @escaping () -> Void) {
        self.center = center; self.onClose = onClose
        let notices = MomentNoticeCenter.current
        self.notices = notices
        if case .checkin(let value) = sheet { kind = value } else { kind = nil }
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
    private var problem: String? { draft.when.hasHour && !hourIsRight ? "Écris une heure, par exemple 08:00." : kept.problem(among: center.sets) }
    /// Without the question Return opened and that stayed blank.
    private var kept: QuestionSet {
        var value = draft
        value.questions = OwnQuestion.written(draft.questions)
        return value
    }

    private var message: String? {
        if tried, let problem { return problem }
        return refused ? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." : nil
    }

    var body: some View {
        if let kind { CheckinListEditor(kind: kind, center: .current, onClose: onClose) } else { sheet }
    }
    private var sheet: some View {
        RoutineSheetFrame(title: existing == nil ? "Nouvelles questions" : "Modifier les questions", id: "question-editor", isDirty: draft != first || notifies != wasNotifying,
                          message: message, messageID: "question-problem", onClose: onClose) {
            RoutineLabelled(title: "Nom") {
                LimitedField(label: "Nom", placeholder: "Bilan de lecture", text: $draft.name, limit: QuestionSet.nameLimit, id: "question-set-name")
                    .focused($nameFocused).onSubmit { if let first = draft.questions.first { write(first.id) } }.takesKeyboardWhenShown($nameFocused, atEnd: true)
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
                                       toggle: { typing = nil; open = open == question.id ? nil : question.id }, id: "question-\(index + 1)") {
                            OwnQuestionFields(question: binding(question.id), index: index, count: draft.questions.count, field: $field, takesFocus: typing == question.id,
                                              onNext: { next(question.id) }, onMove: { move(question.id, $0) }, onRemove: { remove(question.id) })
                        }
                    }
                }
                Button("+ Nouvelle question", action: add).buttonStyle(HomeLinkButtonStyle()).padding(.top, 4)
                    .disabled(draft.questions.count >= QuestionSet.questionLimit).accessibilityIdentifier("question-add")
            }
        } foot: {
            if let existing {
                Button("Supprimer") { center.delete(existing.id); onClose() }.buttonStyle(HomeLinkButtonStyle()).help("Tu peux annuler juste après").accessibilityIdentifier("question-delete")
            }
            Spacer(minLength: 0)
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
            Button(existing == nil ? "Ajouter ces questions" : "Enregistrer", action: save).buttonStyle(HomeMainButtonStyle())
                // Return goes to the next question: it must not end the sheet in the middle of the list.
                .keyboardShortcut(.return, modifiers: .command).help("⌘ Retour")
                .accessibilityIdentifier("question-save")
        }
    }

    private func write(_ id: UUID) {
        typing = id
        if open == id { field = .text(id); FieldCursor.toTheEnd() } else { open = id }
    }
    private func add() { let question = OwnQuestion(); draft.questions.append(question); write(question.id) }
    /// Return: the question after this one; after the last, a new one.
    private func next(_ id: UUID) {
        guard let index = draft.questions.firstIndex(where: { $0.id == id }) else { return }
        if draft.questions.indices.contains(index + 1) { write(draft.questions[index + 1].id) } else if !draft.questions[index].isBlank, draft.questions.count < QuestionSet.questionLimit { add() }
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
        refused = !(notifies == wasNotifying || notices.set(draft.id.uuidString, notifies: notifies)) || !center.save(kept)
        if !refused { onClose() }
    }
}

extension OwnQuestion {
    /// Nothing is written in it yet.
    var isBlank: Bool { ([text, why, low, high, unit].compactMap { $0 } + (options ?? [])).allSatisfy { Self.trim($0).isEmpty } }
    /// Without the blank ones, unless nothing else is there.
    static func written(_ questions: [OwnQuestion]) -> [OwnQuestion] {
        let values = questions.filter { !$0.isBlank }
        return values.isEmpty ? Array(questions.prefix(1)) : values
    }
}

/// « Questions du matin », « Questions du soir »: taken out, put back, moved, and one's own added. Nothing changes before its button.
private struct CheckinListEditor: View {
    let kind: CheckinKind
    @ObservedObject var center: CheckinCenter
    let onClose: () -> Void
    private let first: [CheckinItem]
    @State private var items: [CheckinItem]
    @State private var open: String?
    @State private var typing: UUID?
    @State private var tried = false
    @State private var refused = false
    @FocusState private var field: QuestionField?

    init(kind: CheckinKind, center: CheckinCenter, onClose: @escaping () -> Void) {
        self.kind = kind; self.center = center; self.onClose = onClose
        first = center.book.items(kind)
        _items = State(initialValue: first)
    }

    private var kept: [CheckinItem] { items.filter { $0.own?.isBlank != true } }
    private var problem: String? { kept.isEmpty ? "Garde au moins une question." : kept.lazy.compactMap { $0.own?.problem }.first }
    private var message: String? {
        if tried, let problem { return problem }
        return refused ? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." : nil
    }
    private var removed: [CheckinQuestion] { kind.questions.filter { question in !items.contains { $0.id == question.id } } }

    var body: some View {
        RoutineSheetFrame(title: "Modifier les \(kind.title.lowercased())", id: "checkin-editor", isDirty: items != first, message: message, messageID: "checkin-problem", onClose: onClose) {
            RoutineLabelled(title: "Questions") {
                if !items.isEmpty {
                    BlocageFoldFrame {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { HomeLine() }
                            row(item, index)
                        }
                    }
                }
                Button("+ Nouvelle question", action: add).buttonStyle(HomeLinkButtonStyle()).padding(.top, 4)
                    .disabled(items.count >= QuestionSet.questionLimit).accessibilityIdentifier("checkin-add")
            }
            if !removed.isEmpty {
                RoutineLabelled(title: "Retirées") {
                    ForEach(removed) { question in
                        HStack(spacing: 12) {
                            Text(question.title).homeText(13, HomeTheme.soft).lineLimit(1)
                            Spacer(minLength: 0)
                            Button("Remettre") { items.append(CheckinItem(question)) }.buttonStyle(HomeLinkButtonStyle()).disabled(items.count >= QuestionSet.questionLimit)
                                .accessibilityLabel("Remettre : \(question.title)").accessibilityIdentifier("checkin-restore-\(question.id)")
                        }.frame(minHeight: 28)
                    }
                }
            }
        } foot: {
            Spacer(minLength: 0)
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
            Button("Enregistrer", action: save).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.return, modifiers: .command).help("⌘ Retour")
                .accessibilityIdentifier("checkin-save")
        }
    }

    private func row(_ item: CheckinItem, _ index: Int) -> some View {
        BlocageFoldRow(title: title(item, index), value: value(item), open: open == item.id, toggle: { typing = nil; open = open == item.id ? nil : item.id }, id: "checkin-\(index + 1)") {
            if let own = item.own {
                OwnQuestionFields(question: binding(own), index: index, count: items.count, field: $field, takesFocus: typing == own.id,
                                  onNext: { next(index) }, onMove: { move(item.id, $0) }, onRemove: { remove(item.id) })
            } else {
                QuestionMoves(index: index, count: items.count, onMove: { move(item.id, $0) }, onRemove: { remove(item.id) })
            }
        }
    }
    private func title(_ item: CheckinItem, _ index: Int) -> String {
        if let own = item.own { return own.text.isEmpty ? "Question \(index + 1)" : own.text }
        return item.question(kind)?.title ?? ""
    }
    private func value(_ item: CheckinItem) -> String {
        if let own = item.own { return own.kind.title }
        return item.question(kind)?.form == .text ? "Texte" : "Échelle"
    }
    private func binding(_ own: OwnQuestion) -> Binding<OwnQuestion> {
        Binding { items.first { $0.own?.id == own.id }?.own ?? own } set: { value in
            if let index = items.firstIndex(where: { $0.own?.id == own.id }) { items[index].own = value }
        }
    }
    private func write(_ own: OwnQuestion) { typing = own.id; open = own.id.uuidString }
    private func add() { let own = OwnQuestion(); items.append(CheckinItem(own: own)); write(own) }
    /// Return: the next question of one's own; after the last, a new one.
    private func next(_ index: Int) {
        if let own = items.dropFirst(index + 1).lazy.compactMap(\.own).first { write(own) } else if items.indices.contains(index), items[index].own?.isBlank == false, items.count < QuestionSet.questionLimit { add() }
    }
    private func move(_ id: String, _ offset: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }), items.indices.contains(index + offset) else { return }
        items.swapAt(index, index + offset)
    }
    private func remove(_ id: String) { items.removeAll { $0.id == id }; if open == id { open = nil } }

    private func save() {
        tried = true
        guard problem == nil else { return }
        refused = !center.set(kept, for: kind)
        if !refused { onClose() }
    }
}

/// The place of a question in its list.
private struct QuestionMoves: View {
    let index: Int
    let count: Int
    let onMove: (Int) -> Void
    let onRemove: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            Button("Monter") { onMove(-1) }.disabled(index == 0).accessibilityIdentifier("question-up")
            Button("Descendre") { onMove(1) }.disabled(index >= count - 1).accessibilityIdentifier("question-down")
            Spacer(minLength: 0)
            Button("Retirer la question", action: onRemove).disabled(count < 2).accessibilityIdentifier("question-remove")
        }.buttonStyle(HomeLinkButtonStyle())
    }
}

/// One question open in the sheet.
private struct OwnQuestionFields: View {
    @Binding var question: OwnQuestion
    let index: Int
    let count: Int
    let field: FocusState<QuestionField?>.Binding
    /// Opened to be written at once.
    let takesFocus: Bool
    let onNext: () -> Void
    let onMove: (Int) -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RoutineLabelled(title: "Question") {
                LimitedField(label: "Question", placeholder: "Qu’est-ce que tu as lu ?", text: $question.text, limit: OwnQuestion.textLimit, id: "question-text")
                    .focused(field, equals: .text(question.id)).onSubmit(onNext)
                    // Asked in the turn it appears, SwiftUI drops it (`takesKeyboardWhenShown`).
                    .onAppearWhenShown {
                        guard takesFocus else { return }
                        DispatchQueue.main.async { field.wrappedValue = .text(question.id); FieldCursor.toTheEnd() }
                    }
            }
            RoutineLabelled(title: "Type de réponse") {
                BlocageMenu(title: question.kind.title, label: "Type de réponse") {
                    ForEach(OwnQuestion.Kind.allCases, id: \.self) { kind in Button(kind.title) { question.kind = kind } }
                }.accessibilityIdentifier("question-kind")
            }
            details
            RoutineLabelled(title: "À quoi servira cette réponse ?") {
                LimitedField(label: "À quoi servira cette réponse ?", placeholder: "Facultatif", text: text(\.why), limit: OwnQuestion.whyLimit, id: "question-why").onSubmit(onNext)
            }
            QuestionMoves(index: index, count: count, onMove: onMove, onRemove: onRemove)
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
                RoutineLabelled(title: "Libellé bas") { LimitedField(label: "Libellé bas", placeholder: "Bas", text: text(\.low), limit: OwnQuestion.wordLimit) }
                RoutineLabelled(title: "Libellé haut") { LimitedField(label: "Libellé haut", placeholder: "Élevé", text: text(\.high), limit: OwnQuestion.wordLimit) }
            }
        case .choice, .multi:
            RoutineLabelled(title: "Choix") {
                ForEach(options.indices, id: \.self) { index in
                    HStack(spacing: 6) {
                        LimitedField(label: "Choix \(index + 1)", placeholder: "Choix \(index + 1)", text: option(index), limit: OwnQuestion.optionLimit, id: "question-option-\(index + 1)")
                            .focused(field, equals: .option(question.id, index)).onSubmit { afterOption(index) }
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
                RoutineLabelled(title: "Unité") { LimitedField(label: "Unité", placeholder: "heures", text: text(\.unit), limit: OwnQuestion.unitLimit) }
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
            values[index] = value; question.options = values
        }
    }
    /// Return in a choice: the next one, or a new one after the last.
    private func afterOption(_ index: Int) {
        if index + 1 >= options.count {
            guard !OwnQuestion.trim(options[index]).isEmpty, options.count < OwnQuestion.optionCount.upperBound else { return onNext() }
            question.options = options + [""]
        }
        DispatchQueue.main.async { field.wrappedValue = .option(question.id, index + 1) }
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
