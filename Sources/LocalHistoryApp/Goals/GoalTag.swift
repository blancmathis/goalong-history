#if os(macOS)
import SwiftUI

/// The name of a goal on another page: a click opens it. Without `open`, it is only said.
struct GoalTag: View {
    let name: String
    /// The point before the name, in the colour of its side. Nil: no point.
    var side: GoalSide?
    /// The other goals: « +2 ».
    var more = 0
    /// Nil: the place given by the page is the limit, and a short name takes no more than its own width.
    var maximumWidth: CGFloat? = 260
    var open: (() -> Void)?

    var body: some View {
        if let open {
            Button(action: open) { label }.buttonStyle(HomeRowButtonStyle(radius: 5))
                .help("Ouvrir « \(name) »").accessibilityLabel("Ouvrir l’objectif « \(name) »")
        } else {
            label.accessibilityElement(children: .ignore).accessibilityLabel("Objectif « \(name) »")
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            if let side { Circle().fill(side.tone).frame(width: 7, height: 7) }
            Text(name).homeText(12, .medium, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
            if more > 0 { Text("+\(more)").homeText(12, HomeTheme.muted).fixedSize() }
        }
        .padding(.horizontal, 9).frame(height: 23).background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.chip))
        .frame(maxWidth: maximumWidth, alignment: .leading)
    }
}
#endif
