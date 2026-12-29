#if os(macOS)
import Foundation
import LocalHistoryCore

// What the Mac measures for « tant que je n’ai pas fait… » (T-deblocage D2): time at work, focus sessions, guided workouts.
// Everything here is a function of its input. The figures come from `UntilMeasures`, the hooks are in `BlockingUntilEngine`.

extension BlockUntilThing.Kind {
    /// Goalong sees it by itself: no « C’est fait » while it can be verified.
    var isMeasured: Bool { switch self { case .work, .focus, .training: return true; case .habit, .routine, .other: return false } }
}

extension BlockUntilThing {
    /// The ids of a measured thing. Another one was written by a newer build: it cannot be found.
    static let workID = "minutes", focusSessions = "sessions", focusMinutes = "minutes", trainingID = "runs"

    static func work(_ minutes: Int, per: Per = .day) -> Self { .init(kind: .work, id: workID, amount: minutes, per: per) }
    static func sessions(_ count: Int, per: Per = .day) -> Self { .init(kind: .focus, id: focusSessions, amount: count, per: per) }
    static func focus(_ minutes: Int, per: Per = .day) -> Self { .init(kind: .focus, id: focusMinutes, amount: minutes, per: per) }
    static func training(_ count: Int = 1, per: Per = .day) -> Self { .init(kind: .training, id: trainingID, amount: count, per: per) }

    var isKnownMeasure: Bool {
        switch kind {
        case .work: return id == Self.workID
        case .focus: return id == Self.focusSessions || id == Self.focusMinutes
        case .training: return id == Self.trainingID
        case .habit, .routine, .other: return false
        }
    }
    var countsMinutes: Bool { kind == .work || (kind == .focus && id == Self.focusMinutes) }

    /// What the member may ask of it, in its period.
    var amounts: ClosedRange<Int> {
        if countsMinutes { return 5...(per == .day ? 960 : 4_800) }
        switch kind {
        case .focus: return 1...(per == .day ? 12 : 40)
        case .training: return per == .day ? 1...1 : 1...14
        case .work, .habit, .routine, .other: return per == .day ? 1...1 : 1...7
        }
    }

    /// « 1 h de travail », « 2 séances de concentration », « 1 entraînement ». Nil: not a measure.
    var measuredTitle: String? {
        switch kind {
        case .work: return "\(Self.length(amount)) de travail"
        case .focus: return countsMinutes ? "\(Self.length(amount)) de concentration" : FrenchCount.count(amount, "séance de concentration", "séances de concentration")
        case .training: return FrenchCount.count(amount, "entraînement", "entraînements")
        case .habit, .routine, .other: return nil
        }
    }
    /// « 45 min », « 1 h », « 1 h 05 ».
    static func length(_ minutes: Int) -> String {
        let whole = max(0, minutes), left = whole % 60
        if whole < 60 { return "\(whole) min" }
        return left == 0 ? "\(whole / 60) h" : "\(whole / 60) h \(left < 10 ? "0" : "")\(left)"
    }

    /// What was measured in the period of `civil`, up to that day.
    func measured(_ progress: BlockUntilProgress, on civil: Date, calendar: Calendar) -> BlockUntilAmount {
        let first = BlockUntilDay.key(BlockUntilDay.span(per, of: civil, calendar: calendar).first, calendar: calendar)
        let last = BlockUntilDay.key(civil, calendar: calendar)
        return progress.measures.filter { $0.key >= first && $0.key <= last }.values.reduce(into: BlockUntilAmount()) { sum, day in
            sum.value += day.value; sum.unseen += day.unseen
        }
    }

    /// Where the thing stands on a day. `mark`: it was reached, or declared, in this period already.
    func state(_ fact: BlockUntilFact, on civil: Date, calendar: Calendar, mark: BlockUntilMark? = nil) -> BlockUntilState {
        switch fact {
        case .off: return .off
        case .missing: return .missing
        case .unreadable: return .unreadable
        case .pending: return mark.map { .done(declared: $0.declared, at: $0.at) } ?? .pending
        case .known(let progress):
            guard kind.isMeasured else {
                if per == .day, !progress.weekdays.contains(BlockingSchedule.isoWeekday(civil, calendar: calendar)) { return .notPlanned }
                return done(progress, on: civil, calendar: calendar) >= amount ? .done(declared: progress.source == .declared, at: nil) : .notYet
            }
            if let mark { return .done(declared: mark.declared, at: mark.at) }
            let sum = measured(progress, on: civil, calendar: calendar), goal = Double(amount)
            if sum.value >= goal { return .done(declared: false, at: nil) }
            if let blind = progress.blind { return .blind(blind) }
            return sum.value + sum.unseen >= goal ? .blind(.unseen) : .notYet
        }
    }
}

/// Minutes, or a count, of one day (4 h to 4 h).
struct BlockUntilAmount: Hashable, Sendable {
    var value = 0.0
    /// Minutes Goalong could not see or class: they may have been enough.
    var unseen = 0.0
}

/// Why a measure cannot be verified now: « C’est fait » is then offered, for this thing alone.
enum BlockUntilBlind: Hashable, Sendable {
    case paused, recordingOff, undefined, unreadable, late, unseen

    var text: String {
        switch self {
        case .paused: return "L’enregistrement est en pause."
        case .recordingOff: return "L’enregistrement est éteint."
        case .undefined: return "Ton travail n’est pas encore défini."
        case .unreadable: return "Goalong n’arrive pas à lire cette mesure."
        case .late: return "Goalong n’a pas encore lu cette mesure."
        case .unseen: return "Goalong n’a pas tout vu ou pas tout classé."
        }
    }
}

enum BlockUntilState: Equatable {
    /// Not read yet, a few seconds after launch.
    case pending
    case missing, unreadable, off
    /// The habit is not planned that day.
    case notPlanned
    case notYet
    /// Not done as far as Goalong knows, and it cannot know.
    case blind(BlockUntilBlind)
    /// `at`: when a measure reached its goal (trusted frame).
    case done(declared: Bool, at: Date?)

    var isDone: Bool { if case .done = self { return true }; return false }
    /// It counts in the rule: the others are passed over.
    var counts: Bool { switch self { case .notYet, .blind, .done: return true; case .pending, .missing, .unreadable, .off, .notPlanned: return false } }
}

/// A measured thing that was reached, or declared while it could not be verified: it stays done until its period ends, even
/// when the measure goes down afterwards. In `BlockingDocument.untilMarks`; a build before D2 keeps the key.
struct BlockUntilMark: Codable, Hashable {
    var rule: UUID
    var kind: String
    var thing: String
    /// What was asked then: a higher goal is not reached by it.
    var amount: Int
    var per: BlockUntilThing.Per
    /// The first day of the period, `yyyy-MM-dd`.
    var from: String
    /// The end of the period: the mark is dropped then.
    var until: Date
    var at: Date
    var declared: Bool

    init(_ thing: BlockUntilThing, rule: UUID, on civil: Date, at: Date, declared: Bool, calendar: Calendar) {
        let span = BlockUntilDay.span(thing.per, of: civil, calendar: calendar)
        self.rule = rule; kind = thing.kind.raw; self.thing = thing.id; amount = thing.amount; per = thing.per
        from = BlockUntilDay.key(span.first, calendar: calendar); until = BlockUntilDay.end(of: span.last, calendar: calendar)
        self.at = at; self.declared = declared
    }

    static func find(_ marks: [Self]?, _ thing: BlockUntilThing, rule: UUID, on civil: Date, calendar: Calendar) -> Self? {
        guard thing.kind.isMeasured, let marks, !marks.isEmpty else { return nil }
        let from = BlockUntilDay.key(BlockUntilDay.span(thing.per, of: civil, calendar: calendar).first, calendar: calendar)
        return marks.first {
            $0.rule == rule && $0.kind == thing.kind.raw && $0.thing == thing.id && $0.per == thing.per && $0.from == from && $0.amount >= thing.amount
        }
    }
}
#endif
