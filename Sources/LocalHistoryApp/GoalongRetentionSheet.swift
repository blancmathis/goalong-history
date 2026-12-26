#if os(macOS)
import SwiftUI
import LocalHistoryCore

@MainActor struct GoalongDeletionSheet: View {
    static let what = "Supprime l’activité de la période et ses résumés locaux. Les appels et l’activité de développement des jours concernés sont effacés pour la journée entière. La note du jour n’est effacée qu’avec tout l’historique. Les données déjà envoyées restent conservées."
    static func warning(everything: Bool) -> String {
        (everything ? "Cette action est irréversible. Les verdicts et corrections du classement du travail sont aussi effacés. " : "Cette action est irréversible. ")
            + "Les bilans ChatGPT des jours concernés sont aussi effacés, avec leur preuve locale. Les sceaux et reçus, les originaux Apple et IA, les exports et les copies distantes ne sont pas supprimés."
    }

    let model: DashboardViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var seconds = 600
    @State private var confirming = false
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Effacer l’historique").font(LHTheme.sheetTitleFont)
            Picker("Période", selection: $seconds) {
                Text("Les dix dernières minutes").tag(600)
                Text("La dernière heure").tag(3600)
                Text("Tout l’historique local").tag(0)
            }.pickerStyle(.radioGroup)
            Text(Self.what)
                .font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
            Divider()
            HStack {
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Effacer…", role: .destructive) { confirming = true }.buttonStyle(LHSecondaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }.padding(26).frame(width: 520).background(LHTheme.pageBackground)
        .alert("Confirmer la suppression ?", isPresented: $confirming) {
            Button("Annuler", role: .cancel) {}
            Button("Effacer sur ce Mac", role: .destructive) {
                model.deleteDetails(since: seconds == 0 ? nil : Date().addingTimeInterval(-Double(seconds)))
                dismiss()
            }
        } message: { Text(Self.warning(everything: seconds == 0)) }
    }
}
#endif
