#if os(macOS)
import Foundation
import SwiftUI
import Ambiance
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage: the new interface, its menu and « Accueil ».
extension GalleryCatalog {
    static var homeEntries: [GalleryEntry] {
        func home(_ id: String, _ state: GalleryHomeFixtures.State, sizes: [GallerySize] = [.window], themes: [GalleryTheme] = GalleryTheme.standard,
                  fixture: GalleryFixtureHome.Kind = .classified, period: HomePeriod = .week, paused: Bool = false, manuallyPaused: Bool = false, note: String? = nil,
                  damage: Bool = false, workouts: [HomeSummary.Workout]? = nil, lateOtto: Bool = false, lacksAccess: Bool = false) -> GalleryEntry {
            dashboard(id, section: .home, sizes: sizes, themes: themes, environment: lacksAccess ? { (mac: inout GalleryEnvironment) in mac.permissions = .galleryMissing } : nil, paused: paused, manuallyPaused: manuallyPaused, fixture: fixture, note: note,
                      reached: { HomeModel.inFlight == 0 }, prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                if manuallyPaused {
                    try GalleryFixtureHome.writePausedJournal()
                    // « Sons » is in the menu when its module is on, like on a real Mac.
                    let wasOn = GoalongModuleStore.shared.isEnabled(.ambiance)
                    GoalongModuleStore.shared.setEnabled(.ambiance, true)
                    ctx.cleanups.append { GoalongModuleStore.shared.setEnabled(.ambiance, wasOn) }
                }
                if damage { try GalleryHomeFixtures.damageDay(offset: 1) }
                SoundsWithSessions.gallery = false
                ctx.cleanups.append { SoundsWithSessions.gallery = nil }
                HomeModel.gallery = try GalleryHomeFixtures.make(state)
                HomeModel.gallery?.workouts = workouts ?? []
                HomePage.galleryPeriod = period
                if lateOtto { HomeOttoPlace.fixed = false; ctx.cleanups.append { HomeOttoPlace.fixed = nil } }
                ctx.cleanups.append { HomeModel.gallery = nil; HomePage.galleryPeriod = nil; GoalongNewInterface.currentOverride = nil }
            })
        }
        /// The other pages with the names and the menu of the new interface.
        func page(_ id: String, _ section: DashboardSection) -> GalleryEntry {
            dashboard(id, section: section, fixture: .classified, prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
            }, configure: { model, ctx in
                // « Sons » reads the last sound: from the image's own preferences, never this Mac's.
                guard section == .ambiance else { return }
                model.ambianceModule = AmbianceModule(settings: AmbianceSettings(defaults: ctx.defaults), supportDirectory: { FileManager.default.temporaryDirectory })
            })
        }
        /// The sheet « Se concentrer », alone.
        func sheet(_ id: String, _ reason: HomeFocusSheet.Reason, slots: [String] = [], ready: [(String, String)]) -> GalleryEntry {
            panel(id, width: 520, clock: .injected) { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
                return AnyView(HomeFocusSheet(reason: reason, slots: slots.enumerated().map { index, title in
                    HomeToday.Slot(id: UUID(), time: HomeToday.range(660 + index * 60, 705 + index * 60), title: title, state: .planned)
                }, ready: ready.map { HomeReadySession(session: PreparedSession(name: $0.0), title: $0.0, detail: $0.1) },
                    onSlot: { _ in }, onReady: { _ in }, onNew: {}, onClose: {}))
            }
        }
        let workouts = [HomeSummary.Workout(start: GalleryClock.at(7, 20), seconds: 2_100),
                        HomeSummary.Workout(start: GalleryClock.at(18, 0, dayOffset: -2), seconds: 3_000)]
        return [
            sheet("accueil/feuille-autre-chose", .instead, slots: ["Point avec l’équipe", "Relire la documentation"],
                  ready: [("Écriture", "50 min · Réseaux sociaux · Libre"), ("Relire", "25 min · rien à bloquer · Libre"), ("Mails", "Pomodoro 25 / 5, 4 cycles · Vidéo · Libre")]),
            sheet("accueil/feuille-se-concentrer", .start, ready: [("Écriture", "50 min · Réseaux sociaux · Libre")]),
            sheet("accueil/feuille-vide", .start, ready: []),
            sheet("accueil/feuille-longue", .instead, slots: ["Préparer la présentation du trimestre pour toute l’équipe et les partenaires"],
                  ready: [("Écrire le guide complet de prise en main, du premier lancement aux réglages", "1 h 30 · Réseaux sociaux, Vidéo, Actualités, Jeux, Forums · Libre")]),
            home("accueil/sante", .full, sizes: [.full(1_240)], note: "Deux entraînements : la part bleue, jamais dans le total.", workouts: workouts),
            home("accueil/sante-aujourdhui", .full, sizes: [.full(1_240)], period: .today, workouts: workouts),
            page("accueil/page-activite", .overview), page("accueil/page-journal", .history),
            page("accueil/page-blocage", .blocking), page("accueil/page-ecran", .braise), page("accueil/page-sons", .ambiance),
            home("accueil/semaine", .full, sizes: [.window, .minimum, .large]),
            home("accueil/semaine-entiere-900", .full, sizes: [.full(900)]),
            home("accueil/semaine-entiere-1080", .full, sizes: [.full(1_080)]),
            home("accueil/semaine-entiere-1600", .full, sizes: [.full(1_600)]),
            home("accueil/semaine-entiere", .full, sizes: [.full(1_240)], themes: GalleryTheme.withContrast,
                 note: "Toute la page : engagements, plan du jour, limites, activité."),
            home("accueil/aujourdhui", .full, sizes: [.full(1_240)], period: .today),
            home("accueil/28-jours", .full, sizes: [.full(1_240)], period: .month),
            home("accueil/seance-en-cours", .session, sizes: [.full(1_240)]),
            home("accueil/seance-en-cours-900", .session, sizes: [.full(900)]),
            home("accueil/sans-engagement", .plain, sizes: [.full(1_240)], note: "Ni engagement, ni limite, ni blocage : ces blocs n’existent pas."),
            home("accueil/a-classer", .plain, sizes: [.full(1_240)], fixture: .realistic, note: "La ligne d’Otto : du temps reste à classer."),
            home("accueil/a-classer-tard", .plain, sizes: [.full(1_240)], fixture: .realistic, note: "Otto n’était pas attendu : il se met sous la carte du jour, rien ne descend.", lateOtto: true),
            home("accueil/a-classer-900", .plain, sizes: [.full(900)], fixture: .realistic),
            home("accueil/jour-incomplet", .plain, sizes: [.full(1_240)], damage: true),
            home("accueil/vide", .empty, sizes: [.full(1_240)], fixture: .recordingOn, note: "Premier matin : rien de mesuré, rien de prévu."),
            home("accueil/en-pause", .long, sizes: [.full(1_240)], fixture: .recordingOn, manuallyPaused: true,
                 note: "Enregistrement en pause depuis dix jours, rien de mesuré, onze créneaux aujourd’hui."),
            home("accueil/en-pause-1720", .long, sizes: [.full(1_720)], fixture: .recordingOn, manuallyPaused: true),
            home("accueil/acces-manquant", .full, sizes: [.full(1_240)], note: "Un accès de macOS manque : « Se concentrer » est gris, un bouton mène au réglage.", lacksAccess: true),
            home("accueil/acces-manquant-900", .full, sizes: [.full(900)], lacksAccess: true),
            home("accueil/jamais-active", .empty, sizes: [.full(1_240)], fixture: .empty, note: "L’enregistrement n’a jamais été choisi."),
            home("accueil/modules-coupes", .off, sizes: [.full(1_240)], note: "Concentration et Blocages coupés."),
            home("accueil/suspendu", .plain, paused: true),
            dashboard("accueil/reglages", section: .settings, pane: .home, sizes: [.full(1_240)],
                      note: "« Nouvelle interface » : proposée dans le build de Mathis, ou à qui a déjà choisi.",
                      prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                LaunchAtLoginManager.galleryState = .enabled
                ctx.cleanups.append { LaunchAtLoginManager.galleryState = nil; GoalongNewInterface.currentOverride = nil }
            }),
        ]
    }

    /// T-portage B0: pages, sheets, the menu bar panel and the covers not redone yet, in the colours of the new interface.
    /// The same entries as elsewhere, under `accueil/habit-`.
    static func newLookEntries(of entries: [GalleryEntry]) -> [GalleryEntry] {
        let contrast = ["blocages/regles", "blocking-surfaces/voile-site"]
        return ["activite/jour-realiste", "activite/7-jours", "historique/chronologie", "blocages/regles", "blocages/blocage-en-cours",
                "blocages/depliants", "blocages/seance-en-cours", "blocages/editeur-maintenant", "blocages/mot-de-passe", "ambiance/lecture",
                "braise/page", "settings/accueil", "settings/avance-developpeur", "settings/enregistrement", "mon-travail/classement-avec-donnees",
                "blocking-surfaces/voile-site", "blocking-surfaces/gel-du-mac", "blocking-surfaces/couverture-code-saisie",
                "blocking-surfaces/voile-navigateur", "blocking-surfaces/voile-quota", "blocking-surfaces/voile-quota-sursis",
                "blocking-surfaces/voile-pauses-prises", "blocking-surfaces/voile-code-boutons", "ralentissement/site-attente",
                "ralentissement/site-pret", "ralentissement/app",
                "blocking-surfaces/avis-app", "toast/exemple"].compactMap { id in
            guard let old = entries.first(where: { $0.id == id }) else { return nil }
            var entry = GalleryEntry("accueil/habit-" + id.replacingOccurrences(of: "/", with: "-"), sizes: old.sizes,
                                     themes: contrast.contains(id) ? GalleryTheme.withContrast : GalleryTheme.standard, clock: old.clock,
                                     dashboardWindow: old.dashboardWindow, pageBackground: old.pageBackground, note: old.note, ready: old.ready) { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
                return try old.view(ctx)
            }
            entry.section = old.section; entry.pane = old.pane
            return entry
        }
    }
}

/// The controllers Accueil reads, at the gallery's own time (Friday 09:41), written through the app's own functions.
@MainActor enum GalleryHomeFixtures {
    /// `long`: eleven slots without an action from 06:00 to 23:45, strict lists, daily times.
    enum State { case full, session, plain, long, empty, off }
    final class Clock { var now = GalleryClock.now }

    static func make(_ state: State, start: ((ConcentrationController, BlockingController) throws -> Void)? = nil,
                     prepare: ((ConcentrationController) throws -> Void)? = nil) throws -> HomeModel.Gallery {
        guard state != .off else { return HomeModel.Gallery() }
        let clock = Clock()
        let blocking = blocking(state)
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // `FocusStore` opens each path part with `O_NOFOLLOW`: the HOME under `/tmp` (a symlink) goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-home", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        let store = FocusStore(directory: directory)
        clock.now = GalleryClock.at(7, 55)
        let focus = try ConcentrationController(store: store, clock: { clock.now }, blocking: { blocking })
        if state == .long { try longPlan(focus) } else if state != .empty { try plan(focus, clock: clock) }
        if state == .full || state == .session {
            let day = FocusCommitmentPeriod(kind: .day, key: FocusCalendar.dayKey(clock.now))
            let week = FocusCommitmentPeriod(kind: .week, key: FocusCalendar.weekKey(clock.now))
            try focus.setCommitment(period: day, kind: .work, target: 6 * 60)
            try focus.setCommitment(period: week, kind: .sessions, target: 8)
            focus.applyMeasurements([workedDay], hasDefinition: true)
        }
        if state == .session {
            clock.now = GalleryClock.at(9, 20)
            if let start { try start(focus, blocking) }
            let slot = focus.plan.agenda!.slots.first { $0.itemID != nil }!
            if start == nil { try focus.startAgendaSlot(slot.id) }
        }
        try prepare?(focus)
        clock.now = GalleryClock.now
        focus.refresh(); focus.dismissPanel()
        return HomeModel.Gallery(concentration: focus, blocking: blocking, store: store)
    }

    /// 1 h 22 of work this morning, for the day commitment.
    private static var workedDay: GoalongLocalAnalytics.Day {
        let segment = GoalongLocalAnalytics.Segment(start: GalleryClock.at(8, 12), end: GalleryClock.at(9, 34), kind: .work,
                                                    application: "Xcode", bundleIdentifier: "com.apple.dt.Xcode", host: nil)
        return .init(date: GalleryClock.today, end: GalleryClock.at(0, 0, dayOffset: 1), state: .ready, segments: [segment], eventCount: 1,
                     classifierVersions: [])
    }

    private static func plan(_ focus: ConcentrationController, clock: Clock) throws {
        let screen = FocusPlanItem(title: "Finir l’écran du planning", project: "Atlas", estimateMinutes: 90)
        let docs = FocusPlanItem(title: "Relire la documentation", project: "Atlas", estimateMinutes: 60)
        func at(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }
        var agenda = FocusAgenda(timeZoneID: GalleryClock.timeZone.identifier)
        agenda.slots = [
            FocusAgendaSlot(title: "Revue de code", startMinute: at(8, 15), endMinute: at(9), state: .done),
            FocusAgendaSlot(itemID: screen.id, title: screen.title, startMinute: at(9, 15), endMinute: at(10, 45),
                            instructions: "D’abord les créneaux du matin, sans ouvrir les messages."),
            FocusAgendaSlot(title: "Point avec l’équipe", startMinute: at(11), endMinute: at(11, 30), fixed: true),
            FocusAgendaSlot(itemID: docs.id, title: docs.title, startMinute: at(14), endMinute: at(15)),
        ]
        var today = focus.plan
        today.items = [screen, docs]; today.agenda = agenda
        try focus.applyDayPlan(today, expectedRevision: focus.plan.effectiveRevision)
        let key = FocusCalendar.dayKey(GalleryClock.at(9, 0, dayOffset: 1))
        var tomorrow = try focus.plan(on: key)
        let revision = tomorrow.effectiveRevision
        var next = FocusAgenda(timeZoneID: GalleryClock.timeZone.identifier)
        next.slots = [FocusAgendaSlot(title: "Déjeuner entre amis", startMinute: at(12, 30), endMinute: at(14), fixed: true)]
        tomorrow.agenda = next
        try focus.applyDayPlan(tomorrow, expectedRevision: revision)
    }

    private static func longPlan(_ focus: ConcentrationController) throws {
        let day: [(String, Int, Int, String?)] = [
            ("Réveil et marche", 360, 420, nil), ("Bloc profond 1", 435, 525, nil),
            ("Bloc profond 2", 540, 690, "Le module de paiement, de bout en bout. Pas de messages avant la fin du bloc."),
            ("Déjeuner", 705, 765, nil), ("Bloc profond 3", 780, 915, nil), ("Pause dehors", 915, 945, nil), ("Relecture", 960, 1_035, nil),
            ("Messages", 1_050, 1_095, nil), ("Sport", 1_110, 1_200, nil), ("Dîner", 1_215, 1_290, nil), ("Lecture, puis dodo", 1_320, 1_425, nil),
        ]
        var agenda = FocusAgenda(timeZoneID: GalleryClock.timeZone.identifier)
        agenda.slots = day.map { FocusAgendaSlot(title: $0.0, startMinute: $0.1, endMinute: $0.2, instructions: $0.3) }
        var today = focus.plan
        today.agenda = agenda
        try focus.applyDayPlan(today, expectedRevision: focus.plan.effectiveRevision)
    }

    private static func blocking(_ state: State) -> BlockingController {
        var document = BlockingDocument()
        if state == .long {
            let strict = BlockList(name: "YouTube — plages strictes", sites: ["youtube.com", "youtu.be"].map { BlockSiteRule(pattern: $0) })
            let sites = ["instagram.com", "tiktok.com", "x.com", "reddit.com", "facebook.com", "twitch.tv", "netflix.com", "snapchat.com",
                         "9gag.com", "lemonde.fr"]
            let never = BlockList(name: "Zéro tolérance", sites: sites.map { BlockSiteRule(pattern: $0) })
            let video = BlockList(name: "YouTube — budget", sites: [BlockSiteRule(pattern: "youtube.com")], quotaMinutesPerDay: 60)
            let chess = BlockList(name: "Échecs — budget", sites: ["chess.com", "lichess.org"].map { BlockSiteRule(pattern: $0) }, quotaMinutesPerDay: 45)
            document.lists = [strict, never, video, chess]
            document.sessions = [BlockSession(listIDs: [strict.id, never.id], start: GalleryClock.at(9, 0), end: GalleryClock.at(11, 30), lock: .locked)]
            var usage = BlockDayUsage(day: BlockingController.dayKey(GalleryClock.now))
            usage.quotaSecondsUsed = [video.id: 18 * 60]
            document.usage = usage
        }
        if state == .full || state == .session {
            let workday = BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...5), startMinute: 540, endMinute: 1_080)])
            func list(_ name: String, _ sites: [String], quota: Int?, app: BlockAppRule? = nil, program: BlockProgram = BlockProgram()) -> BlockList {
                BlockList(name: name, sites: sites.map { BlockSiteRule(pattern: $0) }, apps: app.map { [$0] } ?? [], program: program,
                          quotaMinutesPerDay: quota)
            }
            let social = list("Réseaux sociaux", ["instagram.com", "x.com", "tiktok.com"], quota: 60,
                              app: BlockAppRule(bundleIdentifier: "com.apple.MobileSMS", name: "Messages"), program: workday)
            let video = list("Vidéo", ["youtube.com", "twitch.tv"], quota: 30, app: BlockAppRule(bundleIdentifier: "com.apple.TV", name: "TV"))
            let news = list("Actualités", ["lemonde.fr", "news.ycombinator.com"], quota: 15, program: workday)
            let games = list("Jeux", ["chess.com"], quota: nil, app: BlockAppRule(bundleIdentifier: "com.apple.Chess", name: "Échecs"))
            document.lists = [social, video, news, games]
            document.sessions = [BlockSession(listIDs: [games.id], start: GalleryClock.at(9, 0), end: GalleryClock.at(12, 0), lock: .free)]
            var usage = BlockDayUsage(day: BlockingController.dayKey(GalleryClock.now))
            usage.quotaSecondsUsed = [social.id: 26 * 60, video.id: 18 * 60, news.id: 15 * 60]
            document.usage = usage
        }
        let controller = BlockingController(document: document, clock: { GalleryClock.now }, continuous: { GalleryClock.now.timeIntervalSince1970 }, runningApps: { [] })
        controller.refresh(enforceLast: false)
        return controller
    }

    /// One unreadable line in a past day: the reader keeps the rest and says « incomplet ».
    static func damageDay(offset: Int) throws {
        let day = GalleryClock.at(12, 0, dayOffset: -offset)
        let url = AppPaths.eventsDirectory.appendingPathComponent("\(FocusCalendar.dayKey(day)).jsonl")
        var bytes = try Data(contentsOf: url)
        bytes.append(Data("{\"illisible\"\n".utf8))
        try bytes.write(to: url, options: .atomic)
    }
}
#endif
