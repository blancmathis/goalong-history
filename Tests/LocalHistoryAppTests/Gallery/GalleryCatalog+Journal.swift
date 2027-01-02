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
                     extras: JournalDayExtras.Gallery? = nil,
                     paused: Bool = false, manuallyPaused: Bool = false, environment: ((inout GalleryEnvironment) -> Void)? = nil,
                     note: String? = nil, prepare: (@MainActor () throws -> Void)? = nil) -> [GalleryEntry] {
            // A whole page has one image per id: its width is in the id, except 1 240.
            let full = widths.map { (id: $0 == 1_240 ? id : "\(id)-\($0)", sizes: [GallerySize.full(CGFloat($0))]) }
            return (full + (windows.isEmpty ? [] : [(id: id, sizes: windows)])).map { one in dashboard(one.id, section: section, sizes: one.sizes, themes: themes, environment: environment, paused: paused, manuallyPaused: manuallyPaused,
                      fixture: fixture, period: period, note: note, reached: { JournalDayModel.inFlight == 0 && JournalTrendsModel.inFlight == 0 && JournalHealthModel.inFlight == 0 && JournalDayExtrasModel.inFlight == 0 }, prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                JournalDayPage.gallery = hook; JournalTrendsPage.gallery = trends; JournalDayExtras.gallery = extras
                ctx.cleanups.append { HabitsCenter.gallery = nil; GoalsCenter.gallery = nil; CheckinCenter.gallery = nil; JournalDayPage.gallery = nil; JournalTrendsPage.gallery = nil; JournalDayExtras.gallery = nil; JournalAwayCenter.gallery = nil; PhoneRuns.gallery = nil; GoalongNewInterface.currentOverride = nil }
                // Without goals of its own, the page says it could not read files that are not there (HOME is behind the link `/tmp`).
                let habits = try GalleryHabits.center(.empty)
                HabitsCenter.gallery = habits; GoalsCenter.gallery = try GalleryGoals.center(.empty, habits: habits)
                JournalAwayCenter.gallery = try GalleryJournalFixtures.awayCenter()
                PhoneRuns.gallery = PhoneRuns(store: try GalleryRuns.emptyStore())
                try prepare?()
            }, configure: { model, _ in
                if offset != 0 { model.selectDay(GalleryClock.at(0, 0, dayOffset: offset)) }
            }) }
        }
        let full = { try GalleryJournalFixtures.writeFullDay() }
        /// The same day, with the goals of the mock-up and their tasks.
        func goals(_ counted: Bool = true, more: Int = 0) -> @MainActor () throws -> Void {
            return {
                try GalleryJournalFixtures.writeFullDay()
                let habits = try GalleryHabits.center(.full), center = try GalleryGoals.center(.full, habits: habits)
                HabitsCenter.gallery = habits; GoalsCenter.gallery = center
                if counted { GalleryGoals.count(center) }
                for index in 0..<more { _ = center.add("Un objectif au nom assez long pour ne pas tenir sur sa ligne, numéro \(index + 1)") }
            }
        }
        return Array([
            journal("journal/jour", widths: [900, 1_240, 1_720]),
            journal("journal/jour-passe", widths: [900, 1_240, 1_720], day: -1, note: "Une journée entière : tâches, détours, trou, privé, arrêt, divers.", prepare: full),
            journal("journal/jour-passe-contraste", themes: [.lightContrast, .darkContrast], day: -1, prepare: full),
            journal("journal/fenetre", widths: [], windows: [.window, .minimum], day: -1, prepare: full),
            journal("journal/bloc-ouvert", widths: [900, 1_240], day: -1, hook: .init(opensLongest: true), prepare: full),
            journal("journal/compte-pour", widths: [], windows: [.window, .minimum], day: -1, hook: .init(counts: 1), prepare: full),
            journal("journal/compte-pour-bas", widths: [], windows: [.window], day: -1, hook: .init(counts: 3), prepare: full),
            journal("journal/objectif-lignes", widths: [900, 1_240], day: -1, note: "Le nom de l’objectif à la place de « Travail ».", prepare: goals()),
            journal("journal/compte-pour-objectif", widths: [], windows: [.window, .minimum], day: -1, hook: .init(counts: 1), prepare: goals()),
            journal("journal/objectif-choix", widths: [], windows: [.window, .minimum], day: -1, hook: .init(counts: 1, goals: true), prepare: goals()),
            journal("journal/objectif-aucun", widths: [], windows: [.window], day: -1, hook: .init(counts: 1, goals: true), note: "Rien n’est encore choisi.", prepare: goals(false)),
            journal("journal/objectif-choix-long", widths: [], windows: [.window, .minimum], day: -1, hook: .init(counts: 1, goals: true), prepare: goals(more: 14)),
            journal("journal/a-verifier", widths: [900, 1_240], hook: .init(checks: true), note: "Notes et Mail ne sont pas classés.", prepare: GalleryJournalFixtures.forgetNotes),
            journal("journal/trous", widths: [900, 1_240], note: "Aujourd’hui, deux trous sans nom : le lien en tête les compte.", prepare: GalleryJournalFixtures.writeMorning),
            journal("journal/trou-champ", widths: [900, 1_240], day: -1, hook: .init(names: true), note: "Un clic sur la ligne : le champ et l’objectif.", prepare: goals()),
            journal("journal/trou-champ-sans-objectif", day: -1, hook: .init(names: true), note: "Aucun objectif : pas de menu.", prepare: full),
            journal("journal/trou-nomme", widths: [900, 1_240], day: -1, note: "Un nom long sans objectif, un nom avec son objectif ; les totaux ne changent pas.",
                    prepare: { try goals()(); GalleryJournalFixtures.nameGaps() }),
            journal("journal/trou-modifie", widths: [900, 1_240], day: -1, hook: .init(names: true), note: "Un nom déjà donné : « Retirer » en plus.",
                    prepare: { try goals()(); GalleryJournalFixtures.nameGaps() }),
            journal("journal/calendrier", widths: [], windows: [.window, .minimum], day: -1, hook: .init(calendar: true), prepare: full),
            journal("journal/recherche", widths: [900, 1_240], day: -1, hook: .init(query: "Discord"), prepare: full),
            journal("journal/recherche-rien", day: -1, hook: .init(query: "Spotify"), prepare: full),
            journal("journal/a-classer", fixture: .realistic, day: -1, note: "Rien n’est encore classé : aucun temps n’est dit « travail »."),
            journal("journal/a-classer-menu", widths: [], windows: [.window, .minimum], fixture: .realistic, day: -1, hook: .init(mixed: true), note: "Un bloc mélangé : « Classer ces apps… » ouvre la feuille."),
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
            journal("journal/micro-camera", widths: [900, 1_240], day: -1, extras: .init(calls: true), note: "Une app avec la caméra, une app seule, une caméra sans app.",
                    prepare: { try full(); try GalleryJournalFixtures.writeCalls() }),
            journal("journal/micro-camera-long", widths: [900, 1_240], day: -1, extras: .init(calls: true), note: "Quatorze moments : huit, puis « Voir les 6 autres moments ».",
                    prepare: { try full(); try GalleryJournalFixtures.writeManyCalls() }),
            journal("journal/micro-camera-vide", widths: [900, 1_240], day: -1, extras: .init(calls: true), note: "Aucune mesure gardée : jamais un zéro.", prepare: full),
            journal("journal/micro-camera-pause", extras: .init(calls: true), manuallyPaused: true),
            journal("journal/sans-geste", widths: [900, 1_240], day: -1, extras: .init(quiet: true), prepare: { try GalleryJournalFixtures.writeFullDay(.reading) }),
            journal("journal/sans-geste-aucun", day: -1, extras: .init(quiet: true), prepare: full),
            journal("journal/sans-geste-avant", day: -1, extras: .init(quiet: true), note: "Un jour d’avant cette mesure.", prepare: { try GalleryJournalFixtures.writeFullDay(.none) }),
            journal("journal/jour-incomplet", day: -1, prepare: { try full(); try GalleryHomeFixtures.damageDay(offset: 1) }),
        ].joined()) + trendEntries(journal: { id, widths, themes, fixture, hook, paused, manual, note, prepare in
            journal(id, section: .overview, widths: widths, themes: themes, fixture: fixture, trends: hook, paused: paused, manuallyPaused: manual, note: note, prepare: prepare)
        })
    }
}

/// The runs a phone sent, through the store of the app.
@MainActor enum GalleryRuns {
    /// No run yet. Without it, the page says it could not read the file: see `realpath` under.
    static func emptyStore() throws -> PageFileStore<PhoneRunBook> {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // The store follows no symbolic link: the HOME under `/tmp` goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-runs", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        return PageFileStore<PhoneRunBook>(directory: directory, name: "runs")
    }
    static func use(day offset: Int, damaged: Bool = false) throws {
        let store = try emptyStore()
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
            try Data("{\"version\":1,\"runs\":[".utf8).write(to: store.directory.appendingPathComponent("runs.json"))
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

    /// A Zoom call with its camera, a browser alone, then a camera nobody claimed.
    static func writeCalls() throws {
        try call(9, 30, 42, "Zoom", "us.zoom.xos"); try call(9, 32, 30, nil, nil, camera: true)
        try call(13, 30, 6, "Safari", "com.apple.Safari"); try call(15, 0, 2, nil, nil, camera: true)
    }
    static func writeManyCalls() throws {
        for index in 0..<14 { try call(9 + index / 2, index % 2 * 30, 4 + Double(index), index % 3 == 0 ? "Slack" : "Zoom", index % 3 == 0 ? "com.tinyspeck.slackmacgap" : "us.zoom.xos") }
    }
    private static func call(_ hour: Int, _ minute: Int, _ minutes: Double, _ app: String?, _ bundle: String?, camera: Bool = false) throws {
        let start = GalleryClock.at(hour, minute, dayOffset: -1)
        try GoalongCallStore.save(.init(start: start, end: start.addingTimeInterval(minutes * 60), bundleIdentifier: bundle, application: app,
                                        microphone: !camera, camera: camera), root: AppPaths.applicationSupportDirectory)
    }

    /// What the rows say of the gestures: always recent, minutes of reading, or nothing (a day from before the measure).
    enum Gestures { case recent, reading, none }
    static func writeFullDay(_ gestures: Gestures = .recent) throws { try write(steps, gestures, dayOffset: -1) }
    /// Today until 09:38, with two times away from the screen.
    static func writeMorning() throws {
        let task = "Écrans de prise en main"
        try write([.window(chat, 5), .away(20), .window(figma("Accueil v3", task), 15), .away(18), .window(figma("Accueil v3", task), 30)], .recent, dayOffset: 0)
    }

    /// The names of the times away, in a folder of their own.
    static func awayCenter() throws -> JournalAwayCenter {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // The store follows no symbolic link: the HOME under `/tmp` goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-away", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        return JournalAwayCenter(store: .init(directory: directory, name: "away"))
    }
    /// The two times away of the whole day: a long name alone, then a short one with its goal.
    static func nameGaps() {
        func gap(_ hour: Int, _ minute: Int) -> GoalongDayBlocks.Gap {
            let start = GalleryClock.at(hour, minute, dayOffset: -1)
            return .init(start: start, end: start.addingTimeInterval(47 * 60), kind: .away)
        }
        let center = JournalAwayCenter.current
        center.name(gap(8, 18), "Rendez-vous chez le dentiste, puis courses de la semaine", goal: nil)
        center.name(gap(12, 24), "Déjeuner", goal: GoalsCenter.current.book.goals.first { $0.side == .health && $0.status == .active }?.id)
    }

    private static func write(_ steps: [Step], _ gestures: Gestures, dayOffset: Int) throws {
        let day = GalleryClock.at(0, 0, dayOffset: dayOffset)
        var events: [HistoryEvent] = [], now = GalleryClock.at(8, 10, dayOffset: dayOffset)
        func event(_ kind: EventKind, _ window: Window? = nil, _ reason: SuppressionReason? = nil, idle: TimeInterval = 4) {
            events.append(HistoryEvent(id: "galerie-j-\(events.count)", sessionID: "galerie", timestamp: now, kind: kind,
                app: window.map { AppSnapshot(name: $0.app, bundleIdentifier: $0.bundle, processIdentifier: 400) },
                window: window.map { WindowSnapshot(title: $0.title, role: "AXWindow", subrole: "AXStandardWindow") },
                url: window?.host.map { URLSnapshot(value: "https://\($0)/", host: $0, redactionApplied: false) },
                suppressionReason: reason,
                metadata: window == nil || gestures == .none ? nil : ForegroundUsageObservation(observedAt: now, idleSeconds: idle, isForegroundVisible: true).metadata(at: now)))
        }
        for step in steps {
            switch step {
            case let .window(window, minutes):
                event(.applicationActivated, window)
                for index in 0..<Int(minutes * 2) { now += 30; event(.heartbeat, window, idle: gestures == .reading ? Double((index + 1) % 8 * 30 + 4) : 4) }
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
