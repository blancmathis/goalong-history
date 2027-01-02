#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The three starts of the empty page « Blocage »: the sheet opens filled, nothing is written before « Enregistrer ».
enum BlocageStart: String, CaseIterable {
    case work, limit, morning

    var title: String {
        switch self {
        case .work: return "Heures de travail"
        case .limit: return "Limite par jour"
        case .morning: return "Matinée au calme"
        }
    }

    /// The same hours as the starts of the sheet with a sentence.
    var limits: BlocageLimits {
        var limits = BlocageLimits()
        switch self {
        case .work: limits.hours = [.init(weekdays: Set(1...5), start: 9 * 60, end: 18 * 60)]
        case .limit: limits.quota = 60
        case .morning: limits.hours = [.init(weekdays: Set(1...5), start: 8 * 60, end: 12 * 60)]
        }
        return limits
    }
}

/// « Blocage » without a rule: what to do first, like the first day of « Entraînement ».
struct BlocageFirstCard: View {
    let onNew: () -> Void
    let onStart: (BlocageStart) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Rien n’est bloqué pour l’instant").homeText(22, .semibold, tracking: -0.5, HomeTheme.strong)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("blocages-idle")
            Text("Choisis des apps ou des sites, puis quand les bloquer.")
                .homeText(13, HomeTheme.soft).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            Button("Nouvelle règle", action: onNew).buttonStyle(HomeMainButtonStyle()).padding(.top, 20).accessibilityIdentifier("blocages-first-rule")
            HStack(spacing: 14) {
                Text("Ou partir de").homeText(12, HomeTheme.muted)
                ForEach(BlocageStart.allCases, id: \.self) { start in
                    Button(start.title) { onStart(start) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("blocages-start-\(start.rawValue)")
                }
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain)
    }
}
#endif
