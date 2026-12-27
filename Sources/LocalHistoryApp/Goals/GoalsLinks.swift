#if os(macOS)
import Foundation

/// The links of Objectifs to a page of another lot. A link nobody gives has no button.
@MainActor enum GoalsLinks {
    /// Calendrier: opens a new slot with this name. Then Otto's line has « Prévoir ».
    static var plan: ((_ title: String) -> Void)?
    /// From another page: the page of this goal.
    static func show(_ id: UUID, _ select: (DashboardSection) -> Void) {
        GoalsCenter.current.open(id)
        select(.goals)
    }
}
#endif
