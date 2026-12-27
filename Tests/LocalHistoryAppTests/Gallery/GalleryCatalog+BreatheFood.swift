#if os(macOS)
import LocalHistoryCore
import SwiftUI
@testable import LocalHistoryApp

/// T-portage C6: « Respirer » and « Repas » of the new interface. No timer, no sound, files in the gallery's own folder.
extension GalleryCatalog {
    @MainActor private static func newLook(_ ctx: GalleryContext, pages: [String]) {
        ctx.defaults.set(true, forKey: GoalongNewInterface.key)
        GoalongNewInterface.currentOverride = true
        for page in pages { ctx.defaults.set(true, forKey: page) }
        ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
    }
    private static func folder(_ name: String) -> URL {
        AppPaths.applicationSupportDirectory.appendingPathComponent("gallery-\(name)-" + UUID().uuidString, isDirectory: true)
    }
    /// The page beside the menu, as in a window of this width.
    @MainActor private static func besideMenu(_ ctx: GalleryContext, _ section: DashboardSection, width: CGFloat, _ page: some View) throws -> AnyView {
        var options = GalleryFixtures.DashboardOptions(); options.section = section
        let model = try GalleryFixtures.dashboardModel(ctx, options)
        return AnyView(HStack(spacing: 0) { HomeSidebar(model: model).frame(width: HomeShellLayout.menuWidth(window: width)); page })
    }

    static var breatheEntries: [GalleryEntry] {
        let now = GalleryFixtures.blockingNow
        @MainActor func store(_ rules: [BreatheRule] = []) -> BreatheRuleStore {
            let store = BreatheRuleStore(folder: folder("breathe"))
            for rule in rules { store.save(rule) }
            return store
        }
        /// A run stopped at one second.
        @MainActor func session(_ pattern: BreathePattern = .calm, _ minutes: Int = 1, at second: Double, done: Bool = false) -> BreatheSession {
            var time = 0.0
            let session = BreatheSession(plan: BreathePlan(pattern: pattern, minutes: minutes), runsTimers: false, uptime: { time })
            session.start(); time = second
            // Otto is back to the logo half a second later.
            if done { session.finish(); time += 1 }
            return session
        }
        func page(_ id: String, widths: [CGFloat] = [1_240], _ make: @escaping @MainActor (GalleryContext) throws -> BreathePageContent) -> [GalleryEntry] {
            widths.map { width in
                panel("accueil/respirer-" + id + (widths.count > 1 ? "-\(Int(width))" : ""), width: width, height: 900, clock: .injected) { ctx in
                    newLook(ctx, pages: ["goalong.page.breathe"])
                    return try besideMenu(ctx, .breathe, width: width, make(ctx))
                }
            }
        }
        func sheet(_ id: String, _ rule: BreatheRule?, reason: Bool = false) -> GalleryEntry {
            panel("accueil/respirer-regle-" + id, width: BlockRuleEditor.sheetWidth, clock: .injected) { ctx in
                newLook(ctx, pages: [])
                return AnyView(BreatheRuleSheet(rule: rule, store: store(), reasonOpen: reason) {})
            }
        }
        var evening = BreatheRule(), slices = BreatheRule()
        evening.moment = .schedule; evening.pattern = .sleep; evening.minutes = 5; evening.why = "M’endormir plus vite"
        slices.moment = .work; slices.pattern = .box; slices.minutes = 3
        let rules = [BreatheRule(), evening, slices]

        var entries = page("premier-jour", widths: [800, 900, 1_240, 1_720]) { _ in BreathePageContent(store: store(), now: now) }
        entries += page("en-cours") { _ in BreathePageContent(store: store(), now: now, session: session(at: 3.4)) }
        entries += page("en-cours-son") { ctx in
            // No run speaks here: only the button changes.
            if !BreatheSound.shared.isOn { BreatheSound.shared.toggle(); ctx.cleanups.append { if BreatheSound.shared.isOn { BreatheSound.shared.toggle() } } }
            return BreathePageContent(store: store(), now: now, session: session(at: 3.4))
        }
        entries += page("retiens") { _ in BreathePageContent(store: store(), now: now, session: session(.sleep, 5, at: 8.2)) }
        entries += page("expire") { _ in BreathePageContent(store: store(), now: now, session: session(at: 7.2)) }
        entries += page("fini") { _ in
            BreathePageContent(store: store(), now: now, session: session(at: 60, done: true))
        }
        entries += page("regles", widths: [800, 1_240]) { _ in
            BreathePageContent(store: store(rules), focus: FocusSession(intent: "", mode: FocusMode(kind: .free, minutes: nil), startedAt: now.addingTimeInterval(-13 * 60)), now: now)
        }
        entries += page("fichier-abime") { _ in
            let store = store(rules); store.problem = BreatheRuleStore.damaged
            return BreathePageContent(store: store, now: now)
        }
        entries += [sheet("nouvelle", nil), sheet("heures", evening, reason: true), sheet("tranches", slices),
                    panel("accueil/respirer-par-regle", width: 1_240, height: 900, clock: .injected) { ctx in
                        newLook(ctx, pages: [])
                        return AnyView(BreatheCover(session: session(.box, 3, at: 2.6)) {})
                    },
                    panel("accueil/respirer-par-regle-coin", width: BreatheCorner.size.width, height: BreatheCorner.size.height, clock: .injected) { ctx in
                        newLook(ctx, pages: [])
                        return AnyView(BreatheCorner(session: session(.box, 3, at: 6)) {})
                    },
                    dashboard("accueil/respirer-fenetre", section: .breathe, prepare: { ctx in newLook(ctx, pages: ["goalong.page.breathe"]) })]
        return entries
    }

    static var foodEntries: [GalleryEntry] {
        let now = GalleryFixtures.blockingNow, start = Calendar.current.startOfDay(for: now)
        func at(_ hour: Int, _ minute: Int) -> Date { start.addingTimeInterval(TimeInterval(hour * 3_600 + minute * 60)) }
        @MainActor func journal(_ meals: [(Int, Int, String)] = [], coffees: [(Int, Int)] = [], targets: FoodTargets = FoodTargets()) -> FoodJournal {
            let journal = FoodJournal(folder: folder("food"))
            for (hour, minute, text) in meals { journal.add(text, at: at(hour, minute)) }
            for (hour, minute) in coffees { journal.addCoffee(at: at(hour, minute)) }
            journal.set(targets)
            return journal
        }
        func page(_ id: String, widths: [CGFloat] = [1_240], _ make: @escaping @MainActor () -> FoodPageContent) -> [GalleryEntry] {
            widths.map { width in
                panel("accueil/repas-" + id + (widths.count > 1 ? "-\(Int(width))" : ""), width: width, height: 900, clock: .injected) { ctx in
                    newLook(ctx, pages: ["goalong.page.food"])
                    return try besideMenu(ctx, .food, width: width, make())
                }
            }
        }
        let meals = [(8, 25, "Flocons d’avoine, banane, yaourt"), (12, 45, "Poulet, riz, légumes"), (14, 10, "Pomme, amandes")]
        // The figures of the mock-up, as a person could write them.
        let targets = FoodTargets(energy: 2_600, protein: 130, carbs: 330, fiber: 30)

        var entries = page("premier-jour", widths: [800, 1_240]) { FoodPageContent(journal: journal(), now: now) }
        entries += page("journee", widths: [800, 900, 1_240, 1_720]) { FoodPageContent(journal: journal(meals, coffees: [(8, 30), (13, 10)]), now: now) }
        entries += page("reperes", widths: [800, 900, 1_240]) { FoodPageContent(journal: journal(meals, coffees: [(8, 30), (13, 10)], targets: targets), now: now) }
        entries += page("inconnu") {
            FoodPageContent(journal: journal(meals + [(15, 5, "2 œufs, kimchi"), (15, 8, "Bibimbap")], coffees: [(8, 30), (14, 40)]), now: now)
        }
        entries += page("conseil", widths: [800, 1_240]) {
            FoodPageContent(journal: journal(meals, coffees: [(8, 30), (13, 10)], targets: targets), now: now, planned: { day in
                day == TrainingStore.weekday(now) % 7 + 1 ? Workout(name: "Course 8 km", steps: []) : nil
            })
        }
        entries += page("poids-comptes") {
            let kept = journal(meals)
            return FoodPageContent(journal: kept, now: now, text: "150 g de saumon", open: Set(kept.document.meals.prefix(2).map(\.id)))
        }
        entries += page("fichier-abime") {
            let kept = journal(meals); kept.problem = FoodJournal.damaged
            return FoodPageContent(journal: kept, now: now)
        }
        entries += [panel("accueil/repas-feuille-reperes", width: BlockRuleEditor.sheetWidth, clock: .injected) { ctx in
                        newLook(ctx, pages: [])
                        var some = FoodTargets(); some.protein = 130
                        return AnyView(FoodTargetsSheet(journal: journal(targets: some)) {})
                    },
                    dashboard("accueil/repas-fenetre", section: .food, prepare: { ctx in newLook(ctx, pages: ["goalong.page.food"]) })]
        return entries
    }
}
#endif
