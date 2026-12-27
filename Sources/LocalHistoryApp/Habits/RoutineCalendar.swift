#if os(macOS)
import Foundation

/// The routines in « Calendrier »: a block at their hour, from today on. Read only; it takes the place of nothing.
enum RoutineCalendar {
    static func adding(_ rules: RoutineRules, to day: CalendarDay, now: CalendarNow) -> CalendarDay {
        guard day.key >= now.key, let date = HabitDay(key: day.key) else { return day }
        var next = day
        // « J’ouvre mon Mac » has no hour: no block.
        for routine in rules.book.routines where routine.start != .mac && !routine.steps.isEmpty && rules.isAsked(routine, date) {
            next.blocks.append(CalendarBlock(id: "\(day.key)|\(routine.id.uuidString)", day: day.key, date: day.date, start: routine.minute,
                                             end: min(CalendarLayout.dayMinutes, routine.minute + RoutineRules.length(routine)), title: RoutineText.title(routine),
                                             kind: .routine, isDone: rules.book.run(routine.id, date) != nil, routine: routine.id))
        }
        next.blocks.sort { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }
        return next
    }
}
#endif
