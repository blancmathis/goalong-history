#if os(macOS)
import SwiftUI

/// « Mes repères »: up to four figures for a day, all optional, empty at first.
@MainActor struct FoodTargetsSheet: View {
    @ObservedObject var journal: FoodJournal
    let onClose: () -> Void
    @State private var texts: [String]
    /// As they were at the opening.
    private let first: [String]
    @State private var refused = false

    private static let fields: [(name: String, unit: String, path: WritableKeyPath<FoodTargets, Int?>)] = [
        ("Énergie", "kcal", \.energy), ("Protéines", "g", \.protein), ("Glucides", "g", \.carbs), ("Fibres", "g", \.fiber)]

    init(journal: FoodJournal, onClose: @escaping () -> Void) {
        (self.journal, self.onClose) = (journal, onClose)
        first = Self.fields.map { field in journal.document.targets[keyPath: field.path].map(String.init) ?? "" }
        _texts = State(initialValue: first)
    }

    /// An empty line is no figure. Nil = this is not a whole number from 1 to 20 000.
    static func read(_ text: String) -> Int?? {
        let digits = text.filter { !$0.isWhitespace }
        guard !digits.isEmpty else { return .some(nil) }
        guard let value = Int(digits), (1...20_000).contains(value) else { return nil }
        return .some(value)
    }
    private var targets: FoodTargets? {
        var targets = FoodTargets()
        for (field, text) in zip(Self.fields, texts) {
            guard let value = Self.read(text) else { return nil }
            targets[keyPath: field.path] = value
        }
        return targets
    }

    var body: some View {
        VStack(spacing: 0) {
            BlocageSheetHeader(title: "Mes repères", onClose: onClose).padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 12) {
                BlocageHelp("Pour une journée. Goalong n’en propose aucun : mets ceux que tu connais déjà, laisse les autres vides.")
                ForEach(Array(Self.fields.enumerated()), id: \.offset) { index, field in
                    HStack(spacing: 10) {
                        Text(field.name).homeText(13, HomeTheme.ink).frame(width: 110, alignment: .leading).accessibilityHidden(true)
                        BlocageField(label: "\(field.name) par jour, en \(field.unit == "g" ? "grammes" : "kilocalories")", placeholder: "Aucun", text: $texts[index]).frame(width: 120)
                            .accessibilityIdentifier("food-target-\(index)")
                        Text(field.unit).homeText(13, HomeTheme.muted).accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 20)
            if refused {
                BlocageHelp(FoodJournal.unsaved, error: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.vertical, 10).background(HomeTheme.errorGround).accessibilityIdentifier("food-targets-refusal")
            }
            HomeLine()
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                if targets == nil { Text("Écris un nombre entier.").homeText(12, HomeTheme.muted).accessibilityIdentifier("food-targets-hint") }
                Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                Button("Enregistrer") {
                    guard let targets else { return }
                    if journal.set(targets) { onClose() } else { refused = true }
                }
                .buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).disabled(targets == nil)
                .accessibilityIdentifier("food-targets-save")
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 18)
        }
        .frame(width: BlockRuleEditor.sheetWidth).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .accessibilityElement(children: .contain).accessibilityIdentifier("food-targets-sheet")
        .goalongDismissOnOutsideClick(isDirty: { texts != first }, onCancel: onClose)
    }
}
#endif
