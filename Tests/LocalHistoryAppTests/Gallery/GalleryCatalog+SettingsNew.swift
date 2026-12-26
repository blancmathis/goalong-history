#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI
@testable import LocalHistoryApp

/// T-portage, lot C1: Réglages of the new interface. The page in its states and widths, then each of its sheets.
extension GalleryCatalog {
    private typealias F = GalleryFixtures

    static var settingsNewEntries: [GalleryEntry] {
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            LaunchAtLoginManager.galleryState = .enabled
            ctx.cleanups.append { LaunchAtLoginManager.galleryState = nil; GoalongNewInterface.currentOverride = nil; SettingsNewPage.start = .init() }
        }
        func page(_ id: String, open: Set<SettingsFold> = [], search: String = "", sizes: [GallerySize] = [.full(1_240)], environment: ((inout GalleryEnvironment) -> Void)? = nil,
                  paused: Bool = false, manuallyPaused: Bool = false, fixture: GalleryFixtureHome.Kind = .recordingOn, prepare: (@MainActor (GalleryContext) throws -> Void)? = nil) -> GalleryEntry {
            dashboard("accueil/reglages-" + id, section: .settings, pane: .home, sizes: sizes, environment: environment, paused: paused, manuallyPaused: manuallyPaused, fixture: fixture,
                      prepare: { ctx in
                new(ctx)
                SettingsNewPage.start = .init(opened: open, search: search)
                try prepare?(ctx)
            })
        }
        var entries: [GalleryEntry] = [
            page("ferme"), page("ferme-900", sizes: [.full(900)]), page("ferme-1720", sizes: [.full(1_720)]),
            // Half of the parts at a time: the whole page is too tall for the time an image has.
            page("ouvert-haut-900", open: [.extras, .records, .leaves], sizes: [.full(900)], fixture: .realistic),
            page("ouvert-bas-900", open: [.comfort, .data, .mac], sizes: [.full(900)], fixture: .realistic),
            page("ouvert-haut-1720", open: [.extras, .records, .leaves], sizes: [.full(1_720)], fixture: .realistic),
            page("ouvert-bas-1720", open: [.comfort, .data, .mac], sizes: [.full(1_720)], fixture: .realistic),
            page("recherche", search: "mot de passe"), page("recherche-900", search: "pause", sizes: [.full(900)]),
            page("recherche-interface", search: "nouvelle interface"), page("recherche-vide", search: "zzz"),
            page("en-pause", open: [.records], paused: true),
            page("enregistrement-en-pause", open: [.records], manuallyPaused: true),
            page("acces-perdu", open: [.mac], environment: { $0.permissions = PermissionStatus.resolved(accessibilityPreflight: false, accessibilityFunctionalProbe: false,
                inputMonitoringDirectlyGranted: true, accessibilityCrossProcessProbe: false, accessibilityProbeError: nil) }),
            page("disque-plein", environment: { $0.freeBytes = 900_000_000 }),
            page("illisible", open: [.records, .leaves], prepare: { _ in
                try FileManager.default.createDirectory(at: AppPaths.applicationSupportDirectory, withIntermediateDirectories: true)
                try Data("{ illisible".utf8).write(to: AppPaths.configFile)
            }),
        ]
        entries += SettingsFold.allCases.map { page("volet-" + $0.rawValue, open: [$0]) }
        for open in [false, true] {
            entries.append(panel("accueil/reglages-verrouille-" + (open ? "ouvert" : "ferme"), width: 1_000, clock: .injected) { ctx in
                new(ctx)
                let blocking = blocageRules(at: F.blockingNow)
                return AnyView(SettingsFoldCard(title: SettingsWorkFold.title, summary: SettingsWorkFold.summary(defined: true, blocks: blocking.activeBlocks, now: F.blockingNow), open: .constant(open), id: "work") {
                    SettingsWorkContent(blocking: blocking, focus: nil, now: F.blockingNow, onOpen: { _ in }, onDefinition: {}, onModules: {}, onBlocking: {})
                }.padding(24).background(HomeTheme.canvas))
            })
        }
        let sheets: [(String, SettingsSheet, CGFloat)] = [
            ("pause", .pause, 440), ("exclusions", .exclusions, 620), ("sources", .sources, 560), ("details", .details, 520), ("confidentialite", .privacy, 480),
            ("together", .together, 620), ("chatgpt", .chatGPT, 620), ("definition", .definition, 760), ("modules", .modules, 620), ("consignes", .guidance, 440),
            ("clavier", .keyboard, 480), ("export", .export, 440), ("autorisations", .permissions, 560), ("trois-mois", .keep(days: 90), 440), ("effacer", .deletion, 440),
            ("compte", .account, 560), ("outils", .tools, 560), ("demande-du-site", .siteRequest, 700),
        ]
        entries += sheets.map { id, sheet, width in
            panel("accueil/reglages-feuille-" + id, width: width, clock: .injected) { ctx in
                new(ctx)
                let model = try F.dashboardModel(ctx)
                return AnyView(SettingsSheetView(sheet: sheet, model: model, pause: SettingsPause(model: model), maxHeight: 4_000, open: { _ in }) {})
            }
        }
        // The forms with a frame of their own: at the height of the window.
        let framed: [(String, SettingsSheet, CGFloat, CGFloat)] = [
            ("donnees-chatgpt", .analysis(tab: 0), 760, 760), ("conservation", .retentionByType, 700, 780), ("bilan-relu", .shareReport, 760, 900),
            ("sante", .health, 760, 700), ("acces", .access, 640, 640),
        ]
        entries += framed.map { id, sheet, width, height in
            panel("accueil/reglages-feuille-" + id, width: width, height: height, clock: .injected) { ctx in
                new(ctx)
                let model = try F.dashboardModel(ctx)
                return AnyView(SettingsSheetView(sheet: sheet, model: model, pause: SettingsPause(model: model), open: { _ in }) {})
            }
        }
        return entries
    }
}
#endif
