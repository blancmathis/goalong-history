#if os(macOS)
import SwiftUI

/// What « Strict » asks to retype. The text is shown in groups of five: the spaces are for the eye, so typing them or not
/// changes nothing (typed as shown, the copy used to be refused). The engines compare the whole text, as before.
enum StrictRetype {
    /// Drawn hidden until the text is there, so the window has its full height from its first layout.
    static let blank = String(repeating: "m", count: 120)

    /// The new content of the field, or nil: a jump of several characters is a paste, refused.
    static func accept(_ value: String, over typed: String) -> String? {
        let clean = value.filter { !$0.isWhitespace }
        return clean.count <= typed.count + 1 ? clean : nil
    }

    static func matched(_ typed: String, in text: String) -> Int { zip(text, typed).prefix { $0 == $1 }.count }
    static func isDone(_ typed: String, of text: String) -> Bool { !text.isEmpty && typed == text }

    /// « 36 sur 120 », or how many letters to erase to get back on the text.
    static func status(_ typed: String, of text: String) -> String {
        let good = matched(typed, in: text), wrong = typed.count - good
        if wrong > 0 { return wrong == 1 ? "Faute : efface la dernière lettre" : "Faute : efface \(wrong) lettres" }
        return "\(good) sur \(text.count)"
    }

    static func groups(_ value: String, matched: Int, done: Color = HomeTheme.faint, left: Color = HomeTheme.ink) -> AttributedString {
        var result = AttributedString()
        for (index, character) in value.enumerated() {
            if index > 0, index % 5 == 0 { result.append(AttributedString(index % 30 == 0 ? "\n" : " ")) }
            var part = AttributedString(String(character))
            part.foregroundColor = index < matched ? done : left
            result.append(part)
        }
        return result
    }
}

/// The text to copy, whole, and its field. The caller owns the focus.
struct StrictRetypeField<Focus: Hashable>: View {
    let text: String
    let words: String
    @Binding var typed: String
    let focus: FocusState<Focus?>.Binding
    let field: Focus

    private var isWrong: Bool { typed.count > StrictRetype.matched(typed, in: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BlocageHelp(words)
            Text(StrictRetype.groups(text.isEmpty ? StrictRetype.blank : text, matched: StrictRetype.matched(typed, in: text)))
                .font(.system(size: 14, design: .monospaced)).lineSpacing(5)
                // Every line of the text, whatever the height the window opens at: only the first one used to show.
                .fixedSize(horizontal: false, vertical: true).opacity(text.isEmpty ? 0 : 1)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.chip)).textSelection(.disabled)
                .accessibilityIdentifier("blocking-typing-text")
            TextField("", text: Binding(get: { typed }, set: { if let next = StrictRetype.accept($0, over: typed) { typed = next } }))
                .textFieldStyle(.plain).font(.system(size: 14, design: .monospaced)).foregroundStyle(HomeTheme.ink).focused(focus, equals: field)
                .padding(.horizontal, 12).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isWrong ? HomeTheme.error : focus.wrappedValue == field ? HomeTheme.lineStrong : HomeTheme.border, lineWidth: 1))
                .accessibilityLabel("Recopie ici").accessibilityIdentifier("blocking-typing-field")
            Text(StrictRetype.status(typed, of: text.isEmpty ? StrictRetype.blank : text))
                .homeText(12, isWrong ? HomeTheme.error : HomeTheme.muted).monospacedDigit().accessibilityIdentifier("blocking-typing-status")
        }
    }
}
#endif
