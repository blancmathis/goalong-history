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
                GoalsPage.gallerySentence = nil; GoalsPage.galleryOpens = nil; HomePage.galleryPeriod = nil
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
        return widths.flatMap { name, width in
            [
                page("objectifs/liste\(name)", .full, sizes: [.full(width)]),
                page("objectifs/vide\(name)", .empty, sizes: [.full(width)]),
                page("objectifs/grand\(name)", .full, sizes: [.full(width)], goal: "Atteindre 1 M"),
                home("objectifs/accueil\(name)", .full, sizes: [.full(width)]),
            ]
        } + [
            page("objectifs/liste-contraste", .full, themes: GalleryTheme.withContrast),
            page("objectifs/nouveau", .full, sentence: "lire 12 livres d’ici décembre"),
            page("objectifs/fichier-abime", .damaged),
            home("objectifs/accueil-aujourdhui", .full, sizes: [.full(1_240)], period: .today),
            page("objectifs/chiffre", .full, goal: "Lancer la plateforme"),
            page("objectifs/continu", .full, goal: "Retrouver la forme"),
            page("objectifs/fini", .full, goal: "Sortir Goalong"),
            page("objectifs/sans-mesure", .full, goal: "Garder du temps"),
            sheet("objectifs/deplacer", width: 440, of: "Lancer la plateforme") { .move($0) },
            sheet("objectifs/modifier", width: 480, of: "Lancer la plateforme") { .edit($0) },
        ] + lessEntries
    }
}

/// The goals of the mock-up, at the gallery's own Friday, written through the page's own store.
@MainActor enum GalleryGoals {
    enum State { case full, empty, damaged }

    static func center(_ state: State, habits: HabitsCenter) throws -> GoalsCenter {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // The store follows no symbolic link: the HOME under `/tmp` goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-goals", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        let store = PageFileStore<GoalBook>(directory: directory, name: "goals")
        if state != .empty {
            try store.save(book())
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
