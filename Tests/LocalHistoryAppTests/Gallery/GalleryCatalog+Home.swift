#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage: the new interface, its menu and « Accueil ».
extension GalleryCatalog {
    static var homeEntries: [GalleryEntry] {
        [
            dashboard("accueil/semaine", section: .home, sizes: [.window], fixture: .classified,
                      prepare: { $0.defaults.set(true, forKey: GoalongNewInterface.key) }),
        ]
    }
}
#endif
