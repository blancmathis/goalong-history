#if os(macOS)
import LocalHistoryCore
import SwiftUI

extension CheckinQuestion {
    /// Neutral questions have no colour of their own.
    var tone: Color { if case .own(let own) = form, own.theme == .neutral { return HomeTheme.soft }; return side.tone }
}

/// The answer to a question the person wrote: its choices, a line, several lines, a number, an hour.
struct OwnAnswerView: View {
    @Binding var run: CheckinRun
    let question: OwnQuestion
    /// After a click that is the whole answer.
    var onChoose: (() -> Void)?
    let onSubmit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        switch question.kind {
        case .scale:
            CheckinScale(run: $run, count: question.steps ?? 5, numbers: question.numbers == true, low: question.low ?? "Bas", high: question.high ?? "Élevé", onChoose: onChoose)
        case .choice, .multi, .yesno: choices
        case .text: written("Écris ta réponse…")
        case .long: long
        case .number:
            unit(line("\(OwnQuestion.words(question.min ?? 0)) – \(OwnQuestion.words(question.max ?? 100))"), question.unit)
        case .duration: unit(line("0"), "minutes")
        case .time: unit(line("07:30"), nil)
        }
    }

    private var given: String? { if case .text(let value)? = run.answer { return value }; return nil }
    private var text: Binding<String> {
        Binding { given ?? "" } set: { run.give(.text($0)) }
    }
    private func line(_ placeholder: String) -> some View {
        BlocageField(label: question.text, placeholder: placeholder, text: text, size: 17, weight: .medium, height: 44, radius: 8)
            .focused($focused).onSubmit(onSubmit).takesKeyboardWhenShown($focused).id(question.id)
            .accessibilityIdentifier("checkin-text")
    }
    private func written(_ placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CheckinField(label: question.text, placeholder: placeholder, text: text)
                .focused($focused).onSubmit(onSubmit).takesKeyboardWhenShown($focused, atEnd: true).id(question.id)
                .accessibilityIdentifier("checkin-text")
            length
        }
    }
    private var length: some View { CheckinLengthLine(text: text.wrappedValue, limit: OwnQuestion.longLimit) }
    private func unit(_ field: some View, _ unit: String?) -> some View {
        HStack(spacing: 12) {
            field.frame(width: 170)
            if let unit { Text(unit).homeText(14, HomeTheme.soft).accessibilityHidden(true) }
        }
    }
    private var long: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) { TextField("", text: text, axis: .vertical).textFieldStyle(.plain).homeText(14, HomeTheme.ink).lineSpacing(4).lineLimit(4...10)
            .overlay(alignment: .topLeading) {
                if text.wrappedValue.isEmpty { Text("Écris ce qui te vient…").homeText(14, HomeTheme.faint).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(12).background(shape.fill(HomeTheme.card)).overlay(shape.strokeBorder(HomeTheme.border, lineWidth: 1))
            .focused($focused).takesKeyboardWhenShown($focused, atEnd: true).id(question.id)
            .accessibilityLabel(question.text).accessibilityIdentifier("checkin-long")
            length
        }
    }

    // MARK: Choices

    private static let other = "Autre…"
    private var picked: [String] { if case .picks(let values)? = run.answer { return values }; return given.map { [$0] } ?? [] }
    /// « Autre… » is chosen, even while nothing is written.
    private var isOther: Bool { question.other == true && given.map { !question.choices.contains($0) } == true }

    static func columns(_ count: Int) -> Int { [2, 4].contains(count) ? 2 : 3 }
    private var values: [String] { question.choices + (question.kind == .choice && question.other == true ? [Self.other] : []) }
    /// 1 to 9, as on a scale; not while « Autre… » is being written, where a digit is a digit.
    private func key(_ value: String) -> KeyboardShortcut? {
        guard !isOther, let index = values.firstIndex(of: value), index < 9 else { return nil }
        return KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
    }
    private var choices: some View {
        let values = values
        let columns = Self.columns(values.count), rows = stride(from: 0, to: values.count, by: columns).map { Array(values[$0..<min($0 + columns, values.count)]) }
        return VStack(spacing: 10) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(row, id: \.self, content: choice)
                    ForEach(row.count..<columns, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1).accessibilityHidden(true) }
                }.fixedSize(horizontal: false, vertical: true)
            }
            if isOther { written("Autre chose…").padding(.top, 4) }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(question.text)
    }
    private func choice(_ value: String) -> some View {
        let on = value == Self.other ? isOther : picked.contains(value) && !isOther, shape = RoundedRectangle(cornerRadius: 8, style: .continuous), tone = run.question.tone
        return Button { choose(value) } label: {
            Text(value).homeText(14, .medium, HomeTheme.ink).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 14).frame(maxWidth: .infinity, minHeight: 54, maxHeight: .infinity)
                .background(shape.fill(on ? tone.opacity(0.15) : HomeTheme.card))
                .overlay(shape.strokeBorder(on ? HomeTheme.ink : HomeTheme.border, lineWidth: on ? 1.5 : 1)).contentShape(shape)
        }
        .buttonStyle(.plain).keyboardShortcut(key(value)).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("checkin-choice")
    }
    private func choose(_ value: String) {
        if question.kind == .multi {
            run.give(.picks(picked.contains(value) ? picked.filter { $0 != value } : picked + [value]))
        } else if value == Self.other { if !isOther { run.give(.text("")) } } else { run.give(.text(value)); onChoose?() }
    }
}
#endif
