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
                    end: GalleryFixtures.blockingNow.addingTimeInterval(46 * 60), lock: lock, returnName: returnName,
                    // « Libre »: its way out in one click is in sight (D74).
                    screen: BlockScreenOffer(listID: GalleryFixtures.socialID, freeStop: lock == .free))))
            }
        }
        /// Otto at the moments of his gesture and of his moods, as the mock-up draws them. The gallery itself shows less motion.
        func otto(_ name: String, _ moments: [(OttoMask.Mood, Bool, Double)]) -> GalleryEntry {
            panel("ecran-bloque/otto-\(name)", width: 900, clock: .injected) { _ in
                AnyView(VStack(spacing: 0) {
                    ForEach(Array(stride(from: 0, to: moments.count, by: 4)), id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(Array(moments[row..<min(row + 4, moments.count)].enumerated()), id: \.offset) { _, moment in
                                OttoMaskDrawing(frame: OttoMask.frame(moment.0, gesture: moment.1, at: moment.2)).frame(width: 225, height: 250)
                            }
                        }
                    }
                }
                .frame(width: 900, alignment: .leading).background(HomeTheme.canvas))
            }
        }
        func freeze(_ name: String, passed: Double) -> GalleryEntry {
            panel("ecran-bloque/tout-le-mac-\(name)", width: 1_240, height: 900, clock: .injected) { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
                let now = GalleryFixtures.blockingNow, start = now.addingTimeInterval(-passed * 7_200)
                return AnyView(FrozenMacShield(freeze: BlockFreeze(start: start, end: start.addingTimeInterval(7_200), mode: .shield), now: now))
            }
        }
        return [otto("geste", [0.3, 1.2, 1.78, 2.6, 3.4, 4.6, 5.3, 5.9].map { (.stop, true, $0) }),
                otto("humeurs", [(.stop, false, 0.35), (.stop, false, 0.8), (.stop, false, 5), (.tired, false, 1.15), (.tired, false, 2.35), (.tired, false, 8.3),
                                 (.focus(done: 0.34), false, 2.9), (.focus(done: 1), false, 10.75)]),
                freeze("debut", passed: 0.05), freeze("tiers", passed: 0.34),
                cover("libre", .free, returnName: "Notes"), cover("verrouillee", .locked, returnName: nil)]
    }
}
#endif
