#if os(macOS)
import Foundation
import LocalHistoryCore

/// Something with an hour of its own: a routine, or questions. Goalong says it once, in a small banner.
struct MomentNotice: Equatable {
    /// `closing`: the hours of a rule of Blocage begin at `minute` of the day, said `warn` minutes before.
    /// `less`: a maximum of Objectifs is over.
    enum What: Equatable { case routine(UUID), questions(CheckinKind), set(UUID), closing(minute: Int, warn: Int), less(UUID) }
    let what: What
    /// The day it is for: with its name, one moment, whatever the clock does.
    let day: HabitDay
    let due: Date
    let title: String
    let detail: String
    /// « Après chaque séance »: the one that just ended. Each has its own banner.
    var session: UUID?
    /// Before a block: until it begins. Nil: one hour.
    var until: Date?

    static func id(_ what: What) -> String {
        switch what {
        case .routine(let id): return id.uuidString
        case .questions(let kind): return kind.rawValue
        case .set(let id): return id.uuidString
        case .closing(let minute, let warn): return "closing-\(minute)-\(warn)"
        case .less(let id): return "less-\(id.uuidString)"
        }
    }
    static func key(_ id: String, _ day: HabitDay, session: UUID? = nil) -> String { "\(id)\(session.map { "#\($0.uuidString)" } ?? "")|\(day.key)" }
    var id: String { Self.id(what) }
    var key: String { Self.key(id, day, session: session) }
    var isRoutine: Bool { if case .routine = what { return true }; return false }
    /// Only « OK », said first, never in place of another one: before a block, or a maximum that is over.
    var isClosing: Bool { switch what { case .closing, .less: return true; case .routine, .questions, .set: return false } }
    /// Never later than one hour after its moment.
    var end: Date { until ?? due.addingTimeInterval(MomentNoticeRules.life) }
}

/// Everything the banners write: `Habits/notices.json`. A file of its own: an older Goalong keeps it as it is.
struct MomentNoticeBook: Codable, Equatable, PageBook {
    struct Shown: Codable, Equatable {
        var times = 0
        /// « Plus tard »: once more, from then.
        var again: Date?
        /// Started, or dropped: nothing more for this moment.
        var closed: Bool?
    }
    /// The first time the Mac was opened that day; without an hour, Goalong did not see it.
    struct Opening: Codable, Equatable { var at: Date? }

    static let current = 1, kept = 400
    var version = Self.current
    /// « Me prévenir à l’heure », off. Absent: on.
    var silent: [String] = []
    /// By name and day.
    var shown: [String: Shown] = [:]
    /// By day.
    var opened: [String: Opening] = [:]

    var isValid: Bool { shown.values.allSatisfy { (0...2).contains($0.times) } && Set(silent).count == silent.count }

    mutating func prune() {
        if shown.count > Self.kept {
            let last = shown.keys.sorted { $0.suffix(10) > $1.suffix(10) }.prefix(Self.kept / 2)
            shown = shown.filter { last.contains($0.key) }
        }
        if opened.count > 30 { let last = opened.keys.sorted(by: >).prefix(15); opened = opened.filter { last.contains($0.key) } }
    }
}

enum MomentNoticeRules {
    /// One hour to be said, fifteen minutes for « Plus tard », the day from 5 h.
    static let life: TimeInterval = 3_600, later: TimeInterval = 900, dawn = 5 * 60

    static func date(_ day: HabitDay, _ minute: Int, _ calendar: Calendar) -> Date {
        let start = day.start(calendar: calendar)
        // An hour the clock jumps over is the first one after it; an hour that comes twice is the first.
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: start) ?? start.addingTimeInterval(TimeInterval(minute * 60))
    }

    /// Every moment of today and of the evening before that is still to do. `lastSlot`: the end of the plan of a day.
    static func all(at now: Date, calendar: Calendar, routines: RoutineRules, checkin: CheckinBook?, opened: [String: MomentNoticeBook.Opening],
                    sets: QuestionSetBook? = nil, session: EndedSession? = nil, lastSlot: (HabitDay) -> Int?) -> [MomentNotice] {
        let today = HabitDay(now, calendar: calendar)
        return [today - 1, today].flatMap { day in
            routines.ordered.compactMap { notice($0, day, routines, opened, calendar) }
                + (checkin.map { book in CheckinKind.allCases.compactMap { notice($0, day, book, routines, lastSlot(day), calendar) } } ?? [])
                + (sets.map { book in book.sets.compactMap { notice($0, day, book, session, lastSlot(day), calendar) } } ?? [])
        }
    }

    private static func notice(_ routine: Routine, _ day: HabitDay, _ rules: RoutineRules, _ opened: [String: MomentNoticeBook.Opening], _ calendar: Calendar) -> MomentNotice? {
        guard !routine.steps.isEmpty, rules.isAsked(routine, day), rules.book.run(routine.id, day) == nil, routine.block?.over != day,
              rules.book.place.map({ $0.routineID == routine.id && $0.day == day }) != true else { return nil }
        let due: Date
        if routine.start == .time { due = date(day, routine.minute, calendar) } else {
            // The first time the Mac is opened; past its own part of the day, the routine is over (as in Accueil).
            guard let at = opened[day.key]?.at, HabitDay(at, calendar: calendar) == day else { return nil }
            let parts = calendar.dateComponents([.hour, .minute], from: at)
            guard (parts.hour ?? 0) * 60 + (parts.minute ?? 0) < routine.order + 420 else { return nil }
            due = at
        }
        return MomentNotice(what: .routine(routine.id), day: day, due: due, title: RoutineText.title(routine), detail: RoutineText.size(routine))
    }

    private static func notice(_ kind: CheckinKind, _ day: HabitDay, _ book: CheckinBook, _ rules: RoutineRules, _ lastSlot: Int?, _ calendar: Calendar) -> MomentNotice? {
        guard !book.paused.contains(kind), book.record(kind, day) == nil,
              // The routine of that day asks them.
              !rules.book.routines.contains(where: { $0.asks(kind) && rules.isAsked($0, day) }) else { return nil }
        let minute = kind == .morning ? CheckinRules.morning.lowerBound : evening(lastSlot)
        return MomentNotice(what: .questions(kind), day: day, due: date(day, minute, calendar), title: kind.title,
                            detail: FrenchCount.count(book.questions(kind).count, "question", "questions"))
    }

    /// The end of the plan, never before 14:00 nor after 18:30.
    private static func evening(_ lastSlot: Int?) -> Int { min(CheckinRules.evening, max(CheckinRules.morning.upperBound, lastSlot ?? CheckinRules.evening)) }

    private static func notice(_ set: QuestionSet, _ day: HabitDay, _ book: QuestionSetBook, _ session: EndedSession?, _ lastSlot: Int?, _ calendar: Calendar) -> MomentNotice? {
        guard !set.paused else { return nil }
        var due: Date, about: UUID?
        switch set.when {
        case .daily, .weekdays:
            guard set.when == .daily || day.weekday <= 5 else { return nil }
            due = date(day, set.minute, calendar)
        case .last: due = date(day, evening(lastSlot), calendar)
        case .focus:
            guard let session, HabitDay(session.end, calendar: calendar) == day, set.since.map({ session.end >= $0 }) != false else { return nil }
            due = session.end; about = session.id
        }
        guard !book.isAnswered(set.id, day, session: about) else { return nil }
        return MomentNotice(what: .set(set.id), day: day, due: due, title: set.name, detail: set.size, session: about)
    }

    /// The one to show now, and those it stands for: at the same minute, one banner, the routine first.
    static func next(_ ready: [MomentNotice], _ book: MomentNoticeBook, now: Date) -> (notice: MomentNotice, dropped: [MomentNotice])? {
        let values = ready.filter { value in
            guard now >= value.due, now < value.end else { return false }
            guard let shown = book.shown[value.key] else { return true }
            return shown.closed != true && shown.times < 2 && shown.again.map { now >= $0 } == true
        }
        .sorted { a, b in
            // Before a block, the time left counts: it goes first, and never stands for another one.
            if a.isClosing != b.isClosing { return a.isClosing }
            let one = minute(a.due), two = minute(b.due)
            return one != two ? one < two : a.isRoutine != b.isRoutine ? a.isRoutine : (a.due, a.title, a.key) < (b.due, b.title, b.key)
        }
        guard let first = values.first else { return nil }
        return (first, first.isClosing ? [] : values.dropFirst().filter { minute($0.due) == minute(first.due) })
    }
    private static func minute(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / 60).rounded(.down)) }

    /// « Plus tard » is offered while its hour is not over fifteen minutes from now, and only the first time.
    static func canWait(_ notice: MomentNotice, _ book: MomentNoticeBook, now: Date) -> Bool {
        !notice.isClosing && (book.shown[notice.key]?.times ?? 0) == 0 && now.addingTimeInterval(later + 120) < notice.end
    }
}
#endif
