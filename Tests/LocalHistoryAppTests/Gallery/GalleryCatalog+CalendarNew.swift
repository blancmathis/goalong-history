#if os(macOS)
import EventKit
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C4: « Calendrier » of the new interface. The plans are written through the app's own functions in the
/// gallery's HOME; the agenda is the fake one, so no image reads a real calendar or asks for access.
extension GalleryCatalog {
    static var calendarEntries: [GalleryEntry] {
        /// « Ta journée » as its sheet, alone. `agents`: one that asks, one at work.
        func today(_ id: String, _ state: GalleryCalendarFixtures.State = .full, agents: Bool = false, hold: FocusHold? = nil, note: String? = nil,
                   opens: ((CalendarModel) -> Void)? = nil) -> GalleryEntry {
            var model: CalendarModel?
            return GalleryEntry(id, sizes: [.fixed(CalendarTodaySheet.size.width, CalendarTodaySheet.size.height)], clock: .injected, note: note,
                                ready: { _ in CalendarModel.inFlight == 0 && model != nil }) { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                let backend = GoalongFakeCalendarBackend()
                backend.setPermissions(events: .ready, reminders: .ready)
                if state == .full { backend.events = GalleryCalendarFixtures.events }
                GoalongCalendarBackends.install(backend)
                GoalongCapabilityConsentStore.shared.set(.calendar, enabled: true, surface: .settings)
                model = nil
                GoalsCenter.gallery = try GalleryCalendarFixtures.goals(false)
                let focus = try GalleryCalendarFixtures.make(state)
                if agents, let controller = focus?.controller {
                    var plan = controller.plan
                    plan.processes = [FocusAgentProcess(title: "Écran du planning", status: .waitingForYou, question: "Je garde les deux boutons, ou un seul ?"),
                                      FocusAgentProcess(title: "Tests du calendrier", status: .running)]
                    try controller.applyDayPlan(plan, expectedRevision: plan.effectiveRevision)
                }
                CalendarModel.gallery = .init(concentration: focus?.controller, store: focus?.store, span: .day, showsTypical: true, opens: { model = $0; opens?($0) })
                ctx.cleanups.append {
                    CalendarModel.gallery = nil; GoalsCenter.gallery = nil; GoalongCalendarBackends.install(nil); GoalongNewInterface.currentOverride = nil
                }
                return AnyView(CalendarTodaySheet(onJournal: { _ in }, onSettings: {}, onClose: {}).environment(\.focusHold, hold))
            }
        }
        func page(_ id: String, _ state: GalleryCalendarFixtures.State = .full, span: CalendarSpan = .week, sizes: [GallerySize] = [.full(1_240)],
                  themes: [GalleryTheme] = GalleryTheme.standard, agenda: GoalongSystemSourceStatus = .ready, typical: Bool = false, goals: Bool = false, paused: Bool = false, note: String? = nil,
                  opens: ((CalendarModel) -> Void)? = nil, shows: ((CalendarModel) -> Bool)? = nil) -> GalleryEntry {
            var model: CalendarModel?
            return dashboard(id, section: .calendar, sizes: sizes, themes: themes, manuallyPaused: paused, fixture: .classified, note: note,
                             reached: { CalendarModel.inFlight == 0 && (model.map { shows?($0) ?? true } ?? false) }, prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                let backend = GoalongFakeCalendarBackend()
                backend.setPermissions(events: agenda, reminders: agenda)
                if state != .empty, agenda == .ready { backend.events = state == .full ? GalleryCalendarFixtures.events : [] }
                GoalongCalendarBackends.install(backend)
                GoalongCapabilityConsentStore.shared.set(.calendar, enabled: true, surface: .settings)
                model = nil
                GoalsCenter.gallery = try GalleryCalendarFixtures.goals(goals)
                let focus = try GalleryCalendarFixtures.make(state)
                CalendarModel.gallery = .init(concentration: focus?.controller, store: focus?.store, span: span, showsTypical: typical, opens: { model = $0; opens?($0) })
                ctx.cleanups.append {
                    CalendarModel.gallery = nil; GoalsCenter.gallery = nil; GoalongCalendarBackends.install(nil); GoalongNewInterface.currentOverride = nil
                }
            })
        }
        func block(_ model: CalendarModel, _ title: String) -> CalendarBlock? { model.days?.lazy.flatMap(\.blocks).first { $0.title == title } }
        func detail(_ id: String, _ title: String, themes: [GalleryTheme] = GalleryTheme.standard, typical: Bool = false, paused: Bool = false, note: String? = nil) -> GalleryEntry {
            page(id, themes: themes, typical: typical, paused: paused, note: note, opens: { model in block(model, title).map(model.open) }, shows: { $0.panel != nil })
        }
        func editor(_ id: String, note: String? = nil, _ change: @escaping (CalendarModel) -> Void, shows: @escaping (CalendarModel) -> Bool = { _ in true }) -> GalleryEntry {
            page(id, note: note, opens: { model in Task { await model.addAtFirstFree(); change(model) } }, shows: { $0.draft != nil && shows($0) })
        }
        return [
            page("calendrier/objectifs-jour", span: .day, goals: true, note: "Points verts, bleus et gris ; « Échéances » sous le jour."),
            page("calendrier/objectifs-jour-900", span: .day, sizes: [.full(900)], goals: true),
            page("calendrier/objectifs-semaine", goals: true), page("calendrier/objectifs-mois", span: .month, goals: true),
            page("calendrier/semaine", sizes: [.window, .minimum, .large]),
            page("calendrier/semaine-entiere", themes: GalleryTheme.withContrast),
            page("calendrier/semaine-900", sizes: [.full(900)]),
            page("calendrier/semaine-1720", sizes: [.full(1_720)]),
            page("calendrier/jour", span: .day), page("calendrier/jour-900", span: .day, sizes: [.full(900)]),
            page("calendrier/jour-1720", span: .day, sizes: [.full(1_720)]),
            page("calendrier/mois", span: .month), page("calendrier/mois-900", span: .month, sizes: [.full(900)]),
            page("calendrier/mois-1720", span: .month, sizes: [.full(1_720)]),
            detail("calendrier/detail-bloc", "Finir l’écran du planning"), detail("calendrier/detail-agenda", "Atelier de lancement"),
            detail("calendrier/detail-suspendu", "Finir l’écran du planning", paused: true, note: "Enregistrement suspendu : « Se concentrer » est gris, la ligne dit pourquoi et le reprend."),
            today("calendrier/ta-journee-suspendue", hold: FocusHold(way: .paused) {}),
            today("calendrier/ta-journee-acces", hold: FocusHold(way: .access) {}, note: "Un accès de macOS manque."),
            detail("calendrier/detail-routine", "Marche du matin", typical: true),
            page("calendrier/journee-type", themes: GalleryTheme.withContrast, typical: true, note: "« Journée type » allumé : ce qui revient chaque jour, en gris léger."),
            page("calendrier/journee-type-900", sizes: [.full(900)], typical: true),
            page("calendrier/journee-type-jour", span: .day, typical: true), page("calendrier/journee-type-mois", span: .month, typical: true),
            page("calendrier/plus-tard", note: "Les dates les plus longues : l’en-tête passe sur deux lignes, rien ne se coupe.", opens: { model in model.showDay(GalleryClock.at(0, 0, dayOffset: 66)); model.show(.week) },
                 shows: { $0.span == .week && !$0.isAtStart && !$0.isReading }),
            today("calendrier/ta-journee"), today("calendrier/ta-journee-vide", .empty),
            today("calendrier/ta-journee-agents", agents: true, note: "Un agent attend une réponse, un autre travaille."),
            today("calendrier/ta-journee-bulle", note: "Un clic ouvre la même petite fenêtre que le Calendrier.", opens: { model in
                block(model, "Écrire les notes de version").map(model.open)
            }),
            page("calendrier/passe-semaine", note: "La semaine d’avant, en lecture seule.", opens: { $0.step(-1) }, shows: { !$0.isAtStart && !$0.isReading }),
            page("calendrier/passe-jour", span: .day, opens: { $0.step(-1) }, shows: { !$0.isAtStart && !$0.isReading }),
            page("calendrier/passe-mois", span: .month, opens: { $0.step(-1) }, shows: { !$0.isAtStart && !$0.isReading }),
            page("calendrier/glisser", note: "Pendant le geste : le contour et ses heures.", opens: { model in
                if let day = model.days?[2] { model.sketch(on: day, from: 15 * 60, to: 17 * 60) }
            }, shows: { $0.sketch != nil }),
            page("calendrier/premier-pose", .empty, note: "La bande d’Otto garde sa place : la grille ne bouge pas.", opens: { model in
                model.draft = CalendarDraft(title: "Lire", date: GalleryClock.at(0, 0, dayOffset: 1), start: 600, end: 660)
                Task { await model.save() }
            }, shows: { $0.done != nil }),
            editor("calendrier/ajout-trop-long", { $0.draft?.title = String(repeating: "Appeler la mairie et demander ", count: 5) }),
            page("calendrier/fait-de-la-place", note: "Un bloc posé sur la journée type : elle cède ce jour-là, et la ligne le dit.", opens: { model in
                model.draft = CalendarDraft(title: "Cinéma", date: GalleryClock.at(0, 0, dayOffset: 1), start: 20 * 60 + 30, end: 22 * 60 + 30)
                Task { await model.save() }
            }, shows: { $0.done != nil }),
            page("calendrier/rien-en-plus", .typical), page("calendrier/rien-en-plus-900", .typical, sizes: [.full(900)]),
            page("calendrier/rien-en-plus-jour", .typical, span: .day), page("calendrier/rien-en-plus-mois", .typical, span: .month),
            page("calendrier/detail-a-prevoir", opens: { model in model.waiting.first.map(model.open) }, shows: { $0.panel != nil }),
            editor("calendrier/ajout", { _ in }),
            editor("calendrier/ajout-quand", { $0.draft?.title = "Écrire le guide"; $0.draft?.showsWhen = true }),
            editor("calendrier/ajout-options", { $0.draft?.title = "Écrire le guide"; $0.draft?.showsOptions = true }),
            editor("calendrier/ajout-sans-nom", { model in Task { await model.save() } }, shows: { $0.refusal != nil }),
            editor("calendrier/ajout-occupe", note: "L’heure est prise : la page dit par quoi et propose la suivante.", { model in
                model.draft = CalendarDraft(title: "Écrire le guide", date: GalleryClock.at(0, 0, dayOffset: 3), start: 14 * 60 + 30, end: 15 * 60 + 30)
                Task { await model.save() }
            }, shows: { $0.refusal != nil }),
            page("calendrier/modifier", opens: { model in block(model, "Préparer la démo").map(model.modify) }, shows: { $0.draft != nil }),
            page("calendrier/deplace", note: "Après un geste : ce qui a été fait, et « Annuler ».", opens: { model in
                guard let value = block(model, "Préparer la démo") else { return }
                model.move(value, dayOffset: 1, minutes: -60); model.drop()
            }, shows: { $0.done != nil }),
            page("calendrier/premier-jour", .empty), page("calendrier/premier-jour-jour", .empty, span: .day),
            page("calendrier/premier-jour-mois", .empty, span: .month),
            page("calendrier/agenda-refuse", .empty, agenda: .permissionDenied),
            page("calendrier/concentration-coupee", .off, opens: { $0.add() }, shows: { $0.panel == .module }),
        ]
    }
}

@MainActor enum GalleryCalendarFixtures {
    /// `typical`: the repeated day, and nothing more.
    enum State { case full, typical, empty, off }

    static var events: [GoalongRawCalendarEvent] {
        func event(_ id: String, _ title: String, _ day: Int, _ start: (Int, Int), _ end: (Int, Int), allDay: Bool = false, free: Bool = false,
                   in name: String = "Travail") -> GoalongRawCalendarEvent {
            .init(id: id, start: GalleryClock.at(start.0, start.1, dayOffset: day), end: GalleryClock.at(end.0, end.1, dayOffset: allDay ? day + 1 : day),
                  allDay: allDay, availability: (free ? EKEventAvailability.free : .busy).rawValue, title: title, calendarName: name, attendeeCount: 3)
        }
        // Every day but Sunday, and the same holiday in two calendars.
        let repeated = (-6...13).filter { ($0 + 5) % 7 != 0 }.map { event("cafe", "Café avec l’équipe", $0, (8, 0), (8, 15)) }
        return repeated + [event("ferie", "Jour férié", 4, (0, 0), (0, 0), allDay: true, in: "Jours fériés"),
                event("ferie-2", "Jour férié", 4, (0, 0), (0, 0), allDay: true, in: "Fêtes"),
                event("point", "Point d’équipe", 0, (11, 0), (11, 30)), event("dejeuner", "Déjeuner avec Camille", 0, (12, 30), (13, 30)),
                event("atelier", "Atelier de lancement", 3, (10, 0), (12, 0)), event("revue", "Revue Atlas", 4, (11, 0), (12, 0)),
                event("appel", "Appel fournisseur", 4, (11, 30), (12, 15)), event("libre", "Permanence", 5, (14, 0), (16, 0), free: true),
                event("fete", "Anniversaire de Léo", 2, (0, 0), (0, 0), allDay: true), event("dentiste", "Dentiste", 6, (17, 0), (17, 45)),
                event("bilan", "Bilan du mois", 7, (15, 0), (16, 0)), event("salon", "Salon du design", -3, (9, 0), (18, 0))]
    }

    /// Goals named like blocks of the plan, with dates; or none.
    static func goals(_ some: Bool) throws -> GoalsCenter {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // The store follows no symbolic link: the HOME under `/tmp` goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-calendar-goals", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        let store = PageFileStore<GoalBook>(directory: directory, name: "goals")
        if some {
            let today = HabitDay(GalleryClock.now)
            func goal(_ title: String, _ side: GoalSide, due: Int) -> Goal { Goal(id: UUID(), title: title, side: side, due: today + due, created: today - 60) }
            let atlas = goal("Atlas", .time, due: 12), run = goal("Courir un semi-marathon", .health, due: 75)
            var book = GoalBook()
            book.goals = [atlas, run, goal("Écrire et publier le guide complet de prise en main pour les nouvelles équipes", .time, due: 30),
                          goal("Parler espagnol avec la famille", .time, due: 340)]
            book.actions = [GoalAction(id: UUID(), goalID: run.id, title: "Course au parc"), GoalAction(id: UUID(), goalID: atlas.id, title: "Préparer la démo")]
            try store.save(book)
        }
        return GoalsCenter(store: store, clock: { GalleryClock.now })
    }

    static func make(_ state: State) throws -> (controller: ConcentrationController, store: FocusStore)? {
        guard state != .off else { return nil }
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // `FocusStore` opens each path part with `O_NOFOLLOW`: the HOME under `/tmp` (a symlink) goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-calendar", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        let store = FocusStore(directory: directory)
        let focus = try ConcentrationController(store: store, clock: { GalleryClock.now })
        guard state != .empty else { return (focus, store) }
        let zone = GalleryClock.timeZone.identifier
        func at(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }
        var template = FocusAgenda(timeZoneID: zone)
        template.slots = [FocusAgendaSlot(title: "Marche du matin", startMinute: at(7, 30), endMinute: at(8)),
                          FocusAgendaSlot(title: "Lecture", startMinute: at(21), endMinute: at(21, 45))]
        try focus.updateAgendaTemplate(template)
        guard state == .full else { return (focus, store) }
        func add(_ day: Int, items: [FocusPlanItem] = [], _ slots: [FocusAgendaSlot]) throws {
            let key = FocusCalendar.dayKey(GalleryClock.at(0, 0, dayOffset: day))
            let old = try focus.plan(on: key)
            var next = old
            next.items += items
            next.agenda = next.agenda ?? FocusAgenda(timeZoneID: zone)
            next.agenda?.slots += slots
            next.agenda?.slots.sort { $0.startMinute < $1.startMinute }
            try focus.applyDayPlan(next, expectedRevision: old.effectiveRevision)
        }
        let screen = FocusPlanItem(title: "Finir l’écran du planning", project: "Atlas", estimateMinutes: 90)
        try add(0, items: [screen, FocusPlanItem(title: "Relire la documentation", project: "Atlas", estimateMinutes: 60),
                           FocusPlanItem(title: "Appeler le comptable")],
                [FocusAgendaSlot(title: "Revue de code", startMinute: at(8, 15), endMinute: at(9), state: .done),
                 FocusAgendaSlot(itemID: screen.id, title: screen.title, startMinute: at(9, 15), endMinute: at(10, 45), fixed: true,
                                 instructions: "D’abord les créneaux du matin, sans ouvrir les messages."),
                 FocusAgendaSlot(title: "Écrire les notes de version", startMinute: at(14), endMinute: at(15, 30), fixed: true)])
        try add(1, [FocusAgendaSlot(title: "Course au parc", startMinute: at(10), endMinute: at(11), fixed: true)])
        try add(3, [FocusAgendaSlot(title: "Préparer la démo", startMinute: at(14), endMinute: at(16), fixed: true)])
        try add(4, [FocusAgendaSlot(title: "Tests avec cinq personnes", startMinute: at(9), endMinute: at(10, 30), fixed: true),
                    FocusAgendaSlot(title: "Réponses", startMinute: at(16), endMinute: at(16, 30), fixed: true)])
        try add(5, [FocusAgendaSlot(title: "Écrire le guide", startMinute: at(9), endMinute: at(11, 30), fixed: true)])
        try add(6, [FocusAgendaSlot(title: "Point produit", startMinute: at(10), endMinute: at(10, 45), fixed: true)])
        return (focus, store)
    }
}
#endif
