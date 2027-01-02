#if os(macOS)
import Foundation
import LocalHistoryQueryCLI

/// Results already computed by a pure function, by input. T-portage V1: what a view or a tick asks again and again is
/// computed once per input. Never for an answer that depends on the clock, a file or a permission.
/// `computed` counts the real computations: the budget tests read it instead of milliseconds.
final class BoundedMemo<Key: Hashable, Value>: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var values: [Key: Value] = [:]
    private var misses = 0

    /// Above `limit` inputs, everything is dropped and computed again when asked.
    init(limit: Int) { self.limit = limit }

    var computed: Int { lock.withLock { misses } }

    func value(for key: Key, _ compute: () -> Value) -> Value {
        if let known = lock.withLock({ values[key] }) { return known }
        let made = compute()  // outside the lock: it may use another memo
        lock.withLock {
            if values.count >= limit { values.removeAll(keepingCapacity: true) }
            values[key] = made
            misses += 1
        }
        return made
    }
}

/// The day key of the moments of one civil day, computed once (T-portage R16): the engine asks several times a second, and
/// each answer built a calendar and a formatted string. Same key as `GoalongFocusCalendar.dayKey`, which reads only the
/// calendar's time zone. The zone is kept by name: an automatic calendar that changes zone gives a new answer at once.
struct CivilDayMemo {
    private var zone = "", day = "", start = Date.distantFuture, end = Date.distantPast
    private(set) var computed = 0

    mutating func key(_ date: Date, calendar: Calendar) -> String {
        let current = calendar.timeZone.identifier
        if start <= date, date < end, zone == current { return day }
        let made = GoalongFocusCalendar.dayKey(date, calendar: calendar)
        computed += 1
        if let interval = GoalongFocusCalendar.civil(calendar).dateInterval(of: .day, for: date) {
            zone = current; day = made; start = interval.start; end = interval.end
        }
        return made
    }
}
#endif
