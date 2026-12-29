#if os(macOS)
import SwiftUI

/// A first list of steps, for the three things the mock-up knows. It is offered under a round without steps, and changed
/// before it is added.
struct RoundReadyList: Equatable {
    /// « une app ».
    let what: String
    let words: Set<String>
    let steps: [String]

    static let all = [
        RoundReadyList(what: "une app", words: ["app", "apps", "appli", "applis", "application", "applications", "jeu", "jeux", "prototype", "prototypes", "saas", "site", "sites"],
                       steps: ["Choisir une idée, l’écrire en une phrase", "Dessiner les 3 écrans principaux", "Construire la première version", "La tester avec 3 personnes",
                               "Corriger ce qu’elles ont trouvé", "Faire l’icône et les captures d’écran", "Écrire la page de la boutique", "L’envoyer en validation", "En parler en ligne"]),
        RoundReadyList(what: "une vidéo", words: ["video", "videos", "youtube", "reel", "reels", "tiktok", "tiktoks", "podcast", "podcasts"],
                       steps: ["Trouver une idée et son titre", "Écrire le script", "La tourner", "La monter", "Faire la miniature qui donne envie de cliquer", "La publier",
                               "Répondre aux premiers commentaires"]),
        RoundReadyList(what: "un texte", words: ["newsletter", "newsletters", "article", "articles", "essai", "essais", "blog", "post", "posts"],
                       steps: ["Choisir un sujet", "Écrire le plan", "Écrire vite un premier jet", "En couper un tiers", "Le lire à voix haute", "Le publier"]),
    ]
    /// Its key in `Round.quiet`, beside the steps left as they are: a Goalong that does not know it keeps it.
    static let refused = "liste"

    static func matching(_ name: String) -> RoundReadyList? {
        let words = Set(name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .split { !$0.isLetter && !$0.isNumber }.map(String.init))
        return all.first { !$0.words.isDisjoint(with: words) }
    }
    static func offered(_ round: Round) -> RoundReadyList? { round.steps.isEmpty && round.quiet[refused] == nil ? matching(round.name) : nil }
    var title: String { "Une première liste pour \(what), si tu veux." }
}

/// One idea under the steps of a round: a sentence, what to do with it, and « × ».
struct RoundStrip<Acts: View>: View {
    let text: String
    var detail: String?
    let close: String
    let id: String
    let onClose: () -> Void
    @ViewBuilder let acts: () -> Acts

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(text).homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).homeText(12, HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            acts()
            Button(action: onClose) { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help(close).accessibilityLabel(close).accessibilityIdentifier(id)
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.canvas))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// The steps of a ready list, one field each. Nothing is added before the button.
struct RoundReadySheet: View {
    struct Line: Identifiable, Equatable {
        let id = UUID()
        var text: String
    }
    let round: Round
    @ObservedObject var center: RoundsCenter
    let onClose: () -> Void
    @State private var lines: [Line]
    @State private var refused = false
    private let first: [Line]

    init(round: Round, list: RoundReadyList, center: RoundsCenter, onClose: @escaping () -> Void) {
        self.round = round; self.center = center; self.onClose = onClose
        first = list.steps.map { Line(text: $0) }
        _lines = State(initialValue: first)
    }

    private var names: [String] { Round.lines(lines.map(\.text).joined(separator: "\n")) }

    var body: some View {
        RoutineSheetFrame(title: "Une première liste", id: "round-ready", isDirty: lines != first, onClose: onClose) {
            BlocageHelp("Change ce que tu veux. Goalong répartit ensuite les étapes sur \(RoundText.days(round.every)).")
            VStack(alignment: .leading, spacing: 8) {
                ForEach($lines) { $line in
                    let place = (lines.firstIndex { $0.id == line.id } ?? 0) + 1
                    HStack(spacing: 8) {
                        BlocageField(label: "Étape \(place)", placeholder: "Une étape", text: $line.text).accessibilityIdentifier("round-ready-\(place)")
                            .onChange(of: line.text) { if $0.count > Round.stepNameLimit { line.text = String($0.prefix(Round.stepNameLimit)) } }
                        Button { lines.removeAll { $0.id == line.id } } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                            .buttonStyle(HomeIconButtonStyle()).help("Retirer").accessibilityLabel("Retirer l’étape \(place)").accessibilityIdentifier("round-ready-remove-\(place)")
                    }
                }
            }
            Button("+ Ajouter une étape") { lines.append(Line(text: "")) }.buttonStyle(HomeLinkButtonStyle()).disabled(lines.count >= Round.stepLimit)
                .accessibilityIdentifier("round-ready-more")
            if refused { BlocageHelp("Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie.", error: true) }
        } foot: {
            Spacer(minLength: 0)
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
            Button(names.count > 1 ? "Ajouter ces \(names.count)" : "Ajouter") {
                refused = !center.add(names.joined(separator: "\n"), to: round.id)
                if !refused { onClose() }
            }
            .buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).disabled(names.isEmpty).accessibilityIdentifier("round-ready-add")
        }
    }
}

extension RoundsCenter {
    /// « Pas de liste »: it is not offered again for this round.
    func refuseList(_ id: UUID) {
        change { book in if let index = book.rounds.firstIndex(where: { $0.id == id }) { book.rounds[index].quiet[RoundReadyList.refused] = 1 } }
    }
}
#endif
