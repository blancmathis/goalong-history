#if os(macOS)
import AppKit
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage E1: a pause that stops the timer, and the choice in Blocage. Prefix `pause-minuteur/`.
extension GalleryCatalog {
    static var pauseTimerEntries: [GalleryEntry] {
        let F = GalleryFixtures.self
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
        }
        let policy = PausePolicy(budgetMinutes: 10, maxPauseMinutes: 5, stopsTimer: true)
        /// 85 min from 09:20 over « Jeux », stopped by a pause of five minutes.
        @MainActor func stopped() throws -> HomeModel.Gallery {
            let gallery = try GalleryHomeFixtures.make(.session, start: { focus, blocking in
                let item = focus.plan.items[0], games = blocking.lists.first { $0.name == "Jeux" }!
                try focus.startSession(intent: item.title, mode: FocusMode(minutes: 85), planItemId: item.id, blockListIds: [games.id], pause: policy)
            })
            guard let focus = gallery.concentration, let blocking = gallery.blocking else { throw CocoaError(.coderValueNotFound) }
            blocking.focusWork = { [weak focus] in focus?.runningWork }
            blocking.onFocusTimerPause = { [weak focus] in focus?.refresh() }
            if FocusSessionControls.takePause(focus, blocking) != nil || focus.timerFrozenUntil == nil { throw CocoaError(.coderInvalidValue) }
            return gallery
        }
        func home(_ id: String, width: CGFloat) -> GalleryEntry {
            dashboard("pause-minuteur/\(id)", section: .home, sizes: [.full(width)], fixture: .classified, reached: { HomeModel.inFlight == 0 }, prepare: { ctx in
                new(ctx)
                HomeModel.gallery = try stopped()
                HomePage.galleryPeriod = .week
                ctx.cleanups.append { HomeModel.gallery = nil; HomePage.galleryPeriod = nil; HomeNoteBar.galleryIsOpen = false }
            })
        }
        @MainActor func editor(stops: Bool) -> BlockRuleEditor {
            var draft = BlockRuleDraft()
            draft.endMinute = 18 * 60; draft.listIDs = [F.socialID]
            var pause = policy; pause.timerStops = stops
            draft.setPause(pause)
            return BlockRuleEditor(subject: .new, blocking: F.blockingIdle(), braise: nil, focus: nil, now: F.sunday, trigger: .schedule, draft: draft,
                                   maxHeight: 4_000, sessionDraft: FocusComposerDraft(), edits: .init(), fold: .pauses, onClose: {})
        }
        return [
            home("accueil", width: 1_500), home("accueil-900", width: 900),
            panel("pause-minuteur/panneau", width: 392, clock: .injected) { ctx in
                new(ctx)
                let gallery = try stopped(), model = menuBarModel(ctx)
                guard let focus = gallery.concentration, let session = focus.currentSession, let phase = focus.phase else { throw CocoaError(.coderValueNotFound) }
                ctx.keep(focus)
                model.light = ctx.keep(GalleryLamps())
                model.prepared = ctx.keep(PreparedSessionStore(defaults: ctx.defaults))
                let now = GalleryClock.now, elapsed = session.elapsed(phase, at: now)
                model.focusRun = .init(phaseTitle: "Séance libre", remaining: session.remaining(phase, at: now), elapsed: elapsed,
                                       progress: elapsed / Double(85 * 60), isPaused: true, intent: session.intent)
                model.sessionControls = FocusSessionControls.make(focus, gallery.blocking)
                return AnyView(MenuBarPanelView(model: model))
            },
            panel("pause-minuteur/concentration", width: 900, height: 1_000, clock: .injected) { ctx in
                let focus = ctx.keep(try stopped().concentration!)
                return AnyView(ConcentrationPageContent(controller: focus, now: GalleryClock.now, measures: [], draft: FocusComposerDraft()))
            },
            panel("pause-minuteur/regle-continue", width: BlockRuleEditor.sheetWidth, clock: .injected) { ctx in new(ctx); return AnyView(editor(stops: false)) },
            panel("pause-minuteur/regle-arrete", width: BlockRuleEditor.sheetWidth, clock: .injected) { ctx in new(ctx); return AnyView(editor(stops: true)) },
            panel("pause-minuteur/regle-ancienne-interface", width: BlockRuleEditor.sheetWidth, clock: .injected) { _ in AnyView(editor(stops: true)) },
        ]
    }
}
#endif
