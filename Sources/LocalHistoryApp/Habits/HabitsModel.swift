#if os(macOS)
import Foundation
import LocalHistoryCore

/// One civil day, the same whatever the time zone or a change of hour: a number of days since 1 January 1970.
struct HabitDay: Hashable, Comparable {
    let number: Int

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    init(number: Int) { self.number = number }
    init(_ date: Date, calendar: Calendar = .current) {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let parts = local.dateComponents([.year, .month, .day], from: date)
        number = Self.number(parts) ?? 0
    }
    init?(key: String) {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard key.count == 10, parts.count == 3,
              let number = Self.number(DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        self.number = number
        guard self.key == key else { return nil }
    }
    private static func number(_ parts: DateComponents) -> Int? {
        utc.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day))
            .map { Int(($0.timeIntervalSince1970 / 86_400).rounded(.down)) }
    }

    static var today: Self { Self(GoalongToday.now) }
    private var instant: Date { Date(timeIntervalSince1970: Double(number) * 86_400) }
    var key: String {
        let parts = Self.utc.dateComponents([.year, .month, .day], from: instant)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    /// Monday 1 … Sunday 7.
    var weekday: Int { ((number + 3) % 7 + 7) % 7 + 1 }
    var monday: Self { self - (weekday - 1) }
    /// Monday to Sunday.
    var week: [Self] { (0..<7).map { monday + $0 } }
    /// Midnight of this day here.
    func start(calendar: Calendar = .current) -> Date {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let parts = Self.utc.dateComponents([.year, .month, .day], from: instant)
        return local.startOfDay(for: local.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12)) ?? instant)
    }
    func text(_ format: String) -> String { HomeDate.text(instant, format, Self.utc) }

    static func < (a: Self, b: Self) -> Bool { a.number < b.number }
    static func + (a: Self, days: Int) -> Self { Self(number: a.number + days) }
    static func - (a: Self, days: Int) -> Self { Self(number: a.number - days) }
    static func - (a: Self, b: Self) -> Int { a.number - b.number }

    static let letters = ["L", "M", "M", "J", "V", "S", "D"]
    static let short = ["lun.", "mar.", "mer.", "jeu.", "ven.", "sam.", "dim."]
}

extension HabitDay: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer(), key = try container.decode(String.self)
        guard let day = Self(key: key) else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "day") }
        self = day
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(key)
    }
}

/// A habit: ticked by hand (`plan` has a session per day of the week), or measured by Goalong (time at work, sessions of Concentration).
struct Habit: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case simple, time, count, plan
        /// Done by a click; the others are measured.
        var isTicked: Bool { self == .simple || self == .plan }
    }
    enum Period: String, Codable { case day, week }
    /// Who counts a time or a number. Nil in a target: Goalong measures it, as in the files written before this choice.
    enum Counter: String, Codable { case person }

    /// What is asked from a day on. A new target adds one: the days before keep theirs.
    struct Target: Codable, Equatable {
        var from: HabitDay
        /// Monday 1 … Sunday 7. Not read for a count.
        var weekdays: [Int]
        var minutes: Int?
        var times: Int?
        var per: Period?
        /// The sessions of a programme, Monday first; empty on a day off.
        var texts: [String]?
        var by: Counter?

        func sameAim(as other: Self) -> Bool {
            weekdays == other.weekdays && minutes == other.minutes && times == other.times && per == other.per && texts == other.texts && by == other.by
        }
    }

    var id = UUID()
    var name: String
    var kind: Kind
    var created: HabitDay
    /// « Après le café ».
    var anchor = ""
    /// « Si je ne peux pas, je fais » : « 2 min ».
    var mini = ""
    /// In the order of their first day; never empty.
    var targets: [Target]
    /// The goals it serves.
    var goalIDs: [UUID] = []
    /// The sessions of a programme done another day.
    var moves: [HabitMove]?
    /// « Arrêter »: the habit asks nothing any more, and keeps its ticks. Nil in the files written before it; an older Goalong shows the habit again.
    var stops: [Stop]?

    /// From this day, until the day it was taken up again.
    struct Stop: Codable, Equatable {
        var from: HabitDay
        var to: HabitDay?
    }
    /// The day it was stopped; nil: it is running.
    var stopped: HabitDay? { stops?.last.flatMap { $0.to == nil ? $0.from : nil } }
    func isStopped(on day: HabitDay) -> Bool { stops?.contains { $0.from <= day && ($0.to.map { day < $0 } ?? true) } ?? false }
    mutating func stop(from day: HabitDay) {
        guard stopped == nil else { return }
        stops = (stops ?? []) + [Stop(from: day)]
    }
    /// The days between are neither asked nor missed.
    mutating func resume(from day: HabitDay) {
        guard let last = stops?.last, last.to == nil else { return }
        stops?.removeLast()
        if last.from < day { stops?.append(Stop(from: last.from, to: day)) }
        if stops?.isEmpty == true { stops = nil }
    }

    static let everyDay = [1, 2, 3, 4, 5, 6, 7], workDays = [1, 2, 3, 4, 5], threeDays = [1, 3, 5]
    static let nameLimit = 54

    func target(on day: HabitDay) -> Target { targets.last { $0.from <= day } ?? targets[0] }
    var target: Target { targets[targets.count - 1] }
    /// A time or a number the person adds to, day after day.
    var isByPerson: Bool { !kind.isTicked && target.by == .person }
    /// Goalong counts it now.
    var isMeasured: Bool { !kind.isTicked && target.by != .person }
    /// Goalong counts it, or counted some of its days.
    var readsMeasures: Bool { !kind.isTicked && targets.contains { $0.by != .person } }
    /// A click on its circle does something.
    var isByHand: Bool { kind.isTicked || isByPerson }

    /// The new aim holds from this day; the same aim adds nothing.
    mutating func aim(_ next: Target) {
        guard !target.sameAim(as: next) else { return }
        targets.removeAll { $0.from >= next.from }
        targets.append(next)
    }

    var isValid: Bool {
        !name.isEmpty && name.count <= 200 && !targets.isEmpty && targets == targets.sorted { $0.from < $1.from } && targets.allSatisfy { target in
            guard target.weekdays.allSatisfy({ (1...7).contains($0) }) else { return false }
            switch kind {
            case .simple: return !target.weekdays.isEmpty
            case .time: return !target.weekdays.isEmpty && (1...1_440).contains(target.minutes ?? 0)
            case .count: return (1...999).contains(target.times ?? 0) && target.per != nil
            case .plan: return target.texts?.count == 7 && !target.weekdays.isEmpty && target.weekdays == HabitProgram.days(target.texts ?? [])
            }
        }
    }

    static func simple(_ name: String, anchor: String = "", days: [Int] = everyDay, from day: HabitDay) -> Self {
        Self(name: name, kind: .simple, created: day, anchor: anchor, targets: [Target(from: day, weekdays: days)])
    }
    static func time(_ name: String, minutes: Int, days: [Int], by: Counter? = nil, from day: HabitDay) -> Self {
        Self(name: name, kind: .time, created: day, targets: [Target(from: day, weekdays: days, minutes: minutes, by: by)])
    }
    static func count(_ name: String, times: Int, per: Period, by: Counter? = nil, from day: HabitDay) -> Self {
        Self(name: name, kind: .count, created: day, targets: [Target(from: day, weekdays: everyDay, times: times, per: per, by: by)])
    }
}

/// Everything the page writes: `Habits/habits.json`, and `ProgramBook` for the programmes.
struct HabitBook: Codable, Equatable, PageBook {
    static let current = 1
    var version = Self.current
    /// In the order they were written.
    var habits: [Habit] = []
    /// The ticked days of each habit done by hand.
    var checks: [String: [HabitDay]] = [:]
    /// Advice refused, by habit, on this day.
    var refused: [String: HabitDay] = [:]
    /// Among `checks`: the days said by « C’est fait » on the screen of a blocked app.
    var declared: [String: [HabitDay]]?
    /// Of the habits counted by the person: minutes or times, by habit, then by day (« 2027-01-02 »). Nil until the first.
    var amounts: [String: [String: Int]]?

    func amount(_ id: UUID, on day: HabitDay) -> Int { max(0, amounts?[id.uuidString]?[day.key] ?? 0) }
    mutating func setAmount(_ id: UUID, on day: HabitDay, _ value: Int) {
        var all = amounts ?? [:], days = all[id.uuidString] ?? [:]
        days[day.key] = value > 0 ? min(value, 1_440) : nil
        all[id.uuidString] = days.isEmpty ? nil : days
        amounts = all.isEmpty ? nil : all
    }

    func ticks(_ id: UUID) -> Set<HabitDay> { Set(checks[id.uuidString] ?? []) }
    /// Of the file: a programme has its own.
    var isValid: Bool { Set(habits.map(\.id)).count == habits.count && habits.allSatisfy { $0.kind != .plan && $0.isValid } }

    mutating func set(_ id: UUID, on day: HabitDay, done: Bool) {
        var days = ticks(id)
        if done { days.insert(day) } else { days.remove(day) }
        checks[id.uuidString] = days.sorted()
        guard !done, let said = declared?[id.uuidString] else { return }
        let rest = said.filter { $0 != day }
        declared?[id.uuidString] = rest.isEmpty ? nil : rest
        if declared?.isEmpty == true { declared = nil }
    }
    /// « C’est fait »: the tick, and the note that the person said it. A day already ticked stays as it is.
    mutating func declare(_ id: UUID, on day: HabitDay) {
        guard !ticks(id).contains(day) else { return }
        set(id, on: day, done: true)
        var all = declared ?? [:]
        all[id.uuidString] = ((all[id.uuidString] ?? []) + [day]).sorted()
        declared = all
    }
}

/// What Goalong measured, day by day. A day that is not here was not measured: it is never a miss.
struct HabitMeasures: Equatable {
    struct Amount: Equatable {
        /// Minutes at work, or sessions.
        var value: Double
        /// Minutes of this day Goalong could not see or class. They may have been enough.
        var unseen: Double = 0
    }
    var work: [HabitDay: Amount] = [:]
    var sessions: [HabitDay: Amount] = [:]
    /// The first day read: before it, nothing is known.
    var first: HabitDay?
    /// No definition of work yet: no minute is « travail », and it is not zero.
    var needsDefinition = false
    var isLoaded = false

    func amount(_ kind: Habit.Kind, _ day: HabitDay) -> Amount? {
        switch kind {
        case .simple, .plan: return nil
        case .time: return needsDefinition ? nil : work[day]
        case .count: return sessions[day]
        }
    }
}
#endif
