#if os(macOS)
import Foundation
import LocalHistoryCore

/// « Bloquer Discord et YouTube tant que ce n’est pas fait » (T-portage E2). Kept beside the routine; the engine reads it
/// through `RoutinesCenter.blockRules`. An older build ignores the field.
struct RoutineBlock: Codable, Equatable {
    /// What was in force in the window during which the setting changed: that window keeps this much, never more.
    struct Kept: Codable, Equatable { var lists: [UUID]; var end: Date }

    /// The lists of the page « Blocage ».
    var lists: [UUID]
    /// The limit, in minutes after the hour of the routine.
    var limit = Self.standard
    /// The last change of the lists, the limit, the hour or the days. Written by `RoutinesCenter` alone.
    var since: Date?
    var kept: Kept?
    /// The last day brought to its end: a run whose steps were all passed over is not a day of the routine, but it opens.
    var over: HabitDay?

    static let standard = 120, shortest = 15, most = 360

    init(lists: [UUID], limit: Int = Self.standard) { self.lists = lists; self.limit = limit }

    /// Anything that cannot be read blocks nothing, and the routines stay readable.
    init(from decoder: Decoder) throws {
        do {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lists = try c.decode([UUID].self, forKey: .lists)
            limit = try c.decode(Int.self, forKey: .limit)
            since = try c.decodeIfPresent(Date.self, forKey: .since)
            kept = try c.decodeIfPresent(Kept.self, forKey: .kept)
            over = try c.decodeIfPresent(HabitDay.self, forKey: .over)
        } catch { lists = []; limit = Self.standard; since = nil; kept = nil; over = nil }
    }

    /// The longest limit of a routine: six hours, and never after 4 h in the morning.
    static func longest(from order: Int) -> Int {
        let toNight = (order < RoutineRules.night ? RoutineRules.night : RoutineRules.night + 1_440) - order
        return max(shortest, min(most, toNight))
    }
    static func clamped(_ limit: Int, from order: Int) -> Int { min(longest(from: order), max(shortest, limit)) }
    /// The minutes between the routine and an hour of the day that follows it.
    static func limit(at minute: Int, from order: Int) -> Int { minute > order ? minute - order : minute + 1_440 - order }
}

extension BlockRoutineRule {
    /// Nil: this routine blocks nothing.
    init?(_ routine: Routine, book: RoutineBook) {
        guard let block = routine.block, !block.lists.isEmpty, !routine.steps.isEmpty else { return nil }
        var done = Set(book.runs(routine.id).suffix(14).map(\.day.key))
        if let over = block.over { done.insert(over.key) }
        let place = book.place.flatMap { $0.routineID == routine.id ? $0 : nil }
        self.init(id: routine.id, title: RoutineText.title(routine), listIDs: block.lists, weekdays: Set(routine.days), startMinute: routine.order,
                  minutes: RoutineBlock.clamped(block.limit, from: routine.order), since: block.since,
                  kept: block.kept.map { Kept(listIDs: $0.lists, end: $0.end) }, doneDays: done, steps: routine.steps.count,
                  place: place.map { Place(day: $0.day.key, step: min(routine.steps.count, $0.results.count + 1)) })
    }
    func running(at now: Date, calendar: Calendar) -> Window? {
        windows(at: now, calendar: calendar).first { $0.start <= now && $0.end > now }
    }
}

/// Never a surprise: a setting turned on or made stricter while its window runs waits for the next one; a softer one
/// acts at once.
enum RoutineBlocking {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Calendar.current.timeZone
        return calendar
    }

    /// `next` with the marks of its last change, from what was there before (`old` nil: a new or a restored routine).
    static func stamped(_ next: Routine, old: Routine?, was book: RoutineBook, now: Date) -> Routine {
        guard next.block != nil else { return next }
        var next = next
        let before = old.flatMap { BlockRoutineRule($0, book: book) }
        next.block?.since = old?.block?.since; next.block?.kept = old?.block?.kept
        guard let after = BlockRoutineRule(next, book: book) else {
            next.block?.since = nil; next.block?.kept = nil
            return next
        }
        if let before, before.sameSetting(as: after) { return next }
        next.block?.since = now
        next.block?.kept = before?.running(at: now, calendar: calendar).map { .init(lists: $0.listIDs, end: $0.end) }
        return next
    }
    static func stamp(_ next: inout RoutineBook, was book: RoutineBook, now: Date) {
        for index in next.routines.indices where next.routines[index].block != nil {
            let routine = next.routines[index]
            next.routines[index] = stamped(routine, old: book.routines.first { $0.id == routine.id }, was: book, now: now)
        }
    }

    /// When a setting acts, as the editor says it before it is saved.
    struct Effect: Equatable {
        /// The window in progress, when it blocks: its end, and whether all of the setting acts already.
        var running: Date?
        var isWhole = true
        var next: Date?
    }
    static func effect(of draft: Routine, old: Routine?, book: RoutineBook, now: Date) -> Effect? {
        guard let rule = BlockRoutineRule(stamped(draft, old: old, was: book, now: now), book: book) else { return nil }
        let windows = rule.windows(at: now, calendar: calendar), live = windows.first { $0.start <= now && $0.end > now }
        let planned = live.map { $0.start.addingTimeInterval(TimeInterval(rule.minutes * 60)) }
        return Effect(running: live?.end, isWhole: live.map { Set($0.listIDs) == Set(rule.listIDs) && $0.end >= planned ?? $0.end } ?? true,
                      next: windows.map(\.start).filter { $0 > now }.min())
    }
    /// « À partir de demain, 07:00. »
    static func line(_ effect: Effect, now: Date) -> String? {
        let next = effect.next.map { "\(day($0, now: now)), \(GoalongUIFormat.time($0))" }
        guard let running = effect.running else { return next.map { "À partir \(from($0))." } }
        let live = "En cours, jusqu’à \(GoalongUIFormat.time(running))."
        return effect.isWhole ? live : [live, next.map { "Tout le réglage à partir \(from($0))." }].compactMap { $0 }.joined(separator: " ")
    }
    private static func from(_ moment: String) -> String { moment.hasPrefix("aujourd") ? "d’\(moment)" : "de \(moment)" }
    private static func day(_ date: Date, now: Date) -> String {
        let days = HabitDay(date) - HabitDay(now)
        return days <= 0 ? "aujourd’hui" : days == 1 ? "demain" : HabitDay(date).text("EEEE")
    }
}

extension RoutinesCenter {
    /// What the engine reads. « Nouvelle interface » off: nothing, as before.
    static var blockRules: [BlockRoutineRule] { GoalongNewInterface.current ? current.blockRules : [] }
    /// Called when that changed: a routine brought to its end opens its lists at once.
    static var onBlockChange: (() -> Void)?
}
#endif
