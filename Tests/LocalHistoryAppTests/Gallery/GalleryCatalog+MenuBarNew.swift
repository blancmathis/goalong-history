#if os(macOS)
import Ambiance
import AppKit
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C7: the menu bar panel of the new interface, fixed data, no screen changed.
extension GalleryCatalog {
    static var menuBarNewEntries: [GalleryEntry] {
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
        }
        /// 392: the panel's width in the new interface (the catalogue is built before the switch is on).
        func state(_ name: String, themes: [GalleryTheme] = GalleryTheme.standard, red: RedScreenState = RedScreenState(),
                   _ configure: @escaping @MainActor (GalleryContext, MenuBarPanelModel) -> Void = { _, _ in }) -> GalleryEntry {
            panel("menubar-nouveau/\(name)", width: 392, themes: themes, clock: .injected) { ctx in
                new(ctx)
                let model = menuBarModel(ctx, redScreen: red)
                model.light = ctx.keep(GalleryLamps())
                model.prepared = ctx.keep(PreparedSessionStore(defaults: ctx.defaults))
                configure(ctx, model)
                return AnyView(MenuBarPanelView(model: model))
            }
        }
        @MainActor func task(_ model: MenuBarPanelModel) {
            model.dayAction = .init(itemID: UUID(), slotID: nil, title: "Finir la RFC d’architecture T3", nextAction: nil, time: "09:00", active: false)
            model.slotHours = DateInterval(start: GalleryClock.at(9, 0), end: GalleryClock.at(10, 30))
        }
        @MainActor func run(_ model: MenuBarPanelModel, lockedUntil: Date? = nil) {
            model.focusRun = .init(phaseTitle: "Concentration", remaining: 2_880, elapsed: 720, progress: 0.2, isPaused: false,
                                   intent: "Finir la RFC d’architecture T3", lockedUntil: lockedUntil)
        }
        return [
            state("repos", themes: GalleryTheme.withContrast) { _, model in task(model) },
            state("repos-vide"),
            state("tache-longue") { _, model in
                task(model)
                model.dayAction?.title = "Relire les épreuves du mémoire et envoyer les corrections à toute l’équipe avant midi"
                model.dayAction?.nextAction = "Ouvrir le chapitre 3"
                model.waitingProcessCount = 1; model.reviewProcessCount = 2; model.updateReady = "0.6.90"; model.ambiancePlaying = true
            },
            state("routine") { _, model in
                model.dayAction = .init(itemID: nil, slotID: UUID(), title: "Trier les messages", nextAction: nil, time: "11:00", active: false)
                model.slotHours = DateInterval(start: GalleryClock.at(11, 0), end: GalleryClock.at(11, 30))
            },
            state("seance", themes: GalleryTheme.withContrast) { _, model in run(model); model.ambiancePlaying = true },
            state("blocages") { _, model in
                task(model)
                model.live = [.init(id: "social", title: "Bloque Réseaux sociaux", detail: "En cours jusqu’à 16:34", lock: .locked, stop: .none, end: GalleryClock.at(16, 34)),
                              .init(id: "news", title: "Bloque Actualités", detail: "En cours jusqu’à 12:00", lock: .typing, stop: .page, end: GalleryClock.at(12, 0))]
            },
            state("seance-blocage") { _, model in run(model); model.sessionBlocks = "Bloque Réseaux sociaux et Actualités" },
            state("seance-pomodoro") { _, model in
                run(model)
                model.focusRun?.remaining = 1_122; model.focusRun?.cycle = 2; model.focusRun?.cycles = 4; model.focusRun?.nextBreak = GalleryClock.at(10, 0)
            },
            state("seance-verrouillee") { _, model in run(model, lockedUntil: GalleryClock.at(10, 30)) },
            state("suspendu") { _, model in
                task(model)
                model.tracking = .paused(since: GalleryClock.at(9, 2)); model.trackingDetail = "Enregistrement local suspendu"
                model.focusAvailable = false; model.focusUnavailableReason = "Reprenez le suivi pour lancer une séance."
            },
            state("suspendu-fin") { _, model in
                task(model)
                model.tracking = .paused(since: GalleryClock.at(9, 2)); model.pauseEnd = GalleryClock.now.addingTimeInterval(3_000)
                model.trackingDetail = "Enregistrement local suspendu"
            },
            state("acces") { _, model in
                task(model)
                model.tracking = .attention(CaptureHealthState.permissionRequired.frenchTitle)
                model.trackingDetail = CaptureHealthState.permissionRequired.frenchDetail; model.attentionFix = .permissions
            },
            state("desactive") { _, model in
                model.focusAvailable = false; model.consentOff = true
                model.tracking = .attention("Enregistrement désactivé"); model.trackingDetail = "Activez l’enregistrement dans Réglages"
                model.focusUnavailableReason = "Activez l’enregistrement dans Réglages."; model.focusUnavailableFix = .recording
            },
            state("soir") { _, model in
                model.dayPlanEvening = true; model.dayPlanSummary = DayPlanSummary(nextTime: nil, nextTitle: nil, done: 3, total: 4)
            },
            state("modules-coupes") { _, model in
                model.concentrationEnabled = false; model.focusAvailable = false; model.ambianceEnabled = false; model.blockingEnabled = false
            },
            state("menu", themes: GalleryTheme.withContrast) { _, model in task(model); model.menuOpen = true },
            state("menu-seance") { ctx, model in run(model); model.prepared = preparedSessions(ctx); model.ambianceEnabled = false; model.menuOpen = true },
            state("choix-seance") { ctx, model in model.prepared = preparedSessions(ctx); model.room = .session },
            state("sons", themes: GalleryTheme.withContrast) { _, model in model.room = .sounds },
            state("sons-lecture") { _, model in model.ambiancePlaying = true; model.room = .sounds },
            state("sons-erreur") { _, model in model.ambianceError = "Le son n’a pas pu démarrer. Réessayez."; model.room = .sounds },
            state("lumiere", themes: GalleryTheme.withContrast) { _, model in model.refreshLight(); model.room = .light },
            state("lumiere-soir", red: RedScreenState(on: true, intensity: 0.8)) { ctx, model in
                let lamps = ctx.keep(GalleryLamps()); lamps.setScreen(0.7); lamps.setKeys(0.1)
                model.light = lamps; model.refreshLight(); model.room = .light
            },
            state("lumiere-protegee", red: RedScreenState(on: true, intensity: 0.8, isProtected: true)) { ctx, model in
                let lamps = ctx.keep(GalleryLamps())
                lamps.lamps.screen = MenuBarLamp(level: 0.4, shown: "Jusqu’à 22:00", enabled: false, limited: true)
                model.light = lamps; model.refreshLight(); model.room = .light
            },
            state("aujourdhui", themes: GalleryTheme.withContrast) { _, model in
                model.dayPlanSummary = DayPlanSummary(nextTime: "14:00", nextTitle: "Préparer la démo", done: 1, total: 4)
                model.live = [.init(id: "social", title: "Bloque Réseaux sociaux", detail: "En cours jusqu’à 16:34", lock: .locked, stop: .none,
                                    pauses: "Pauses : 5 min sur 10 aujourd’hui", pauseMinutes: 5),
                              .init(id: "news", title: "Bloque Actualités", detail: "En cours jusqu’à 12:00", lock: .typing, stop: .page)]
                model.room = .today
            },
        ]
    }
}

/// The two limits, kept in memory: no screen and no keyboard changes.
@MainActor final class GalleryLamps: MenuBarLightControlling {
    var lamps = MenuBarLamps()
    func setScreen(_ level: Double) { lamps.screen = Self.lamp(level) }
    func setKeys(_ level: Double) { lamps.keys = Self.lamp(level) }
    private static func lamp(_ level: Double) -> MenuBarLamp {
        level >= 1 ? MenuBarLamp() : MenuBarLamp(level: level, shown: GoalongUIFormat.percent(level * 100), limited: true)
    }
}
#endif
