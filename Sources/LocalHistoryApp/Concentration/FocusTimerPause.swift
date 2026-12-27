#if os(macOS)
import Foundation

/// T-portage E1: one pause that stops the timer of a focus session (« Pendant une pause, le minuteur : S’arrête »).
/// The end of the session and of its block moves back by the whole pause when it is taken; « Continuer » gives the rest
/// back. Kept twice: in `BlockingDocument.timerPauses` (trusted frame), written with the longer block, and in
/// `FocusSession.timerPauses` (wall frame), which the timer reads. Both are optional: an older build ignores them.
struct FocusTimerPause: Codable, Hashable, Identifiable {
    var id = UUID()
    var sessionID: UUID
    /// The session's block moved with this pause. Nil: a session without an end (its block renews itself).
    var blockID: UUID?
    /// `PausePolicy.id` of the pause.
    var poolID: UUID
    var listID: UUID
    /// The work phase that waits (always 1 outside a Pomodoro).
    var cycle: Int
    var start: Date
    /// The whole pause while it runs; the time really taken once it is ended early.
    var seconds: Double

    static let maximum = 512
    var end: Date { start.addingTimeInterval(seconds) }
    var valid: Bool { cycle >= 1 && seconds.isFinite && (0...172_800).contains(seconds) }

    /// The pauses as separate intervals: two pauses at the same time stop the timer once.
    static func merged(_ pauses: [FocusTimerPause]) -> [DateInterval] {
        var result: [DateInterval] = []
        for pause in pauses.sorted(by: { $0.start < $1.start }) where pause.seconds > 0 {
            if let last = result.last, pause.start <= last.end {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, pause.end))
            } else { result.append(DateInterval(start: pause.start, duration: pause.seconds)) }
        }
        return result
    }
    static func total(_ pauses: [FocusTimerPause]) -> Double { merged(pauses).reduce(0) { $0 + $1.duration } }

    /// `interval` without the pauses.
    static func cut(_ interval: DateInterval, by pauses: [DateInterval]) -> [DateInterval] {
        var cursor = interval.start, result: [DateInterval] = []
        for pause in pauses where pause.end > cursor && pause.start < interval.end {
            if pause.start > cursor { result.append(DateInterval(start: cursor, end: pause.start)) }
            cursor = pause.end
        }
        if cursor < interval.end { result.append(DateInterval(start: cursor, end: interval.end)) }
        return result
    }

    /// What a session holds once it has read the journal of Blocking: new pauses, and those that were given time back.
    /// Nil when nothing changes. A pause gone from the journal stays: the session never ends earlier for it.
    static func adopted(_ own: [FocusTimerPause]?, journal: [FocusTimerPause], date: (Date) -> Date) -> [FocusTimerPause]? {
        var next = own ?? [], changed = false
        for pause in journal where pause.valid {
            if let index = next.firstIndex(where: { $0.id == pause.id }) {
                guard next[index].seconds != pause.seconds else { continue }
                next[index].seconds = pause.seconds; changed = true
            } else if next.count < maximum {
                var copy = pause; copy.start = date(pause.start)
                next.append(copy); changed = true
            }
        }
        return changed ? next : nil
    }
}

/// The work phase that runs now, as Blocking needs it to stop its timer.
struct FocusWork: Equatable {
    var sessionID: UUID
    var blockID: UUID?
    var cycle: Int
    var hasEnd: Bool
    var listIDs: Set<UUID>
}

extension BlockingDocument {
    /// The pause just granted stops the timer: the session's block gets the whole pause at once, so nothing opens even if
    /// Goalong closes now. Returns whether something changed.
    mutating func startTimerPause(_ work: FocusWork, poolID: UUID, listID: UUID, from start: Date, to end: Date) -> Bool {
        let seconds = end.timeIntervalSince(start)
        // Another session's pauses are over with it.
        let mine = (timerPauses ?? []).filter { $0.sessionID == work.sessionID }
        guard seconds > 0, mine.count < FocusTimerPause.maximum else { return false }
        let pause = FocusTimerPause(sessionID: work.sessionID, blockID: work.hasEnd ? work.blockID : nil, poolID: poolID, listID: listID,
                                    cycle: work.cycle, start: start, seconds: seconds)
        moveTimerBlock(pause, from: mine, to: mine + [pause])
        timerPauses = mine + [pause]
        return true
    }

    /// « Continuer » before the end: the time not taken is given back, to the session and to its block. Never more: the
    /// block keeps its first end and the time really taken.
    mutating func endTimerPauses(pools: Set<UUID>, at now: Date) -> Bool {
        var changed = false
        for index in (timerPauses ?? []).indices {
            guard let all = timerPauses, all[index].end > now, pools.contains(all[index].poolID) || pools.contains(all[index].listID) else { continue }
            var next = all
            next[index].seconds = min(all[index].seconds, max(0, now.timeIntervalSince(all[index].start)))
            moveTimerBlock(all[index], from: all, to: next)
            timerPauses = next; changed = true
        }
        return changed
    }

    private mutating func moveTimerBlock(_ pause: FocusTimerPause, from old: [FocusTimerPause], to new: [FocusTimerPause]) {
        guard let id = pause.blockID, let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        func total(_ all: [FocusTimerPause]) -> Double { FocusTimerPause.total(all.filter { $0.sessionID == pause.sessionID && $0.cycle == pause.cycle }) }
        sessions[index].end = sessions[index].end.addingTimeInterval(total(new) - total(old))
    }
}

extension FocusSession {
    /// Seconds the pauses add to the work phase of `cycle` (nil: to the whole session).
    func pausedSeconds(cycle: Int? = nil) -> Double {
        guard let timerPauses, !timerPauses.isEmpty else { return 0 }
        return FocusTimerPause.total(cycle.map { cycle in timerPauses.filter { $0.cycle == cycle } } ?? timerPauses)
    }

    /// Seconds stopped so far.
    func pausedSeconds(until now: Date) -> Double {
        guard let timerPauses, !timerPauses.isEmpty else { return 0 }
        return FocusTimerPause.merged(timerPauses).reduce(0) { $0 + max(0, min(now, $1.end).timeIntervalSince($1.start)) }
    }

    /// Until when the timer of `phase` waits. Nil: it runs.
    func frozenUntil(_ phase: FocusPhase, at now: Date) -> Date? {
        guard phase.isWork, let timerPauses, !timerPauses.isEmpty else { return nil }
        // The two clocks are read one after the other: a pause may start or end a hair after `now`.
        return FocusTimerPause.merged(timerPauses.filter { $0.cycle == phase.cycle })
            .first { $0.start.timeIntervalSince(now) < 1 && $0.end.timeIntervalSince(now) > 0.01 }?.end
    }

    /// Time left in the phase: it does not move while the timer waits.
    func remaining(_ phase: FocusPhase, at now: Date) -> TimeInterval? {
        phase.endsAt.map { max(0, $0.timeIntervalSince(frozenUntil(phase, at: now) ?? now)) }
    }

    /// Time done in the phase, its pauses left out.
    func elapsed(_ phase: FocusPhase, at now: Date) -> TimeInterval {
        let past = max(0, now.timeIntervalSince(phase.startedAt))
        guard phase.isWork, let timerPauses, !timerPauses.isEmpty else { return past }
        let whole = DateInterval(start: phase.startedAt, duration: past)
        return FocusTimerPause.cut(whole, by: FocusTimerPause.merged(timerPauses.filter { $0.cycle == phase.cycle })).reduce(0) { $0 + $1.duration }
    }

    /// The parts of the session that count, from its start to `end`.
    func countedParts(until end: Date) -> [DateInterval] {
        guard end > startedAt else { return [] }
        return FocusTimerPause.cut(DateInterval(start: startedAt, end: end), by: FocusTimerPause.merged(timerPauses ?? []))
    }
}

/// The words of a stopped timer.
enum FocusPauseText {
    static let paused = "En pause"
    /// « La séance finira à 11:05 ». Nil: the session has no end.
    static func end(_ date: Date?) -> String? { date.map { "La séance finira à \(GoalongUIFormat.time($0))" } }
    /// What the timer does during the pause, for the button's help.
    static func effect(stopsTimer: Bool, hasEnd: Bool) -> String {
        guard stopsTimer else { return "La séance continue." }
        return hasEnd ? "La fin recule d’autant." : "Le minuteur s’arrête."
    }
}
#endif
