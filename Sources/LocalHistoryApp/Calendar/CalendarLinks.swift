#if os(macOS)
import Foundation

/// T-portage C4: what « Calendrier » opens or receives from the pages of the other lots. A link left at nil has no button
/// and no sentence on the page: the orchestrator wires them when the lots meet.
struct CalendarLinks {
    /// « Objectifs »: opens the goal a block is for.
    var openGoal: ((UUID) -> Void)?
    /// « Habitudes »: opens the routine a block comes from. Nil: the day plan, where the repeated slots are edited.
    var openRoutine: ((UUID) -> Void)?
    /// The habits reach the calendar by themselves: said on the first day only when it is true.
    var habitsArrive = false
}
#endif
