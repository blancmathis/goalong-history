#if os(macOS)
import Foundation
import LocalHistoryCore
import SwiftUI
@testable import LocalHistoryApp

/// T-portage, lot C5: « Entraînement », its editor and its live session, frozen at the moments of the mock-up.
extension GalleryCatalog {
    private static func step(_ name: String, _ sets: Int, _ goal: StepGoal, _ rest: Int = 0) -> WorkoutStep { .init(name: name, sets: sets, goal: goal, restSeconds: rest) }

    private static let trainingWorkouts: [Workout] = [
        Workout(name: "Footing 5 km", steps: [step("Footing d’échauffement", 1, .seconds(300)), step("Allure facile", 1, .seconds(1_500)), step("Retour au calme", 1, .seconds(300))]),
        Workout(name: "Technique de boxe", steps: [step("Corde à sauter", 3, .seconds(120), 30), step("Shadow boxing", 3, .seconds(180), 60), step("Sac de frappe", 4, .seconds(180), 60), step("Étirements", 1, .seconds(300))]),
        Workout(name: "Renfo 40 min", steps: [step("Échauffement", 1, .seconds(480)), step("Squats", 4, .reps(10), 90), step("Pompes", 4, .reps(12), 60), step("Fentes", 3, .reps(10), 90), step("Gainage", 3, .seconds(45), 45), step("Étirements", 1, .seconds(300))]),
        Workout(name: "Sparring de boxe", steps: [step("Corde à sauter", 3, .seconds(120), 30), step("Shadow boxing", 2, .seconds(180), 60), step("Sparring", 6, .seconds(180), 60), step("Étirements", 1, .seconds(300))]),
        Workout(name: "Course 8 km", steps: [step("Footing d’échauffement", 1, .seconds(600)), step("Allure régulière", 1, .seconds(1_800)), step("Retour au calme", 1, .seconds(300))]),
        Workout(name: "Sortie longue", steps: [step("Allure facile", 1, .metres(8_000))]),
    ]

    static var trainingEntries: [GalleryEntry] {
        let all = trainingWorkouts
        /// The six workouts over the week, today's one done or not, one day missed.
        func install(done: Bool, plan: Bool = true) throws {
            let folder = AppPaths.applicationSupportDirectory.appendingPathComponent("Training", isDirectory: true)
            let today = TrainingStore.weekday(GalleryClock.today)
            var book = TrainingBook(workouts: all)
            // The workout of today is « Course 8 km » whatever the day of the gallery.
            let days = [today: 4, today % 7 + 1: 0, (today + 2) % 7 + 1: 1, (today + 3) % 7 + 1: 2, (today + 4) % 7 + 1: 3, (today + 5) % 7 + 1: 5]
            if plan { for (day, index) in days { book.week[String(day)] = .init(workoutID: all[index].id, since: "2026-01-01") } }
            try KeptJSONFile<TrainingBook>(url: folder.appendingPathComponent("workouts.json")).save(book)
            var runs = TrainingRuns()
            for (day, index) in days where day < today || (done && day == today) {
                guard index != 3, let date = Calendar.current.date(byAdding: .day, value: day - today, to: GalleryClock.today) else { continue }
                runs.runs.append(.init(workoutID: all[index].id, workoutName: all[index].name, startedAt: date, day: GoalongSystemSourceFiles.dayKey(date), activeSeconds: 2_400, finished: true, stepsDone: 1, stepsTotal: 1))
            }
            try KeptJSONFile<TrainingRuns>(url: folder.appendingPathComponent("runs.json")).save(runs)
        }
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append {
                GoalongNewInterface.currentOverride = nil; TrainingPage.startDay = nil; TrainingLive.shared.show(nil, now: 0)
                TrainingStore.shared.notice = nil; TrainingStore.shared.undo = nil
            }
        }
        func page(_ id: String, sizes: [GallerySize] = [.full(1_240)], themes: [GalleryTheme] = GalleryTheme.standard, note: String? = nil,
                  prepare: @escaping @MainActor () throws -> Void) -> GalleryEntry {
            dashboard("entrainement/" + id, section: .training, sizes: sizes, themes: themes, note: note, prepare: { ctx in new(ctx); try prepare() })
        }
        func sheet(_ id: String, _ make: @escaping @MainActor (TrainingStore) -> WorkoutEditorSheet) -> GalleryEntry {
            panel("entrainement/feuille-" + id, width: 620, clock: .injected) { ctx in
                new(ctx); try install(done: false)
                let store = TrainingStore(); store.reload()
                return AnyView(make(store).goalongControls())
            }
        }
        /// The workout of today, with these goals.
        func serve(_ ctx: GalleryContext, _ titles: [String]) throws {
            let goals = try GalleryGoals.show(ctx)
            let folder = AppPaths.applicationSupportDirectory.appendingPathComponent("Training", isDirectory: true)
            let chosen = WorkoutGoalBook(goals: [all[4].id.uuidString: titles.compactMap { GalleryGoals.id($0, in: goals) }])
            try KeptJSONFile<WorkoutGoalBook>(url: folder.appendingPathComponent("workout-goals.json")).save(chosen)
        }
        func served(_ id: String, width: CGFloat = 1_240, _ titles: [String]) -> GalleryEntry {
            dashboard("entrainement/" + id, section: .training, sizes: [.full(width)], prepare: { ctx in new(ctx); try install(done: true); try serve(ctx, titles) })
        }
        /// The live view alone, in the size of a window.
        func live(_ id: String, _ index: Int, width: CGFloat = 1_240, height: CGFloat = 900, _ move: @escaping (inout WorkoutPlayer) -> Double) -> GalleryEntry {
            panel("entrainement/direct-" + id, width: width, height: height, clock: .injected) { ctx in
                new(ctx)
                var player = WorkoutPlayer(all[index], now: 0)!
                let now = move(&player), live = TrainingLive(store: TrainingStore(), clock: { 0 }, beep: { _ in })
                live.show(player, now: now)
                return AnyView(WorkoutLiveView(live: live).goalongControls())
            }
        }
        func over(_ id: String, ticked: Bool, seconds: Int, effort: Int? = nil, done: Int = 3, isShort: Bool = false, canKeep: Bool = true) -> GalleryEntry {
            panel("entrainement/direct-" + id, width: 1_240, height: 900, clock: .injected) { ctx in
                new(ctx)
                var player = WorkoutPlayer(all[4], now: 0)!
                if done == 3 { _ = player.advance(to: 100_000) }
                player.finish(Double(seconds))
                let live = TrainingLive(store: TrainingStore(), clock: { 0 }, beep: { _ in })
                live.show(player, now: Double(seconds), ending: .init(run: .init(workoutID: all[4].id, workoutName: all[4].name, startedAt: GalleryClock.today, day: "2026-09-07",
                                                                                activeSeconds: seconds, finished: done == 3, stepsDone: done, stepsTotal: 3, effort: effort),
                                                                      ticked: ticked, isShort: isShort, canKeep: canKeep))
                return AnyView(WorkoutLiveView(live: live).goalongControls())
            }
        }
        return [
            page("jour-fait", themes: GalleryTheme.withContrast, prepare: { try install(done: true) }),
            page("jour-fait-900", sizes: [.full(900)], prepare: { try install(done: true) }), page("jour-fait-1720", sizes: [.full(1_720)], prepare: { try install(done: true) }),
            page("a-faire", note: "Le point bleu du menu.", prepare: { try install(done: false) }), page("a-faire-900", sizes: [.full(900)], prepare: { try install(done: false) }),
            page("autre-jour", prepare: { try install(done: false); TrainingPage.startDay = TrainingStore.weekday(GalleryClock.today) % 7 + 1 }),
            page("sans-semaine", prepare: { try install(done: false, plan: false) }),
            page("premier-jour", prepare: {}), page("premier-jour-900", sizes: [.full(900)], prepare: {}),
            page("supprimee", prepare: { try install(done: false); TrainingStore.shared.reload(); TrainingStore.shared.delete(all[3].id) }),
            page("illisible", prepare: {
                let folder = AppPaths.applicationSupportDirectory.appendingPathComponent("Training", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("{ illisible".utf8).write(to: folder.appendingPathComponent("workouts.json"))
            }),
            served("objectifs", ["Retrouver la forme", "Lancer la plateforme"]), served("objectifs-long-900", width: 900, [GalleryGoals.longTitle, "Retrouver la forme", "Lancer la plateforme"]),
            panel("entrainement/feuille-objectifs", width: 620, clock: .injected) { ctx in
                new(ctx); try install(done: false); try serve(ctx, ["Retrouver la forme"])
                let store = TrainingStore(); store.reload()
                return AnyView(WorkoutEditorSheet(workout: all[4], store: store, showsGoals: true) {}.goalongControls())
            },
            sheet("nouvelle") { WorkoutEditorSheet(workout: nil, store: $0) {} },
            sheet("lue") { WorkoutEditorSheet(workout: nil, store: $0, name: "Boxe technique", words: "5 min d’échauffement, 4 x 3 min de sac de frappe avec 1 min de repos, 3 x 12 pompes") {} },
            sheet("nom-pris") { WorkoutEditorSheet(workout: nil, store: $0, name: "course 8 km", words: "Footing 5 km") {} },
            sheet("modifier") { WorkoutEditorSheet(workout: all[1], store: $0, onStart: { _ in }) {} },
            sheet("sans-nom") { WorkoutEditorSheet(workout: nil, store: $0, words: "Footing 5 km") {} },
            sheet("valeur-fausse") { WorkoutEditorSheet(workout: Workout(id: all[1].id, name: all[1].name, steps: [.init(name: "Corde à sauter", sets: 0, goal: .seconds(60))]), store: $0, openStep: 0) {} },
            sheet("etape") { WorkoutEditorSheet(workout: all[1], store: $0, openStep: 2) {} },
            sheet("jours") { WorkoutEditorSheet(workout: all[1], store: $0, showsDays: true) {} },
            sheet("reecrire") { WorkoutEditorSheet(workout: all[4], store: $0, showsWords: true) {} },
            live("etape", 4) { _ in 9.2 }, live("etape-900", 4, width: 900, height: 620) { _ in 9.2 },
            live("repetitions", 2) { _ = $0.skip(1); return 3 }, live("repetitions-900", 2, width: 900, height: 620) { _ = $0.skip(1); return 3 },
            live("repos", 2) { _ = $0.skip(0); _ = $0.done(1); return 3 }, live("respire", 2) { _ = $0.skip(0); _ = $0.done(1); return 10 },
            live("prepare", 1) { _ = $0.advance(to: 120); return 148 }, live("pause", 1) { $0.pause(42); return 42 },
            live("distance", 5) { _ in 751 },
            over("fini", ticked: false, seconds: 2_730), over("fini-effort", ticked: true, seconds: 40, effort: 3),
            over("arretee", ticked: false, seconds: 240, done: 1, isShort: true), over("trop-courte", ticked: false, seconds: 20, done: 0, isShort: true, canKeep: false),
            dashboard("entrainement/direct-fenetre", section: .training, sizes: [.window], note: "Le direct couvre toute la fenêtre, menu compris.", prepare: { ctx in
                new(ctx); try install(done: false)
                TrainingLive.shared.show(WorkoutPlayer(all[4], now: 0), now: 9.2)
            }),
        ]
    }
}
#endif
