#if os(macOS)
import Foundation
import LocalHistoryCore

/// « Prévenir avant » (T-portage T1): « Dans 1 h, le Mac se ferme », before the hours of a rule of Blocage. It says it and
/// nothing else: the block starts at its hour, and nothing here can put it off.
enum ClosingNotices {
    static let choices = [15, 30, 60]
    static func title(_ minutes: Int?) -> String { minutes.map(length) ?? "Non" }

    /// One banner for the lists that begin together with the same warning.
    private struct Moment: Hashable { let start: Date; let warn: Int }

    /// The blocks to come within a day. It costs nothing while no rule has a warning.
    static func all(_ lists: [BlockList], at now: Date, calendar: Calendar) -> [MomentNotice] {
        var moments: [Moment: (lists: [BlockList], end: Date)] = [:]
        for list in lists {
            let warned = Dictionary(list.program.ranges.compactMap { range in
                range.warnMinutes.flatMap { choices.contains($0) ? (range.id, $0) : nil }
            }, uniquingKeysWith: { a, _ in a })
            guard !warned.isEmpty else { continue }
            let windows = BlockingSchedule.windows(of: list.program, at: now, calendar: calendar)
            for window in windows where window.start > now && window.start < now.addingTimeInterval(86_400) {
                // Already closed until then: nothing closes at that hour.
                guard let warn = warned[window.rangeID], !windows.contains(where: { $0.start < window.start && $0.end >= window.start }) else { continue }
                let moment = Moment(start: window.start, warn: warn), known = moments[moment]
                moments[moment] = ((known?.lists ?? []) + [list], max(known?.end ?? window.end, window.end))
            }
        }
        return moments.map { moment, value in
            let due = moment.start.addingTimeInterval(TimeInterval(-moment.warn * 60)), parts = calendar.dateComponents([.hour, .minute], from: moment.start)
            let left = max(1, Int((moment.start.timeIntervalSince(now) / 60).rounded(.up)))
            return MomentNotice(what: .closing(minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), warn: moment.warn),
                                day: HabitDay(due, calendar: calendar), due: due, title: "Dans \(length(min(left, moment.warn))), \(what(value.lists))",
                                detail: "De \(GoalongUIFormat.time(moment.start)) à \(GoalongUIFormat.time(value.end))", until: moment.start)
        }
    }

    /// « le Mac se ferme », « « Réseaux » se ferme », « 3 listes se ferment ».
    private static func what(_ lists: [BlockList]) -> String {
        if lists.contains(where: { $0.mode == .allowOnly && $0.quotaMinutesPerDay == nil }) { return "le Mac se ferme" }
        let closes = lists.allSatisfy { $0.effectiveAction != .slowDown && $0.quotaMinutesPerDay == nil }
        guard lists.count > 1 else { return "« \(lists.first?.name ?? "") » \(closes ? "se ferme" : "commence")" }
        return "\(FrenchCount.count(lists.count, "liste", "listes")) \(closes ? "se ferment" : "commencent")"
    }
    private static func length(_ minutes: Int) -> String { minutes == 60 ? "1 h" : "\(minutes) min" }
}
#endif
