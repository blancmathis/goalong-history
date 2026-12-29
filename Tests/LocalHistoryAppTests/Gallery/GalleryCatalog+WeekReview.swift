#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage W1: « Bilan de la semaine » over the window, and the two cards it adds to the Journal.
extension GalleryCatalog {
    static var weekReviewEntries: [GalleryEntry] {
        func review(_ id: String, _ state: GalleryWeek.State, width: CGFloat = 1_240, height: CGFloat = 900, themes: [GalleryTheme] = GalleryTheme.standard,
                    note: String? = nil) -> GalleryEntry {
            panel("bilan-semaine/" + id, width: width, height: height, themes: themes, clock: .injected, note: note) { ctx in
                let reading = try GalleryWeek.use(state, ctx)
                return AnyView(WeekReviewPage(week: GalleryWeek.today.monday, reading: reading, onClose: {}, onOpen: { _, _ in }).frame(width: width, height: height))
            }
        }
        func rounds(_ id: String, _ state: GalleryRounds.State, day: Int, width: CGFloat = 904) -> GalleryEntry {
            panel("bilan-semaine/" + id, width: width, clock: .injected) { ctx in
                RoundsCenter.gallery = try GalleryRounds.center(state)
                ctx.cleanups.append { RoundsCenter.gallery = nil }
                return AnyView(VStack(spacing: 20) {
                    JournalRounds(day: GalleryWeek.today + day) { _ in }
                    JournalWeekRow(day: GalleryWeek.today + day) { _, _ in }
                }.padding(20).background(HomeTheme.canvas))
            }
        }
        return [
            review("plein", .full, themes: GalleryTheme.withContrast),
            review("plein-836", .full, width: 836),
            review("etroit", .full, width: 700, note: "Une colonne : la page défile."),
            review("vide", .empty, note: "Rien n’est noté ni mesuré : dit en mots, jamais zéro."),
            review("sans-mesure", .gaps, note: "Trois jours sans mesure, un jour pas classé."),
            review("long", .long, note: "Noms très longs, sept soirs, beaucoup d’objectifs."),
            review("lecture", .reading),
            review("suspendu", .suspended),
            review("echec", .failed),
            rounds("journal-programme", .current, day: -3),
            rounds("journal-programme-etroit", .current, day: -3, width: 560),
            rounds("journal-programme-fini", .finished, day: 0),
        ]
    }
}

/// The week of the gallery's own Friday.
@MainActor enum GalleryWeek {
    enum State { case full, empty, gaps, long, reading, suspended, failed }
    static var today: HabitDay { HabitDay(GalleryClock.now, calendar: GalleryClock.calendar) }

    private static func folder(_ name: String) throws -> URL {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // The store follows no symbolic link: the HOME under `/tmp` goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    static func use(_ state: State, _ ctx: GalleryContext) throws -> WeekReviewReading {
        try GalleryRoutines.useNone(ctx)
        let blank = state == .empty, long = state == .long
        let habits = try GalleryHabits.center(blank ? .empty : .full), goals = try GalleryGoals.center(blank ? .empty : .full, habits: habits)
        let checkin = CheckinCenter(store: .init(directory: try folder("gallery-week-checkin"), name: "checkin"), clock: { GalleryClock.now }, plan: { _, _ in })
        let reviews = WeekReviewCenter(store: .init(directory: try folder("gallery-week"), name: "weeks"), clock: { GalleryClock.now })
        let notes = QuickNotes(folder: try folder("gallery-week-notes"), clock: { GalleryClock.now })
        HabitsCenter.gallery = habits; GoalsCenter.gallery = goals; RoundsCenter.gallery = try GalleryRounds.center(blank ? .none : .current)
        CheckinCenter.gallery = checkin; WeekReviewCenter.gallery = reviews; QuickNotes.gallery = notes
        ctx.cleanups.append {
            HabitsCenter.gallery = nil; GoalsCenter.gallery = nil; RoundsCenter.gallery = nil
            CheckinCenter.gallery = nil; WeekReviewCenter.gallery = nil; QuickNotes.gallery = nil
        }
        let monday = today.monday
        var time: [UUID: TimeInterval] = [:]
        if !blank {
            let lines = ["La page d’accueil est écrite", "Deux appels, puis le plan du lancement", "Les captures sont prêtes", "Relu tout le parcours"]
            for (index, line) in lines.enumerated() {
                let words = long ? String(repeating: line + ", ", count: 4) : line
                var run = CheckinRun(.evening)
                while !run.isOver {
                    switch run.question.id {
                    case "day": run.give(.scale(3 + index % 3)); run.next()
                    case "moved": run.give(.text(words)); run.next()
                    default: run.skip()
                    }
                }
                checkin.finish(run, on: monday + index)
            }
            for text in ["Regarder les billets de train", "Appeler l’atelier"] {
                notes.add(text)
                if let note = notes.waiting.last { notes.put(note.id, .later) }
            }
            if long { for index in 1...4 { goals.add("Un objectif au nom vraiment très long pour voir comment la ligne se coupe, numéro \(index)") } }
            let acting = goals.rules.acting
            for (index, goal) in acting.prefix(long ? 6 : 2).enumerated() {
                time[goal.id] = 7_800 - Double(index) * 900
                goals.addAction("Relire", to: goal.id)
                if let action = goals.rules.actions(goal.id).last { goals.toggleAction(action.id) }
            }
            reviews.keep("", goal: acting.first?.id, week: monday - 7)
            reviews.keep(long ? String(repeating: "Commencer tôt marche mieux. ", count: 6) : "Commencer tôt marche mieux", goal: acting.dropFirst().first?.id, week: monday)
        }
        switch state {
        case .reading: return WeekReviewReading(work: nil, state: .reading)
        case .suspended: return WeekReviewReading(work: nil, state: .suspended)
        case .failed: return WeekReviewReading(work: nil, state: .failed)
        case .empty: return WeekReviewReading(work: WeekWork((0..<5).map { .init(day: monday + $0, seen: .nothing) }, before: [], today: today))
        case .gaps:
            let seen: [WeekWork.Seen] = [.nothing, .time(15_000), .nothing, .unsorted, .time(6_000)]
            return WeekReviewReading(work: work(seen), time: time)
        case .full, .long: return WeekReviewReading(work: work([.time(18_300), .time(15_000), .time(20_400), .time(12_600), .time(6_000)]), time: time)
        }
    }
    private static func work(_ seen: [WeekWork.Seen]) -> WeekWork {
        let monday = today.monday
        return WeekWork(seen.enumerated().map { .init(day: monday + $0.offset, seen: $0.element) },
                        before: (0..<7).map { .init(day: monday - 7 + $0, seen: .time($0 < 5 ? 14_400 : 0)) }, today: today)
    }
}
#endif
