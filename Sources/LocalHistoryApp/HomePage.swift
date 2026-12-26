#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Accueil », the first page of the new interface.
struct HomePage: View {
    let model: DashboardViewModel

    var body: some View {
        ScrollView {
            HStack(alignment: .center) {
                Text("Accueil").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
            }
            .frame(maxWidth: 1_280).padding(.horizontal, 48).padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
        .background(HomeTheme.canvas)
    }
}
#endif
