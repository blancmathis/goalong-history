#if os(macOS)
import Ambiance
import BraiseCore
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// Concentration (Maintenant, Distractions, panels), Braise and Ambiance contents. Taken from the opt-in render tests,
/// moved to the gallery clock: Friday 23 October 2026, 15:10 for the afternoon states.
extension GalleryCatalog {
    static var concentrationEntries: [GalleryEntry] {
        let width: CGFloat = 900
        func page(_ id: String, height: CGFloat, themes: [GalleryTheme] = GalleryTheme.standard,
                  _ make: @escaping @MainActor (GalleryConcentrationFixtures) throws -> AnyView) -> GalleryEntry {
            panel(id, width: width, height: height, themes: themes, clock: .injected) { _ in
                try make(GalleryConcentrationFixtures())
            }
        }
        // R-60: an isolated card keeps 8 pt of margin around it, so its border and shadow are not cut by the frame.
        func card(_ id: String, width cardWidth: CGFloat, clock: GalleryClockUse = .none,
                  _ make: @escaping @MainActor (GalleryContext) throws -> AnyView) -> GalleryEntry {
            panel(id, width: cardWidth + 16, clock: clock) { ctx in AnyView(try make(ctx).padding(8)) }
        }
        var draft = FocusComposerDraft(); draft.free = .minutes(50)
        var pomodoroDraft = FocusComposerDraft()
        pomodoroDraft.kind = .pomodoro; pomodoroDraft.cycles = 4
        pomodoroDraft.intent = "Relire les épreuves"; pomodoroDraft.blockListIds = [GalleryConcentrationFixtures.socialID]
        pomodoroDraft.lock = true
        let now = GalleryConcentrationFixtures.now
        func tab(_ section: DashboardSection, _ content: some View) -> AnyView {
            AnyView(VStack(alignment: .leading, spacing: 0) {
                ConcentrationHubHeader(tab: .constant(section))
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            })
        }
        return [
            // UI-15C (2): 1100 so the frame does not cut « Réglages » at the bottom.
            page("concentration-maintenant/vide", height: 1_100, themes: GalleryTheme.withContrast) { f in
                tab(.concentration, ConcentrationPageContent(controller: try f.empty(), now: now, measures: [], draft: draft))
            },
            page("concentration-maintenant/plan-du-jour", height: 1_700, themes: GalleryTheme.withContrast) { f in
                let planned = try f.planned()
                return tab(.concentration, ConcentrationPageContent(controller: planned.controller, now: now,
                                                                    measures: planned.measures, draft: pomodoroDraft))
            },
            GalleryEntry("concentration-maintenant/editeur-journee", sizes: [.fixed(720, 540), .full(720)],
                         clock: .injected, note: "Préparer une journée avec plusieurs repères, dont une feuille de hauteur réduite.") { _ in
                let controller = try GalleryConcentrationFixtures().empty()
                var plan = controller.plan
                plan.agenda = FocusAgenda(timeZoneID: TimeZone.current.identifier, slots: [
                    .init(title: "Préparer la présentation", startMinute: 540, endMinute: 630, fixed: true),
                    .init(title: "Appeler l’équipe de rédaction", startMinute: 660, endMinute: 690, fixed: true),
                    .init(title: "Déjeuner", startMinute: 750, endMinute: 810, fixed: true),
                    .init(title: "Faire le bilan de la journée", startMinute: 1050, endMinute: 1080, fixed: true)
                ])
                return AnyView(FocusDayAgendaEditor(controller: controller, plan: plan).goalongControls())
            },
            page("concentration-maintenant/pomodoro-en-cours", height: 1_350) { f in
                tab(.concentration, ConcentrationPageContent(controller: try f.pomodoro(), now: now, measures: [], draft: draft))
            },
            page("concentration-maintenant/verrouille", height: 1_000) { f in
                tab(.concentration, ConcentrationPageContent(controller: try f.locked(), now: now, measures: [], draft: draft))
            },
            page("concentration-maintenant/seance-libre", height: 1_000) { f in
                tab(.concentration, ConcentrationPageContent(controller: try f.open(), now: now, measures: [], draft: draft))
            },
            page("concentration-maintenant/reglages", height: 2_250) { f in
                let planned = try f.planned()
                return AnyView(ConcentrationPageContent(controller: planned.controller, now: now, measures: planned.measures,
                                                        draft: draft, settingsOpen: true))
            },
            // R4e-8 (R-94): a chosen day is outlined; « Jours » and « Heure de fin » share one top line.
            page("concentration-maintenant/reglages-jour-choisi", height: 2_250) { f in
                let planned = try f.planned()
                var settings = planned.controller.settings
                settings.limits.endMinute = 18 * 60 + 30
                settings.limits.weekdays = [1, 2, 4]
                try planned.controller.updateSettings(settings)
                return AnyView(ConcentrationPageContent(controller: planned.controller, now: now, measures: planned.measures,
                                                        draft: draft, settingsOpen: true))
            },
            page("concentration-maintenant/module-coupe", height: 300) { _ in
                tab(.concentration, GoalongModuleOffNote(module: .concentration,
                    text: "Activez-le pour lancer des séances et des Pomodoro, préparer le plan du jour et lire le bilan."))
            },
            page("concentration-distractions/vide", height: 760) { f in
                tab(.distractions, DistractionsPage(runtime: BlockingRuntime(controller: f.blockingNoList()), now: now))
            },
            page("concentration-distractions/listes", height: 820) { f in
                tab(.distractions, DistractionsPage(runtime: BlockingRuntime(controller: f.blockingWithLists()), now: now))
            },
            card("concentration-panneaux/phase-travail", width: 380, clock: .injected) { _ in
                AnyView(FocusPhaseNotice(isWork: true, intent: "Rédiger le chapitre 2", endsAt: now.addingTimeInterval(1_500)))
            },
            card("concentration-panneaux/phase-pause", width: 380, clock: .injected) { _ in
                AnyView(FocusPhaseNotice(isWork: false, intent: "Rédiger le chapitre 2", endsAt: now.addingTimeInterval(300)))
            },
            card("concentration-panneaux/revue-de-fin", width: 460) { _ in
                AnyView(FocusReviewPanelView(intent: "Rédiger le chapitre 2", seconds: 50 * 60, facts: GalleryConcentrationFixtures.facts,
                                             onAnswer: { _, _ in }, onClose: {}))
            },
            card("concentration-panneaux/revue-sans-mesure", width: 460) { _ in
                AnyView(FocusReviewPanelView(intent: "Lire l’article", seconds: 25 * 60, facts: FocusFacts(),
                                             onAnswer: { _, _ in }, onClose: {}))
            },
            card("concentration-panneaux/matin", width: 420) { _ in
                AnyView(FocusPromptPanelView(morning: true, onNow: {}, onLater: {}))
            },
            card("concentration-panneaux/soir", width: 420) { _ in
                AnyView(FocusPromptPanelView(morning: false, onNow: {}, onLater: {}))
            },
            card("concentration-panneaux/limite", width: 420) { _ in
                AnyView(FocusLimitPanelView(text: "45 h de travail cette semaine — votre limite.", onClose: {}))
            },
            card("concentration-panneaux/feuille-bilan", width: 640, clock: .injected) { _ in
                let planned = try GalleryConcentrationFixtures().planned().controller
                return AnyView(ConcentrationReviewSheet(controller: planned, plan: planned.plan, review: nil, onClose: {}))
            },
            panel("concentration-engagements/vide", width: 824, clock: .injected) { _ in
                AnyView(FocusCommitmentsSection(controller: try GalleryConcentrationFixtures().empty(), now: now,
                                                onEdit: { _ in }).padding(32))
            },
            // R13b: the partly filled and the filled bars, in Increase Contrast too (R12c review, point 1).
            panel("concentration-engagements/barres", width: 420, themes: GalleryTheme.withContrast) { _ in
                AnyView(VStack(alignment: .leading, spacing: 14) {
                    FocusCommitmentGauge(measured: 3, target: 5, kind: .sessions)
                    FocusCommitmentGauge(measured: 5, target: 5, kind: .sessions)
                    FocusCommitmentGauge(measured: 600, target: 1_200, kind: .work)
                    FocusCommitmentGauge(measured: 1_200, target: 1_200, kind: .work)
                    FocusCommitmentGauge(empty: true)
                }.padding(24))
            },
            panel("concentration-engagements/nouvel-engagement", width: 600, clock: .injected) { _ in
                let empty = try GalleryConcentrationFixtures().empty()
                let today = FocusCommitmentPeriod(kind: .day, key: FocusCalendar.dayKey(now))
                let tomorrow = FocusCommitmentPeriod(kind: .day, key: FocusCalendar.dayKey(now.addingTimeInterval(86_400)))
                var newDraft = FocusCommitmentDraft(period: today)
                newDraft.target = 420; newDraft.stakeLists = [GalleryConcentrationFixtures.socialID]
                return AnyView(FocusCommitmentEditor(controller: empty, request: .init(periods: [today, tomorrow]), now: now,
                                                     draft: newDraft, onClose: {}))
            },
            panel("ralentissement/site-attente", width: 1_100, height: 720, clock: .injected) { _ in
                AnyView(SlowDownVeil(presentation: GalleryConcentrationFixtures.slowDown(ready: false),
                                     item: .site("instagram.com"), now: now))
            },
            panel("ralentissement/site-pret", width: 1_100, height: 720, clock: .injected) { _ in
                AnyView(SlowDownVeil(presentation: GalleryConcentrationFixtures.slowDown(ready: true),
                                     item: .site("instagram.com"), now: now))
            },
            card("ralentissement/app", width: 420, clock: .injected) { _ in
                var app = GalleryConcentrationFixtures.slowDown(ready: false); app.name = "Messages"; app.occurrence = 1
                return AnyView(SlowDownAppCard(presentation: app,
                    item: .app(BlockAppRule(bundleIdentifier: "com.apple.MobileSMS", name: "Messages")), now: now))
            },
        ]
    }

    static var ambianceEntries: [GalleryEntry] {
        func page(_ id: String, width: CGFloat = 900, sources: [AmbianceSource], packs: [AmbiancePackState],
                  state: @escaping ([AmbianceSource]) -> AmbianceController.State = { _ in .idle }, lastSource: String? = nil) -> GalleryEntry {
            panel(id, width: width) { _ in
                var volume = 0.6
                let binding = Binding(get: { volume }, set: { volume = $0 })
                return AnyView(AmbiancePageContent(sources: sources, packs: packs, state: state(sources), lastSource: lastSource,
                                                   volume: binding, actions: GalleryFixtures.ambianceActions))
            }
        }
        let none = GalleryFixtures.ambianceSources(orchestra: false, textures: false, files: false)
        let all = GalleryFixtures.ambianceSources(orchestra: true, textures: true, files: true)
        return [
            page("ambiance/a-installer", sources: none,
                 packs: GalleryFixtures.ambiancePacks(.notInstalled, .notInstalled)),
            page("ambiance/telechargement", sources: none,
                 packs: GalleryFixtures.ambiancePacks(.downloading(0.42), .notInstalled)),
            page("ambiance/prete", sources: GalleryFixtures.ambianceSources(orchestra: true, textures: false, files: false),
                 packs: GalleryFixtures.ambiancePacks(.installed, .downloading(0.67)), lastSource: "confluence"),
            page("ambiance/lecture", sources: all, packs: GalleryFixtures.ambiancePacks(.installed, .installed),
                 state: { .playing($0[0]) }),
            page("ambiance/etroit", width: 640, sources: all, packs: GalleryFixtures.ambiancePacks(.installed, .installed),
                 state: { .playing($0[0]) }),
            // R4d-9: a pack comes down, and the sidebar says so on the Ambiance row (the module is on; another page is open,
            // so the page does not follow its own controller and keep the signal).
            dashboard("ambiance/barre-telechargement", section: .concentration, sizes: [.window, .minimum],
                      reached: { AmbianceDownloadSignal.shared.downloading }, prepare: { ctx in
                let wasOn = GoalongModuleStore.shared.isEnabled(.ambiance)
                GoalongModuleStore.shared.setEnabled(.ambiance, true)
                AmbianceDownloadSignal.shared.setForTesting(true)
                ctx.cleanups.append {
                    GoalongModuleStore.shared.setEnabled(.ambiance, wasOn)
                    AmbianceDownloadSignal.shared.setForTesting(false)
                }
            }),
            panel("braise/page", width: 900, height: 1_050) { ctx in AnyView(BraisePageContent(controller: try braise(ctx))) },
            // T-048 D2: brightness lock on, protected « Difficile » until 17:00; the built-in screen is held, an external one is not.
            panel("braise/verrou-luminosite", width: 900, height: 1_250) { ctx in
                let screens = FakeBrightness(screens: [BrightnessDisplay(id: 1, builtIn: true, controllable: true),
                                                       BrightnessDisplay(id: 7, builtIn: false, controllable: false)], level: 0.4)
                let controller = try braise(ctx, brightness: screens)
                try controller.setBrightnessLock(BrightnessLockState(level: 0.4, lock: .typing, end: GalleryClock.at(17, 0)))
                return AnyView(BraisePageContent(controller: controller))
            },
            panel("braise/echec-demarrage", width: 900, height: 420) { _ in
                AnyView(BraiseUnavailableView(error: BraiseRuntime.startupFailureDetail,
                                              onRetry: {}, onTurnOn: {}, onPrepare: {}))
            },
            // Mathis, 2026-12-08: « Verr. Maj activé » and « Attention aux majuscules » on the red screen's stop.
            panel("braise/arret-mot-de-passe-faux-verr-maj", width: 460) { ctx in
                AnyView(RedScreenPasswordSheet(controller: try braise(ctx), onClose: {}, deriving: nil, capsLock: true,
                                               initialMessage: RedScreenPasswordSheet.text(.wrong(remaining: 4))))
            },
            panel("braise/editeur-de-regle", width: 650, height: 640) { ctx in
                let controller = try braise(ctx)
                // The range saved by `braise(_:)` (weekdays 21:00–07:00, 80 %), not the default one.
                guard let range = controller.ranges.program.ranges.last else { throw CocoaError(.coderValueNotFound) }
                return AnyView(RedScreenRangeEditor(controller: controller, initial: RedScreenRangeDraft(range: range, intensity: controller.ranges.intensity(of: range.id), enabled: true, existed: true)))
            },
        ]
    }

    @MainActor static func braise(_ ctx: GalleryContext, brightness: DisplayBrightnessDriving = NoDisplayBrightness()) throws -> BraiseController {
        let root = AppPaths.applicationSupportDirectory.appendingPathComponent(brightness is NoDisplayBrightness ? "gallery-braise" : "gallery-braise-brightness", isDirectory: true)
        let store = BraiseStore(directory: root, legacySettings: root.appendingPathComponent("missing"))
        let controller = try BraiseController(store: store, gamma: BraiseTestGamma(), runsTimers: false,
                                             clock: { GalleryClock.at(15, 10) }, brightness: brightness)
        controller.setManual(true)
        try controller.saveRange(BlockProgramRange(weekdays: Set(1...5), startMinute: 21 * 60, endMinute: 7 * 60, lock: nil), intensity: 0.8)
        ctx.keep(controller)
        ctx.cleanups.append { controller.shutdown() }
        return controller
    }
}

/// The Concentration render fixtures (ConcentrationRenderingTests), on the gallery clock and in the shard HOME.
@MainActor final class GalleryConcentrationFixtures {
    final class Clock { var now: Date; init(_ now: Date) { self.now = now } }
    static let socialID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    static let videoID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A2")!
    static var now: Date { GalleryClock.at(15, 10) }
    static let facts = FocusFacts(activeSeconds: 47 * 60, workSeconds: 38 * 60, otherSeconds: 6 * 60, unclassifiedSeconds: 3 * 60,
                                  appSwitches: 14, longestStretchSeconds: 22 * 60, available: true)

    let clock = Clock(GalleryConcentrationFixtures.now)
    /// `FocusStore` opens each path part with `O_NOFOLLOW`: the HOME under `/tmp` (a symlink) goes through `realpath`.
    let root: URL = {
        let support = AppPaths.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        return URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-focus", isDirectory: true)
    }()
    let social: BlockList
    let video: BlockList
    let blocking: BlockingController
    var day: String { BlockingController.dayKey(Self.now) }

    init() {
        social = BlockList(id: Self.socialID, name: "Réseaux sociaux",
                           sites: ["instagram.com", "x.com", "tiktok.com", "reddit.com"].map { BlockSiteRule(pattern: $0) },
                           apps: [BlockAppRule(bundleIdentifier: "com.apple.MobileSMS", name: "Messages")],
                           quotaMinutesPerDay: 20, action: .slowDown, slowDownSeconds: 10, continueMinutes: 10)
        video = BlockList(id: Self.videoID, name: "Vidéo",
                          sites: ["youtube.com", "netflix.com", "twitch.tv"].map { BlockSiteRule(pattern: $0) },
                          apps: [BlockAppRule(bundleIdentifier: "com.apple.TV", name: "TV")])
        let clock = self.clock
        var document = BlockingDocument(lists: [social, video])
        var usage = BlockDayUsage(day: BlockingController.dayKey(Self.now))
        usage.slowDownShown = [social.id: 5]; usage.renounced = [social.id: 3]; usage.continued = [social.id: 2]
        usage.quotaSecondsUsed[social.id] = 7 * 60
        document.usage = usage
        blocking = BlockingController(document: document, clock: { clock.now },
                                      continuous: { clock.now.timeIntervalSince1970 })
    }

    /// R-61: « vide » means no list at all (`blocking` holds two lists and a day of use).
    func blockingNoList() -> BlockingController {
        let clock = self.clock
        return BlockingController(document: BlockingDocument(), clock: { clock.now },
                                  continuous: { clock.now.timeIntervalSince1970 })
    }

    func blockingWithLists() -> BlockingController {
        let clock = self.clock
        let blocking = BlockingController(document: BlockingDocument(), clock: { clock.now },
                                          continuous: { clock.now.timeIntervalSince1970 })
        blocking.save(BlockList(name: "Réseaux sociaux", sites: ["instagram.com", "x.com", "tiktok.com"].map { BlockSiteRule(pattern: $0) },
                                apps: [BlockAppRule(bundleIdentifier: "com.apple.MobileSMS", name: "Messages")]))
        blocking.save(BlockList(name: "Vidéo", sites: ["netflix.com", "twitch.tv"].map { BlockSiteRule(pattern: $0) }))
        return blocking
    }

    /// A fresh store each call. The HOME is reset once per image, but `GalleryRenderer.render` builds the view again
    /// when a field is mis-measured: a store left by the render before would add its plan items a second time (the
    /// third `planned()` in one image threw `planFull`, R41).
    private func controller(_ name: String) throws -> ConcentrationController {
        let clock = self.clock, blocking = self.blocking
        let directory = root.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        return try ConcentrationController(store: FocusStore(directory: directory),
                                           clock: { clock.now }, blocking: { blocking })
    }

    private func at(_ hour: Int, _ minute: Int) -> Date { GalleryClock.at(hour, minute) }

    func empty() throws -> ConcentrationController {
        let value = try controller("empty"); value.refresh(); return value
    }

    func planned() throws -> (controller: ConcentrationController, measures: [FocusItemMeasure]) {
        clock.now = at(8, 50)
        let planned = try controller("planned")
        let chapter = try planned.addPlanItem(title: "Rédiger le chapitre 2", day: day, project: "Livre", estimateMinutes: 90)
        let quote = try planned.addPlanItem(title: "Envoyer le devis à Martin", day: day, project: "Clients", estimateMinutes: 30)
        let mails = try planned.addPlanItem(title: "Répondre aux mails en retard", day: day, estimateMinutes: 20)
        _ = try planned.addPlanItem(title: "Relire les épreuves", day: day)
        var plan = planned.plan; plan.intention = "Finir le premier jet du chapitre 2."
        try planned.setPlan(plan)
        var free = FocusMode(); free.minutes = 50
        clock.now = at(9, 12)
        try planned.startSession(intent: chapter.title, mode: free, planItemId: chapter.id)
        clock.now = at(10, 3); planned.refresh()
        try planned.recordOutcome(sessionID: planned.sessions.last!.id, outcome: .done)
        var pomodoro = FocusMode(); pomodoro.kind = .pomodoro; pomodoro.cycles = 2
        clock.now = at(11, 0)
        try planned.startSession(intent: quote.title, mode: pomodoro, planItemId: quote.id, blockListIds: [social.id])
        clock.now = at(11, 56); planned.refresh()
        try planned.recordOutcome(sessionID: planned.sessions.last!.id, outcome: .partly, note: "Il manque les prix de la phase 2.")
        var short = FocusMode(); short.minutes = 25
        clock.now = at(14, 0)
        try planned.startSession(intent: mails.title, mode: short, planItemId: mails.id)
        clock.now = at(14, 21)
        try planned.stopSession()
        try planned.setItemStatus(mails.id, day: day, status: .done)
        planned.dismissPanel()
        clock.now = Self.now
        planned.refresh(); planned.dismissPanel()
        let measures = [
            FocusItemMeasure(id: chapter.id, sessionMinutes: 50, projectWorkMinutes: 95, measuredMinutes: 95, estimateMinutes: 90),
            FocusItemMeasure(id: quote.id, sessionMinutes: 50, projectWorkMinutes: 12, measuredMinutes: 52, estimateMinutes: 30),
            FocusItemMeasure(id: mails.id, sessionMinutes: 21, projectWorkMinutes: nil, measuredMinutes: nil, estimateMinutes: 20),
        ]
        return (planned, measures)
    }

    func pomodoro() throws -> ConcentrationController {
        clock.now = at(14, 38)
        let value = try controller("pomodoro")
        let linked = try value.addPlanItem(title: "Rédiger le chapitre 2", day: day, project: "Livre", estimateMinutes: 90)
        _ = try value.addPlanItem(title: "Relire les épreuves", day: day)
        var classic = FocusMode(); classic.kind = .pomodoro; classic.cycles = 4
        try value.startSession(intent: linked.title, mode: classic, planItemId: linked.id, blockListIds: [social.id, video.id])
        clock.now = Self.now; value.refresh()
        return value
    }

    func locked() throws -> ConcentrationController {
        clock.now = at(14, 40)
        let value = try controller("locked")
        var long = FocusMode(); long.minutes = 90
        try value.startSession(intent: "Préparer la soutenance", mode: long, blockListIds: [video.id], lock: true)
        clock.now = Self.now; value.refresh()
        return value
    }

    func open() throws -> ConcentrationController {
        clock.now = at(14, 28)
        let value = try controller("open")
        var endless = FocusMode(); endless.minutes = nil
        try value.startSession(intent: "Lire la documentation de l’API", mode: endless)
        clock.now = Self.now; value.refresh()
        return value
    }

    static func slowDown(ready: Bool) -> BlockingFrictionPresentation {
        let now = Self.now
        var value = BlockingFrictionPresentation(listID: socialID, key: "k", name: "instagram.com",
                                                 shownAt: now.addingTimeInterval(-4), readyAt: now.addingTimeInterval(6), occurrence: 3)
        if ready { value.shownAt = now.addingTimeInterval(-12); value.readyAt = now.addingTimeInterval(-2) }
        return value
    }
}
#endif
