#if os(macOS)
import AppKit
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// Programme (blocking page, list sheet, range popover, password) and the blocking surfaces (veil, app notice, freeze,
/// timer capsule). Taken from BlockingPageRenderingTests and BlockingTimerTests, on the gallery clock.
extension GalleryCatalog {
    static var blockingEntries: [GalleryEntry] {
        let F = GalleryFixtures.self
        func page(_ id: String, height: CGFloat, themes: [GalleryTheme] = GalleryTheme.standard,
                  at date: @escaping @MainActor () -> Date = { @MainActor in GalleryFixtures.blockingNow },
                  _ controller: @escaping @MainActor () -> BlockingController) -> GalleryEntry {
            panel(id, width: 900, height: height, themes: themes, clock: .injected) { _ in
                AnyView(BlockingPageContent(controller: controller(), now: date(), expanded: nil))
            }
        }
        let weekdays: Set<Int> = [1, 2, 3, 4, 5]
        /// The real list sheet (BlockListSheet), without its 760 pt limit, so the capture shows the whole list (R-60).
        @MainActor func listSheetWhole(controller: BlockingController, listID: UUID, now: Date) -> some View {
            BlockListSheet(controller: controller, listID: listID, now: now, maxHeight: .infinity, onDone: {})
        }
        var entries: [GalleryEntry] = [
            page("programme/vide", height: 900, themes: GalleryTheme.withContrast) { F.blockingEmpty() },
            page("programme/pret", height: 1_500, themes: GalleryTheme.withContrast, at: { F.sunday }) { F.blockingIdle() },
            page("programme/blocage-actif", height: 1_500) { F.blockingActive() },
            page("programme/blocage-ensuite", height: 1_500) { F.blockingContinued() },
            page("programme/declenche", height: 1_500) { F.blockingTriggered() },
            page("programme/mot-de-passe", height: 1_500) { F.blockingGuarded() },
            panel("programme/feuille-liste", width: 600, clock: .injected) { _ in
                AnyView(listSheetWhole(controller: F.blockingIdle(), listID: F.socialID, now: F.sunday))
            },
            panel("programme/feuille-liste-verrouillee", width: 600, clock: .injected) { _ in
                AnyView(listSheetWhole(controller: F.blockingActive(), listID: F.videoID, now: F.blockingNow))
            },
            panel("programme/selecteur-de-plage", width: 440, clock: .injected) { _ in
                AnyView(BlockingRangePopover(controller: F.blockingIdle(),
                    draft: BlockingRangeDraft(existing: nil, listIDs: [F.socialID], days: weekdays, start: 540, end: 720),
                    now: F.sunday, onClose: {}))
            },
            panel("programme/selecteur-mot-de-passe", width: 440, clock: .injected) { _ in
                AnyView(BlockingRangePopover(controller: F.blockingGuarded(),
                    draft: BlockingRangeDraft(existing: nil, listIDs: [F.socialID], days: weekdays, start: 540, end: 720,
                                              lock: .password),
                    now: F.blockingNow, onClose: {}))
            },
            // T-060 L3: the soft limit fields of a list with a quota, and the day's grace on the page.
            panel("programme/feuille-liste-limite-douce", width: 600, clock: .injected) { _ in
                AnyView(listSheetWhole(controller: F.blockingSoftLimit(), listID: F.socialID, now: F.sunday))
            },
            page("programme/blocage-sursis", height: 1_500) { F.blockingGraceOffered() },
            panel("blocking-surfaces/avis-limite-douce", width: 420, clock: .injected) { _ in
                AnyView(BlockingSoftLimitNotice(listName: "Réseaux sociaux", minutesLeft: 5).padding(20))
            },
            panel("blocking-surfaces/voile-quota-sursis", width: 1_100, height: 720, clock: .injected) { _ in
                let now = F.blockingNow
                let veil = BlockingVeilPresentation(reason: .quotaUsed("instagram.com", minutes: 20), listName: "Réseaux sociaux",
                    start: now.addingTimeInterval(-50 * 60), end: now.addingTimeInterval(70 * 60),
                    lock: .typing, breakMinutes: 5, breaksLeft: 2, graceMinutes: 5)
                return AnyView(BlockedSiteVeil(presentation: veil, now: now))
            },
            panel("blocking-surfaces/voile-sursis-sites", width: 1_100, height: 720, clock: .injected) { _ in
                let now = F.blockingNow
                let veil = BlockingVeilPresentation(reason: .quotaUsed("youtube.com", minutes: 20), listName: "Réseaux sociaux",
                    start: now.addingTimeInterval(-50 * 60), end: now.addingTimeInterval(70 * 60),
                    lock: .typing, graceSitesOnly: true)
                return AnyView(BlockedSiteVeil(presentation: veil, now: now))
            },
            // T-060 L2b: the named passwords listed in « Protection », and the profile picker in the editors.
            panel("programme/protection-mots-de-passe-nommes", width: 440, clock: .injected) { _ in
                AnyView(BlockingProtectionDetails(controller: F.blockingNamedPasswords()).padding(18))
            },
            panel("programme/protection", width: 440, clock: .injected) { _ in
                AnyView(BlockingProtectionDetails(controller: F.blockingIdle()).padding(18))
            },
            panel("programme/protection-mot-de-passe", width: 440, clock: .injected) { _ in
                AnyView(BlockingProtectionDetails(controller: F.blockingGuarded()).padding(18))
            },
            // A locked block runs and the background service that reopens Goalong is waiting, failed or running.
            panel("programme/protection-a-autoriser", width: 440, clock: .injected) { _ in
                AnyView(BlockingProtectionDetails(controller: F.blockingProtected(.awaitingApproval)).padding(18))
            },
            panel("programme/protection-indisponible", width: 440, clock: .injected) { _ in
                AnyView(BlockingProtectionDetails(controller: F.blockingProtected(.failed(GuardFailure.registrationRefused))).padding(18))
            },
            panel("programme/protection-renforcee", width: 440, clock: .injected) { _ in
                AnyView(BlockingProtectionDetails(controller: F.blockingProtected(.running)).padding(18))
            },
            panel("programme/composer-plus-tard", width: 820, clock: .injected) { _ in
                AnyView(BlockingNowComposer(controller: F.blockingIdle(), now: F.sunday, later: true, lock: .password).padding(24))
            },
            // T-060 L2b: « Mot de passe » with a named password: the profile menu and « Nouveau mot de passe… ».
            panel("programme/composer-mot-de-passe-nomme", width: 820, clock: .injected) { _ in
                AnyView(BlockingNowComposer(controller: F.blockingNamedPasswords(), now: F.sunday, lock: .password).padding(24))
            },
            panel("programme/mot-de-passe-a-creer", width: 480, clock: .injected) { _ in
                AnyView(BlockingPasswordSheet(controller: F.blockingIdle(), purpose: .create, onClose: {}))
            },
            panel("programme/mot-de-passe-a-saisir", width: 480, clock: .injected) { _ in
                AnyView(BlockingPasswordSheet(controller: F.blockingGuarded(),
                    purpose: .unlock(F.socialID, what: "Débloquer arrête ce blocage prévu jusqu’à 16:34."), onClose: {}))
            },
            // Mathis, 2026-12-08: « Verr. Maj activé » under the blocking password fields.
            panel("programme/mot-de-passe-verr-maj", width: 480, clock: .injected) { _ in
                AnyView(BlockingPasswordSheet(controller: F.blockingGuarded(),
                    purpose: .unlock(F.socialID, what: "Débloquer arrête ce blocage prévu jusqu’à 16:34."), onClose: {}, capsLock: true))
            },
            panel("programme/mot-de-passe-regle-verr-maj", width: 480, clock: .injected) { _ in
                AnyView(BlockingPasswordPrompt(title: "Éteindre cette règle ?", message: "Son arrêt demande le mot de passe de blocage.",
                    actionTitle: "Éteindre", submit: { _ in nil }, onClose: {}, capsLock: true))
            },
            panel("programme/saisie-de-texte", width: 560) { _ in
                AnyView(BlockingTypingChallengeSheet(text: String(repeating: "aB3kZ", count: 24), onSubmit: { _ in }, onCancel: {}))
            },
            panel("modules/reglages", width: 760) { _ in AnyView(GoalongModulesSettings(onOpen: { _ in }).padding(32)) },
            // Every module on, Blocage locked by a running « mot de passe » block: its switch is refused (UI-9 C).
            panel("modules/actifs-verrouille", width: 760, clock: .injected) { ctx in
                let modules = ctx.keep(GoalongModuleStore(defaults: ctx.defaults))
                for module in GoalongModule.allCases { modules.setEnabled(module, true) }
                return AnyView(GoalongModulesSettings(onOpen: { _ in }, modules: modules, blockingController: ctx.keep(F.blockingGuarded())).padding(32))
            },
        ]
        let veils: [(String, BlockingVeilPresentation.Reason)] = [
            ("voile-site", .site("youtube.com")),
            ("voile-navigateur", .unsupportedBrowser("Firefox")),
            ("voile-quota", .quotaUsed("instagram.com", minutes: 30)),
        ]
        entries += veils.map { name, reason in
            panel("blocking-surfaces/\(name)", width: 1_100, height: 720, clock: .injected) { _ in
                let now = F.blockingNow
                let veil = BlockingVeilPresentation(reason: reason, listName: "Réseaux sociaux",
                    start: now.addingTimeInterval(-50 * 60), end: now.addingTimeInterval(70 * 60),
                    lock: .locked, breakMinutes: 5, breaksLeft: 2,
                    feedback: BlockingListFeedback(listID: F.socialID, reason: "Finir le mémoire avant vendredi.",
                                                   attemptsToday: 3, earnedMinutesToday: 10))
                return AnyView(BlockedSiteVeil(presentation: veil, now: now))
            }
        }
        entries += [
            // Every break of the day taken, no extra break: the veil says so and when the block ends (UI-9).
            panel("blocking-surfaces/voile-pauses-prises", width: 1_100, height: 720, clock: .injected) { _ in
                let now = F.blockingNow
                let veil = BlockingVeilPresentation(reason: .site("youtube.com"), listName: "Réseaux sociaux",
                    start: now.addingTimeInterval(-50 * 60), end: now.addingTimeInterval(70 * 60),
                    lock: .locked, breakMinutes: 5, breaksLeft: 0,
                    feedback: BlockingListFeedback(listID: F.socialID, reason: "Finir le mémoire avant vendredi.",
                                                   attemptsToday: 3, earnedMinutesToday: 0))
                return AnyView(BlockedSiteVeil(presentation: veil, now: now))
            },
            // T-063: buttons set on the list, and the block's code typed on the veil and the cover (« Mot de passe »).
            panel("blocking-surfaces/voile-code-boutons", width: 1_100, height: 720, clock: .injected) { _ in
                let now = F.blockingNow
                var veil = BlockingVeilPresentation(reason: .site("youtube.com"), listName: "Sas de nuit",
                    start: now.addingTimeInterval(-50 * 60), end: now.addingTimeInterval(70 * 60), lock: .password)
                veil.screen = BlockScreenOffer(listID: F.socialID, codeRelease: true, openActions: [
                    BlockOpenAction(title: "Ouvrir Context Room", bundleIdentifier: "com.t3tools.t3code"),
                    BlockOpenAction(title: "Notes du soir", url: "https://example.com/notes")])
                return AnyView(BlockedSiteVeil(presentation: veil, now: now))
            },
            panel("blocking-surfaces/couverture-code-saisie", width: 1_100, height: 720, clock: .injected) { _ in
                let now = F.blockingNow
                var cover = CoveredAppPresentation(appName: "T3 Code", bundleIdentifier: "com.t3tools.t3code", listName: "Sas de nuit",
                    end: now.addingTimeInterval(70 * 60), lock: .password, returnName: "Notes")
                cover.screen = BlockScreenOffer(listID: F.socialID, codeRelease: true, openActions: [
                    BlockOpenAction(title: "Ouvrir Context Room", bundleIdentifier: "com.t3tools.t3code")])
                return AnyView(CoveredAppShield(presentation: cover, release: { _, _ in .ok }, startsWithCode: true))
            },
            panel("blocking-surfaces/code-mot-de-passe-faux", width: 440, clock: .injected) { _ in
                AnyView(BlockingCodeReleaseView(release: { _, _ in .ok }, onCancel: {}, onDone: {},
                    initialMessage: BlockingCodeReleaseView.message(.wrong(remaining: 3))).padding(20))
            },
            panel("blocking-surfaces/code-verr-maj", width: 440, clock: .injected) { _ in
                AnyView(BlockingCodeReleaseView(release: { _, _ in .ok }, onCancel: {}, onDone: {},
                    initialMessage: BlockingCodeReleaseView.message(.wrong(remaining: 3)), capsLock: true).padding(20))
            },
            // The AppKit password alerts (rule stop, quit, Jev) and the `block-list --ask` window after a refusal.
            panel("blocking-surfaces/alerte-mot-de-passe-verr-maj", width: 420, clock: .injected) { _ in
                AnyView(GalleryPasswordAlertAccessory(note: nil).frame(width: 380, height: 46).padding(20))
            },
            panel("blocking-surfaces/demande-mot-de-passe-faux-verr-maj", width: 420, clock: .injected) { _ in
                AnyView(GalleryPasswordAlertAccessory(note: BlockingPasswordHelp.wrongMessage(remaining: 4, lead: "Mot de passe incorrect : rien n’a changé"))
                    .frame(width: 380, height: 96).padding(20))
            },
            // T-portage G1: the whole `block-list --ask` window, laid out and never shown: one list, then a plan.
            panel("blocking-surfaces/demande-1-liste", width: 460, height: 460, clock: .injected) { _ in
                AnyView(GalleryAskWindow(prompt: GalleryAskWindow.one))
            },
            panel("blocking-surfaces/demande-8-listes", width: 460, height: 700, clock: .injected) { _ in
                AnyView(GalleryAskWindow(prompt: GalleryAskWindow.plan(8)))
            },
            panel("blocking-surfaces/demande-8-listes-fin", width: 460, height: 700, clock: .injected) { _ in
                AnyView(GalleryAskWindow(prompt: GalleryAskWindow.plan(8), atEnd: true))
            },
            panel("blocking-surfaces/demande-2-listes", width: 460, height: 700, clock: .injected) { _ in
                AnyView(GalleryAskWindow(prompt: GalleryAskWindow.plan(2)))
            },
            panel("blocking-surfaces/demande-banniere-8-listes", width: 440, clock: .injected) { _ in
                AnyView(BlockListAskBanner(listName: "", lists: 8) {}.padding(20))
            },
            panel("blocking-surfaces/avis-app", width: 420, clock: .injected) { _ in
                let now = F.blockingNow
                return AnyView(BlockedAppNotice(app: BlockAppRule(bundleIdentifier: "com.apple.Music", name: "Musique"),
                    end: now.addingTimeInterval(4_200), lock: .locked, listName: "Distractions",
                    feedback: BlockingListFeedback(listID: F.videoID, reason: "Finir le mémoire avant vendredi.",
                                                   attemptsToday: 2, earnedMinutesToday: 0))
                    .padding(20))
            },
            panel("blocking-surfaces/avis-app-sans-icone", width: 420, clock: .injected) { _ in
                // An app Goalong cannot read the icon of: its letter sits off the diagonal (UI-clair-09b).
                let now = F.blockingNow
                return AnyView(BlockedAppNotice(app: BlockAppRule(bundleIdentifier: "com.example.sans-icone", name: "Musique"),
                    end: now.addingTimeInterval(4_200), lock: .locked, listName: "Distractions",
                    feedback: BlockingListFeedback(listID: F.videoID, reason: "Finir le mémoire avant vendredi.",
                                                   attemptsToday: 2, earnedMinutesToday: 0))
                    .padding(20))
            },
            panel("blocking-surfaces/gel-du-mac", width: 1_280, height: 800, clock: .injected) { _ in
                AnyView(FrozenMacShield(freeze: F.freeze, now: F.blockingNow))
            },
        ]
        let timers: [(String, BlockingVisibleTimer)] = [
            ("minuteur-normal", .init(kind: .quota, listID: F.socialID, listName: "Échecs", remaining: 1_712)),
            ("minuteur-orange", .init(kind: .quota, listID: F.socialID, listName: "Échecs", remaining: 247)),
            ("minuteur-rouge", .init(kind: .quota, listID: F.socialID, listName: "Échecs", remaining: 42)),
            ("minuteur-arrete", .init(kind: .quota, listID: F.socialID, listName: "Échecs", remaining: 1_712, counting: false)),
            ("minuteur-pause", .init(kind: .breakTime, listID: F.socialID, listName: "Échecs", remaining: 268)),
        ]
        entries += timers.map { name, timer in
            // The capsule keeps its own colours over any desktop: one theme is enough.
            GalleryEntry("blocking-surfaces/\(name)", sizes: [.fixed(320, 64)], themes: [.light], clock: .none,
                         pageBackground: false, note: "Même rendu en clair et en sombre (couleurs propres)") { _ in
                // A flat desktop tone: a gradient would look like part of the capsule (UI-clair-36).
                AnyView(ZStack {
                    Color(white: 0.88)
                    BlockingTimerCapsule(timer: timer, pulse: 0)
                })
            }
        }
        return entries
    }
}

/// The AppKit alert of an ask, drawn from its own layout: the window is never ordered on screen.
private struct GalleryAskWindow: View {
    let prompt: BlockListAsk.Prompt
    var atEnd = false
    @Environment(\.colorScheme) private var scheme

    static var one: BlockListAsk.Prompt {
        let (before, after, _) = BlockListPlanTests.realCase()
        return BlockListAsk.prompt(current: before[0], next: after[0], keys: [nil], profileName: { _ in nil })
    }
    /// Deletions, widened hours, then lists tied to a rule.
    static func plan(_ count: Int) -> BlockListAsk.Prompt {
        let (before, after, deleted) = BlockListPlanTests.realCase()
        let ids = Array((deleted + after.map(\.id)).prefix(count)), values = after.filter { ids.contains($0.id) }
        let weakened = Set(deleted + [after[0].id])
        return BlockListPlan.prompt(.init(values: values, written: values, deleted: deleted, before: before, keys: [nil],
                                          weakened: weakened, order: ids), profileName: { _ in nil })
    }
    var body: some View {
        let picture = Self.draw(prompt, dark: scheme == .dark, atEnd: atEnd)
        Image(nsImage: picture).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    static func draw(_ prompt: BlockListAsk.Prompt, dark: Bool, atEnd: Bool) -> NSImage {
        let ask = BlockListAskWindow(prompt: prompt, onAccept: { _ in }, onDecline: {}), window = ask.renderWindow
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        guard let content = window.contentView else { return NSImage() }
        content.layoutSubtreeIfNeeded()
        func text(_ view: NSView) -> NSTextView? { (view as? NSTextView) ?? view.subviews.lazy.compactMap(text).first }
        if atEnd, let view = text(content) { view.scroll(NSPoint(x: 0, y: view.frame.height)) }
        let size = content.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32) else { return NSImage() }
        rep.size = size
        window.effectiveAppearance.performAsCurrentDrawingAppearance { content.cacheDisplay(in: content.bounds, to: rep) }
        let image = NSImage(size: size, flipped: false) { rect in
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill(); NSBezierPath(roundedRect: rect, xRadius: 16, yRadius: 16).fill()
            }
            rep.draw(in: rect); return true
        }
        return image
    }
}

/// The accessory of the AppKit password alerts, as the alert lays it out: the field, « Verr. Maj activé », and the
/// `block-list --ask` window's refusal line.
private struct GalleryPasswordAlertAccessory: NSViewRepresentable {
    let note: String?
    func makeNSView(context: Context) -> NSView {
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        return BlockingPasswordHelp.accessory(field, note: note.map { BlockListAskWindow.makeNote($0) }, capsLock: true)
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
#endif
