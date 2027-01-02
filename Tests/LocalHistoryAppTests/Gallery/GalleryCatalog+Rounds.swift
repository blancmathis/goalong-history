#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage H1: « Sur plusieurs jours » in Habitudes, its sheets, and its rows on « Accueil ».
extension GalleryCatalog {
    static var roundsEntries: [GalleryEntry] {
        func use(_ state: GalleryRounds.State, _ habits: GalleryHabits.State, _ ctx: GalleryContext) throws {
            HabitsCenter.gallery = try GalleryHabits.center(habits)
            RoundsCenter.gallery = try GalleryRounds.center(state)
            try GalleryRoutines.useNone(ctx)
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { HabitsCenter.gallery = nil; RoundsCenter.gallery = nil; GoalongNewInterface.currentOverride = nil }
        }
        func page(_ id: String, _ state: GalleryRounds.State, habits: GalleryHabits.State = .full, sizes: [GallerySize] = [.full(1_240)],
                  themes: [GalleryTheme] = GalleryTheme.standard, open: Bool = true, paused: Bool = false, note: String? = nil) -> GalleryEntry {
            dashboard("tours/" + id, section: .habits, sizes: sizes, themes: themes, manuallyPaused: paused, fixture: .recordingOn, note: note, prepare: { ctx in
                try use(state, habits, ctx)
                if open { RoundsCenter.current.unfolded = RoundsCenter.current.rounds.first?.id }
            })
        }
        func home(_ id: String, size: CGFloat) -> GalleryEntry {
            dashboard("tours/" + id, section: .home, sizes: [.full(size)], fixture: .classified, reached: { HomeModel.inFlight == 0 }, prepare: { ctx in
                try use(.current, .full, ctx)
                HomeModel.gallery = try GalleryHomeFixtures.make(.full)
                ctx.cleanups.append { HomeModel.gallery = nil }
            })
        }
        func sheet(_ id: String, _ sheet: @escaping @MainActor (RoundsCenter) -> RoundSheet) -> GalleryEntry {
            panel("tours/" + id, width: 480, clock: .injected) { ctx in
                try use(.current, .full, ctx)
                return AnyView(RoundSheetView(sheet: sheet(.current), center: .current, habits: .current) {})
            }
        }
        func focus(_ id: String, _ answer: RoundFocus.Answer) -> GalleryEntry {
            panel("tours/concentration-" + id, width: 620) { _ in AnyView(RoundFocusStrip(answer: answer, step: "Écrire le script") { _ in }.padding(20).background(HomeTheme.card)) }
        }
        return [
            page("ligne", .current, open: false),
            page("ouvert", .current, themes: GalleryTheme.withContrast),
            page("ouvert-900", .current, sizes: [.full(900)]),
            page("ouvert-suspendu", .current, paused: true, note: "Enregistrement suspendu : « Se concentrer » est gris, la ligne dit pourquoi et le reprend."),
            page("ouvert-suspendu-900", .current, sizes: [.full(900)], paused: true),
            page("retard", .late, note: "Trois jours après la fin : rien ne recommence seul."),
            page("fini", .finished, note: "Fini avant sa fin : le prochain garde sa date."),
            page("sans-etape", .simple, habits: .empty, note: "Un tour seul sur la page, sans étape : une seule chose à faire."),
            page("long", .long, open: false, note: "Plus de 31 jours : une seule barre."),
            sheet("fiche-nouveau") { _ in .new(name: "", goalID: nil) },
            sheet("fiche-modifier") { .edit($0.rounds[0]) },
            sheet("fiche-nouveau-phrase") { _ in .new(name: "sortir une app tous les 12 jours", goalID: nil) },
            page("liste-prete", .fresh, habits: .empty, note: "Un tour sans étape : une première liste, à modifier avant de l’ajouter."),
            page("liste-prete-900", .fresh, sizes: [.full(900)]),
            panel("tours/fiche-liste-prete", width: 480, clock: .injected) { ctx in
                try use(.fresh, .full, ctx)
                return AnyView(RoundSheetView(sheet: .ready(RoundsCenter.current.rounds[0].id), center: .current, habits: .current) {})
            },
            focus("arretee", .off),
            focus("en-cours", .busy(.init(session: UUID(), name: "Lire", end: GalleryClock.now.addingTimeInterval(1_500), isLocked: false, blocks: true))),
            focus("verrouillee", .busy(.init(session: UUID(), name: "Lire", end: GalleryClock.now.addingTimeInterval(1_500), isLocked: true, blocks: true))),
            focus("refusee", .refused("Goalong n’a pas pu enregistrer la séance.")),
            focus("long", .busy(.init(session: UUID(), name: String(repeating: "Relire le chapitre et noter les questions ", count: 3), end: nil, isLocked: false, blocks: false))),
            sheet("fiche-etape") { .step($0.rounds[0].id, $0.rounds[0].steps[2].id) },
            panel("tours/onglet", width: 480, clock: .injected) { ctx in
                try use(.current, .full, ctx)
                return AnyView(HabitEditor(draft: HabitDraft(new: ""), center: .current, onRound: { _ in true }) {})
            },
            home("accueil", size: 1_240),
            home("accueil-900", size: 900),
        ]
    }
}

/// The round of the mock-up, at the gallery's own Friday.
@MainActor enum GalleryRounds {
    enum State { case current, late, finished, simple, long, fresh, none }

    static func center(_ state: State) throws -> RoundsCenter {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-rounds", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        let today = HabitDay(GalleryClock.now, calendar: GalleryClock.calendar)
        let names = ["Choisir une idée, l’écrire en une phrase", "Dessiner les 3 écrans principaux", "Construire la première version", "La tester avec 3 personnes",
                     "Corriger ce qu’elles ont trouvé", "Faire l’icône et les captures d’écran", "Écrire la page de la boutique", "L’envoyer en validation", "En parler en ligne"]
        let start = today - (state == .late ? 14 : 4)
        var app = Round(name: "Sortir une app", every: 12, number: 4, title: "Liste de lecture", start: start,
                        steps: zip(names, [1, 2, 5, 7, 8, 9, 10, 11, 12]).map { Round.Step(name: $0, day: $1) })
        app.past = [("Rappel pour boire", 14, [4, 7]), ("Partager l’addition", 12, [7]), ("Minuteur discret", 11, [])].enumerated().map { index, value in
            .init(number: index + 1, title: value.0, start: start - 40 + 13 * index, days: value.1, left: 0, late: value.2.map { app.steps[$0].id })
        }
        for (index, step) in app.steps.enumerated() where state == .finished || index < (state == .late ? 6 : 2) {
            let due = start + (step.day! - 1)
            app.done[step.id.uuidString] = .init(day: min(due, today), due: due)
        }
        if state == .finished { app.closed = today }
        let sheets = Round(name: "Changer les draps", every: 14, start: today - 1)
        let store = PageFileStore<RoundBook>(directory: directory, name: "rounds")
        try store.save(RoundBook(rounds: state == .none ? [] : state == .simple ? [sheets] : state == .fresh ? [Round(name: "Sortir une app", every: 12, start: today)] : state == .long ? [Round(name: "Appeler le dentiste", every: 90, start: today - 30)] : [app, sheets]))
        return RoundsCenter(store: store, clock: { GalleryClock.now })
    }
}
#endif
