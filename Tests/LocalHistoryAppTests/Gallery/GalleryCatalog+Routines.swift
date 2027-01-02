#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage D1: the questions, the routines, and what they change elsewhere. Fixed data, no sound.
extension GalleryCatalog {
    static var routinesEntries: [GalleryEntry] {
        func use(_ state: GalleryRoutines.State, at now: Date = GalleryClock.now, _ ctx: GalleryContext) throws {
            RoutinesCenter.gallery = try GalleryRoutines.routines(state, now: now)
            CheckinCenter.gallery = try GalleryRoutines.checkin(state, now: now)
            RoutinePlayer.gallery = RoutinePlayer(uptime: { 0 }, flashes: 0, sound: { _, _ in })
            HabitsCenter.gallery = try GalleryHabits.center(state == .empty ? .empty : .full)
            RoundsCenter.gallery = try GalleryRounds.center(.none)
            MomentNoticeCenter.gallery = try GalleryRoutines.notices(now: now)
            QuestionSetCenter.gallery = try GalleryRoutines.sets([], now: now)
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append {
                MomentStage.shared.close()
                RoutinesCenter.gallery = nil; CheckinCenter.gallery = nil; RoutinePlayer.gallery = nil; HabitsCenter.gallery = nil; RoundsCenter.gallery = nil; MomentNoticeCenter.gallery = nil; QuestionSetCenter.gallery = nil
                GoalongNewInterface.currentOverride = nil
            }
        }
        func page(_ id: String, _ state: GalleryRoutines.State, at now: Date = GalleryClock.now, sizes: [GallerySize] = [.full(1_240)], themes: [GalleryTheme] = GalleryTheme.standard,
                  _ change: @escaping @MainActor (RoutinesCenter) -> Void = { _ in }) -> GalleryEntry {
            dashboard("routines/" + id, section: .habits, sizes: sizes, themes: themes, prepare: { ctx in
                try use(state, at: now, ctx); change(.current)
            })
        }
        func home(_ id: String, at now: Date, size: CGFloat = 1_240) -> GalleryEntry {
            dashboard("routines/" + id, section: .home, sizes: [.full(size)], fixture: .classified, reached: { HomeModel.inFlight == 0 }, prepare: { ctx in
                try use(.full, at: now, ctx)
                HomeModel.gallery = try GalleryHomeFixtures.make(.full)
                ctx.cleanups.append { HomeModel.gallery = nil }
            })
        }
        /// Over the whole window, as on the Mac.
        func full(_ id: String, at now: Date = GalleryClock.now, width: CGFloat = 1_240, height: CGFloat = 900, themes: [GalleryTheme] = GalleryTheme.standard,
                  _ view: @escaping @MainActor () -> AnyView) -> GalleryEntry {
            panel("routines/" + id, width: width, height: height, themes: themes, clock: .injected) { ctx in
                try use(.full, at: now, ctx)
                return AnyView(view().frame(width: width, height: height).background(HomeTheme.canvas))
            }
        }
        func questions(_ id: String, _ kind: CheckinKind, width: CGFloat = 1_240, themes: [GalleryTheme] = GalleryTheme.standard,
                       _ change: @escaping (inout CheckinRun) -> Void = { _ in }) -> GalleryEntry {
            full(id, at: GalleryClock.at(kind == .morning ? 9 : 19, 0), width: width, themes: themes) {
                var run = CheckinRun(kind); change(&run)
                return AnyView(CheckinPage(kind: kind, run: run, onHome: {}, onJournal: { _ in }))
            }
        }
        /// `index`: the step shown.
        func play(_ id: String, _ template: Routine.Template, _ index: Int, left: Int? = nil, width: CGFloat = 1_240, height: CGFloat = 900, compact: Bool = false,
                  themes: [GalleryTheme] = GalleryTheme.standard, lines: [String] = [], flash: RoutineRun.By? = nil, ends: Bool = false, help: String? = nil) -> GalleryEntry {
            func show() -> AnyView {
                var routine = RoutinesCenter.current.routines.first { $0.name == template.name }!
                let player = RoutinePlayer.current
                if routine.steps.indices.contains(index) { routine.steps[index].help = help }
                let today = RoutinesCenter.current.rules.today
                let results = routine.steps.prefix(index).map { RoutineRun.Step(id: $0.id, name: $0.name, by: $0.kind == .own ? .you : .goalong) }
                let ending = ends ? RoutinePlayer.Ending(routine: routine, run: .init(day: today, minute: 1_320, seconds: 960, steps: results, total: routine.steps.count), isTomorrowReady: true) : nil
                let step = ends ? nil : routine.steps[index]
                player.show(routine, day: today, results: results, left: left ?? step?.seconds ?? 0, lines: lines,
                            questions: step?.questions.map { CheckinRun($0) }, flash: flash, ending: ending)
                return AnyView(RoutinePlayerView(player: player, compact: compact) {})
            }
            if compact {
                return panel("routines/" + id, width: 392, themes: themes, clock: .injected) { ctx in try use(.full, ctx); return show() }
            }
            return full(id, width: width, height: height, themes: themes, show)
        }
        func bar(_ id: String, at now: Date, themes: [GalleryTheme] = GalleryTheme.standard, room: MenuBarRoom = .main) -> GalleryEntry {
            panel("routines/" + id, width: 392, themes: themes, clock: .injected) { ctx in
                try use(.full, at: now, ctx)
                let model = menuBarModel(ctx)
                model.light = ctx.keep(GalleryLamps())
                model.prepared = ctx.keep(PreparedSessionStore(defaults: ctx.defaults))
                model.room = room
                return AnyView(MenuBarPanelView(model: model))
            }
        }
        func sheet(_ id: String, _ kind: @escaping @MainActor (RoutinesCenter) -> RoutineSheet) -> GalleryEntry {
            panel("routines/" + id, width: 480, clock: .injected) { ctx in
                try use(.full, ctx)
                return AnyView(RoutineSheetView(sheet: kind(.current), center: .current) {})
            }
        }
        func banner(_ id: String, _ title: String, _ detail: String, canWait: Bool = true, themes: [GalleryTheme] = GalleryTheme.standard) -> GalleryEntry {
            panel("routines/" + id, width: MomentNoticeBanner.size.width + 40, themes: themes, clock: .injected) { ctx in
                try use(.full, ctx)
                let notice = MomentNotice(what: .questions(.morning), day: RoutinesCenter.current.rules.today, due: GalleryClock.now, title: title, detail: detail)
                return AnyView(MomentNoticeBanner(notice: notice, canWait: canWait) { _ in }.padding(20).background(HomeTheme.canvas))
            }
        }
        /// « Prévenir avant » a block.
        func closing(_ id: String, _ title: String, _ detail: String) -> GalleryEntry {
            panel("routines/" + id, width: MomentNoticeBanner.size.width + 40, themes: GalleryTheme.withContrast, clock: .injected) { ctx in
                try use(.full, ctx)
                let notice = MomentNotice(what: .closing(minute: 0, warn: 60), day: RoutinesCenter.current.rules.today, due: GalleryClock.now, title: title, detail: detail)
                return AnyView(MomentNoticeBanner(notice: notice, canWait: false) { _ in }.padding(20).background(HomeTheme.canvas))
            }
        }
        /// With the questions the person wrote.
        func owned(_ id: String, _ section: DashboardSection = .habits, size: CGFloat = 1_240) -> GalleryEntry {
            dashboard("routines/" + id, section: section, sizes: [.full(size)], prepare: { ctx in
                try use(.full, ctx); QuestionSetCenter.gallery = try GalleryRoutines.sets(GalleryRoutines.owned, now: GalleryClock.now)
            })
        }
        func ownSheet(_ id: String, open: Int? = nil, _ sheet: @escaping @MainActor () -> QuestionSheet) -> GalleryEntry {
            panel("routines/" + id, width: 480, clock: .injected) { ctx in
                try use(.full, ctx); QuestionSetCenter.gallery = try GalleryRoutines.sets(GalleryRoutines.owned, now: GalleryClock.now)
                let value = sheet()
                var question: UUID?
                if let open, case .edit(let set) = value { question = set.questions[open].id }
                return AnyView(QuestionSetEditor(sheet: value, center: .current, open: question) {})
            }
        }
        /// One kind of answer, over the window.
        func own(_ id: String, _ question: OwnQuestion, _ answer: CheckinAnswer? = nil, width: CGFloat = 1_240) -> GalleryEntry {
            full("a-soi-" + id, width: width, height: 700) {
                let set = QuestionSet(name: "Bilan de lecture", questions: [question, .init(text: "Et après ?")], created: RoutinesCenter.current.rules.today)
                var run = CheckinRun(set, day: set.created)
                if let answer { run.give(answer) }
                return AnyView(CheckinPage(set: set, run: run, onHome: {}, onJournal: { _ in }))
            }
        }
        var calendar: CalendarModel?
        return [
            owned("a-soi-page"), owned("a-soi-page-900", size: 900),
            ownSheet("questions-matin-fiche") { .checkin(.morning) },
            ownSheet("a-soi-fiche") { .new }, ownSheet("a-soi-fiche-nombre", open: 1) { .edit(GalleryRoutines.owned[0]) }, ownSheet("a-soi-fiche-choix", open: 0) { .edit(GalleryRoutines.owned[1]) },
            own("echelle", .init(text: "À quel point étais-tu concentré ?", kind: .scale, steps: 10, numbers: true, low: "Dispersé", high: "Concentré"), .scale(7)),
            own("choix", .init(text: "Qu’est-ce qui t’a aidé ?", kind: .choice, options: ["Un plan clair", "Le calme", "Des pauses"], other: true), .text("Le calme")),
            own("autre", .init(text: "Qu’est-ce qui t’a aidé ?", kind: .choice, options: ["Un plan clair", "Le calme", "Des pauses"], other: true), .text("Un café")),
            own("multiple", .init(text: "Qu’est-ce qui t’a gêné ?", kind: .multi, theme: .neutral, options: ["Le bruit", "Les réunions", "Les messages", "La fatigue"]), .picks(["Le bruit", "La fatigue"]), width: 900),
            own("nombre", .init(text: "Tu as dormi combien ?", kind: .number, theme: .health, unit: "heures", min: 0, max: 24, step: 0.5), .text("7,5")),
            own("long", .init(text: "Que ferais-tu autrement demain ?", kind: .long, why: "Pour relire tes idées à la fin de la semaine.")),
            page("page", .full), page("page-900", .full, sizes: [.full(900)]), page("page-1720", .full, sizes: [.full(1_720)]),
            page("page-contraste", .full, themes: GalleryTheme.withContrast) { $0.unfolded = $0.routines.last?.id },
            page("ouverte", .full) { $0.unfolded = $0.routines.last?.id },
            page("ouverte-900", .full, sizes: [.full(900)]) { $0.unfolded = $0.routines.first?.id },
            page("a-l-heure", .full, at: GalleryClock.at(21, 30)), page("a-l-heure-900", .full, at: GalleryClock.at(21, 30), sizes: [.full(900)]),
            page("vide", .empty), page("vide-900", .empty, sizes: [.full(900)]),
            sheet("fiche") { .edit($0.routines[0]) }, sheet("fiche-nouvelle") { _ in .new },
            sheet("fiche-etape") { .step($0.routines[0].id, $0.routines[0].steps[2]) }, sheet("fiche-ajouter") { .addStep($0.routines[1].id) },
            questions("questions-matin", .morning, themes: GalleryTheme.withContrast), questions("questions-matin-900", .morning, width: 900),
            questions("questions-soir-debut", .evening),
            questions("questions-soir", .evening) { $0.give(.scale(3)); $0.next() },
            questions("questions-texte", .evening) { $0.skip(); $0.skip(); $0.skip(); $0.give(.text("Relire le contrat")) },
            play("joue-matin", .morning, 0, left: 48, themes: GalleryTheme.withContrast), play("joue-matin-900", .morning, 0, left: 48, width: 900, height: 700),
            play("joue-aide", .morning, 0, left: 48, help: "Ouvre grand, puis reste une minute près de la fenêtre."),
            play("joue-coche", .morning, 1, flash: .you),
            play("joue-notes", .evening, 0, left: 262, lines: ["Appeler Léa", "Payer la facture du train"]),
            play("joue-demain", .evening, 1), play("joue-questions", .evening, 2), play("joue-respirer", .evening, 4, left: 160),
            play("joue-premiere", .morning, 6), play("joue-fin", .evening, 6, ends: true),
            banner("banniere", "Routine du matin", "7 étapes · 13 min", themes: GalleryTheme.withContrast), banner("banniere-fin", "Questions du matin", "3 questions", canWait: false),
            closing("banniere-blocage", "Dans 1 h, le Mac se ferme", "De 00:00 à 07:00"), closing("banniere-blocage-liste", "Dans 15 min, « Réseaux sociaux et vidéos courtes » se ferme", "De 21:00 à 07:00"),
            home("accueil-matin", at: GalleryClock.now), home("accueil-soir", at: GalleryClock.at(21, 30)), home("accueil-soir-900", at: GalleryClock.at(21, 30), size: 900),
            bar("barre-matin", at: GalleryClock.at(7, 20)), bar("barre-soir", at: GalleryClock.now), bar("barre-soir-etapes", at: GalleryClock.now, room: .routine),
            bar("barre-matin-etapes", at: GalleryClock.at(7, 20), room: .routine),
            play("barre-joue", .evening, 0, left: 262, compact: true, lines: ["Appeler Léa"]),
            dashboard("routines/calendrier", section: .calendar, sizes: [.full(1_240)], fixture: .classified, reached: { CalendarModel.inFlight == 0 && calendar?.panel != nil }, prepare: { ctx in
                try use(.full, ctx)
                let backend = GoalongFakeCalendarBackend(), focus = try GalleryCalendarFixtures.make(.full)
                backend.setPermissions(events: .ready, reminders: .ready); backend.events = GalleryCalendarFixtures.events
                GoalongCalendarBackends.install(backend)
                GoalongCapabilityConsentStore.shared.set(.calendar, enabled: true, surface: .settings)
                calendar = nil
                CalendarModel.gallery = .init(concentration: focus?.controller, store: focus?.store, span: .week, showsTypical: true, opens: { model in
                    calendar = model
                    if let block = model.days?.dropFirst().lazy.flatMap(\.blocks).first(where: { $0.routine != nil }) { model.open(block) }
                })
                ctx.cleanups.append { CalendarModel.gallery = nil; GoalongCalendarBackends.install(nil) }
            }),
            panel("routines/journal", width: 700, clock: .injected) { ctx in
                try use(.full, at: GalleryClock.at(23, 0), ctx)
                return AnyView(CheckinDayCard(day: HabitDay(GalleryClock.now) - 1, center: .current, routines: .current).padding(20).background(HomeTheme.canvas))
            },
            panel("routines/a-soi-journal", width: 700, clock: .injected) { ctx in
                try use(.full, at: GalleryClock.at(23, 0), ctx); QuestionSetCenter.gallery = try GalleryRoutines.sets(GalleryRoutines.owned, now: GalleryClock.at(23, 0))
                return AnyView(CheckinDayCard(day: HabitDay(GalleryClock.now) - 1, center: .current, routines: .current).padding(20).background(HomeTheme.canvas))
            },
        ]
    }
}

@MainActor enum GalleryRoutines {
    enum State { case full, empty }

    private static func folder(_ name: String) throws -> URL {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        return directory
    }
    private static let today = HabitDay(GalleryClock.now, calendar: GalleryClock.calendar)

    /// `block`: what the morning blocks, set long before.
    /// No routine, no answer, no question set yet: without them the page says it could not read files that are not there
    /// (the gallery HOME is behind the link `/tmp`, and the stores follow no link).
    static func useNone(_ ctx: GalleryContext) throws {
        RoutinesCenter.gallery = try routines(.empty, now: GalleryClock.now)
        CheckinCenter.gallery = try checkin(.empty, now: GalleryClock.now)
        QuestionSetCenter.gallery = try sets([], now: GalleryClock.now)
        ctx.cleanups.append { RoutinesCenter.gallery = nil; CheckinCenter.gallery = nil; QuestionSetCenter.gallery = nil }
    }
    static func routines(_ state: State, now: Date, block: RoutineBlock? = nil) throws -> RoutinesCenter {
        let store = PageFileStore<RoutineBook>(directory: try folder("gallery-routines"), name: "routines")
        if state == .full {
            var morning = Routine.ready(.morning, training: true, today: today - 40)
            morning.block = block
            let evening = Routine.ready(.evening, training: false, today: today - 40)
            var book = RoutineBook(routines: [morning, evening])
            func run(_ routine: Routine, _ day: HabitDay, passed: Int?, seconds: Int) {
                book.record(RoutineRun(day: day, minute: routine.minute + 4, seconds: seconds,
                                       steps: routine.steps.enumerated().map { .init(id: $1.id, name: $1.name, by: $0 == passed ? nil : $1.kind == .own ? .you : .goalong) },
                                       total: routine.steps.count), of: routine.id)
            }
            for offset in [1, 2, 4, 7, 8, 9, 11, 14, 15] { run(morning, today - offset, passed: offset % 3 == 1 ? 3 : nil, seconds: 1_500 + offset * 20) }
            // At 7 h 20 it is still to do.
            if now >= GalleryClock.at(9, 0) { run(morning, today, passed: 3, seconds: 1_380) }
            for offset in [1, 2, 3, 5, 6, 8, 9, 10, 12, 13] { run(evening, today - offset, passed: offset % 4 == 1 ? 4 : nil, seconds: 900 + offset * 12) }
            try store.save(book)
        }
        return RoutinesCenter(store: store, clock: { now })
    }
    static func notices(now: Date) throws -> MomentNoticeCenter {
        let center = MomentNoticeCenter(store: .init(directory: try folder("gallery-notices"), name: "notices"), clock: { now }, isOn: { true })
        center.set(CheckinKind.evening.rawValue, notifies: false)
        return center
    }
    static let owned: [QuestionSet] = [
        .init(name: "Bilan de lecture", when: .daily, minute: 21 * 60, questions: [
            .init(text: "Qu’est-ce que tu as lu ?"), .init(text: "Combien de pages ?", kind: .number, unit: "pages", min: 0, max: 500, step: 1), .init(text: "Ça t’a plu ?", kind: .yesno, maybe: true),
        ], created: today - 10),
        .init(name: "Après une séance", when: .focus, questions: [.init(text: "Qu’est-ce qui t’a aidé ?", kind: .choice, options: ["Un plan clair", "Le calme"], other: true)], created: today - 10),
        .init(name: "Fin de semaine", when: .weekdays, minute: 17 * 60, paused: true, questions: [.init(text: "Une chose à garder ?", kind: .long)], created: today - 10),
    ]
    static func sets(_ values: [QuestionSet], now: Date) throws -> QuestionSetCenter {
        let store = PageFileStore<QuestionSetBook>(directory: try folder("gallery-sets"), name: "sets")
        if let first = values.first {
            var book = QuestionSetBook(sets: values.map(\.clean))
            book.keep(.init(set: first.id, name: first.name, day: today - 1, minute: 1_265, entries: zip(first.questions, [CheckinAnswer.text("Le Comte de Monte-Cristo"), .text("40"), .text("Oui")]).compactMap { $0.clean.entry($1) }))
            try store.save(book)
        }
        return QuestionSetCenter(store: store, clock: { now }, session: { nil })
    }
    static func checkin(_ state: State, now: Date) throws -> CheckinCenter {
        let store = PageFileStore<CheckinBook>(directory: try folder("gallery-checkin"), name: "checkin")
        if state == .full {
            var book = CheckinBook()
            book.keep(.init(kind: .morning, day: today - 1, minute: 505, answers: ["rest": .scale(3), "energy": .scale(4), "one": .text("Finir la première page")]))
            book.keep(.init(kind: .evening, day: today - 1, minute: 1_335, answers: ["energy": .scale(2), "day": .scale(4), "moved": .text("Le plan est relu"),
                                                                                    CheckinQuestion.first: .text("Écrire l’intro")]))
            book.lines[(today - 1).key] = ["Appeler Léa", "Payer la facture du train"]
            try store.save(book)
        }
        return CheckinCenter(store: store, clock: { now }, plan: { _, _ in })
    }
}
#endif
