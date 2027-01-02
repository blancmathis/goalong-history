#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// The file is chosen here, for the three ways in. The tests answer themselves: no panel opens there.
@MainActor enum WelcomeSetupPanel {
    static var pick: (@escaping (URL) -> Void) -> Void = { done in
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false; panel.allowedContentTypes = [.json]
        panel.message = "Choisis le fichier JSON de tes réponses. Rien ne change avant ton accord."; panel.prompt = "Choisir"
        let end = { (answer: NSApplication.ModalResponse) in if answer == .OK, let url = panel.url { done(url) } }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window.attachedSheet ?? window, completionHandler: end) } else { panel.begin(completionHandler: end) }
    }
}

/// Everything the file changes, before one button.
struct WelcomeSetupSheet: View {
    @ObservedObject var model: WelcomeSetupModel
    let onPick: () -> Void
    let onAccess: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: title, onClose: onClose).padding(.horizontal, 24).padding(.top, 22)
            switch model.phase {
            case .reading: words("Je lis le fichier.").padding(.bottom, 20)
            case .failed(let text): failed(text)
            case .choose: choose
            case .plan(let person, let plan): change(person, plan)
            case .placed: placed
            }
        }
        .frame(width: 560).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier("welcome-setup")
    }

    private var title: String {
        switch model.phase {
        case .reading: return "Mettre en place depuis un fichier"
        case .failed: return "Ce fichier ne marche pas"
        case .choose: return "Qui es-tu ?"
        case .plan(_, let plan): return plan.isEmpty ? "Rien à changer" : "Ce qui va changer"
        case .placed: return "C’est en place"
        }
    }
    private func words(_ text: String) -> some View {
        Text(text).homeText(13, HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24).padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func foot<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack(spacing: 10) { buttons() }.padding(.horizontal, 24).padding(.vertical, 20)
    }

    private func failed(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            words(text + WelcomeSetup.untouched).accessibilityIdentifier("welcome-setup-refusal")
            foot {
                Button("Fermer", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                Spacer(minLength: 12)
                Button("Choisir un autre fichier", action: onPick).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("welcome-setup-pick")
            }
        }
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 0) {
            words("Il y a \(FrenchCount.count(model.people.count, "personne", "personnes")) dans ce fichier. Choisis celle qui utilise ce Mac.").padding(.bottom, 12)
            GoalongSheetScroll(cap: 380) {
                VStack(spacing: 0) {
                    ForEach(Array(model.people.enumerated()), id: \.offset) { index, person in
                        if index > 0 { HomeLine() }
                        Button { model.pick(person) } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(person.firstName ?? "Sans prénom").homeText(14, .medium, HomeTheme.ink).lineLimit(1)
                                    Text("\(FrenchCount.count(person.goals.count, "objectif", "objectifs")), \(FrenchCount.count(person.rules.count, "règle", "règles"))").homeText(12, HomeTheme.muted)
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(height: 54).contentShape(Rectangle())
                        }
                        .buttonStyle(HomeRowButtonStyle(spread: 10)).accessibilityIdentifier("welcome-setup-person-\(index)")
                    }
                }.padding(.horizontal, 24)
            }
            foot {
                Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                Spacer(minLength: 12)
            }
        }
    }

    private func change(_ person: WelcomeReply, _ plan: WelcomeSetupPlan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            words(plan.isEmpty ? "Ce fichier ne change rien dans ton Goalong." : "Ce qui n’est pas dans cette liste reste comme c’est.").padding(.bottom, 8)
            GoalongSheetScroll(cap: 440) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(WelcomeSetupPlan.Part.allCases) { part in section(part, plan.words) }
                }
                .padding(.horizontal, 24).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = model.error {
                Text(error).homeText(13, HomeTheme.error).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24).padding(.top, 12).accessibilityIdentifier("welcome-setup-error")
            }
            foot {
                if model.people.count > 1 {
                    Button("Une autre personne") { model.chooseAgain() }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                }
                Button(plan.isEmpty ? "Fermer" : "Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction).accessibilityIdentifier("welcome-setup-cancel")
                Spacer(minLength: 12)
                if plan.isEmpty {
                    Button("Voir les accès", action: onAccess).buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("welcome-setup-access")
                } else {
                    Button("Mettre en place") { model.confirm() }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("welcome-setup-confirm")
                }
            }
        }
    }
    @ViewBuilder private func section(_ part: WelcomeSetupPlan.Part, _ words: WelcomeSetupPlan.Words) -> some View {
        let entries = words.entries.filter { $0.part == part }, notes = words.notes[part] ?? []
        if !entries.isEmpty || !notes.isEmpty {
            Text(part.title).homeText(13, .semibold, HomeTheme.ink).padding(.top, 16).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                if index > 0 { HomeLine() }
                line(entry)
            }
            ForEach(notes, id: \.self) { Text($0).homeText(13, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6) }
        }
    }
    private func line(_ entry: WelcomeSetupPlan.Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.title).homeText(14, .medium, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(entry.isNew ? "Nouveau" : "Modifié").homeText(12, HomeTheme.muted)
            }
            ForEach(Array(entry.changes.enumerated()), id: \.offset) { _, change in
                VStack(alignment: .leading, spacing: 1) {
                    if !change.label.isEmpty, change.before != nil { Text(change.label).homeText(12, HomeTheme.muted) }
                    if let before = change.before { Text("Avant : \(before)").homeText(13, HomeTheme.muted) }
                    Text(after(change)).homeText(13, HomeTheme.body)
                }
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10).accessibilityElement(children: .combine)
    }

    private func after(_ change: WelcomeSetupPlan.Change) -> String {
        if change.before != nil { return "Après : \(change.after)" }
        return change.label.isEmpty ? change.after : "\(change.label) : \(change.after)"
    }

    private var placed: some View {
        VStack(alignment: .leading, spacing: 0) {
            words("Tes réponses, tes objectifs et tes règles sont là. Il reste les accès de macOS : ils se donnent à la main, un par un.")
            foot {
                Button("Plus tard", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                Spacer(minLength: 12)
                Button("Donner les accès", action: onAccess).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("welcome-setup-access")
            }
        }
    }
}
#endif
