#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp

/// T-portage, lot C5: « Bonnes pratiques », its topics, its states and its sheets.
extension GalleryCatalog {
    static var practicesEntries: [GalleryEntry] {
        /// The habits lot in place: names kept in memory only.
        func links(_ names: Set<String> = []) -> PracticesLinks {
            var habits = names
            return PracticesLinks(createHabit: { name, _ in habits.insert(name).inserted }, hasHabit: { habits.contains($0) },
                                  removeHabit: { habits.remove($0) != nil }, showHabit: { _ in }, openHabits: {}, openGoals: {})
        }
        func write(_ state: PracticeState) throws {
            try KeptJSONFile<PracticeState>(url: AppPaths.applicationSupportDirectory.appendingPathComponent("Practices/state.json")).save(state)
        }
        func page(_ id: String, tab: PracticesPage.Tab = .forYou, sizes: [GallerySize] = [.full(1_240)], themes: [GalleryTheme] = GalleryTheme.standard,
                  links used: PracticesLinks? = nil, note: String? = nil, prepare: (@MainActor () throws -> Void)? = nil) -> GalleryEntry {
            dashboard("pratiques/" + id, section: .practices, sizes: sizes, themes: themes, note: note, prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                PracticesPage.start = tab; PracticesLinks.shared = used ?? links()
                ctx.cleanups.append {
                    GoalongNewInterface.currentOverride = nil; PracticesPage.start = .forYou; PracticesLinks.shared = PracticesLinks()
                    PracticeStore.shared.notice = nil
                }
                try prepare?()
            })
        }
        func sheet(_ id: String, _ practice: String, steps: Int? = nil, links used: PracticesLinks? = nil, prepare: (@MainActor (PracticeStore, Practice) -> Void)? = nil) -> GalleryEntry {
            panel("pratiques/fiche-" + id, width: 520, clock: .injected) { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
                let store = PracticeStore()
                guard let practice = Practice.find(practice) else { throw CocoaError(.fileNoSuchFile) }
                prepare?(store, practice)
                return AnyView(PracticeSheet(practice: practice, steps: steps, links: used ?? links(), store: store, select: { _ in }, onClose: {}).goalongControls())
            }
        }
        var entries = [
            page("pour-toi", themes: GalleryTheme.withContrast), page("pour-toi-900", sizes: [.full(900)]), page("pour-toi-1720", sizes: [.full(1_720)]),
            page("pour-toi-suivies", links: links(["Écrire la liste de demain", "Téléphone hors de vue au travail"]), note: "Une pratique essayée, une refusée, huit jours de pas importés.", prepare: {
                var state = PracticeState()
                state.refused = ["internet"]
                for practice in PracticeCatalog.all where practice.topic == .sleep || practice.topic == .work {
                    if case .habit = practice.action { state.tried[practice.id] = "2026-09-01" }
                }
                try write(state)
            }),
            page("illisible", prepare: {
                let folder = AppPaths.applicationSupportDirectory.appendingPathComponent("Practices", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("{ illisible".utf8).write(to: folder.appendingPathComponent("state.json"))
            }),
        ]
        entries += Practice.Topic.allCases.map { page("sujet-" + $0.rawValue, tab: .topic($0)) }
        entries += [
            page("sujet-sommeil-900", tab: .topic(.sleep), sizes: [.full(900)]),
            page("sujet-sommeil-refusee", tab: .topic(.sleep), prepare: { try write(PracticeState(refused: ["bed"])) }),
            sheet("a-essayer", "todo"), sheet("sans-habitudes", "todo", links: PracticesLinks()), sheet("page", "light"),
            sheet("pas", "steps", steps: 5_400), sheet("pas-deja", "steps", steps: 8_100), sheet("pas-prouvee", "mindset"),
            sheet("essayee", "todo", links: links(["Écrire la liste de demain"]), prepare: { store, practice in
                store.startTrying(practice, links: links(["Écrire la liste de demain"]), now: GalleryClock.now)
            }),
            sheet("refusee", "todo", prepare: { store, practice in store.refuse(practice) }),
        ]
        return entries
    }
}
#endif
