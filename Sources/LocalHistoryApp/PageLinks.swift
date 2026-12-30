#if os(macOS)
import Foundation

/// T-portage: the links between the new pages, in one place. A page of a later lot adds its line here.
extension PracticesLinks {
    /// « L’essayer deux semaines » is a habit of the page « Habitudes ».
    static func pages(_ select: @escaping (DashboardSection) -> Void) -> PracticesLinks {
        var links = PracticesLinks()
        links.createHabit = { HabitsLinks.createSimple(nom: $0, moment: $1) }
        links.hasHabit = { HabitsLinks.exists(nom: $0) }
        links.removeHabit = { HabitsLinks.remove(nom: $0) }
        links.showHabit = { _ in select(.habits) }
        links.openHabits = { select(.habits) }
        links.openGoals = { GoalsCenter.current.open(nil); select(.goals) }
        links.openFood = { select(.food) }
        links.openBreathing = { select(.breathe) }
        return links
    }
    /// With the window: the reviews of the week and of the month open in Journal › Tendances.
    static func pages(_ model: DashboardViewModel) -> PracticesLinks {
        var links = pages { [weak model] (section: DashboardSection) in model?.selectSection(section) }
        links.openWeekReview = { [weak model] in model?.selectSection(.overview); WeekReviewRoute.shared.show() }
        links.openMonthReview = { [weak model] in model?.selectSection(.overview); WeekReviewRoute.shared.showMonth() }
        return links
    }
}

extension CalendarLinks {
    @MainActor static func pages(_ select: @escaping (DashboardSection) -> Void) -> CalendarLinks {
        CalendarLinks(openGoal: { GoalsLinks.show($0, select) }, openRoutine: { RoutinesCenter.current.unfolded = $0; select(.habits) })
    }
}

extension TrainingLinks {
    /// « Séances passées » and « Voir le résultat » open Journal › Tendances › Entraînement.
    @MainActor static func pages(_ select: @escaping (DashboardSection) -> Void) -> TrainingLinks {
        var links = TrainingLinks.shared
        links.openPast = { TrainingPast.shared.request = .all; select(.overview) }
        links.openResult = { TrainingPast.shared.request = .day($0); select(.overview) }
        links.openGoal = { GoalsLinks.show($0, select) }
        return links
    }
}

extension SourcesLinks {
    @MainActor static func pages(_ select: @escaping (DashboardSection) -> Void) -> SourcesLinks {
        SourcesLinks(openGoal: { GoalsLinks.show($0, select) })
    }
}
#endif
