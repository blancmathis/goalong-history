#if os(macOS)
import Foundation

/// T-mobile D4: what a phone can take back for ten minutes, by the identifier of its gesture (`action.undo`). In memory
/// only: Goalong closed, the gesture stays as it was done.
@MainActor final class PhoneLinkUndos {
    struct Entry {
        let made: Date
        let pages: [String]
        /// Throws `PhoneLinkRefusal` when what was done changed since: a later change is never erased.
        let restore: @MainActor () throws -> Void
        var isDone = false
    }
    static let holds: TimeInterval = 600
    static let maximum = 50
    private(set) var entries: [UUID: Entry] = [:]
    nonisolated init() {}

    /// Until when it can be taken back.
    @discardableResult func keep(_ id: UUID, at now: Date, pages: [String], _ restore: @escaping @MainActor () throws -> Void) -> Date {
        entries = entries.filter { Self.isOpen($0.value, now) }
        while entries.count >= Self.maximum, let oldest = entries.min(by: { $0.value.made < $1.value.made })?.key { entries[oldest] = nil }
        entries[id] = Entry(made: now, pages: pages, restore: restore)
        return now.addingTimeInterval(Self.holds)
    }
    /// The Mac's clock set back does not hold a way back open.
    private static func isOpen(_ entry: Entry, _ now: Date) -> Bool { now >= entry.made && now.throttleElapsed(since: entry.made) < holds }

    func undo(_ id: UUID, at now: Date) throws -> PhoneLinkActionResult {
        guard let entry = entries[id], Self.isOpen(entry, now) else { throw PhoneLinkRefusal(.notFound, "Ce geste ne peut plus être annulé.") }
        guard !entry.isDone else { return PhoneLinkActionResult(applied: false, pages: entry.pages) }
        try entry.restore()
        entries[id]?.isDone = true
        return PhoneLinkActionResult(pages: entry.pages)
    }
    static let movedOn = PhoneLinkRefusal(.conflict, "Cela a changé sur le Mac depuis : rien n’a été annulé.")
}
#endif
