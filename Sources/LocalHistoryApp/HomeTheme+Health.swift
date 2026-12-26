#if os(macOS)
import SwiftUI

/// The blue of health: Entraînement and Bonnes pratiques. Never lime there, except in Otto.
extension HomeTheme {
    static let health = HomeTone(0x8FCBF2, 0x74B9EA, high: (0x2F7FB5, 0xA9D9F7)).color
    static let onHealth = Color(nsColor: LHTheme.rgb(0x111111))
    /// A dot of proof that is not reached.
    static let proofOff = HomeTone(0xD4D4D4, 0x3A3A3A, high: (0x9A9A9A, 0x707070)).color
}
#endif
