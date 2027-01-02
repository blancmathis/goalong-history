#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Fichier signé » of the new interface: what the file shows of each app and site, then the button that makes it.
extension SharePage {
    var signedFilePage: some View {
        GeometryReader { area in
            let layout = HomeLayout(width: area.size.width)
            VStack(alignment: .leading, spacing: 16) {
                signedFileHeader
                VStack(alignment: .leading, spacing: 4) {
                    Text("Choisis ce que le fichier montre de chaque app et de chaque site.").homeText(13, HomeTheme.body)
                    Text("Ces choix servent aussi aux prochains partages. Le choix d’un site passe avant celui du navigateur. « Afficher le nom » montre le nom du site, jamais la page ni son adresse.")
                        .homeText(12, HomeTheme.muted)
                    if !snapshotStore.snapshot.trackedUsage.isEmpty {
                        Text(counts).homeText(12, .medium, HomeTheme.soft).monospacedDigit().padding(.top, 4)
                    }
                }
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                UsageRulesList(model: model, showsDefaultRule: true, recordingEnabled: consents.isEnabled(.localComputerHistory),
                               isNarrow: layout.isNarrow)
                    .frame(maxHeight: .infinity)
                signedFileBar
            }
            .frame(maxWidth: HomeLayout.column, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, layout.margin).padding(.top, layout.top).padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(HomeTheme.canvas)
        .accessibilityIdentifier("signed-file-page")
    }

    private var counts: String {
        [(SharingVisibility.identity, "Nom affiché"), (.categoryOnly, "Catégorie seulement"), (.hidden, "Masqué")]
            .map { "\($0.1) : \(count(for: $0.0))" }.joined(separator: " · ")
    }

    private var signedFileHeader: some View {
        HStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Fichier signé").homeText(26, .medium, tracking: -0.6, HomeTheme.strong).lineLimit(1).accessibilityAddTraits(.isHeader)
                // Never « Enregistré » while recording is off.
                if consents.isEnabled(.localComputerHistory) { Text("Enregistré sur ce Mac").homeText(13, HomeTheme.muted).lineLimit(1) }
            }
            Spacer(minLength: 8)
            DateSelectionControl(date: navigationStore.selectedDay, onChange: model.selectDay,
                                 earliest: snapshotStore.snapshot.availableDays.min())
            Button { model.refreshEverything() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(HomeIconButtonStyle()).disabled(snapshotStore.isRefreshing)
                .help("Actualiser").accessibilityLabel("Actualiser")
        }
        .frame(height: HomeLayout.titleHeight)
    }

    private var signedFileBar: some View {
        let proof = proof, needsRecording = proof.action == .openRecordingSettings
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(proof.canExport ? "Prêt à créer le fichier" : tu(proof.title)).homeText(13, .medium, HomeTheme.ink)
                Text(tu(proof.detail)).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("share-proof-status")
            Spacer(minLength: 12)
            switch proof.action {
            case .openRecordingSettings?:
                Button("Ouvrir les réglages") { model.openRecordingSettings() }.buttonStyle(HomeMainButtonStyle())
                    .accessibilityLabel(Self.openRecordingSettingsAccessibilityLabel)
            case .reportProblem?:
                Button("Signaler un problème…") { model.openDiagnostics() }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
            case nil:
                EmptyView()
            }
            // One black button: while recording is off, the way forward is the settings.
            if needsRecording { createFile.buttonStyle(HomeSecondaryButtonStyle(tall: true)) } else { createFile.buttonStyle(HomeMainButtonStyle()) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: UsageRulesList.exportBarHeight)
        .background(HomeTheme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1).allowsHitTesting(false))
    }

    private var createFile: some View {
        Button("Créer le fichier") { model.exportSharePackage() }
            .disabled(!proof.canExport || alertStore.isExportingShare)
            .help(proof.canExport ? "" : tu(proof.detail))
    }
}
#endif
