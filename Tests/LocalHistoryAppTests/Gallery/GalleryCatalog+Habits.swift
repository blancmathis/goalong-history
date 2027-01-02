#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C3: the page « Habitudes », its sheet, and what the habits change on « Accueil ».
extension GalleryCatalog {
    static var habitsEntries: [GalleryEntry] {
        func use(_ state: GalleryHabits.State, _ ctx: GalleryContext) throws {
            HabitsCenter.gallery = try GalleryHabits.center(state)
            RoundsCenter.gallery = try GalleryRounds.center(.none)
            try GalleryRoutines.useNone(ctx)
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { HabitsCenter.gallery = nil; RoundsCenter.gallery = nil; HabitsPage.galleryAdding = false; HabitsPage.gallerySentence = ""; GoalongNewInterface.currentOverride = nil }
        }
        func page(_ id: String, _ state: GalleryHabits.State, sizes: [GallerySize] = [.full(1_240)], themes: [GalleryTheme] = GalleryTheme.standard,
                  adding: Bool = false, sentence: String = "", note: String? = nil) -> GalleryEntry {
            dashboard(id, section: .habits, sizes: sizes, themes: themes, note: note, prepare: { ctx in
                try use(state, ctx)
                HabitsPage.galleryAdding = adding; HabitsPage.gallerySentence = sentence
            })
        }
        /// « Écrire la liste de demain », tried `ago` days ago. Nil: no trial, and two habits stopped, unfolded.
        func trial(_ id: String, _ ago: Int?, sizes: [GallerySize] = [.full(1_240)], note: String) -> GalleryEntry {
            dashboard(id, section: .habits, sizes: sizes, fixture: .recordingOn, note: note, prepare: { ctx in
                try use(.full, ctx)
                let center = HabitsCenter.current, today = center.rules.today
                let file = AppPaths.applicationSupportDirectory.appendingPathComponent("Practices/state.json")
                ctx.cleanups.append { HabitsPage.galleryStopped = false; try? FileManager.default.removeItem(at: file); PracticeStore.shared.reload() }
                if let ago {
                    guard case .habit(let name, let moment)? = Practice.find("todo")?.action else { throw GalleryError.fixture("practice « todo » without a habit") }
                    let habit = Habit.simple(name, anchor: moment, from: today - ago)
                    center.save(habit)
                    center.change { book in for day in 1...ago where day % 4 != 0 { book.set(habit.id, on: today - day, done: true) } }
                    var state = PracticeState()
                    state.tried = ["todo": (today - ago).key]
                    try KeptJSONFile<PracticeState>(url: file).save(state)
                } else {
                    for (name, days, stopped) in [("Méditer 10 minutes", 12, 5), ("Apprendre dix mots d’espagnol avant de dormir", 0, 0)] {
                        var habit = Habit.simple(name, from: today - 30)
                        center.save(habit)
                        center.change { book in for day in 0..<days { book.set(habit.id, on: today - 8 - day, done: true) } }
                        habit.stop(from: today - stopped)
                        center.save(habit)
                    }
                    HabitsPage.galleryStopped = true
                }
                PracticeStore.shared.reload()
            })
        }
        func home(_ id: String, _ state: GalleryHabits.State, sizes: [GallerySize], period: HomePeriod = .week, note: String? = nil) -> GalleryEntry {
            dashboard(id, section: .home, sizes: sizes, fixture: .classified, note: note, reached: { HomeModel.inFlight == 0 }, prepare: { ctx in
                try use(state, ctx)
                HomeModel.gallery = try GalleryHomeFixtures.make(.full)
                HomePage.galleryPeriod = period
                ctx.cleanups.append { HomeModel.gallery = nil; HomePage.galleryPeriod = nil }
            })
        }
        func sheet(_ id: String, note: String? = nil, state: GalleryHabits.State = .full, _ draft: @escaping @MainActor (HabitsCenter) -> HabitDraft) -> GalleryEntry {
            panel(id, width: 480, clock: .injected, note: note) { ctx in
                try use(state, ctx)
                let center = HabitsCenter.current
                return AnyView(HabitEditor(draft: draft(center), center: center, onRound: { _ in true }) {})
            }
        }
        func proposed(_ sessions: [String], shown: Bool = false) -> HabitDraft {
            var draft = HabitDraft(new: "Entraînement"), value = ProgramProposal(week: [])
            value.sessions = sessions.map { .init($0) }
            if shown { value.plan = value.spread() }
            draft.kind = .plan; draft.proposal = value
            return draft
        }
        /// Two habits the person counts: 10 minutes of 20 today, and one run of three this week.
        func counted(_ id: String, sizes: [GallerySize]) -> GalleryEntry {
            dashboard(id, section: .habits, sizes: sizes, prepare: { ctx in
                try use(.full, ctx)
                HabitsPage.galleryAdding = false; HabitsPage.gallerySentence = ""
                let center = HabitsCenter.current, today = center.rules.today
                var read = Habit.time("Lire", minutes: 20, days: Habit.everyDay, by: .person, from: today - 3); read.anchor = "Le soir"
                let run = Habit.count("Courir", times: 3, per: .week, by: .person, from: today - 3)
                center.save(read); center.save(run)
                center.change { $0.setAmount(read.id, on: today - 1, 20); $0.setAmount(read.id, on: today, 10); $0.setAmount(run.id, on: today, 1) }
            })
        }
        return [
            trial("habitudes/essai-en-cours", 5, note: "Une habitude essayée depuis cinq jours."),
            trial("habitudes/essai-en-cours-900", 5, sizes: [.full(900)], note: "La même, page étroite."),
            trial("habitudes/essai-fini", 14, note: "Les deux semaines sont finies : « Garder » ou « Arrêter », sur la ligne."),
            trial("habitudes/essai-fini-900", 14, sizes: [.full(900)], note: "La même, page étroite."),
            trial("habitudes/arretees", nil, note: "Deux habitudes arrêtées, avec leurs jours cochés."),
            trial("habitudes/arretees-900", nil, sizes: [.full(900)], note: "Les mêmes, page étroite."),
            counted("habitudes/compte-par-toi", sizes: [.full(1_240)]),
            counted("habitudes/compte-par-toi-900", sizes: [.full(900)]),
            page("habitudes/phrase-comprise", .full, adding: true, sentence: "lire 20 minutes chaque soir", note: "Ce que la phrase dit, avant d’ajouter."),
            page("habitudes/phrase-datee", .full, adding: true, sentence: "courir 5 km dans 4 semaines", note: "Un but avec une date : un objectif ou un programme."),
            sheet("habitudes/fiche-duree-toi") { _ in HabitDraft(HabitPhrase.read("lire 20 minutes chaque soir", today: HabitDay(GalleryClock.now))) },
            sheet("habitudes/fiche-tous-les") { _ in var draft = HabitDraft(new: "Sortir une app"); draft.isRound = true; return draft },
            page("habitudes/semaine-900", .full, sizes: [.full(900)]),
            page("habitudes/semaine", .full),
            page("habitudes/semaine-1720", .full, sizes: [.full(1_720)]),
            page("habitudes/semaine-contraste", .full, themes: GalleryTheme.withContrast),
            page("habitudes/vide-900", .empty, sizes: [.full(900)]),
            page("habitudes/vide", .empty),
            page("habitudes/vide-1720", .empty, sizes: [.full(1_720)]),
            page("habitudes/nouvelle", .full, adding: true),
            page("habitudes/non-mesure", .paused, note: "Enregistrement en pause : Travail et Séances sont neutres, jamais ratés."),
            page("habitudes/conseil", .advice, note: "Deux jours manqués de suite : un but à la portée."),
            page("habitudes/sans-definition", .undefined, note: "Aucune définition du travail : « À classer », jamais zéro."),
            page("habitudes/fichier-abime", .damaged),
            sheet("habitudes/fiche-simple") { HabitDraft($0.habits[3]) },
            sheet("habitudes/fiche-duree") { HabitDraft($0.habits[0]) },
            sheet("habitudes/fiche-nombre") { HabitDraft($0.habits[1]) },
            sheet("habitudes/fiche-nouvelle") { _ in HabitDraft(new: "") },
            page("habitudes/programme-900", .program, sizes: [.full(900)]),
            page("habitudes/programme", .program, themes: GalleryTheme.withContrast),
            page("habitudes/programme-rate", .programMissed, note: "Séance ratée hier, demain libre : « Déplacer à sam. »."),
            page("habitudes/programme-deplace", .programMoved, note: "La séance ratée est passée à samedi."),
            sheet("habitudes/fiche-programme", state: .program) { HabitDraft($0.habits[2]) },
            sheet("habitudes/fiche-programme-nouveau") { _ in var draft = HabitDraft(new: ""); draft.kind = .plan; return draft },
            sheet("habitudes/semaine-proposee-vide") { _ in proposed([]) },
            sheet("habitudes/semaine-proposee-saisie") { _ in proposed(ProgramProposal.examples[2].sessions) },
            sheet("habitudes/semaine-proposee-apercu", note: "Rien n’est écrit avant « Accepter cette semaine », puis « Ajouter une habitude ».") { _ in proposed(ProgramProposal.examples[0].sessions, shown: true) },
            sheet("habitudes/semaine-proposee-long", note: "Trop de séances pour les jours : les autres sont dites.") { _ in
                proposed((1...7).map { "Séance \($0) longue, avec un échauffement et des étirements" }, shown: true)
            },
            page("habitudes/phrase-tous-les-12-jours", .full, adding: true, sentence: "sortir une app tous les 12 jours", note: "Le début de la phrase suit le rythme écrit."),
            home("habitudes/programme-accueil", .program, sizes: [.full(1_240)]),
            home("habitudes/programme-accueil-900", .program, sizes: [.full(900)]),
            panel("habitudes/programme-score", width: 520, clock: .injected) { ctx in
                try use(.program, ctx)
                return AnyView(HomeScoreSheet(center: .current, period: .today) {})
            },
            home("habitudes/accueil-semaine-900", .full, sizes: [.full(900)]),
            home("habitudes/accueil-semaine", .full, sizes: [.full(1_240)]),
            home("habitudes/accueil-semaine-1720", .full, sizes: [.full(1_720)]),
            home("habitudes/accueil-aujourdhui", .full, sizes: [.full(1_240)], period: .today),
            home("habitudes/accueil-non-mesure", .paused, sizes: [.full(1_240)], note: "Pas de score de travail : « – », jamais zéro."),
            panel("habitudes/score-semaine", width: 520, clock: .injected) { ctx in
                try use(.full, ctx)
                return AnyView(HomeScoreSheet(center: .current, period: .week) {})
            },
            panel("habitudes/score-journee", width: 520, clock: .injected) { ctx in
                try use(.full, ctx)
                return AnyView(HomeScoreSheet(center: .current, period: .today) {})
            },
        ]
    }
}

/// The week of the mock-up, at the gallery's own Friday, written through the page's own functions.
@MainActor enum GalleryHabits {
    enum State { case full, empty, paused, advice, undefined, damaged, program, programMissed, programMoved }

    static func center(_ state: State) throws -> HabitsCenter {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // The store follows no symbolic link: the HOME under `/tmp` goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-habits", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        let store = PageFileStore<HabitBook>(directory: directory, name: "habits")
        let today = HabitDay(GalleryClock.now, calendar: GalleryClock.calendar), monday = today.monday
        var book = HabitBook(), measures = HabitMeasures(first: today - 34, isLoaded: true)
        if state != .empty {
            var work = Habit.time("Travail", minutes: 360, days: Habit.workDays, from: today - 60)
            if state == .advice { work = Habit.time("Travail", minutes: 480, days: Habit.workDays, from: today - 60) }
            let sessions = Habit.count("Séances de concentration", times: 12, per: .week, from: today - 40)
            let run = Habit.simple("Course 8 km", anchor: "Avant le petit-déjeuner", days: Habit.workDays, from: today - 25)
            var stretch = Habit.simple("Étirements", anchor: "Après ma course", from: today - 11)
            stretch.mini = "2 min"
            var paragraph = Habit.simple("Écrire un paragraphe", anchor: "Après le café", from: today - 20)
            paragraph.mini = "50 mots"
            book.habits = [work, sessions, run, stretch, paragraph]
            if [.program, .programMissed, .programMoved].contains(state) {
                let days = ["Haut du corps", "Course 5 km", "", "Fractionné 6 × 400 m", "Course 8 km", "", "Sortie longue 14 km"]
                var plan = Habit(name: "Plan d’entraînement", kind: .plan, created: monday - 14, targets: [HabitProgram.target(days, from: monday - 14)])
                plan.anchor = "Avant le petit-déjeuner"; plan.mini = "20 min de marche"
                if state == .programMoved { plan.moves = [HabitMove(from: today - 1, to: today + 1, text: days[3])] }
                book.habits[2] = plan
                for offset in [-14, -13, -11, -10, -7, -6, -4, -3, -1, 0, 1] { book.set(plan.id, on: monday + offset, done: true) }
                if state == .program { book.set(plan.id, on: today - 1, done: true) }
            }
            for offset in [25, 24, 23, 22, 21, 18, 17, 15, 14, 11, 10, 9, 8, 7] { book.set(run.id, on: today - offset, done: true) }
            for offset in [0, 1, 2, 4] { book.set(run.id, on: monday + offset, done: true) }
            for offset in [11, 10, 9, 6, 5, 4, 2, 1] { book.set(stretch.id, on: today - offset, done: true) }
            for offset in 1...20 where offset != 13 { book.set(paragraph.id, on: today - offset, done: true) }
            let minutes: [Int: Double] = [0: 371, 1: 384, 2: 301, 3: 46, 4: 325]
            for offset in 0..<35 {
                let day = today - offset
                measures.work[day] = .init(value: day >= monday ? minutes[day - monday] ?? 0 : day.weekday > 5 ? 0 : Double(300 + (offset * 37) % 110))
                measures.sessions[day] = .init(value: day >= monday ? [3, 4, 2, 0, 2][min(4, day - monday)] : Double(offset % 3))
            }
        }
        if state == .paused { measures.work = [:]; measures.sessions = [:] }
        if state == .undefined { measures.needsDefinition = true }
        if state == .damaged {
            try store.save(book)
            book.habits[0].name = "Travail profond"
            try store.save(book)
            try Data("{\"version\":1,".utf8).write(to: directory.appendingPathComponent("habits.json"))
        } else if state != .empty {
            let files = book.files
            try store.save(files.habits)
            if !files.programs.programs.isEmpty { try PageFileStore<ProgramBook>(directory: directory, name: "programs").save(files.programs) }
        }
        return HabitsCenter(store: store, measures: measures, clock: { GalleryClock.now })
    }
}
#endif
