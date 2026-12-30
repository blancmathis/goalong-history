#if os(macOS)
import Foundation

/// The links of Objectifs to a page of another lot. A link nobody gives has no button.
@MainActor enum GoalsLinks {
    /// From another page: the page of this goal.
    static func show(_ id: UUID, _ select: (DashboardSection) -> Void) {
        GoalsCenter.current.open(id)
        select(.goals)
    }
    /// From the page of a goal: this programme, unfolded in Habitudes.
    static func showRound(_ id: UUID, _ select: (DashboardSection) -> Void) {
        RoundsCenter.current.unfolded = id
        select(.habits)
    }
}
#endif
