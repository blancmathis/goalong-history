#if os(macOS)
import Foundation
import LocalHistoryCore
import SwiftUI
@testable import LocalHistoryApp

/// Main window pages (spec C §6: shell, Activité, Définition du travail, Historique, Temps d'écran, Conversations IA, Bilan…).
extension GalleryCatalog {
    /// `homeDirectoryForCurrentUser` answers `/Users/exemple` until the entry ends. Set last, after the fixture is
    /// written in the shard HOME: only text read from the home (a command to copy) changes.
    static func showFixedHome(_ ctx: GalleryContext) {
        let key = "CFFIXED_USER_HOME"
        let previous = ProcessInfo.processInfo.environment[key]
        setenv(key, "/Users/exemple", 1)
        ctx.cleanups.append { if let previous { setenv(key, previous, 1) } else { unsetenv(key) } }
    }

    /// The day's contexts by task with the member's verdicts (Définition du travail › Vérifier et corriger, and the sheet
    /// Activité opens with « Corriger »), loaded from the classified fixture.
    static var workReviewEntry: GalleryEntry {
        var review: GoalongWorkReviewModel?
        return GalleryEntry("mon-travail/correction-du-classement", sizes: [.fitWidth(720)], clock: .injected,
                            ready: { _ in review.map { $0.loadedDay != nil && !$0.loading } ?? false }) { ctx in
            try GalleryFixtureHome.install(.classified)
            let model = ctx.keep(GoalongWorkReviewModel())
            review = model
            return AnyView(GoalongWorkReviewCard(review: model, day: GalleryClock.today, focusTask: "Atlas",
                                                 loadsOnAppear: true).padding(24))
        }
    }

    /// Contexts waiting for the next automatic pass (nothing to answer).
    static var galleryWaitingStates: GoalongWorkStateModel.Snapshot {
        var snapshot = GoalongWorkStateModel.Snapshot()
        snapshot.counts = [.classified: 4, .waiting: 9, .toClarify: 0, .tooShort: 6]
        snapshot.seconds = [.classified: 7_800, .waiting: 5_400, .tooShort: 420]
        snapshot.pendingGroups = 5
        return snapshot
    }

    /// Contexts the classification could not decide, longest first: the only state that asks for something.
    static var galleryClarifyStates: GoalongWorkStateModel.Snapshot {
        func question(_ title: String, _ host: String?, _ app: String, _ seconds: TimeInterval) -> GoalongWorkStateModel.Question {
            let label = GoalongWorkContext.Label(application: app, bundleIdentifier: nil, host: host, title: title)
            return .init(id: GoalongWorkContext.key(label), label: label, seconds: seconds, reason: .agentUnsure)
        }
        var snapshot = GoalongWorkStateModel.Snapshot()
        snapshot.questions = [question("Notes de réunion Atlas", "notion.so", "Safari", 2_280), question("Maquettes", "figma.com", "Safari", 1_260),
                              question("Idées de lancement", nil, "Notes", 540)]
        snapshot.counts = [.classified: 12, .waiting: 2, .toClarify: snapshot.questions.count, .tooShort: 4]
        snapshot.seconds = [.classified: 12_600, .waiting: 600, .toClarify: 4_080, .tooShort: 300]
        return snapshot
    }

    static var dashboardEntries: [GalleryEntry] {
        [workReviewEntry] + [
            // Activité, the home page: a realistic, classified day at the real, minimum and large window sizes, whole
            // page, high contrast; then the week, the month, the same day before any verdict and the sparse states.
            dashboard("activite/jour-realiste", section: .overview, sizes: [.window, .minimum, .large, .full(1240)],
                      themes: GalleryTheme.withContrast, fixture: .classified),
            dashboard("activite/7-jours", section: .overview, sizes: [.window, .full(1240)], fixture: .classified, period: 7),
            dashboard("activite/28-jours", section: .overview, sizes: [.window, .full(1240)], fixture: .classified, period: 28),
            // T-049 B2: the three states of the classification, then the sheet of questions (GalleryCatalog+Settings).
            dashboard("activite/etat-classe", section: .overview, sizes: [.window, .full(1240)], fixture: .classified),
            dashboard("activite/etat-en-attente", section: .overview, sizes: [.window, .full(1240)], fixture: .realistic,
                      prepare: { _ in GoalongWorkStateModel.galleryOverride = galleryWaitingStates },
                      configure: { _, ctx in ctx.cleanups.append { GoalongWorkStateModel.galleryOverride = nil } }),
            dashboard("activite/etat-a-preciser", section: .overview, sizes: [.window, .full(1240)], fixture: .classified,
                      prepare: { _ in GoalongWorkStateModel.galleryOverride = galleryClarifyStates },
                      configure: { _, ctx in ctx.cleanups.append { GoalongWorkStateModel.galleryOverride = nil } }),
            dashboard("activite/non-classe", section: .overview, sizes: [.window, .full(1240)], fixture: .realistic),
            dashboard("activite/journee-vide", section: .overview, sizes: [.window, .full(1240)], fixture: .recordingOn),
            dashboard("activite/traces-isolees", section: .overview, sizes: [.window, .full(1240)], fixture: .sparse),
            dashboard("activite/enregistrement-desactive", section: .overview),
            // Developer mode shows the preview switch; the preview itself is page state, not reachable from here.
            dashboard("activite/mode-developpeur", section: .analytics, sizes: [.window, .full(1240)], fixture: .recordingOn,
                      configure: { _, ctx in ctx.defaults.set(true, forKey: GoalongDeveloperPreferences.enabledKey) }),
            dashboard("activite/permission-manquante", section: .overview,
                      environment: { $0.permissions = .galleryMissing }, fixture: .recordingOn),
            dashboard("fenetre/interactions-indisponibles", section: .overview,
                      environment: { $0.inputTapWorks = false }, fixture: .recordingOn,
                      note: "bannière « Les clics et la frappe ne parviennent pas à Goalong… », et statut "
                          + "« Pas d’interactions » dans la barre latérale"),
            dashboard("fenetre/pause-globale", section: .overview, sizes: [.window, .full(1240)], paused: true),
            dashboard("fenetre/stockage-plein", section: .overview, environment: { $0.storageFailure = .diskFull },
                      fixture: .recordingOn),
            dashboard("fenetre/stockage-refuse", section: .history, environment: { $0.storageFailure = .permissionDenied },
                      fixture: .recordingOn),
            dashboard("fenetre/espace-faible", section: .overview, sizes: [.window, .full(1240)], environment: { $0.freeBytes = 900_000_000 },
                      fixture: .recordingOn),
            // « Mon travail » is the pane « Définition du travail » of Réglages (spec-blocages-20261110 § 6). The ids stay,
            // so the comparison shows the move. The first entry names the pane; the others take the old destination
            // (`.work`), which the app routes to the same pane.
            dashboard("mon-travail/vide", section: .settings, pane: .work, sizes: [.window, .full(1240)]),
            dashboard("mon-travail/definition-enregistree", section: .work, configure: { _, _ in
                try JevWorkContextStore.shared.save("Goalong : app macOS et site. Atlas : préparer le lancement.",
                    applications: "Xcode et GitHub pour Goalong. T3 Code pour coder avec les agents.",
                    content: "Documentation Swift, e-mails clients, rédaction de posts Goalong.",
                    procrastination: "jeux, x.com, youtube.com")
            }),
            // Definition and the member's own verdicts (agent not allowed: allowing it would start a ChatGPT
            // account check, a process). The review is open on the gallery day, Atlas unfolded: --full shows the
            // contexts by task with their verdicts (C2-couverture-03).
            // --full only: at window size the review sits below the fold and the image matches
            // definition-et-donnees (C3-couverture-04).
            dashboard("mon-travail/classement-avec-donnees", section: .work, sizes: [.full(1240)],
                      fixture: .classified, reached: { (GoalongWorkReviewModel.lastLoadedRowCount ?? 0) > 0 },
                      configure: { _, _ in GoalongWorkPage.galleryReviewFocusTask = "Atlas" }),
            dashboard("mon-travail/definition-et-donnees", section: .work, fixture: .realistic, configure: { _, _ in
                try JevWorkContextStore.shared.save("Atlas : préparer le lancement de l’app mobile.",
                    applications: "Xcode, Terminal et GitHub pour Atlas.",
                    content: "Documentation Swift, notes de lancement.",
                    procrastination: "youtube.com, Messages")
            }),
            // T-049 B2: « Vos réponses » (app, site and context answers, changeable) and « Usage du classement ».
            dashboard("mon-travail/reponses-et-usage", section: .work, sizes: [.full(1240)], fixture: .classified,
                      configure: { _, _ in
                          let work = GoalongWorkStore.shared, day = GoalongWorkAgent.dayString(GalleryClock.today)
                          work.setRule(scope: .application, target: "com.apple.mail", label: "Mail", verdict: .work, day: day)
                          work.setRule(scope: .site, target: "youtube.com", label: "youtube.com", verdict: .other, day: day)
                          work.setRule(scope: .site, target: "docs.atlas.example", label: "docs.atlas.example", verdict: .work, day: day)
                          work.recordUsage(day: day, at: GalleryClock.now.addingTimeInterval(-3_600), tokens: 7_400, estimated: false,
                                           background: true, weeklyBefore: 11, weeklyAfter: 12)
                      }),
            dashboard("historique/vide", section: .history, sizes: [.window, .full(1240)]),
            dashboard("historique/journee-vide", section: .history, sizes: [.window, .full(1240)], fixture: .recordingOn),
            // R4e-suite B: the gallery clock is 23 Oct, so the entry above shows today (« pas encore »); this one shows the day before.
            dashboard("historique/journee-passee-vide", section: .history, fixture: .recordingOn,
                      configure: { model, _ in
                          model.selectDay(GalleryClock.calendar.date(byAdding: .day, value: -1, to: GalleryClock.today) ?? GalleryClock.today)
                      }),
            dashboard("historique/chronologie", section: .history, sizes: [.window, .minimum, .full(1240)],
                      fixture: .realistic),
            // R-61 (T-043 R2c, décision 1): « enregistrement/journal » drew the same PNG as historique/vide (section
            // .activity opens the same page). 6bc0d8ad removed it for that reason, e2fef957 put it back only for the
            // DashboardSection coverage guard; the entry is gone again and the guard names .activity as covered by
            // historique/ (scripts/gallery.py NOT_COVERED says so).
            // R8-2: the large window shows several rows; the default one shows the fade.
            dashboard("partage/avec-donnees", section: .share, sizes: [.window, .large, .full(1240)], fixture: .realistic),
            dashboard("temps-ecran/vide", section: .screenTime, sizes: [.window, .full(1240)]),
            dashboard("conversations-ia/vide", section: .agentActivity, sizes: [.window, .full(1240)]),
            dashboard("partage/vide", section: .share, sizes: [.window, .full(1240)]),
            dashboard("confidentialite/choix-par-defaut", section: .privacy, sizes: [.window, .full(1240)]),
            dashboard("confidentialite/pause-globale", section: .privacy, sizes: [.window, .full(1240)], paused: true),
            dashboard("confidentialite/suivi-actif", section: .privacy, sizes: [.window, .full(1240)], fixture: .realistic),
            // The page shows the install command with the home folder: a fixed displayed home, not the shard's
            // `/tmp/goalong-gallery-<run>/shard-N-…`, which changes every run.
            // UI-9 (36): the installed app's executable, not the xctest runner's.
            dashboard("terminal/aide", section: .cli, sizes: [.window, .full(1240)], configure: { _, ctx in
                showFixedHome(ctx)
                GoalongCLIInstallation.galleryExecutableURL = URL(fileURLWithPath: "/Applications/Goalong History.app/Contents/MacOS/Goalong History")
                ctx.cleanups.append { GoalongCLIInstallation.galleryExecutableURL = nil }
            }),
            // T-c1: the link off (default), no device.
            dashboard("telephone/page", section: .phone, sizes: [.window, .full(1240)]),
            // T-c1: on, Tailscale ready, a code shown and one linked phone. No listener: a fixed state only.
            dashboard("telephone/code-et-appareil", section: .phone, sizes: [.window, .full(1240)], configure: { _, ctx in
                let now = GoalongToday.now
                var environment = PhoneLinkService.Environment()
                environment.wallClock = { now }
                environment.macName = { "Mac" }
                environment.usageRoot = ctx.home
                let service = PhoneLinkService(environment: environment, store: nil)
                service.showForGallery(code: "K7QH3MZP", expires: now.addingTimeInterval(600), devices: [
                    PhoneLinkDevice(id: "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab", name: "Pixel 11", platform: "android", appVersion: "0.1.0",
                                    tokenHash: "", pairedAt: now.addingTimeInterval(-86_400), lastSeen: now.addingTimeInterval(-300)),
                ])
                PhoneLinkRuntime.shared.showForGallery(address: "100.101.102.103", service: service)
                ctx.cleanups.append { PhoneLinkRuntime.shared.resetAfterGallery() }
            }),
            // T-mobile D5: before a code, what will leave; then one phone allowed, one not yet, one browser.
            dashboard("telephone/choix-et-droits", section: .phone, sizes: [.full(1240)], configure: { _, ctx in
                let now = GoalongToday.now
                var environment = PhoneLinkService.Environment()
                environment.wallClock = { now }
                environment.macName = { "Mac" }
                environment.usageRoot = ctx.home
                let service = PhoneLinkService(environment: environment, store: nil)
                func device(_ digit: Int, _ name: String, _ platform: String, _ sharing: PhoneLinkSharing? = nil) -> PhoneLinkDevice {
                    PhoneLinkDevice(id: "3f2b8c1e-5d4a-4b6e-9f00-12345678900\(digit)", name: name, platform: platform, appVersion: "0.1.0", tokenHash: "",
                                    pairedAt: now.addingTimeInterval(-86_400), lastSeen: now.addingTimeInterval(-300 * Double(digit)), sharing: sharing)
                }
                service.showForGallery(code: "", expires: now.addingTimeInterval(-1), devices: [
                    device(1, "Pixel 11", "android", PhoneLinkSharing(allowedAt: now)), device(2, "Pixel 6a", "android"), device(3, "iPhone (Safari)", "web"),
                ])
                PhoneLinkRuntime.shared.showForGallery(address: "100.101.102.103", service: service)
                ctx.cleanups.append { PhoneLinkRuntime.shared.resetAfterGallery() }
            }),
            dashboard("concentration/page", section: .concentration, sizes: [.window, .full(1240)]),
            dashboard("distractions/page", section: .distractions),
            dashboard("programme/page", section: .blocking),
            // R8-5: the open page has its sidebar entry, selected. T-048 B1: no module; never used yet.
            dashboard("braise/page-fenetre", section: .braise),
            dashboard("ambiance/page-fenetre", section: .ambiance),
        ]
    }
}
#endif
