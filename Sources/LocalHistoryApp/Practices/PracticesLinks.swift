#if os(macOS)
import Foundation

/// The links from « Bonnes pratiques » to the pages of other lots. Nil: the page does not exist here, so its button is absent.
@MainActor struct PracticesLinks {
    static var shared = PracticesLinks()

    /// A simple daily habit. False: not created. Nil: no practice can be tried.
    var createHabit: ((_ name: String, _ moment: String) -> Bool)?
    /// Whether the habit created here is still there: one deleted in Habitudes leaves this page too.
    var hasHabit: ((_ name: String) -> Bool)?
    /// Takes the habit out and keeps its past ticks. False: refused.
    var removeHabit: ((_ name: String) -> Bool)?
    /// Opens the page Habitudes on this habit.
    var showHabit: ((_ name: String) -> Void)?
    var openHabits: (() -> Void)?
    var openGoals: (() -> Void)?
    /// The reviews of the week and of the month. Nil: the Journal takes their place.
    var openWeekReview: (() -> Void)?
    var openMonthReview: (() -> Void)?
    var openFood: (() -> Void)?
    var openBreathing: (() -> Void)?
}

/// The main button of a practice that opens a page.
@MainActor struct PracticeTarget {
    let label: String
    let open: () -> Void

    static func of(_ page: Practice.Page, links: PracticesLinks, select: @escaping (DashboardSection) -> Void) -> PracticeTarget? {
        func section(_ label: String, _ section: DashboardSection) -> PracticeTarget { .init(label: label) { select(section) } }
        func link(_ label: String, _ open: (() -> Void)?) -> PracticeTarget? { open.map { .init(label: label, open: $0) } }
        let journal = section("Ouvrir le Journal", .history)
        switch page {
        case .screen: return section("Ouvrir Écran", .braise)
        case .blocking: return section("Ouvrir Blocage", .blocking)
        // A session starts from Accueil: the button says where it leads.
        case .session: return section("Ouvrir Accueil", .home)
        case .day: return section("Ouvrir ma journée", .home)
        case .sounds: return section("Ouvrir Sons", .ambiance)
        case .journal: return journal
        case .weekReview: return link("Ouvrir le bilan", links.openWeekReview) ?? journal
        case .monthReview: return link("Ouvrir mon bilan du mois", links.openMonthReview) ?? journal
        case .habits: return link("Ouvrir mes habitudes", links.openHabits)
        case .goals: return link("Ouvrir mes objectifs", links.openGoals)
        case .food: return link("Ouvrir Repas", links.openFood)
        case .breathing: return link("Commencer par une respiration", links.openBreathing)
        case .training: return section("Ouvrir Entraînement", .training)
        }
    }
}
#endif
