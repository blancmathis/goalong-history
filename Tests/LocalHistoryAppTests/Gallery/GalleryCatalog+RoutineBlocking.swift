#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage E2: a routine that blocks lists until it is done. The setting, the page « Blocage », the two screens.
extension GalleryCatalog {
    static var routineBlockingEntries: [GalleryEntry] {
        let F = GalleryFixtures.self
        /// The morning of 7 h 20 on a day of the routine, the first list and the videos held until 9 h.
        func make(_ ctx: GalleryContext, at now: Date = GalleryClock.at(7, 20), on: Bool = true, module: Bool = true, lists: Bool = true) throws -> (RoutinesCenter, BlockingController) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            var social = F.socialList; social.quotaMinutesPerDay = nil; social.earn = nil; social.triggers = nil; social.breaks = nil; social.program = BlockProgram()
            var video = F.videoList; video.program = BlockProgram(); video.breaks = nil; video.quotaMinutesPerDay = nil
            let center = try GalleryRoutines.routines(.full, now: now, block: on ? RoutineBlock(lists: [social.id, video.id]) : nil)
            RoutinesCenter.gallery = center
            let blocking = BlockingController(document: BlockingDocument(lists: lists ? [social, video, F.focusList] : []), clock: { now },
                                              continuous: { now.timeIntervalSince1970 }, runningApps: F.noApps)
            blocking.routineRules = { [weak center] in center?.blockRules ?? [] }
            blocking.refresh()
            RoutineBlockLinks.gallery = RoutineBlockLinks(lists: { module ? blocking.lists : nil }, openBlocage: {})
            ctx.cleanups.append { RoutinesCenter.gallery = nil; RoutineBlockLinks.gallery = nil; GoalongNewInterface.currentOverride = nil }
            return (center, blocking)
        }
        func sheet(_ id: String, themes: [GalleryTheme] = GalleryTheme.standard, on: Bool = true, module: Bool = true, lists: Bool = true) -> GalleryEntry {
            panel("routine-bloque/" + id, width: 480, themes: themes, clock: .injected) { ctx in
                let (center, _) = try make(ctx, on: on, module: module, lists: lists)
                return AnyView(RoutineSheetView(sheet: .edit(center.routines[0]), center: center) {})
            }
        }
        func page(_ id: String, at now: Date, width: CGFloat = 1_000, stopped: Bool = false) -> GalleryEntry {
            panel("routine-bloque/" + id, width: width, height: 700, clock: .injected) { ctx in
                let (center, blocking) = try make(ctx, at: now)
                if stopped { blocking.stop(center.routines[0].id) }
                return AnyView(BlocagePageNew(blocking: blocking, braise: nil, focus: nil, now: now))
            }
        }
        /// The third step of seven, as in the mock-up.
        func offer(_ center: RoutinesCenter, _ blocking: BlockingController) -> BlockScreenOffer {
            let routine = center.routines[0]
            center.keep(RoutinePlace(routineID: routine.id, day: center.rules.today, minute: 430, spent: 90,
                                     results: routine.steps.prefix(2).map { .init(id: $0.id, name: $0.name, by: .you) }))
            blocking.refresh()
            return BlockScreenOffer(listID: blocking.lists[0].id, routine: blocking.routineOffer(listID: blocking.lists[0].id))
        }
        return [
            sheet("fiche", themes: GalleryTheme.withContrast), sheet("fiche-eteinte", on: false), sheet("fiche-sans-liste", on: false, lists: false),
            sheet("fiche-module-eteint", on: false, module: false),
            // Turned on at 7 h 20: nothing starts today.
            panel("routine-bloque/reglage-demain", width: 432, clock: .injected) { ctx in
                let (center, blocking) = try make(ctx, on: false)
                var draft = center.routines[0]
                draft.block = RoutineBlock(lists: [blocking.lists[0].id])
                return AnyView(RoutineBlockSection(draft: .constant(draft), center: center, hourIsRight: .constant(true), onClose: {}).padding(24).background(HomeTheme.card))
            },
            page("page", at: GalleryClock.at(7, 20)), page("page-836", at: GalleryClock.at(7, 20), width: 836), page("page-avant", at: GalleryClock.at(21, 0)),
            page("page-arretee", at: GalleryClock.at(7, 20), stopped: true),
            panel("routine-bloque/site", width: 1_240, height: 900, themes: GalleryTheme.withContrast, clock: .injected) { ctx in
                let now = GalleryClock.at(7, 20), (center, blocking) = try make(ctx, at: now), screen = offer(center, blocking)
                return AnyView(BlockedSiteVeil(presentation: BlockingVeilPresentation(
                    reason: .site("youtube.com"), listName: "Vidéos", start: GalleryClock.at(7, 0), end: GalleryClock.at(9, 0), lock: .free, screen: screen), now: now, onNote: {}))
            },
            panel("routine-bloque/app", width: 1_240, height: 900, clock: .injected) { ctx in
                let now = GalleryClock.at(7, 20), (center, blocking) = try make(ctx, at: now), screen = offer(center, blocking)
                return AnyView(CoveredAppShield(presentation: CoveredAppPresentation(appName: "Musique", bundleIdentifier: "com.apple.Music", listName: "Distractions",
                                                                                      end: GalleryClock.at(9, 0), lock: .free, returnName: "Notes", screen: screen)))
            },
            panel("routine-bloque/barre", width: 392, clock: .injected) { ctx in
                let (center, blocking) = try make(ctx)
                let model = menuBarModel(ctx)
                model.light = ctx.keep(GalleryLamps())
                model.prepared = ctx.keep(PreparedSessionStore(defaults: ctx.defaults))
                let block = blocking.activeBlocks[0]
                model.live = [.init(id: block.id.uuidString, title: "Bloque Réseaux sociaux et Vidéos",
                                    detail: MenuBarPanelModel.routineDetail(center.blockRules[0].title, end: block.end), lock: .free, stop: .page)]
                model.room = .today
                return AnyView(MenuBarPanelView(model: model))
            },
        ]
    }
}
#endif
