#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore
import LocalHistoryQueryCLI

/// T-portage C2b: Journal › Tendances, one entry per state of the page.
extension GalleryCatalog {
    typealias JournalEntry = (_ id: String, _ widths: [Int], _ themes: [GalleryTheme], _ fixture: GalleryFixtureHome.Kind, _ hook: JournalTrendsPage.Gallery?,
                              _ paused: Bool, _ manuallyPaused: Bool, _ note: String?, _ prepare: (@MainActor () throws -> Void)?) -> [GalleryEntry]

    static func trendEntries(journal: JournalEntry) -> [GalleryEntry] {
        func trends(_ id: String, widths: [Int] = [1_240], themes: [GalleryTheme] = GalleryTheme.standard, fixture: GalleryFixtureHome.Kind = .classified,
                    choice: JournalTrendsPage.Choice = .init(), weeksAgo: Int? = nil, loading: Bool = false, failed: Bool = false, detail: Bool = false, paused: Bool = false,
                    manuallyPaused: Bool = false, note: String? = nil,
                    prepare: (@MainActor () throws -> Void)? = { try GalleryTrendsFixtures.writeWeeks() }) -> [GalleryEntry] {
            journal(id, widths, themes, fixture, .init(choice: choice, weeksAgo: weeksAgo, loading: loading, failed: failed, detail: detail), paused, manuallyPaused, note, prepare)
        }
        func work(_ grouping: GoalongTrends.Grouping = .task, _ metric: GoalongTrendMetric = .work, _ range: JournalTrendsRange = .twelve) -> JournalTrendsPage.Choice {
            .init(topic: .work, range: range, metric: metric, grouping: grouping)
        }
        /// « Entraînement », from the runs of the gallery only.
        func training(_ id: String, widths: [Int] = [1_240], themes: [GalleryTheme] = GalleryTheme.standard, _ choice: TrainingHistoryChoice = .init(), weeksAgo: Int? = nil,
                      note: String? = nil, runs: Bool = true) -> [GalleryEntry] {
            trends("journal/tendances-entrainement" + id, widths: widths, themes: themes, choice: .init(topic: .training, training: choice), weeksAgo: weeksAgo, note: note,
                   prepare: { try GalleryTrendsFixtures.writeTraining(runs: runs) })
        }
        /// Twelve weeks of time, of Apple Santé and of answers in the evening.
        func body(_ id: String, widths: [Int] = [1_240], themes: [GalleryTheme] = GalleryTheme.standard, fixture: GalleryFixtureHome.Kind = .classified,
                  _ choice: JournalTrendsPage.Choice, weeksAgo: Int? = nil, note: String? = nil, days: Int = 83, answers: Bool = true, year: Bool = false) -> [GalleryEntry] {
            trends("journal/tendances-" + id, widths: widths, themes: themes, fixture: fixture, choice: choice, weeksAgo: weeksAgo, note: note, prepare: {
                if fixture == .classified { try GalleryTrendsFixtures.writeWeeks() }
                if year { try GalleryTrendsFixtures.writeMonths() }
                try GalleryTrendsFixtures.writeHealth(days: days)
                if answers { try GalleryTrendsFixtures.writeEvenings() }
            })
        }
        return Array([
            trends("journal/tendances-annee", widths: [900, 1_240, 1_720], choice: .init(range: .year), note: "Huit mois de mesure, dont un sans rien : « – », jamais 0.",
                   prepare: { try GalleryTrendsFixtures.writeWeeks(); try GalleryTrendsFixtures.writeMonths() }),
            trends("journal/tendances-annee-travail", widths: [900, 1_240], choice: work(.application, .work, .year),
                   prepare: { try GalleryTrendsFixtures.writeWeeks(); try GalleryTrendsFixtures.writeMonths() }),
            trends("journal/tendances-annee-mois-vide", choice: work(.task, .work, .year), weeksAgo: 4, note: "Le mois choisi n’a aucune mesure.",
                   prepare: { try GalleryTrendsFixtures.writeWeeks(); try GalleryTrendsFixtures.writeMonths() }),
            body("corps", widths: [900, 1_240, 1_720], .init(), note: "Travail, sommeil, pas et réponses du soir : six lignes."),
            body("corps-annee", .init(range: .year), days: 230, year: true),
            body("sommeil", widths: [900, 1_240, 1_720], .init(topic: .sleep), note: "La limite est dite : sommeil coupé à minuit."),
            body("sommeil-contraste", themes: [.lightContrast, .darkContrast], .init(topic: .sleep)),
            body("sommeil-semaine", widths: [900, 1_240], .init(topic: .sleep), weeksAgo: 3),
            body("sommeil-semaine-vide", .init(topic: .sleep), weeksAgo: 5),
            body("sommeil-pouls", .init(topic: .sleep, sleep: .pulse)),
            body("sommeil-annee", .init(topic: .sleep, range: .year), days: 230, year: true),
            body("sommeil-seul", fixture: .recordingOn, .init(topic: .sleep), note: "Première semaine du Mac : l’import a déjà ses courbes.", answers: false),
            body("sante", widths: [900, 1_240, 1_720], .init(topic: .health)),
            body("sante-pas", .init(topic: .health, health: .steps), answers: false),
            trends("journal/tendances-sante-vide", choice: .init(topic: .health), note: "L’import a été effacé pendant que la page était ouverte."),
            body("comparer", widths: [900, 1_240, 1_720], .init(topic: .work, compare: .sleep)),
            body("comparer-ressenti", .init(topic: .sleep, compare: .energy)),
            trends("journal/tendances-comparer-rien", choice: work(), note: "Sans autre source : seulement « Plus longue séance » et « Hors travail » à comparer."),
            chooser("", nil), chooser("-corps", .body, note: "Six lignes affichées : les autres attendent qu’une place se libère."),
            chooser("-peu", .work, [.work, .longest, .other, .energy]),
            trends("journal/tendances", widths: [900, 1_240, 1_720], note: "Douze semaines, dont une sans rien."),
            trends("journal/tendances-contraste", themes: [.lightContrast, .darkContrast], choice: work()),
            trends("journal/tendances-4-semaines", choice: .init(range: .four)),
            trends("journal/tendances-travail", widths: [900, 1_240, 1_720], choice: work()),
            trends("journal/tendances-travail-semaine", widths: [900, 1_240], choice: work(.application), weeksAgo: 3),
            trends("journal/tendances-travail-semaine-vide", choice: work(), weeksAgo: 5),
            trends("journal/tendances-seance-sites", choice: work(.website, .longest)),
            trends("journal/tendances-hors-travail-jours", choice: work(.day, .other, .four)),
            trends("journal/tendances-a-classer", fixture: .realistic, note: "Rien n’est encore classé.", prepare: nil),
            trends("journal/tendances-debut", choice: work(), note: "Quatre semaines de mesure sur douze.", prepare: nil),
            trends("journal/tendances-premiere-semaine", fixture: .recordingOn, prepare: nil),
            trends("journal/tendances-chargement", loading: true, prepare: nil),
            trends("journal/tendances-erreur", fixture: .recordingOn, failed: true, prepare: nil),
            trends("journal/tendances-illisible", prepare: { try GalleryTrendsFixtures.writeWeeks(); try GalleryHomeFixtures.damageDay(offset: 1) }),
            trends("journal/tendances-en-pause", manuallyPaused: true),
            trends("journal/tendances-detail", detail: true, note: "L’ancienne page « Activité », en attendant que chaque détail ait sa place.", prepare: nil),
            trends("journal/tendances-suspendu", paused: true, prepare: nil),
            training("", widths: [900, 1_240, 1_720], note: "Six séances par semaine, une partie manquée."),
            training("-contraste", themes: [.lightContrast, .darkContrast]),
            training("-semaine", weeksAgo: 3), training("-duree", widths: [900, 1_240], .init(metric: .time)), training("-effort", .init(metric: .effort)),
            training("-un-type", .init(name: "Course 8 km")), training("-seance", widths: [900, 1_240], .init(run: GalleryTrendsFixtures.openRun)),
            training("-vide", runs: false),
            trends("journal/tendances-entrainement-annee", widths: [900, 1_240], choice: .init(topic: .training, range: .year), note: "« Année » choisie ailleurs : grise, et la page dit pourquoi.",
                   prepare: { try GalleryTrendsFixtures.writeTraining(runs: true) }),
            trends("journal/tendances-avec-seances", prepare: { try GalleryTrendsFixtures.writeWeeks(); try GalleryTrendsFixtures.writeTraining() }),
        ].joined())
    }

    /// « Choisir les données », on its own.
    private static func chooser(_ id: String, _ open: JournalTrendData.Group?, _ available: [JournalTrendData] = JournalTrendData.allCases, note: String? = nil) -> [GalleryEntry] {
        [panel("journal/tendances-choisir" + id, width: JournalTrendsChooser.width, note: note) { ctx in
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
            return AnyView(JournalTrendsChooser(available: available, shown: .constant(JournalTrendsShown("")), open: open, onClose: {}))
        }]
    }
}

/// Twelve weeks whose length changes from one to the next, one of them without any record.
@MainActor enum GalleryTrendsFixtures {
    /// Minutes kept of each block, oldest week first.
    private static let lengths = [95, 120, 110, 140, 150, 135, 0, 160, 175, 150, 185, 215]

    /// The last « Course 8 km »: the one that « Voir le résultat » opens.
    static let openRun = UUID(uuidString: "3F2B8C1E-5D4A-4B6E-9F00-1234567890AB")!
    /// Six workouts a week, from Monday to Saturday. A digit: how hard it felt. A dot: missed.
    private static let weeks = ["33.2.4", "3323.4", "3.24.4", "332.44", "33.544", "..2.44", "332.4.", "333.44", "33.544", "332.54", "332.44", "333544"]
    static func writeTraining(runs filled: Bool = true) throws {
        func step(_ name: String, _ sets: Int, _ goal: StepGoal, _ rest: Int = 0) -> WorkoutStep { .init(name: name, sets: sets, goal: goal, restSeconds: rest) }
        let workouts = [
            Workout(name: "Technique de boxe", steps: [step("Corde à sauter", 3, .seconds(120), 30), step("Sac de frappe", 4, .seconds(180), 60)]),
            Workout(name: "Footing 5 km", steps: [step("Allure facile", 1, .seconds(1_800))]),
            Workout(name: "Renfo 40 min", steps: [step("Squats", 4, .reps(10), 90), step("Pompes", 4, .reps(12), 60), step("Gainage", 3, .seconds(45), 45)]),
            Workout(name: "Sparring de boxe", steps: [step("Corde à sauter", 3, .seconds(120), 30), step("Sparring", 6, .seconds(180), 60)]),
            Workout(name: "Course 8 km", steps: [step("Footing d’échauffement", 1, .seconds(600)), step("Allure régulière", 1, .seconds(1_800)), step("Retour au calme", 1, .seconds(300))]),
            Workout(name: "Sortie longue", steps: [step("Allure facile", 1, .metres(8_000))]),
        ]
        let minutes = [58, 30, 41, 62, 45, 66], calendar = GalleryClock.calendar
        let starts = GoalongTrends.weekStarts(count: weeks.count, now: GalleryClock.now, calendar: calendar)
        var book = TrainingBook(), kept = TrainingRuns()
        if filled {
            book.workouts = workouts
            for (index, workout) in workouts.enumerated() { book.week[String(index + 1)] = .init(workoutID: workout.id, since: GoalongSystemSourceFiles.dayKey(starts[0])) }
            for (week, (start, marks)) in zip(starts, weeks).enumerated() {
                for (index, mark) in marks.enumerated() {
                    guard let effort = mark.wholeNumberValue, let day = calendar.date(byAdding: .day, value: index, to: start), day < GalleryClock.today else { continue }
                    let workout = workouts[index]
                    kept.runs.append(TrainingRun(workoutID: workout.id, workoutName: workout.name, startedAt: day.addingTimeInterval(18.5 * 3_600), day: GoalongSystemSourceFiles.dayKey(day),
                                                 activeSeconds: (minutes[index] + (week * 5 + index * 3) % 7 - 6 + week / 2) * 60, finished: true, stepsDone: workout.steps.count, stepsTotal: workout.steps.count,
                                                 effort: effort, steps: workout.steps.map { TrainingRunStep(name: $0.name, goal: $0.goal, sets: $0.sets, setsDone: $0.sets) }))
                }
            }
            if let last = kept.runs.lastIndex(where: { $0.workoutName == "Course 8 km" }) { kept.runs[last].id = openRun }
        }
        let folder = AppPaths.applicationSupportDirectory.appendingPathComponent("Training", isDirectory: true)
        try KeptJSONFile<TrainingBook>(url: folder.appendingPathComponent("workouts.json")).save(book)
        try KeptJSONFile<TrainingRuns>(url: folder.appendingPathComponent("runs.json")).save(kept)
    }
    /// A few days in each of the months before the twelve weeks; one of them stays empty, and the first ones are before the journal.
    static func writeMonths() throws {
        let calendar = GalleryClock.calendar, minutes = [120, 150, 0, 170, 140]
        guard let first = GoalongTrends.weekStarts(count: weeks.count, now: GalleryClock.now, calendar: calendar).first else { return }
        let starts = GoalongTrends.monthStarts(count: 12, now: GalleryClock.now, calendar: calendar).filter { $0 < first }.suffix(minutes.count)
        for (start, length) in zip(starts, minutes) where length > 0 {
            for day in GoalongTrends.monthDays(from: start, now: GalleryClock.now, calendar: calendar).dropFirst(4).prefix(6) where day < first {
                let offset = calendar.dateComponents([.day], from: day, to: GalleryClock.today).day ?? 0
                let events = GalleryFixtureHome.workDay(day, offset: offset).filter { event in
                    let minute = Int(event.timestamp.timeIntervalSince(day) / 60)
                    return GalleryFixtureHome.blocks(day, offset: offset).contains { $0.0 <= minute && minute < min($0.1, $0.0 + length) }
                }
                if !events.isEmpty { try GalleryFixtureHome.write(events, day: day) }
            }
        }
    }

    /// Nights, steps and resting pulse, read by the import of the app and kept by its archive. The week five weeks ago is left out.
    static func writeHealth(days: Int) throws {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = GalleryClock.timeZone; format.dateFormat = "yyyy-MM-dd HH:mm:ss xx"
        func record(_ type: String, _ value: String, _ unit: String, _ start: Date, _ end: Date) -> String {
            "<Record type=\"\(type)\" sourceName=\"Apple Watch\" unit=\"\(unit)\" value=\"\(value)\" startDate=\"\(format.string(from: start))\" endDate=\"\(format.string(from: end))\"/>"
        }
        let starts = GoalongTrends.weekStarts(count: 7, now: GalleryClock.now, calendar: GalleryClock.calendar), left = starts[1]..<starts[2]
        var body = ""
        for ago in 0...days {
            let day = GalleryClock.at(0, 0, dayOffset: -ago)
            guard !left.contains(day) else { continue }
            let wave = (ago * 7) % 11, slow = ago / 14
            body += record("HKCategoryTypeIdentifierSleepAnalysis", "HKCategoryValueSleepAnalysisAsleepCore", "", GalleryClock.at(23, 5 + wave * 3, dayOffset: -ago - 1),
                           GalleryClock.at(6, 45 + wave - slow, dayOffset: -ago))
            body += record("HKQuantityTypeIdentifierRestingHeartRate", "\(52 + wave % 4 + slow / 2)", "count/min", GalleryClock.at(7, 0, dayOffset: -ago), GalleryClock.at(7, 1, dayOffset: -ago))
            body += record("HKQuantityTypeIdentifierStepCount", "\(6_200 + wave * 410 - slow * 120)", "count", GalleryClock.at(8, 0, dayOffset: -ago), GalleryClock.at(8, 50, dayOffset: -ago))
        }
        let xml = Data("<?xml version=\"1.0\"?><HealthData locale=\"fr_FR\"><ExportDate value=\"\(format.string(from: GalleryClock.now))\"/>\(body)</HealthData>".utf8)
        let options = GoalongHealthImportOptions(from: GalleryClock.at(0, 0, dayOffset: -days), through: GalleryClock.today, timezone: GalleryClock.timeZone)
        try GoalongHealthArchive.save(GoalongHealthImport.read(data: xml, options: options), root: AppPaths.applicationSupportDirectory)
    }

    /// The answers of ten weeks of evenings, a few of them missing.
    static func writeEvenings() throws {
        let moved = ["Le plan est relu", "Deux pages écrites", "Le bilan est envoyé, avec les remarques de tout le monde sur la première partie", "Rien de fini"]
        var book = CheckinBook()
        for ago in 1...70 where ago % 6 != 0 {
            let wave = (ago * 7) % 11
            book.keep(.init(kind: .evening, day: HabitDay(GalleryClock.today, calendar: GalleryClock.calendar) - ago, minute: 1_320,
                            answers: ["energy": .scale(2 + wave % 4), "day": .scale(3 + wave % 3), "moved": .text(moved[ago % moved.count])]))
        }
        // Its real folder: the store refuses the link that `/tmp` is, and `resolvingSymlinksInPath` gives `/tmp` back.
        let base = FileManager.default.temporaryDirectory.path
        let real = realpath(base, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let folder = URL(fileURLWithPath: real ?? base, isDirectory: true).appendingPathComponent("gallery-trends-checkin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let store = PageFileStore<CheckinBook>(directory: folder, name: "checkin")
        try store.save(book)
        CheckinCenter.gallery = CheckinCenter(store: store, clock: { GalleryClock.now }, plan: { _, _ in })
    }
    static func writeWeeks() throws {
        let starts = GoalongTrends.weekStarts(count: lengths.count, now: GalleryClock.now, calendar: GalleryClock.calendar)
        for (start, length) in zip(starts, lengths) {
            for day in GoalongTrends.days(from: start, now: GalleryClock.now, calendar: GalleryClock.calendar) where day < GalleryClock.today {
                let offset = GalleryClock.calendar.dateComponents([.day], from: day, to: GalleryClock.today).day ?? 0
                let blocks = GalleryFixtureHome.blocks(day, offset: offset).map { ($0.0, min($0.1, $0.0 + length)) }.filter { $0.0 < $0.1 }
                let events = GalleryFixtureHome.workDay(day, offset: offset).filter { event in
                    let minute = Int(event.timestamp.timeIntervalSince(day) / 60)
                    return blocks.contains { $0.0 <= minute && minute < $0.1 }
                }
                if events.isEmpty {
                    let parts = GalleryClock.calendar.dateComponents([.year, .month, .day], from: day)
                    try? FileManager.default.removeItem(at: AppPaths.eventsDirectory
                        .appendingPathComponent(String(format: "%04d-%02d-%02d.jsonl", parts.year!, parts.month!, parts.day!)))
                } else { try GalleryFixtureHome.write(events, day: day) }
            }
        }
    }
}
#endif
