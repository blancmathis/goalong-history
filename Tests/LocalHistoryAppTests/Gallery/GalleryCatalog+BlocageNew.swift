#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C1: « Blocage » of the new interface, its sheets, and Réglages › Travail et concentration.
extension GalleryCatalog {
    /// Four rules, one for each level of stop, and a list no rule uses.
    @MainActor static func blocageRules(at now: Date, locks: Bool = true, quotaUsed: Int = 12) -> BlockingController {
        let F = GalleryFixtures.self
        func range(_ days: Set<Int>, _ start: Int, _ end: Int, _ lock: BlockLock) -> BlockProgram {
            BlockProgram(ranges: [BlockProgramRange(weekdays: days, startMinute: start, endMinute: end, lock: lock)])
        }
        var social = F.socialList
        social.quotaMinutesPerDay = nil; social.earn = nil; social.triggers = nil; social.breaks = nil
        social.program = range(Set(1...5), 540, 1_080, .locked)
        var video = F.videoList
        video.program = range(Set(1...7), 1_290, 420, .password); video.reason = "Dormir avant minuit."
        var news = BlockList(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!, name: "Actualités",
                             sites: ["lemonde.fr", "news.ycombinator.com"].map { BlockSiteRule(pattern: $0) })
        news.quotaMinutesPerDay = 30; news.program = range(Set(1...7), 0, 1_440, .typing)
        news.reason = "Les actualités mangent mes matinées."
        var shops = BlockList(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!, name: "Achats",
                              sites: ["leboncoin.fr", "vinted.fr"].map { BlockSiteRule(pattern: $0) })
        shops.action = .slowDown; shops.slowDownSeconds = 15; shops.program = range([6, 7], 600, 1_320, .free)
        var document = BlockingDocument()
        document.lists = [social, video, news, shops, F.focusList]
        document.passwordLock = BlockPasswordLock.make("rendu-fixe", at: F.sunday)
        document.passwordProfiles = [BlockPasswordProfile(name: "Soirée", lock: BlockPasswordLock.make("rendu-fixe-2", at: F.sunday))]
        var usage = BlockDayUsage(day: BlockingController.dayKey(now))
        usage.quotaSecondsUsed[news.id] = Double(quotaUsed * 60)
        document.usage = usage
        return BlockingController(document: document, clock: { now }, continuous: { now.timeIntervalSince1970 }, runningApps: F.noApps)
    }

    static var blocageNewEntries: [GalleryEntry] {
        let F = GalleryFixtures.self
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
        }
        func page(_ id: String, widths: [CGFloat] = [1_000], height: CGFloat = 900, _ make: @escaping @MainActor (GalleryContext) throws -> BlocagePageNew) -> [GalleryEntry] {
            widths.map { width in
                panel("accueil/blocage-" + id + (widths.count > 1 ? "-\(Int(width))" : ""), width: width, height: height, clock: .injected) { ctx in
                    new(ctx); return AnyView(try make(ctx))
                }
            }
        }
        func rule(_ id: String, _ make: @escaping @MainActor (GalleryContext) throws -> BlockRuleEditor) -> GalleryEntry {
            panel("accueil/blocage-regle-" + id, width: BlockRuleEditor.sheetWidth, clock: .injected) { ctx in new(ctx); return AnyView(try make(ctx)) }
        }
        @MainActor func fresh(_ blocking: BlockingController, trigger: BlockRuleEditor.Trigger = .schedule, draft: BlockRuleDraft? = nil,
                              edits: BlocageListEdits = .init(), fold: BlockRuleEditor.Fold? = nil, braise: BraiseController? = nil,
                              now: Date? = nil) -> BlockRuleEditor {
            BlockRuleEditor(subject: .new, blocking: blocking, braise: braise, focus: nil, now: now ?? F.sunday, trigger: trigger, draft: draft,
                            maxHeight: 4_000, sessionDraft: FocusComposerDraft(), edits: edits, fold: fold, onClose: {})
        }
        @MainActor func saved(_ blocking: BlockingController, _ name: String, now: Date, fold: BlockRuleEditor.Fold? = nil) throws -> BlockRuleEditor {
            guard let rule = BlockRules.current(blocking: blocking, braise: nil, now: now).first(where: { $0.lists.contains { $0.name == name } }) else {
                throw CocoaError(.coderValueNotFound)
            }
            return BlockRuleEditor(subject: .rule(rule), blocking: blocking, braise: nil, focus: nil, now: now, maxHeight: 4_000,
                                   sessionDraft: FocusComposerDraft(), fold: fold, onClose: {})
        }
        func draft(_ lock: BlockLock) -> BlockRuleDraft {
            var value = BlockRuleDraft()
            value.endMinute = 18 * 60; value.listIDs = [F.socialID]; value.lock = lock
            return value
        }
        func list(_ id: String, _ make: @escaping @MainActor () -> BlocageListForm) -> GalleryEntry {
            panel("accueil/blocage-liste-" + id, width: 520, clock: .injected) { ctx in new(ctx); return AnyView(make()) }
        }
        func fold(_ id: String, _ make: @escaping @MainActor () throws -> (BlockingController?, ConcentrationController?, Date)) -> GalleryEntry {
            panel("accueil/reglages-travail-" + id, width: 720, clock: .injected) { ctx in
                new(ctx)
                let state = try make()
                return AnyView(VStack(spacing: 12) { ForEach([SettingsFold.work, .blocking]) { half in SettingsFoldCard(title: half.title, summary: "", open: .constant(true), id: half.rawValue) {
                    SettingsWorkContent(half: half, blocking: state.0, focus: state.1, now: state.2, onOpen: { _ in }, onDefinition: {}, onModules: {}, onBlocking: {})
                } } }.padding(24).background(HomeTheme.canvas))
            }
        }
        func part(_ part: SettingsWorkPart) -> GalleryEntry {
            panel("accueil/reglages-feuille-" + (part == .redSafety ? "secours" : part.rawValue), width: SettingsWorkSheet.width(part), clock: .injected) { ctx in
                new(ctx)
                let fixtures = GalleryConcentrationFixtures(), planned = try fixtures.planned()
                return AnyView(SettingsWorkSheet(part: part, maxHeight: 4_000,
                                                 fixture: .init(blocking: F.blockingNamedPasswords(), focus: planned.controller, braise: try braise(ctx),
                                                                prepared: preparedSessions(ctx), now: GalleryConcentrationFixtures.now, session: FocusComposerDraft()),
                                                 onRecording: {}, onWork: {}, onClose: {}))
            }
        }
        func settings(_ id: String, open: Bool, sizes: [GallerySize]) -> GalleryEntry {
            dashboard("accueil/" + id, section: .settings, pane: .home, sizes: sizes, prepare: { ctx in
                new(ctx)
                LaunchAtLoginManager.galleryState = .enabled
                ctx.cleanups.append { LaunchAtLoginManager.galleryState = nil }
            }, configure: { model, _ in if open { model.openWorkFold(nil) } })
        }
        let none = GalleryConcentrationFixtures.self
        var entries: [GalleryEntry] = []
        entries += page("vide", widths: [836, 1_000]) { _ in
            BlocagePageNew(blocking: F.blockingEmpty(), braise: nil, focus: nil, now: F.blockingNow)
        }
        // Monday 15:10: the locked rule and the limit run, the two others wait.
        entries += page("regles", widths: [836, 1_000, 1_480]) { ctx in
            BlocagePageNew(blocking: blocageRules(at: F.blockingNow), braise: try braise(ctx), focus: nil, now: F.blockingNow)
        }
        entries += page("limite-atteinte") { _ in
            BlocagePageNew(blocking: blocageRules(at: F.blockingNow, quotaUsed: 30), braise: nil, focus: nil, now: F.blockingNow)
        }
        entries += page("en-cours") { _ in BlocagePageNew(blocking: F.blockingActive(), braise: nil, focus: nil, now: F.blockingNow) }
        entries += page("mot-de-passe") { _ in BlocagePageNew(blocking: F.blockingGuarded(), braise: nil, focus: nil, now: F.blockingNow) }
        entries += page("seance") { _ in
            let fixtures = none.init()
            return BlocagePageNew(blocking: fixtures.blocking, braise: nil, focus: try fixtures.pomodoro(), now: none.now)
        }
        entries += page("erreur", widths: [836, 1_000]) { _ in
            let blocking = blocageRules(at: F.sunday)
            blocking.error = "Le fichier des blocages n’a pas pu être écrit."
            return BlocagePageNew(blocking: blocking, braise: nil, focus: nil, now: F.sunday, concentrationFailed: true)
        }
        entries += page("module-coupe") { _ in BlocagePageNew(blocking: nil, braise: nil, focus: nil, now: F.blockingNow) }
        entries += [
            panel("accueil/blocage-en-ce-moment", width: 640, clock: .injected) { ctx in
                new(ctx)
                return AnyView(BlocageLiveSheet(blocking: F.blockingActive(), braise: nil, focus: nil, now: F.blockingNow, maxHeight: 4_000) {})
            },
            panel("accueil/blocage-apercu", width: 720, clock: .injected) { ctx in
                new(ctx)
                let blocking = blocageRules(at: F.blockingNow)
                return AnyView(BlocageScreenPreview(rule: nil, lists: blocking.lists, now: F.blockingNow) {})
            },
            rule("nouvelle") { _ in fresh(F.blockingIdle()) },
            rule("nouvelle-sans-liste") { _ in fresh(F.blockingEmpty()) },
            rule("limiter") { _ in fresh(F.blockingIdle(), draft: draft(.free), edits: BlocageListEdits(action: .limit, quota: 30)) },
            rule("ralentir") { _ in fresh(F.blockingIdle(), draft: draft(.free), edits: BlocageListEdits(action: .slowDown, wait: 15)) },
            rule("toujours") { _ in fresh(F.blockingIdle(), trigger: .always, fold: .stop) },
            rule("pourquoi") { _ in fresh(F.blockingIdle(), draft: draft(.free), fold: .reason) },
            rule("pauses") { _ in fresh(F.blockingIdle(), draft: draft(.free), fold: .pauses) },
            rule("prevenir") { _ in
                var value = draft(.free); value.startMinute = 0; value.endMinute = 420; value.warnMinutes = 60
                return fresh(F.blockingIdle(), draft: value, fold: .warning)
            },
            rule("arret-libre") { _ in fresh(F.blockingIdle(), draft: draft(.free), fold: .stop) },
            rule("arret-strict") { _ in fresh(F.blockingIdle(), draft: draft(.typing), fold: .stop) },
            rule("arret-mot-de-passe") { _ in fresh(F.blockingNamedPasswords(), draft: draft(.password), fold: .stop) },
            rule("arret-verrouille") { _ in fresh(F.blockingIdle(), draft: draft(.locked), fold: .stop) },
            rule("ecran") { ctx in
                var value = draft(.free); value.red = true
                return fresh(F.blockingIdle(), draft: value, fold: .screen, braise: try braise(ctx))
            },
            rule("modifier") { _ in try saved(blocageRules(at: F.sunday), "Actualités", now: F.sunday) },
            rule("verrouillee") { _ in try saved(blocageRules(at: F.blockingNow), "Réseaux sociaux", now: F.blockingNow) },
            list("nouvelle") { BlocageListForm(controller: F.blockingIdle(), listID: nil, now: F.sunday, usage: { [
                GoalongActivityUsageItem(id: "tv", name: "TV", bundleIdentifier: "com.apple.TV", isWebsite: false, seconds: 3_600),
                GoalongActivityUsageItem(id: "youtube.com", name: "youtube.com", bundleIdentifier: nil, isWebsite: true, seconds: 1_800),
            ] }, maxHeight: 4_000, title: "Nouvelle liste", onMore: {}, onClose: { _ in }) },
            list("modifier") { BlocageListForm(controller: F.blockingIdle(), listID: F.socialID, now: F.sunday, maxHeight: 4_000,
                                               title: "Modifier la liste", onMore: {}, onClose: { _ in }) },
            list("autorisee") { BlocageListForm(controller: F.blockingIdle(), listID: F.focusID, now: F.sunday, maxHeight: 4_000,
                                                title: "Modifier la liste", onMore: {}, onClose: { _ in }) },
            fold("repos") { (F.blockingNamedPasswords(), try GalleryConcentrationFixtures().empty(), F.sunday) },
            fold("verrouille") { (F.blockingActive(), try GalleryConcentrationFixtures().empty(), F.blockingNow) },
            fold("modules-coupes") { (nil, nil, F.sunday) },
            settings("reglages-travail-ouvert", open: true, sizes: [.full(900), .full(1_240), .full(1_720)]),
            settings("reglages-travail-ferme", open: false, sizes: [.full(900)]),
        ]
        entries += SettingsWorkPart.allCases.map(part)
        // The window with its menu, at the smallest width.
        entries.append(dashboard("accueil/page-blocage-900", section: .blocking, sizes: [.full(900)], fixture: .classified, prepare: { ctx in new(ctx) }))
        return entries
    }
}
#endif
