#if os(macOS)
import Foundation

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
#endif
