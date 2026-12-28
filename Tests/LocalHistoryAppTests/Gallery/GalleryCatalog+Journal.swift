#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage J1a: « Journal », tabs « Jour » and « Tendances », one entry per state of the page.
extension GalleryCatalog {
    static var journalEntries: [GalleryEntry] {
        func journal(_ id: String, section: DashboardSection = .history, widths: [Int] = [1_240], windows: [GallerySize] = [], themes: [GalleryTheme] = GalleryTheme.standard,
                     fixture: GalleryFixtureHome.Kind = .classified, day offset: Int = 0, period: Int = 1, hook: JournalDayPage.Gallery? = nil, trends: JournalTrendsPage.Gallery? = nil,
                     paused: Bool = false, manuallyPaused: Bool = false, environment: ((inout GalleryEnvironment) -> Void)? = nil,
                     note: String? = nil, prepare: (@MainActor () throws -> Void)? = nil) -> [GalleryEntry] {
            // A whole page has one image per id: its width is in the id, except 1 240.
            let full = widths.map { (id: $0 == 1_240 ? id : "\(id)-\($0)", sizes: [GallerySize.full(CGFloat($0))]) }
            return (full + (windows.isEmpty ? [] : [(id: id, sizes: windows)])).map { one in dashboard(one.id, section: section, sizes: one.sizes, themes: themes, environment: environment, paused: paused, manuallyPaused: manuallyPaused,
                      fixture: fixture, period: period, note: note, reached: { JournalDayModel.inFlight == 0 && JournalTrendsModel.inFlight == 0 }, prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                JournalDayPage.gallery = hook; JournalTrendsPage.gallery = trends
                ctx.cleanups.append { JournalDayPage.gallery = nil; JournalTrendsPage.gallery = nil; PhoneRuns.gallery = nil; GoalongNewInterface.currentOverride = nil }
                try prepare?()
            }, configure: { model, _ in
                if offset != 0 { model.selectDay(GalleryClock.at(0, 0, dayOffset: offset)) }
            }) }
        }
        let full = { try GalleryJournalFixtures.writeFullDay() }
        return Array([
            journal("journal/jour", widths: [900, 1_240, 1_720]),
            journal("journal/jour-passe", widths: [900, 1_240, 1_720], day: -1, note: "Une journée entière : tâches, détours, trou, privé, arrêt, divers.", prepare: full),
            journal("journal/jour-passe-contraste", themes: [.lightContrast, .darkContrast], day: -1, prepare: full),
            journal("journal/fenetre", widths: [], windows: [.window, .minimum], day: -1, prepare: full),
            journal("journal/bloc-ouvert", widths: [900, 1_240], day: -1, hook: .init(opensLongest: true), prepare: full),
            journal("journal/compte-pour", widths: [], windows: [.window, .minimum], day: -1, hook: .init(counts: 1), prepare: full),
            journal("journal/compte-pour-bas", widths: [], windows: [.window], day: -1, hook: .init(counts: 3), prepare: full),
            journal("journal/a-verifier", widths: [900, 1_240], hook: .init(checks: true), note: "Notes et Mail ne sont pas classés.", prepare: GalleryJournalFixtures.forgetNotes),
            journal("journal/calendrier", widths: [], windows: [.window, .minimum], day: -1, hook: .init(calendar: true), prepare: full),
            journal("journal/recherche", widths: [900, 1_240], day: -1, hook: .init(query: "Discord"), prepare: full),
            journal("journal/recherche-rien", day: -1, hook: .init(query: "Spotify"), prepare: full),
            journal("journal/a-classer", fixture: .realistic, day: -1, note: "Rien n’est encore classé : aucun temps n’est dit « travail »."),
            journal("journal/matin-vide", widths: [900, 1_240], fixture: .recordingOn, note: "Aucun jour avant celui-ci : « Voir hier » n’existe pas."),
            journal("journal/jour-vide", widths: [900, 1_240], day: -60, note: "Un jour passé sans activité."),
            journal("journal/premier-jour", widths: [900, 1_240, 1_720], fixture: .empty),
            journal("journal/permission-retiree", environment: { $0.permissions = .galleryMissing }),
            journal("journal/disque-plein", widths: [900, 1_240], environment: { $0.storageFailure = .diskFull }),
            journal("journal/ecriture-refusee", environment: { $0.storageFailure = .permissionDenied }),
            journal("journal/en-pause", widths: [900, 1_240], manuallyPaused: true),
            journal("journal/suspendu", widths: [], windows: [.window], paused: true),
            journal("journal/courses", widths: [900, 1_240], day: -1, note: "Trois courses du téléphone : entière, partielle, distance inconnue.", prepare: { try full(); try GalleryRuns.use(day: -1) }),
            journal("journal/courses-ouvertes", widths: [900, 1_240], day: -1, hook: .init(opensRuns: true), prepare: { try full(); try GalleryRuns.use(day: -1) }),
            journal("journal/courses-abimees", note: "Le fichier était abîmé : la copie d’avant est lue, et la page le dit.", prepare: { try GalleryRuns.use(day: 0, damaged: true) }),
            journal("journal/chargement", widths: [900, 1_240], hook: .init(loading: true)),
            journal("journal/erreur", hook: .init(error: "Cette journée n’a pas pu être lue.")),
            journal("journal/jour-incomplet", day: -1, prepare: { try full(); try GalleryHomeFixtures.damageDay(offset: 1) }),
        ].joined()) + trendEntries(journal: { id, widths, themes, fixture, hook, paused, manual, note, prepare in
            journal(id, section: .overview, widths: widths, themes: themes, fixture: fixture, trends: hook, paused: paused, manuallyPaused: manual, note: note, prepare: prepare)
        })
    }
}

/// The runs a phone sent, through the store of the app.
@MainActor enum GalleryRuns {
    static func use(day offset: Int, damaged: Bool = false) throws {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // The store follows no symbolic link: the HOME under `/tmp` goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-runs", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        let store = PageFileStore<PhoneRunBook>(directory: directory, name: "runs")
        func run(_ id: String, _ hour: Int, _ minute: Int, _ moving: Int, _ meters: Int?, partial: Bool = false, climb: Int? = nil, _ splits: [Int] = [], _ last: PhoneRun.Rest? = nil,
                 source: String = PhoneRun.goalong) -> PhoneRun {
            let start = GalleryClock.at(hour, minute, dayOffset: offset), zone = GalleryClock.calendar.timeZone.secondsFromGMT(for: start)
            return PhoneRun(id: id, start: start, end: start.addingTimeInterval(Double(moving + 66)), startOffset: zone, endOffset: zone, seconds: moving, moving: moving, meters: meters, partial: partial,
                            climb: climb, splits: splits, last: last, source: source)
        }
        var book = PhoneRunBook()
        book.put(run("galerie-1", 7, 12, 1_893, 5_800, climb: 24, [317, 339, 344, 339, 298], .init(meters: 800, seconds: 256)))
        if !damaged {
            book.put(run("galerie-2", 12, 34, 4_329, 12_480, partial: true, climb: 131, [351, 344, 349, 340, 338, 352, 347, 341, 345, 350, 343, 339], .init(meters: 480, seconds: 190)))
            book.put(run("galerie-3", 18, 2, 1_520, nil, source: "com.example.run"))
        }
        try store.save(book)
        if damaged {
            var next = book; next.remove("autre"); try store.save(next)
            try Data("{\"version\":1,\"runs\":[".utf8).write(to: directory.appendingPathComponent("runs.json"))
        }
        PhoneRuns.gallery = PhoneRuns(store: store)
    }
}

/// A whole day of the mock-up's kind, yesterday: written like the recorder writes it, one row every thirty seconds.
@MainActor enum GalleryJournalFixtures {
    private struct Window { let app: String, bundle: String, host: String?, title: String, verdict: GoalongWorkVerdict?, task: String? }
    private static func figma(_ title: String, _ task: String) -> Window { .init(app: "Figma", bundle: "com.figma.Desktop", host: nil, title: title, verdict: .work, task: task) }
    private static func code(_ title: String, _ task: String) -> Window { .init(app: "Xcode", bundle: "com.apple.dt.Xcode", host: nil, title: title, verdict: .work, task: task) }
    private static let chat = Window(app: "Messages", bundle: "com.apple.MobileSMS", host: nil, title: "Discord — messages privés", verdict: .other, task: nil)
    private static let video = Window(app: "Safari", bundle: "com.apple.Safari", host: "youtube.com", title: "À regarder plus tard", verdict: .other, task: nil)
    private static let review = Window(app: "Safari", bundle: "com.apple.Safari", host: "exemple.fr", title: "Revue de design", verdict: nil, task: nil)
    private static let notes = Window(app: "Notes", bundle: "com.apple.Notes", host: nil, title: "Idées", verdict: nil, task: nil)
    private static let mail = Window(app: "Mail", bundle: "com.apple.mail", host: nil, title: "Boîte de réception", verdict: nil, task: nil)

    private enum Step { case window(Window, Double), away(Double), hidden(Double), stopped(Double) }
    /// From 08:10.
    private static var steps: [Step] {
        let first = "Écrans de prise en main", second = "Parcours d’inscription", third = "États vides"
        return [
            .window(chat, 8), .away(47),
            .window(figma("Accueil v3", first), 18), .window(chat, 1), .window(figma("Accueil v3", first), 14), .window(code("Onboarding.swift", first), 15),
            .window(chat, 1), .window(figma("Bouton principal", first), 13), .window(chat, 1), .window(figma("Accueil v3", first), 7),
            .window(review, 45),
            .window(figma("Créer un compte", second), 8), .window(chat, 1), .window(code("Validation.swift", second), 7), .window(video, 5),
            .window(code("SignUp.swift", second), 9), .window(chat, 1), .window(figma("Erreurs de validation", second), 7), .window(code("SignUp.swift", second), 7),
            .window(video, 3), .window(code("Validation.swift", second), 12),
            .window(code("SignUpTests.swift", "Tests d’inscription"), 20),
            .window(chat, 4), .away(47), .window(chat, 9), .hidden(12), .away(3),
            .window(figma("Liste vide", third), 24), .window(chat, 2), .window(figma("Liste vide", third), 20), .window(code("EmptyState.swift", third), 6),
            .stopped(23),
            .window(notes, 1), .window(mail, 1.5), .window(review, 1),
            .window(code("Architecture.md", "RFC d’architecture"), 40),
        ]
    }

    /// Two applications of today without an answer.
    static func forgetNotes() {
        for (label, _, _) in GalleryFixtureHome.verdicts where ["Notes", "Mail"].contains(label.application) {
            GoalongWorkStore.shared.correct(key: label.key, label: label, verdict: nil, task: nil, day: "2026-10-23")
        }
    }

    static func writeFullDay() throws {
        let day = GalleryClock.at(0, 0, dayOffset: -1)
        var events: [HistoryEvent] = [], now = GalleryClock.at(8, 10, dayOffset: -1)
        func event(_ kind: EventKind, _ window: Window? = nil, _ reason: SuppressionReason? = nil) {
            events.append(HistoryEvent(id: "galerie-j-\(events.count)", sessionID: "galerie", timestamp: now, kind: kind,
                app: window.map { AppSnapshot(name: $0.app, bundleIdentifier: $0.bundle, processIdentifier: 400) },
                window: window.map { WindowSnapshot(title: $0.title, role: "AXWindow", subrole: "AXStandardWindow") },
                url: window?.host.map { URLSnapshot(value: "https://\($0)/", host: $0, redactionApplied: false) },
                suppressionReason: reason,
                metadata: window == nil ? nil : ForegroundUsageObservation(observedAt: now, idleSeconds: 4, isForegroundVisible: true).metadata(at: now)))
        }
        for step in steps {
            switch step {
            case let .window(window, minutes):
                event(.applicationActivated, window)
                for _ in 0..<Int(minutes * 2) { now += 30; event(.heartbeat, window) }
            case let .away(minutes): event(.sessionLocked); now += minutes * 60
            case let .hidden(minutes):
                for _ in 0..<Int(minutes) { event(.heartbeat, nil, .privateBrowserWindow); now += 60 }
            case let .stopped(minutes): event(.recorderStopped); now += minutes * 60; event(.recorderStarted)
            }
        }
        event(.recorderStopped)
        try GalleryFixtureHome.write(events, day: day)
        let parts = GalleryClock.calendar.dateComponents([.year, .month, .day], from: day)
        let key = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        for case let .window(window, _) in steps {
            guard let verdict = window.verdict else { continue }
            let label = GoalongWorkContext.Label(application: window.app, bundleIdentifier: window.bundle, host: window.host,
                                                 title: GoalongWorkContext.displayTitle(window.title))
            GoalongWorkStore.shared.correct(key: label.key, label: label, verdict: verdict, task: window.task, day: key)
        }
    }
}
#endif
