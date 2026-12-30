#if os(macOS)
import Foundation

/// The limits of one blocked thing, as its editor shows them (T-portage F2, step 3): a time by day, hours that are
/// closed, one level to stop it, one pause. Written as ordinary lists that carry the same `group`. Pure.
struct BlocageLimits: Equatable {
    struct Hours: Identifiable, Equatable {
        var id = UUID()
        var weekdays: Set<Int> = Set(1...7)
        var start = 9 * 60
        var end = 18 * 60
        var isAlways: Bool { weekdays == Set(1...7) && start == 0 && end == 1_440 }
        static func always() -> Hours { Hours(start: 0, end: 1_440) }
    }
    struct Stop: Equatable {
        var lock: BlockLock
        var profile: UUID?
        init(_ lock: BlockLock, profile: UUID? = nil) { self.lock = lock; self.profile = lock == .password ? profile : nil }
    }

    /// Minutes by day; nil = no time limit.
    var quota: Int?
    var hours: [Hours] = []
    /// Nil = the limits do not all stop the same way: each keeps its own.
    var stop: Stop? = Stop(.free)
    var pause: PausePolicy?
    /// The limits do not all have the same pauses: each keeps its own until one is chosen.
    var mixedPauses = false

    static let quotaSuffix = " – limite par jour", hoursSuffix = " – heures fermées"

    var isEmpty: Bool { quota == nil && hours.isEmpty }

    init() {}

    /// The limits of lists that block the same things. Nil = something this editor does not show (slow down, allow
    /// only, a time limit with hours of its own): the whole editor keeps it.
    init?(_ lists: [BlockList]) {
        guard !lists.isEmpty, lists.allSatisfy({ $0.mode == .block && $0.effectiveAction == .block }) else { return nil }
        let timed = lists.filter { $0.quotaMinutesPerDay != nil && !$0.program.ranges.isEmpty }
        guard timed.count <= 1 else { return nil }
        if let one = timed.first {
            guard one.program.ranges.count == 1, BlockRule.Key(one.program.ranges[0]).isAlways else { return nil }
            quota = one.quotaMinutesPerDay
        }
        hours = lists.filter { $0.quotaMinutesPerDay == nil }.flatMap(\.program.ranges)
            .map { Hours(id: $0.id, weekdays: $0.weekdays, start: $0.startMinute, end: $0.endMinute) }
            .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        let ranges = lists.flatMap(\.program.ranges)
        guard let first = ranges.first else { return }
        let stops = ranges.map { Stop($0.effectiveLock, profile: $0.passwordProfileID) }
        stop = stops.allSatisfy { $0 == stops[0] } ? stops[0] : nil
        mixedPauses = !ranges.allSatisfy { Self.samePause($0.pause, first.pause) }
        pause = mixedPauses ? nil : first.pause
    }

    /// The same settings, whatever the pool.
    static func samePause(_ a: PausePolicy?, _ b: PausePolicy?) -> Bool {
        guard var a, let b else { return a == nil && b == nil }
        a.id = b.id
        return a == b
    }
    /// The same settings, whatever the pool and whatever the timer does during a pause (T-portage E1).
    static func sameBudget(_ a: PausePolicy?, _ b: PausePolicy?) -> Bool {
        guard var a, let b else { return a == nil && b == nil }
        a.stopsTimer = b.stopsTimer
        return samePause(a, b)
    }

    /// Why it cannot be saved as it is. Nil = the engine may judge it.
    func problem(hasPassword: Bool) -> String? {
        if isEmpty { return "Ajoute une limite." }
        if hours.contains(where: { $0.weekdays.isEmpty }) { return "Choisis au moins un jour." }
        if hours.contains(where: { $0.start == $0.end }) { return "Choisis deux heures différentes." }
        if let stop {
            if stop.lock == .locked, !canLock { return Self.lockedText }
            if stop.lock == .password, stop.profile == nil, !hasPassword { return "Choisis d’abord un mot de passe." }
        }
        return nil
    }
    static let lockedText = "Une limite sans fin ne peut pas être verrouillée."

    /// « Verrouillé » needs an end: not with a time by day, nor with « tout le temps ».
    var canLock: Bool { quota == nil && !hours.contains(where: \.isAlways) }

    /// The lists to write, all in one go. `lists` = the lists that block this thing now (at least the one chosen),
    /// `old` = their limits. A range that stays keeps its identifier; a level or a pause not changed is not written.
    /// A list whose last limit goes stays, without hours: nothing is deleted here.
    static func writes(_ next: BlocageLimits, lists: [BlockList], from old: BlocageLimits) -> [BlockList] {
        guard let base = lists.first else { return [] }
        var result = lists
        let owners = Set(lists.map(\.id)), ranges = lists.flatMap(\.program.ranges)
        let pools = Set(ranges.map { $0.pause?.id })
        // Only the timer's choice changed: every limit keeps its own pool, so what is already used stays used.
        let timerOnly = !next.mixedPauses && !old.mixedPauses && next.pause != nil && !samePause(next.pause, old.pause) && sameBudget(next.pause, old.pause)
        let pauseChanged = !timerOnly && (next.mixedPauses != old.mixedPauses || !samePause(next.pause, old.pause))
        // One budget for the whole rule. The former pauses of a list (its own identifier) cannot be shared.
        var shared = next.pause
        if pools.count == 1, let pool = pools.first ?? nil, !owners.contains(pool) { shared?.id = pool }
        else if pauseChanged || shared.map({ owners.contains($0.id) }) == true { shared?.id = UUID() }
        let stopChanged = next.stop != old.stop

        func settled(_ range: BlockProgramRange, new: Bool) -> BlockProgramRange {
            var value = range
            if let stop = next.stop, new || stopChanged {
                if value.effectiveLock != stop.lock || new { value.lock = stop.lock }
                value.passwordProfileID = stop.profile
            }
            // One rule, one counter of passes: an hour or a limit added to it is lifted with the rest.
            if new { value.passes = ranges.lazy.compactMap(\.passes).first }
            if new || pauseChanged { value.pause = shared } else if timerOnly { value.pause?.timerStops = shared?.timerStops == true }
            return value
        }
        func copy(_ suffix: String) -> BlockList {
            BlockList(name: base.name + suffix, mode: base.mode, sites: base.sites, apps: base.apps,
                      exceptions: base.exceptions, keywords: base.keywords, reason: base.reason)
        }
        let always = { settled(BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440), new: true) }

        // The time by day.
        let running = result.firstIndex { $0.quotaMinutesPerDay != nil && !$0.program.ranges.isEmpty }
        if let quota = next.quota {
            if let running {
                result[running].quotaMinutesPerDay = quota
                result[running].program.ranges = result[running].program.ranges.map { settled($0, new: false) }
            } else if let index = result.firstIndex(where: { $0.quotaMinutesPerDay != nil }) ?? result.firstIndex(where: { $0.program.ranges.isEmpty }) {
                result[index].quotaMinutesPerDay = quota; result[index].program.ranges = [always()]
            } else {
                var list = copy(quotaSuffix)
                list.quotaMinutesPerDay = quota; list.program.ranges = [always()]
                result.append(list)
            }
        } else if let running {
            // The limit goes with its time: a list that kept it would still let that time pass in a later « Bloquer ».
            result[running].program.ranges = []; result[running].quotaMinutesPerDay = nil
            result[running].earn = nil; result[running].softLimit = nil
        }

        // The closed hours.
        for index in result.indices where result[index].quotaMinutesPerDay == nil {
            result[index].program.ranges = result[index].program.ranges.compactMap { range in
                guard let hours = next.hours.first(where: { $0.id == range.id }) else { return nil }
                var value = settled(range, new: false)
                value.weekdays = hours.weekdays; value.startMinute = hours.start; value.endMinute = hours.end
                return value
            }
        }
        let known = Set(ranges.map(\.id))
        let added = next.hours.filter { !known.contains($0.id) }.map { hours -> BlockProgramRange in
            settled(BlockProgramRange(id: hours.id, weekdays: hours.weekdays, startMinute: hours.start, endMinute: hours.end), new: true)
        }
        if !added.isEmpty {
            if let index = result.firstIndex(where: { $0.quotaMinutesPerDay == nil }) {
                result[index].program.ranges += added
            } else {
                var list = copy(hoursSuffix)
                list.program.ranges = added
                result.append(list)
            }
        }
        if result.count > 1 { result = joined(result) }
        return result.filter { value in lists.first { $0.id == value.id } != value }
    }

    /// The same lists, said to be one rule. Nothing they block changes.
    static func joined(_ lists: [BlockList]) -> [BlockList] {
        let group = lists.lazy.compactMap(\.group).first ?? UUID()
        return lists.map { list in var list = list; list.group = group; return list }
    }
}

extension BlocageThing {
    /// One thing, in several lists that are not yet one rule: « Réunir » is offered.
    /// Not for the steps of a rule: they do not block the same things.
    var canJoin: Bool { names.count == 1 && steps.count == 1 && lists.count > 1 && (lists[0].group == nil || !lists.allSatisfy { $0.group == lists[0].group }) }

    /// Its limits, when the simple editor can show them all. A running « Verrouillé » limit is only read, elsewhere.
    var editable: BlocageLimits? {
        guard names.count == 1, steps.count == 1, !rules.contains(where: { $0.runsNow && $0.lock == .locked }) else { return nil }
        return BlocageLimits(lists)
    }

    /// Joins the lists in one write. It changes nothing they block, so nothing is asked. Nil = done.
    @MainActor func join(_ blocking: BlockingController) -> String? {
        let ids = lists.map(\.id), current = ids.compactMap(blocking.list)
        guard current.count == ids.count, current.count > 1, let first = current.first,
              current.allSatisfy({ BlocageThings.Target($0) == BlocageThings.Target(first) }) else { return "Ces listes ont changé. Réessaie." }
        return blocking.saveAll(BlocageLimits.joined(current))
    }
}
#endif
