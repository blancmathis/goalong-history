#if os(macOS)
import Ambiance
import AppleScreenTime
import BraiseCore
import LocalHistoryCore
import SwiftUI
@testable import LocalHistoryApp

/// T-portage C2a: « Écran » and « Sons » of the new interface. Fake displays, no sound, no download.
extension GalleryCatalog {
    /// A red screen engine on fake displays, with the ranges given.
    @MainActor static func screenBraise(_ ctx: GalleryContext, at now: Date, displays: Bool = true,
                                        ranges: [(BlockProgramRange, Double, Double?)] = [], ramp: ScreenRamp? = nil) throws -> BraiseController {
        let root = AppPaths.applicationSupportDirectory.appendingPathComponent("gallery-screen-" + UUID().uuidString, isDirectory: true)
        let store = BraiseStore(directory: root, legacySettings: root.appendingPathComponent("missing"))
        let screens = FakeBrightness(screens: [BrightnessDisplay(id: 1, builtIn: displays, controllable: displays)])
        let controller = try BraiseController(store: store, gamma: BraiseTestGamma(), runsTimers: false, clock: { now }, brightness: screens,
                                              hasPassword: { true }, verifyPassword: { _ in .wrong(remaining: 3) })
        for range in controller.ranges.program.ranges { try controller.deleteRange(range.id) }
        controller.update { $0.intensity = 0.8 }
        for (range, intensity, brightness) in ranges {
            try controller.saveRanges([.init(range: range, intensity: intensity, brightness: .some(brightness), ramp: .some(ramp))])
        }
        // No key is registered without timers: the page shows its usual sentence.
        controller.shortcutAvailable = true
        ctx.keep(controller); ctx.cleanups.append { controller.shutdown() }
        return controller
    }

    static var screenEntries: [GalleryEntry] {
        let F = GalleryFixtures.self, now = F.blockingNow
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
        }
        func every(_ start: Int = 1_290, _ end: Int = 420, _ lock: BlockLock = .free) -> BlockProgramRange {
            BlockProgramRange(weekdays: Set(1...7), startMinute: start, endMinute: end, lock: lock)
        }
        /// The page beside the menu, as in a window of this width.
        func page(_ id: String, widths: [CGFloat] = [1_240], height: CGFloat = 900,
                  _ make: @escaping @MainActor (GalleryContext) throws -> ScreenPageContent) -> [GalleryEntry] {
            widths.map { width in
                panel("accueil/ecran-" + id + (widths.count > 1 ? "-\(Int(width))" : ""), width: width, height: height, clock: .injected) { ctx in
                    new(ctx)
                    var options = F.DashboardOptions(); options.section = .braise
                    let model = try F.dashboardModel(ctx, options)
                    let content = try make(ctx)
                    return AnyView(HStack(spacing: 0) {
                        HomeSidebar(model: model).frame(width: HomeShellLayout.menuWidth(window: width))
                        content
                    })
                }
            }
        }
        func sheet(_ id: String, _ make: @escaping @MainActor (GalleryContext) throws -> BlockRuleEditor) -> GalleryEntry {
            panel("accueil/ecran-regle-" + id, width: BlockRuleEditor.sheetWidth, clock: .injected) { ctx in new(ctx); return AnyView(try make(ctx)) }
        }
        @MainActor func editor(_ subject: BlockRuleEditor.Subject, _ braise: BraiseController?, _ edit: ScreenRuleEdit, fold: BlockRuleEditor.Fold? = nil) -> BlockRuleEditor {
            BlockRuleEditor(subject: subject, blocking: F.blockingIdle(), braise: braise, focus: nil, now: now, maxHeight: 4_000,
                            sessionDraft: FocusComposerDraft(), fold: fold, screen: edit, onClose: {})
        }
        var entries = page("arrive", widths: [800, 900, 1_240, 1_720]) { ctx in
            ScreenPageContent(braise: try screenBraise(ctx, at: now, ranges: [(every(), 0.8, nil)]), now: now)
        }
        entries += page("neuf") { _ in ScreenPageContent(braise: nil, now: now) }
        entries += page("tout-allume") { ctx in
            let braise = try screenBraise(ctx, at: now, ranges: [(every(), 0.8, nil)])
            braise.setManual(true); try braise.setBrightnessLock(BrightnessLockState(level: 0.6))
            ctx.defaults.set(true, forKey: KeyboardBacklightLimit.enabledKey); ctx.defaults.set(0.05, forKey: KeyboardBacklightLimit.maximumKey)
            return ScreenPageContent(braise: braise, now: now)
        }
        entries += page("pause") { ctx in
            let braise = try screenBraise(ctx, at: now, ranges: [(every(), 0.8, nil)])
            braise.setManual(true); braise.pause()
            return ScreenPageContent(braise: braise, now: now)
        }
        entries += page("regle-libre") { ctx in
            ScreenPageContent(braise: try screenBraise(ctx, at: now, ranges: [(every(0, 1_440), 0.8, nil), (every(), 0, 0.4)]), now: now)
        }
        entries += page("regle-protegee", widths: [900, 1_240]) { ctx in
            ScreenPageContent(braise: try screenBraise(ctx, at: now, ranges: [(every(840, 1_320, .password), 0.8, 0.4)]), now: now)
        }
        entries += page("arret-demande") { ctx in
            let braise = try screenBraise(ctx, at: now, ranges: [(every(840, 1_320, .typing), 0.8, nil)])
            braise.setManual(false)
            return ScreenPageContent(braise: braise, now: now)
        }
        entries += page("regles-clavier") { ctx in
            for (key, value) in [(KeyboardBacklightLimit.enabledKey, true), (KeyboardBacklightLimit.scheduledKey, true)] { ctx.defaults.set(value, forKey: key) }
            ctx.defaults.set(1_380, forKey: KeyboardBacklightLimit.startMinuteKey)
            return ScreenPageContent(braise: try screenBraise(ctx, at: now, ranges: [(every(), 0.8, nil), (every(1_200, 1_320, .typing), 0, 0.4)]), now: now)
        }
        entries += page("petit-a-petit", widths: [800, 900, 1_240]) { ctx in
            ScreenPageContent(braise: try screenBraise(ctx, at: now, ranges: [(every(840, 1_320, .password), 0.8, 0.4)], ramp: ScreenRamp()), now: now)
        }
        entries += page("sans-reglage", widths: [900, 1_240]) { ctx in
            ScreenPageContent(braise: try screenBraise(ctx, at: now, displays: false), failure: nil, now: now, keyboardAvailable: false)
        }
        entries += page("erreur") { _ in
            ScreenPageContent(braise: nil, failure: "L’écran rouge n’a pas pu démarrer. Aucun filtre n’a été appliqué.", now: now)
        }
        entries += [
            sheet("nouvelle") { ctx in editor(.preset(ScreenRuleEdit.newRule), try screenBraise(ctx, at: now), .init(action: .red)) },
            sheet("arret") { ctx in editor(.preset(ScreenRuleEdit.newRule), try screenBraise(ctx, at: now), .init(action: .red), fold: .stop) },
            sheet("modifier") { ctx in
                let braise = try screenBraise(ctx, at: now, ranges: [(every(), 0.8, 0.4)])
                guard let rule = BlockRules.current(blocking: nil, braise: braise, now: now).first else { throw CocoaError(.coderValueNotFound) }
                return editor(.rule(rule), braise, .init(action: .red))
            },
            sheet("petit-a-petit") { ctx in
                var preset = ScreenRuleEdit.newRule; preset.draft.brightness = 0.4; preset.draft.ramp = ScreenRamp()
                return editor(.preset(preset), try screenBraise(ctx, at: now), .init(action: .red))
            },
            sheet("petit-a-petit-reglee") { ctx in
                let ramp = ScreenRamp(light: .init(start: 0, end: 60), red: .init(start: 30, end: 150), pace: .soft)
                let braise = try screenBraise(ctx, at: now, ranges: [(every(1_290, 420, .password), 1, 0.2)], ramp: ramp)
                guard let rule = BlockRules.current(blocking: nil, braise: braise, now: now).first else { throw CocoaError(.coderValueNotFound) }
                return editor(.rule(rule), braise, .init(action: .red))
            },
            sheet("petit-a-petit-rouge-seul") { ctx in
                var preset = ScreenRuleEdit.newRule; preset.draft.ramp = ScreenRamp(pace: .fast)
                return editor(.preset(preset), try screenBraise(ctx, at: now), .init(action: .red))
            },
            sheet("clavier") { _ in
                let limit = KeyboardBacklightLimit(enabled: true, scheduled: true, startMinute: 1_380, endMinute: 420)
                return editor(.preset(ScreenRuleEdit.keyboardRule(limit)), nil, .init(action: .keyboard, maximum: 0.01, keyboard: limit))
            },
            panel("accueil/ecran-apercus", width: 720, clock: .injected) { ctx in
                new(ctx)
                return AnyView(HStack(spacing: 24) {
                    ScreenPreview(red: 0, brightness: 1, keyboard: 0.25); ScreenPreview(red: 1, brightness: 0.4, keyboard: 0)
                }.padding(24).background(HomeTheme.canvas))
            },
        ]
        return entries
    }

    // MARK: Sons

    nonisolated static func soundSources(orchestra: Bool = true, textures: Bool = true, files: Bool = false) -> [AmbianceSource] {
        var sources = (SoundsCatalog.focus + SoundsCatalog.relax).map { AmbianceSource(id: $0.id, title: $0.name, kind: $0.kind, isAvailable: orchestra) }
        if textures { sources += SoundsCatalog.textures.map { AmbianceSource(id: $0.id, title: $0.name, kind: .texture, isAvailable: true) } }
        if files {
            sources += [("Marche du soir.m4a", true), ("Piano lent.wav", true), ("Pluie de Kyoto.wav", false)].map {
                AmbianceSource(id: "file:/Musique/" + $0.0, title: $0.0, kind: .ownFile, isAvailable: $0.1, path: "/Musique/" + $0.0)
            }
        }
        return sources
    }
    nonisolated static func soundPacks(_ orchestra: AmbiancePackState.Status = .installed, _ textures: AmbiancePackState.Status = .installed) -> [AmbiancePackState] {
        [AmbiancePackState(id: "orchestra", title: "Orchestre acoustique", bytes: 77_158_400, status: orchestra),
         AmbiancePackState(id: "textures", title: "Textures et Aube", bytes: 83_363_840, status: textures)]
    }

    static var soundEntries: [GalleryEntry] {
        let F = GalleryFixtures.self
        @MainActor func shell(_ ctx: GalleryContext, _ section: DashboardSection, now: SoundsDeck.Now? = nil) throws -> DashboardViewModel {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            let wasOn = GoalongModuleStore.shared.isEnabled(.ambiance)
            GoalongModuleStore.shared.setEnabled(.ambiance, true)
            SoundsDeck.shared.setForTesting(now)
            ctx.cleanups.append {
                GoalongNewInterface.currentOverride = nil
                GoalongModuleStore.shared.setEnabled(.ambiance, wasOn)
                SoundsDeck.shared.setForTesting(nil)
            }
            var options = F.DashboardOptions(); options.section = section
            return try F.dashboardModel(ctx, options)
        }
        func page(_ id: String, widths: [CGFloat] = [1_240], height: CGFloat = 986, _ make: @escaping @MainActor (GalleryContext) -> SoundsPageContent) -> [GalleryEntry] {
            widths.map { width in
                panel("accueil/sons-" + id + (widths.count > 1 ? "-\(Int(width))" : ""), width: width, height: width <= 900 ? 1_440 : height, clock: .injected) { ctx in
                    let model = try shell(ctx, .ambiance), content = make(ctx)
                    return AnyView(HStack(spacing: 0) {
                        HomeSidebar(model: model).frame(width: HomeShellLayout.menuWidth(window: width))
                        content
                    })
                }
            }
        }
        @MainActor func content(_ sources: [AmbianceSource] = soundSources(), _ packs: [AmbiancePackState] = soundPacks(), state: AmbianceController.State = .idle,
                                last: String? = "orbit", notice: String? = nil) -> SoundsPageContent {
            SoundsPageContent(sources: sources, packs: packs, state: state, lastSource: last, notice: notice, volume: .constant(0.6))
        }
        let all = soundSources(files: true), orbit = all[0], lagoon = all.first { $0.id == "lagoon" }!, file = all.first { $0.kind == .ownFile }!
        var entries = page("arrive", widths: [800, 900, 1_240, 1_720]) { _ in content() }
        entries += page("joue") { _ in content(state: .playing(orbit)) }
        entries += page("joue-detente", widths: [900, 1_240]) { _ in content(state: .playing(lagoon), last: "lagoon") }
        entries += page("prepare") { _ in content(state: .loading) }
        entries += page("neuf") { _ in content(soundSources(orchestra: false, textures: false), soundPacks(.notInstalled, .notInstalled), last: nil) }
        entries += page("module-coupe") { _ in content([], [], last: nil) }
        entries += page("telecharge") { _ in content(soundSources(textures: false), soundPacks(.installed, .downloading(0.22))) }
        entries += page("installe") { _ in content(soundSources(orchestra: false), soundPacks(.downloading(0.7)), last: nil) }
        entries += page("arrete", height: 1_040) { _ in
            content(soundSources(textures: false), soundPacks(.installed, .failed("Installation impossible : la connexion est coupée. Réessayez.")))
        }
        entries += page("ma-musique", height: 1_200) { _ in
            content(all, state: .playing(file), last: file.id, notice: "La liste est pleine (500 fichiers).")
        }
        entries += page("erreur") { _ in content(state: .error("Sortie audio modifiée : relancez la lecture.")) }
        entries += page("avec-seances") { ctx in ctx.defaults.set(true, forKey: SoundsWithSessions.key); return content() }
        for (id, width, now) in [("joue", HomeShellLayout.wide, SoundsDeck.Now(source: orbit, playing: true)), ("arrete", HomeShellLayout.wide, .init(source: lagoon, playing: false)),
                                 ("etroit", HomeShellLayout.narrow, .init(source: orbit, playing: true))] {
            entries.append(panel("accueil/sons-mini-lecteur-" + id, width: width, height: 700, clock: .injected) { ctx in
                AnyView(HomeSidebar(model: try shell(ctx, .home, now: now)))
            })
        }
        entries.append(panel("accueil/sons-reglages", width: 720, clock: .injected) { ctx in
            _ = try shell(ctx, .settings)
            return AnyView(VStack(spacing: 0) {
                SettingsSoundFiles(packs: soundPacks(), first: true, remove: { _ in })
                SettingsSoundFiles(packs: soundPacks(.notInstalled, .notInstalled), remove: { _ in })
                SettingsSoundFiles(packs: nil, remove: { _ in })
            }.padding(24).background(HomeTheme.card))
        })
        return entries
    }
}
#endif
