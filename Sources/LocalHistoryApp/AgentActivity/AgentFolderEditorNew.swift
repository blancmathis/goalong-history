#if os(macOS)
import AgentActivity
import LocalHistoryCore
import SwiftUI

/// « Modifier » on a folder of conversations, in the new interface. Same five choices as the old sheet.
struct AgentFolderEditorNew: View {
    private let initial: AgentWatchedFolder
    private let onSave: (AgentWatchedFolder) -> Void
    private let onCancel: () -> Void
    @State private var draft: AgentWatchedFolder

    init(folder: AgentWatchedFolder, onSave: @escaping (AgentWatchedFolder) -> Void, onCancel: @escaping () -> Void) {
        initial = folder; self.onSave = onSave; self.onCancel = onCancel
        _draft = State(initialValue: folder)
    }

    private var isNamed: Bool { !draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Modifier le dossier").homeText(16, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Text(draft.path).homeText(12, HomeTheme.muted).lineLimit(2).truncationMode(.middle).textSelection(.enabled).help(draft.path)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Nom").homeText(12, HomeTheme.muted).accessibilityHidden(true)
                BlocageField(label: "Nom du dossier", placeholder: "Nom du dossier", text: $draft.displayName)
                if !isNamed { Text("Donne un nom au dossier pour l’enregistrer.").homeText(12, HomeTheme.error) }
            }
            SourceLines {
                line("Outil") {
                    BlocageMenu(title: draft.provider.frenchName, label: "Outil") {
                        ForEach(AgentProvider.allCases) { provider in Button(provider.frenchName) { draft.provider = provider } }
                    }
                }
                HomeLine()
                line("À lire") {
                    BlocageMenu(title: draft.captureMode.frenchName, label: "À lire") {
                        ForEach(AgentCaptureMode.allCases) { mode in Button(mode.frenchName) { draft.captureMode = mode } }
                    }
                }
                HomeLine()
                line("Suivre ce dossier") { SettingsSwitch("Suivre ce dossier", isOn: $draft.isEnabled, id: "agent-folder-enabled") }
                HomeLine()
                line("Lire aussi les sous-dossiers") { SettingsSwitch("Lire aussi les sous-dossiers", isOn: $draft.includeSubdirectories, id: "agent-folder-subfolders") }
            }
            Text(draft.captureMode == .everyFile
                 ? "Goalong lit sur place chaque fichier pris en charge. Jamais les coffres d’identifiants, les cookies, les clés privées ni les caches."
                 : "Goalong lit sur place les conversations, les journaux et les traces. Il ne les copie pas.")
                .homeText(12, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Annuler", action: onCancel).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                Button("Enregistrer") { onSave(draft) }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).disabled(!isNamed)
                    .accessibilityIdentifier("agent-folder-save")
            }
        }
        .padding(24).frame(width: 480).fixedSize(horizontal: false, vertical: true)
        .background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .goalongDismissOnOutsideClick(isDirty: { draft != initial }, onCancel: onCancel)
        .accessibilityElement(children: .contain).accessibilityIdentifier("agent-folder-sheet")
    }

    private func line<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(title).homeText(13, .medium, HomeTheme.ink)
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 14).frame(minHeight: 46)
    }
}
#endif
