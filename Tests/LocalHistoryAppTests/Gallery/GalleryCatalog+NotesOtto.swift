#if os(macOS)
import AppKit
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage D2: the pause and « + 15 min » of a session, the quick note, the question of Otto. Prefix `seance-notes/`.
extension GalleryCatalog {
    static var notesOttoEntries: [GalleryEntry] {
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
        }
        /// Three lines kept today, oldest first.
        @MainActor func keep(_ texts: [String] = ["Répondre à Camille pour samedi", "Regarder les billets de train", "Idée : un raccourci pour couper le micro"]) {
            for text in texts { QuickNotes.current.add(text) }
        }
        func home(_ id: String, width: CGFloat = 1_500, note: String? = nil, _ fixture: @escaping @MainActor () throws -> HomeModel.Gallery) -> GalleryEntry {
            dashboard("seance-notes/\(id)", section: .home, sizes: [.full(width)], fixture: .classified, note: note, reached: { HomeModel.inFlight == 0 }, prepare: { ctx in
                new(ctx)
                HomeModel.gallery = try fixture()
                HomePage.galleryPeriod = .week
                ctx.cleanups.append { HomeModel.gallery = nil; HomePage.galleryPeriod = nil; HomeNoteBar.galleryIsOpen = false }
            })
        }
        /// A session of 85 min from 09:20, over « Jeux », with ten minutes of pause a day.
        @MainActor func session(lock: Bool, paused: Bool) throws -> HomeModel.Gallery {
            let gallery = try GalleryHomeFixtures.make(.session, start: { focus, blocking in
                let item = focus.plan.items[0], games = blocking.lists.first { $0.name == "Jeux" }!
                try focus.startSession(intent: item.title, mode: FocusMode(minutes: 85), planItemId: item.id, blockListIds: [games.id], lock: lock,
                                       pause: PausePolicy(budgetMinutes: 10, maxPauseMinutes: 5))
            })
            if paused, let focus = gallery.concentration { _ = FocusSessionControls.takePause(focus, gallery.blocking) }
            return gallery
        }
        func menu(_ name: String, _ configure: @escaping @MainActor (MenuBarPanelModel) throws -> Void) -> GalleryEntry {
            panel("seance-notes/panneau-\(name)", width: 392, clock: .injected) { ctx in
                new(ctx)
                let model = menuBarModel(ctx)
                model.light = ctx.keep(GalleryLamps())
                model.prepared = ctx.keep(PreparedSessionStore(defaults: ctx.defaults))
                model.dayAction = .init(itemID: UUID(), slotID: nil, title: "Finir la RFC d’architecture T3", nextAction: nil, time: "09:00", active: false)
                model.slotHours = DateInterval(start: GalleryClock.at(9, 0), end: GalleryClock.at(10, 30))
                try configure(model)
                return AnyView(MenuBarPanelView(model: model))
            }
        }
        @MainActor func run(_ model: MenuBarPanelModel, _ controls: FocusSessionControls, lockedUntil: Date? = nil) {
            model.focusRun = .init(phaseTitle: "Concentration", remaining: 2_880, elapsed: 720, progress: 0.2, isPaused: false,
                                   intent: "Finir la RFC d’architecture T3", lockedUntil: lockedUntil)
            model.sessionControls = controls
        }
        /// « Revue de code » of 08:15 – 09:00 was never ticked.
        @MainActor func forgotten() throws -> HomeModel.Gallery {
            try GalleryHomeFixtures.make(.plain, prepare: { focus in
                var plan = focus.plan
                plan.agenda?.slots[0].state = .planned
                try focus.applyDayPlan(plan, expectedRevision: focus.plan.effectiveRevision)
            })
        }
        @MainActor func ask() throws {
            let gallery = try forgotten()
            OttoQuestions.current.update(gallery.concentration, notes: .current, now: GalleryClock.now)
        }
        func cover(_ name: String, _ step: BlockingCoverNote.Step) -> GalleryEntry {
            panel("seance-notes/ecran-\(name)", width: 1_240, height: 900, clock: .injected) { ctx in
                new(ctx)
                return AnyView(CoveredAppShield(presentation: CoveredAppPresentation(
                    appName: "Musique", bundleIdentifier: "com.apple.Music", listName: "Distractions",
                    end: GalleryFixtures.blockingNow.addingTimeInterval(46 * 60), lock: .free, returnName: "Notes"), note: step))
            }
        }
        let list = UUID(), pause = FocusSessionControls.Pause.lists(UUID(), minutes: 5, asks: false)
        return [
            home("accueil-seance") { try session(lock: false, paused: false) },
            home("accueil-seance-900", width: 900) { try session(lock: false, paused: false) },
            home("accueil-seance-pause") { try session(lock: false, paused: true) },
            home("accueil-seance-verrouillee", note: "Pas d’« Arrêter » : le moteur le refuse.") { try session(lock: true, paused: false) },
            home("accueil-notes") { keep(); return try GalleryHomeFixtures.make(.full) },
            home("accueil-note-ouverte") { HomeNoteBar.galleryIsOpen = true; keep(); return try GalleryHomeFixtures.make(.full) },
            home("accueil-question", forgotten),
            home("accueil-question-900", width: 900, forgotten),
            panel("seance-notes/feuille-notes", width: 560, clock: .injected) { ctx in
                new(ctx); keep()
                let gallery = try GalleryHomeFixtures.make(.full), notes = QuickNotes.current
                notes.sendToTomorrow(notes.waiting[1].id, plan: gallery.concentration)
                return AnyView(QuickNotesSheet(notes: notes, plan: gallery.concentration, onClose: {}))
            },
            panel("seance-notes/feuille-vide", width: 560, clock: .injected) { ctx in
                new(ctx)
                return AnyView(QuickNotesSheet(notes: .current, plan: nil, onClose: {}))
            },
            menu("seance") { run($0, .init(pause: pause, canExtend: true)) },
            menu("seance-pause") { run($0, .init(resting: .lists(list, until: GalleryClock.at(9, 46)), canExtend: false)) },
            menu("seance-verrouillee") { run($0, .init(pause: pause, canExtend: true), lockedUntil: GalleryClock.at(10, 30)) },
            menu("note") { $0.room = .note },
            menu("note-liste") { model in keep(); QuickNotes.current.draft = "Demander les clés du local"; model.room = .note },
            menu("question") { _ in try ask() },
            menu("question-ouverte") { model in try ask(); model.room = .ask },
            cover("note", .closed), cover("note-ouverte", .typing), cover("note-gardee", .kept),
        ]
    }
}
#endif
