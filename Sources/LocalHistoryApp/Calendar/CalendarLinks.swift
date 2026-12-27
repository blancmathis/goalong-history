#if os(macOS)
import Foundation

/// T-portage C4: what « Calendrier » opens or receives from the pages of the other lots. A link left at nil has no button
/// and no sentence on the page: the orchestrator wires them when the lots meet.
struct CalendarLinks {
    /// « Objectifs »: opens the goal a block is for.
    var openGoal: ((UUID) -> Void)?
    /// « Habitudes »: opens the routine a block comes from (`CalendarBlock.routine`). The repeated slots stay in the day plan.
    var openRoutine: ((UUID) -> Void)?
    /// The habits reach the calendar by themselves: said on the first day only when it is true.
    var habitsArrive = false
}
#endif
