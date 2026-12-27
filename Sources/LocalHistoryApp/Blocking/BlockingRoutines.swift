#if os(macOS)
import Foundation
import LocalHistoryCore

/// A routine that blocks lists until it is done, or until its limit, as the engine reads it (T-portage E2). The engine
/// knows no routine: a closure gives these values at each reading (`BlockingController.routineRules`). Nothing here is
/// written in `blocking.json`, except the stop of the day (`programSkips`, by the routine's id). Always « Libre ».
struct BlockRoutineRule: Equatable, Identifiable {
    /// What was in force in the window during which the routine was changed: that window keeps this much, never more.
    struct Kept: Equatable { var listIDs: [UUID]; var end: Date }
    /// Where the person is in the routine, on a day.
    struct Place: Equatable { var day: String; var step: Int }

    var id: UUID
    /// « Routine du matin ».
    var title: String
    var listIDs: [UUID]
    /// Monday 1 … Sunday 7.
    var weekdays: Set<Int>
    var startMinute: Int
    /// From the hour of the routine to the limit.
    var minutes: Int
    /// The last change of the setting (wall time): a window that had begun does not get stricter.
    var since: Date?
    var kept: Kept?
    /// The days gone to the end, `yyyy-MM-dd`.
    var doneDays: Set<String> = []
    var steps = 0
    var place: Place?

    struct Window: Equatable { var start: Date; var end: Date; var listIDs: [UUID] }

    /// Same hours, days, lists and length: nothing to announce, nothing to hold back.
    func sameSetting(as other: Self) -> Bool {
        Set(listIDs) == Set(other.listIDs) && weekdays == other.weekdays && startMinute == other.startMinute && minutes == other.minutes
    }

    var program: BlockProgram {
        let end = startMinute + minutes
        return BlockProgram(ranges: [BlockProgramRange(id: id, weekdays: weekdays, startMinute: startMinute, endMinute: end > 1_440 ? end - 1_440 : end)])
    }

    /// The windows around `now`, in its frame. `trusted` moves a wall date into that frame.
    func windows(at now: Date, calendar: Calendar, trusted: (Date) -> Date = { $0 }) -> [Window] {
        guard !listIDs.isEmpty, minutes > 0 else { return [] }
        return BlockingSchedule.windows(of: program, at: now, calendar: calendar).compactMap { window in
            guard !doneDays.contains(BlockingController.dayKey(window.start, calendar: calendar)) else { return nil }
            guard let since, trusted(since) >= window.start else { return Window(start: window.start, end: window.end, listIDs: listIDs) }
            guard let kept else { return nil }
            let lists = listIDs.filter(kept.listIDs.contains), end = min(window.end, trusted(kept.end))
            return lists.isEmpty || end <= window.start ? nil : Window(start: window.start, end: end, listIDs: lists)
        }
    }

    /// « Arrêter » holds for the day of the routine, even when its hour moves afterwards: until 4 h the next morning (the
    /// day of a routine goes on until then), or midnight for one that starts in the night.
    func stopEnd(of start: Date, calendar: Calendar) -> Date? {
        guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) else { return nil }
        return startMinute < 240 ? next : calendar.date(bySettingHour: 4, minute: 0, second: 0, of: next)
    }

    func step(on day: String) -> Int? { place.flatMap { $0.day == day ? $0.step : nil } }
}

/// Presentation only: what the screen of a blocked app or site says of the routine that blocks it.
struct BlockRoutineOffer: Hashable {
    var id: UUID
    var title: String
    /// Nil: not started today.
    var step: Int?
    var steps: Int
    /// The limit, wall time.
    var limit: Date

    /// « Ta routine du matin d’abord · étape 3 sur 7 ».
    var line: String { "\(name) d’abord · \(step.map { "étape \($0) sur \(steps)" } ?? FrenchCount.count(steps, "étape", "étapes"))" }
    var button: String { step == nil ? "Commencer la routine" : "Continuer la routine" }
    func latest(now: Date) -> String { "Au plus tard à \(BlockingFormat.deadline(limit, now: now))".replacingOccurrences(of: "à demain", with: "demain") }

    /// « Ta routine du matin », or « « Après le travail » ».
    private var name: String { title.hasPrefix("Routine ") ? "Ta " + title.prefix(1).lowercased() + title.dropFirst() : "« \(title) »" }
}

extension BlockingController {
    /// Where a routine that blocks stands, for the page « Blocage ». Dates in the wall frame.
    struct RoutineState: Equatable, Identifiable {
        enum Moment: Equatable { case running(end: Date), stopped, next(Date) }
        var id: UUID
        var title: String
        var listIDs: [UUID]
        var moment: Moment
    }

    /// The setting of a routine moved, or it was brought to its end: read again now, not at the next tick.
    func routinesChanged() { cancelSiteActions(); refresh() }

    private func isStopped(_ rule: BlockRoutineRule, at date: Date) -> Bool { snapshot.programSkips?[rule.id].map { $0 > date } == true }
    /// A deleted list blocks nothing.
    private func liveWindows(_ rule: BlockRoutineRule, at now: Date) -> [BlockRoutineRule.Window] {
        rule.windows(at: now, calendar: civilCalendar, trusted: { self.trusted($0) }).compactMap { window in
            var window = window
            window.listIDs = window.listIDs.filter { list($0) != nil }
            return window.listIDs.isEmpty ? nil : window
        }
    }

    /// The routines in force at `now`, computed as the programs are, never written.
    func routineBlocks(at now: Date, usage: BlockDayUsage) -> [BlockingActiveBlock] {
        routineRules().compactMap { rule in
            guard !isStopped(rule, at: now), let window = liveWindows(rule, at: now).first(where: { $0.start <= now && $0.end > now }) else { return nil }
            let origin = BlockSession.Origin.routine(rule.id)
            var block = BlockingActiveBlock(id: rule.id, listIDs: window.listIDs, start: window.start, end: window.end, lock: .free, origin: origin)
            for id in window.listIDs {
                guard let list = list(id) else { continue }
                applyPause(pausePolicy(origin: origin, session: nil, listID: id, lock: .free), to: &block, listID: id, usage: usage, now: now)
                if let quota = BlockingRules.effectiveQuotaSeconds(list, usage: usage) {
                    block.quotaSecondsLeft[id] = max(0, quota - BlockingRules.quotaSecondsUsedTotal(id, usage: usage))
                }
            }
            return block
        }
    }

    /// The next window of each routine, for the exact tick, the reading of the windows a minute before, and the timer.
    func routineStarts(after now: Date) -> [(id: UUID, listIDs: [UUID], date: Date)] {
        routineRules().compactMap { rule in
            liveWindows(rule, at: now).filter { $0.start > now && !isStopped(rule, at: $0.start) }.min { $0.start < $1.start }
                .map { (id: rule.id, listIDs: $0.listIDs, date: $0.start) }
        }
    }

    /// Until when « Arrêter » holds for the routine that blocks as `block`.
    func routineStopEnd(_ block: BlockingActiveBlock) -> Date {
        max(block.end, routineRules().first { $0.id == block.id }?.stopEnd(of: block.start, calendar: civilCalendar) ?? block.end)
    }

    func routineTitle(_ id: UUID) -> String { routineRules().first { $0.id == id }?.title ?? "Routine" }

    /// The routine to finish, when routines alone hold this list: with another rule over it, finishing would open nothing.
    func routineOffer(listID: UUID) -> BlockRoutineOffer? {
        let now = self.now, over = activeBlocks.filter { $0.listIDs.contains(listID) && $0.start <= now && $0.end > now }
        guard freeze == nil, !over.isEmpty, over.allSatisfy({ if case .routine = $0.origin { return true }; return false }),
              let block = over.max(by: { $0.end < $1.end }), let rule = routineRules().first(where: { $0.id == block.id }) else { return nil }
        return BlockRoutineOffer(id: rule.id, title: rule.title, step: rule.step(on: Self.dayKey(block.start, calendar: civilCalendar)),
                                 steps: rule.steps, limit: wallFrame(block.end))
    }

    /// Every routine that blocks something, for the page.
    var routineStates: [RoutineState] {
        let now = self.now
        return routineRules().compactMap { rule in
            let lists = rule.listIDs.filter { list($0) != nil }
            guard !lists.isEmpty else { return nil }
            if let block = activeBlocks.first(where: { $0.origin == .routine(rule.id) && $0.end > now }) {
                return RoutineState(id: rule.id, title: rule.title, listIDs: block.listIDs, moment: .running(end: wallFrame(block.end)))
            }
            if isStopped(rule, at: now) { return RoutineState(id: rule.id, title: rule.title, listIDs: lists, moment: .stopped) }
            guard let start = liveWindows(rule, at: now).map(\.start).filter({ $0 > now }).min() else { return nil }
            return RoutineState(id: rule.id, title: rule.title, listIDs: lists, moment: .next(wallFrame(start)))
        }
    }
}
#endif
