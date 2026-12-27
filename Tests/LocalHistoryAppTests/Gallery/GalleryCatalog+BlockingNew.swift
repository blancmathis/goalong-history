#if os(macOS)
import AppKit
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C7: the cover over an app, in the new interface. The other covers are in « accueil/habit-… ».
extension GalleryCatalog {
    static var blockingNewEntries: [GalleryEntry] {
        func cover(_ name: String, _ lock: BlockLock, returnName: String?) -> GalleryEntry {
            panel("ecran-bloque/couverture-\(name)", width: 1_240, height: 900, clock: .injected) { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
                return AnyView(CoveredAppShield(presentation: CoveredAppPresentation(
                    appName: "Musique", bundleIdentifier: "com.apple.Music", listName: "Distractions",
                    end: GalleryFixtures.blockingNow.addingTimeInterval(46 * 60), lock: lock, returnName: returnName)))
            }
        }
        return [cover("libre", .free, returnName: "Notes"), cover("verrouillee", .locked, returnName: nil)]
    }
}
#endif
