#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// A page whose source cannot be read yet, in the new interface: what is missing, and one button. Goalong checks again by
/// itself when the member comes back from macOS; the repair steps wait behind « Ça ne marche toujours pas ? ».
@MainActor struct SourceAccessMissing: View {
    let capability: GoalongCapability
    let status: SourceAccessStatus
    let onCheck: () -> Void
    @State var helps = false

    var body: some View {
        GeometryReader { area in
            let layout = HomeLayout(width: area.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title).homeText(20, .medium, tracking: -0.4, HomeTheme.strong).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(step).homeText(13, HomeTheme.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    Button(status.actionTitle) {
                        guard status.hasSettingsAction else { onCheck(); return }
                        PermissionRecovery.rememberSetup(capability)
                        SourceAccessService.openAccess(status)
                    }
                    .buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("source-access-action")
                    Text("Rien n’est perdu, et tes choix n’ont pas changé.").homeText(12, HomeTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if status.hasSettingsAction {
                        GoalongDisclosureGroup("Ça ne marche toujours pas ?", isExpanded: $helps) {
                            VStack(alignment: .leading, spacing: 14) {
                                Button("Vérifier encore", action: onCheck).buttonStyle(HomeSecondaryButtonStyle())
                                if status.isMacPermission { PermissionRecoveryView(status: status, capability: capability) }
                            }
                            .padding(.top, 10)
                        }
                        .font(.system(size: 12, weight: .medium)).padding(.top, 6)
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: HomeLayout.column, alignment: .leading)
                .padding(.horizontal, layout.margin).padding(.top, layout.top).padding(.bottom, 50)
                .frame(maxWidth: .infinity)
            }
        }
        .background(HomeTheme.canvas)
        .accessibilityIdentifier("source-access-missing")
    }

    private var title: String {
        switch capability {
        case .appleScreenTime: return "Goalong ne peut pas encore lire ton temps d’écran"
        case .aiConversations: return "Goalong ne peut pas encore lire tes conversations"
        case .localComputerHistory: return "Goalong ne voit pas encore ton activité"
        default: return "Goalong ne peut pas encore lire cette source"
        }
    }

    /// One thing to do. The name is the one macOS shows in its list.
    private var step: String {
        let app = PermissionSetupCopy.macOSListName(), back = "Si macOS propose « Quitter et rouvrir », accepte : Goalong reviendra ici."
        switch status {
        case .fullDiskAccess: return "Allume \(app) dans « Accès complet au disque », puis reviens ici. \(back)"
        case .accessibility: return "Allume \(app) dans « Accessibilité », puis reviens ici."
        case .inputMonitoring: return "Allume \(app) dans « Surveillance de l’entrée », puis reviens ici. \(back)"
        case .screenTimeSetup: return "Allume « Activité des apps et des sites web » dans les réglages Temps d’écran de ton Mac, puis reviens ici."
        case .ready: return "L’accès est prêt."
        case .unavailable(let message): return tu(message)
        }
    }
}
#endif
