#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C3: the page « Objectifs », the page of a goal, their sheets, and the card of « Accueil ».
extension GalleryCatalog {
    static var goalsEntries: [GalleryEntry] {
        func use(_ state: GalleryGoals.State, _ ctx: GalleryContext, limits: Bool = true) throws {
            let habits = try GalleryHabits.center(state == .empty ? .empty : .full)
            HabitsCenter.gallery = habits
            GoalsCenter.gallery = try GalleryGoals.center(state, habits: habits)
            LessCenter.gallery = try GalleryLess.center(.none)
            RoundsCenter.gallery = try GalleryRounds.center(.none)
            if limits { HomeModel.gallery = try GalleryHomeFixtures.make(.full) }
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append {
                HabitsCenter.gallery = nil; GoalsCenter.gallery = nil; LessCenter.gallery = nil; RoundsCenter.gallery = nil; HomeModel.gallery = nil; GoalongNewInterface.currentOverride = nil
                GoalsPage.gallerySentence = nil; GoalsPage.galleryOpens = nil; GoalDetail.galleryShowsTime = false; HomePage.galleryPeriod = nil
            }
        }
        func page(_ id: String, _ state: GalleryGoals.State, sizes: [GallerySize] = [.full(1_240)], themes: [GalleryTheme] = GalleryTheme.standard,
                  sentence: String? = nil, goal: String? = nil, note: String? = nil) -> GalleryEntry {
            dashboard(id, section: .goals, sizes: sizes, themes: themes, note: note, prepare: { ctx in
                try use(state, ctx, limits: state != .empty)
                GoalsPage.gallerySentence = sentence
                if let goal { GoalsPage.galleryOpens = { center in center.book.goals.first { $0.title.hasPrefix(goal) }?.id } }
            })
        }
        /// The card « Temps » of the page of a goal, on the days of the fixture.
        func time(_ id: String, width: CGFloat = 1_240, themes: [GalleryTheme] = GalleryTheme.standard, goal: String, paused: Bool = false, note: String? = nil,
                  extra: (@MainActor () throws -> Void)? = nil) -> GalleryEntry {
            dashboard(id, section: .goals, sizes: [.full(width)], themes: themes, paused: paused, fixture: .classified, note: note,
                      reached: { GoalTimeModel.inFlight == 0 }, prepare: { ctx in
                try use(.full, ctx)
                GalleryGoals.count(GoalsCenter.current)
                GoalsPage.galleryOpens = { center in center.book.goals.first { $0.title.hasPrefix(goal) }?.id }
                try extra?()
            })
        }
        /// The list, with the seven days of each side.
        func totals(_ id: String, width: CGFloat = 1_240, paused: Bool = false, note: String? = nil, extra: (@MainActor () throws -> Void)? = nil) -> GalleryEntry {
            dashboard(id, section: .goals, sizes: [.full(width)], paused: paused, fixture: .classified, note: note,
                      reached: { GoalTimeModel.inFlight == 0 }, prepare: { ctx in
                try use(.full, ctx)
                GalleryGoals.count(GoalsCenter.current, health: true)
                try extra?()
            })
        }
        func home(_ id: String, _ state: GalleryGoals.State, sizes: [GallerySize], period: HomePeriod = .week) -> GalleryEntry {
            dashboard(id, section: .home, sizes: sizes, fixture: .classified, reached: { HomeModel.inFlight == 0 }, prepare: { ctx in
                try use(state, ctx)
                HomePage.galleryPeriod = period
            })
        }
        func sheet(_ id: String, width: CGFloat, of name: String, _ value: @escaping (UUID) -> GoalSheet) -> GalleryEntry {
            panel(id, width: width, clock: .injected) { ctx in
                try use(.full, ctx)
                let center = GoalsCenter.current
                guard let goal = center.book.goals.first(where: { $0.title.hasPrefix(name) }) else { throw CocoaError(.fileNoSuchFile) }
                return AnyView(GoalSheetView(sheet: value(goal.id), center: center) {})
            }
        }
        // One entry a width: the width is not in the file name of a full page.
        let widths: [(String, CGFloat)] = [("-900", 900), ("", 1_240), ("-1720", 1_720)]
        let sized: [GalleryEntry] = widths.flatMap { name, width -> [GalleryEntry] in
            [
                time("objectifs/temps\(name)", width: width, goal: "Atteindre 1 M", note: "Avec ses sous-objectifs : deux tâches, plusieurs apps et sites."),
                time("objectifs/temps-long\(name)", width: width, goal: "Lancer la plateforme", note: "Sept tâches : quatre, puis « Tout voir ».",
                     extra: { try GalleryJournalFixtures.writeFullDay() }),
            ]
        }
        let times: [GalleryEntry] = sized + [
            time("objectifs/temps-contraste", themes: GalleryTheme.withContrast, goal: "Atteindre 1 M"),
            time("objectifs/temps-non-mesure", goal: "Lancer la plateforme", note: "Lundi et mardi sans mesure : dit, jamais compté zéro.", extra: { try GalleryGoals.forgetDays([4, 3]) }),
            time("objectifs/temps-fini", goal: "Sortir Goalong", note: "La semaine où il a fini ; rien après."),
            time("objectifs/temps-suspendu", goal: "Lancer la plateforme", paused: true),
            time("objectifs/temps-vide", goal: "Garder du temps", note: "Après « + Temps » : comment faire, en une phrase.", extra: { GoalDetail.galleryShowsTime = true }),
        ]
        return widths.flatMap { name, width in
            [
                page("objectifs/liste\(name)", .full, sizes: [.full(width)]),
                page("objectifs/vide\(name)", .empty, sizes: [.full(width)]),
                page("objectifs/grand\(name)", .full, sizes: [.full(width)], goal: "Atteindre 1 M"),
                home("objectifs/accueil\(name)", .full, sizes: [.full(width)]),
            ]
        } + [
            totals("objectifs/totaux", note: "Total de chaque côté en tête."), totals("objectifs/totaux-900", width: 900),
            totals("objectifs/totaux-non-mesure", note: "Deux jours sans mesure : dit, jamais compté zéro.", extra: { try GalleryGoals.forgetDays([4, 3]) }),
            totals("objectifs/totaux-suspendu", paused: true, note: "Tout est suspendu : pas de total."),
            page("objectifs/liste-contraste", .full, themes: GalleryTheme.withContrast),
            page("objectifs/nouveau", .full, sentence: "lire 12 livres d’ici décembre"),
            page("objectifs/fichier-abime", .damaged),
            page("objectifs/resolutions", .resolutions, note: "Dix résolutions, rien à compter : une seule carte."),
            page("objectifs/resolutions-900", .resolutions, sizes: [.full(900)]),
            page("objectifs/coller", .empty, sentence: "lire 12 livres cette année\nappeler mes parents toutes les semaines\nranger le garage avant l’été\nsavoir nager le crawl"),
            page("objectifs/coller-900", .empty, sizes: [.full(900)], sentence: "lire 12 livres cette année\nappeler mes parents toutes les semaines\nsavoir nager le crawl"),
            page("objectifs/trop-long", .full, sentence: String(repeating: "écrire une phrase bien trop longue, ", count: 3)),
            page("objectifs/pourquoi", .resolutions, goal: "Courir"),
            home("objectifs/accueil-aujourdhui", .full, sizes: [.full(1_240)], period: .today),
            page("objectifs/chiffre", .full, goal: "Lancer la plateforme"),
            page("objectifs/continu", .full, goal: "Retrouver la forme"),
            page("objectifs/fini", .full, goal: "Sortir Goalong"),
            page("objectifs/sans-mesure", .full, goal: "Garder du temps"),
            sheet("objectifs/deplacer", width: 440, of: "Lancer la plateforme") { .move($0) },
            sheet("objectifs/modifier", width: 480, of: "Lancer la plateforme") { .edit($0) },
        ] + times + lessEntries
    }
}

/// The goals of the mock-up, at the gallery's own Friday, written through the page's own store.
@MainActor enum GalleryGoals {
    enum State { case full, empty, damaged, resolutions }

    static func store() throws -> PageFileStore<GoalBook> {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // The store follows no symbolic link: the HOME under `/tmp` goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        return PageFileStore(directory: URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-goals", isDirectory: true), name: "goals")
    }

    static func center(_ state: State, habits: HabitsCenter) throws -> GoalsCenter {
        let store = try store(), directory = store.directory
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        if state != .empty {
            try store.save(state == .resolutions ? resolutions() : book())
            if state == .damaged {
                try store.save({ var book = book(); book.quiet = HabitDay(GalleryClock.now); return book }())
                try Data("{\"version\":1,\"goals\":[".utf8).write(to: directory.appendingPathComponent("goals.json"))
            }
        }
        let center = GoalsCenter(store: store, habits: habits, clock: { GalleryClock.now })
        if state == .full, let goal = center.book.goals.first(where: { $0.title.hasPrefix("Lancer la plateforme") }) {
            for habit in habits.habits where habit.kind != .simple { var habit = habit; habit.goalIDs = [goal.id]; habits.save(habit) }
        }
        return center
    }

    /// The tasks of the fixtures, given to goals « toujours », and one goal that had « Atlas » before it ended.
    static func count(_ center: GoalsCenter, health: Bool = false) {
        func id(_ title: String) -> UUID? { center.book.goals.first { $0.title.hasPrefix(title) }?.id }
        let long = ["Écrans de prise en main", "Parcours d’inscription", "États vides", "Tests d’inscription", "RFC d’architecture"]
        center.time.change { book in
            let day = GalleryClock.at(0, 0), now = GalleryClock.now
            book.set(.task, "atlas", goal: id("Sortir Goalong"), shown: day, now: now)
            book.follow(center.book.goals, now: now)
            for task in ["Atlas"] + long { book.set(.task, GoalTimeLink.target(task: task), goal: id("Lancer la plateforme"), shown: day, now: now) }
            book.set(.task, "lancement", goal: id("Écrire et publier"), shown: day, now: now)
            if health { book.set(.task, GoalTimeLink.target(task: long[0]), goal: id("Retrouver la forme"), shown: day, now: now) }
        }
    }
    /// The goals for the page of another lot, until the end of the scene. One has a name that does not fit.
    nonisolated static let longTitle = "Terminer le semi-marathon de novembre en moins de 1 h 45 sans me blesser"
    @discardableResult static func show(_ ctx: GalleryContext) throws -> GoalsCenter {
        let habits = try GalleryHabits.center(.full), goals = try center(.full, habits: habits)
        HabitsCenter.gallery = habits; GoalsCenter.gallery = goals
        ctx.cleanups.append { HabitsCenter.gallery = nil; GoalsCenter.gallery = nil }
        goals.add(longTitle, side: .health)
        return goals
    }
    static func id(_ title: String, in center: GoalsCenter) -> UUID? { center.book.goals.first { $0.title.hasPrefix(title) }?.id }

    /// Days without any measure, that many days ago.
    static func forgetDays(_ offsets: [Int]) throws {
        for offset in offsets {
            let url = AppPaths.eventsDirectory.appendingPathComponent("\(FocusCalendar.dayKey(GalleryClock.at(12, 0, dayOffset: -offset))).jsonl")
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }

    /// Ten goals of a new year, as one writes them: nothing counted, some with a date.
    private static func resolutions() -> GoalBook {
        let today = HabitDay(GalleryClock.now), end = GoalPhrase.yearEnd(HabitDay(GalleryClock.now))
        var book = GoalBook()
        let lines: [(String, GoalSide, Goal.Kind, HabitDay?)] = [
            ("Changer de métier", .time, .finish, end), ("Terminer la rénovation de la maison et pouvoir enfin y recevoir toute la famille", .time, .finish, end),
            ("Savoir nager le crawl", .health, .finish, nil), ("Écrire à un ami chaque semaine", .time, .ongoing, nil), ("Passer le permis moto", .time, .finish, today + 75),
            ("Courir dehors tous les dimanches", .health, .ongoing, nil), ("Apprendre à cuisiner dix plats simples", .time, .finish, nil),
            ("Me coucher tôt tous les soirs", .health, .ongoing, nil), ("Ranger le garage", .time, .finish, nil), ("Lancer mon projet de livre", .time, .finish, end),
        ]
        for (title, side, kind, due) in lines {
            var goal = Goal(id: UUID(), title: title, side: side, kind: kind, due: due, created: today)
            if title.hasPrefix("Courir") {
                goal.doneWhen = "je sors même quand il pleut, sans y penser."
                goal.why = "je dors mieux, je suis plus patient avec les enfants, et c’est le seul moment de la semaine où je suis seul dehors."
            }
            book.goals.append(goal)
        }
        return book
    }

    private static func book() -> GoalBook {
        let today = HabitDay(GalleryClock.now)
        var book = GoalBook()
        func add(_ title: String, _ side: GoalSide = .time, under: Goal? = nil, kind: Goal.Kind = .finish, due: Int? = nil, name: String = "", unit: String = "",
                 target: Double? = nil, when: String = "", status: Goal.Status = .active, closed: Int? = nil, _ values: [(Int, Double)] = []) -> Goal {
            let goal = Goal(id: UUID(), title: title, side: side, parentID: under?.id, status: status, kind: kind, doneWhen: when, due: due.map { today + $0 },
                            created: today - 170, closed: closed.map { today - $0 }, measure: unit.isEmpty && target == nil ? nil : .init(name: name, unit: unit, target: target))
            book.goals.append(goal)
            for (ago, value) in values { book.set(goal.id, value, on: today - ago) }
            return goal
        }
        let money = add("Atteindre 1 M€ de CA d’ici juin 2027", due: 340, name: "CA, 12 derniers mois", unit: "€", target: 1_000_000,
                        when: "les douze derniers mois atteignent un million d’euros.", [(168, 265_000), (140, 290_000), (109, 305_000), (80, 340_000), (45, 365_000), (20, 400_000), (1, 412_000)])
        let articles = add("Écrire et publier six articles techniques", under: money, due: 45, unit: "articles", target: 6, [(60, 0), (40, 1), (15, 2)])
        let launch = add("Lancer la plateforme v2 d’ici octobre", under: money, due: 82, name: "Comptes sur la v2", unit: "%", target: 100,
                         when: "tous les comptes sont sur la v2 et l’ancienne plateforme est éteinte.", [(105, 0), (84, 5), (63, 23), (42, 31), (21, 51), (8, 58), (0, 62)])
        _ = add("Signer 12 nouveaux clients d’ici décembre", under: money, due: 166, unit: "clients", target: 12, [(70, 0), (30, 3), (2, 5)])
        _ = add("Sortir Goalong v1 bêta", under: money, when: "dix personnes s’en servent une semaine.", status: .finished, closed: 20)
        let energy = add("Garder la santé et de l’énergie", .health, kind: .ongoing, name: "Énergie du matin", target: 5, [(84, 3.1), (60, 3.4), (30, 3.6), (0, 3.8)])
        let shape = add("Retrouver la forme", under: energy, kind: .ongoing, name: "Séances par semaine", unit: "par semaine",
                        when: "je m’entraîne au moins quatre fois par semaine, sans douleur.", [(84, 2), (63, 2), (49, 3), (35, 3), (21, 4), (0, 4)])
        _ = add("Courir un semi en moins de 1 h 45 en novembre", under: shape, due: 120, unit: "min", target: 105, [(60, 125), (6, 119)])
        _ = add("Garder du temps pour ma famille", .health)
        _ = add("Apprendre l’italien", status: .paused, closed: 12)
        for (goal, title) in [(articles, "Rédiger l’article sur l’état distribué"), (articles, "Relire le plan du troisième"), (launch, "Livrer la prise en main v2")] {
            book.actions.append(GoalAction(id: UUID(), goalID: goal.id, title: title))
        }
        book.actions.append(GoalAction(id: UUID(), goalID: launch.id, title: "Écrire la RFC d’architecture", done: today - 2))
        return book
    }
}
#endif
