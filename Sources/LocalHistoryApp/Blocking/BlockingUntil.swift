#if os(macOS)
import Foundation
import LocalHistoryCore

// « Bloquer Jeux tant que je n’ai pas couru » (T-deblocage D1b): the model and the pure calculation. Everything here is
// a function of its input: the clock, the calendar and what was done come from the caller. Hooks: `BlockingUntilEngine`.

/// What must be done before the lists open.
struct BlockUntilThing: Hashable {
    /// `other`: written by a newer build. Kept as it is, and read as a thing that cannot be found. A build before D2 reads
    /// `work`, `focus` and `training` that way: its rule closes nothing, and its line says so.
    enum Kind: Hashable {
        case habit, routine, work, focus, training, other(String)
        init(_ raw: String) {
            switch raw {
            case "habit": self = .habit
            case "routine": self = .routine
            case "work": self = .work
            case "focus": self = .focus
            case "training": self = .training
            default: self = .other(raw)
            }
        }
        var raw: String {
            switch self {
            case .habit: return "habit"
            case .routine: return "routine"
            case .work: return "work"
            case .focus: return "focus"
            case .training: return "training"
            case .other(let raw): return raw
            }
        }
    }
    enum Per: String, Codable, CaseIterable { case day, week, month }

    var kind: Kind
    /// The habit's or the routine's id, or what is measured (`BlockUntilThing.workID`…).
    var id: String
    /// Days on which it is done, in the period. A measure: minutes, sessions or workouts.
    var amount = 1
    var per: Per = .day
    var unknown: [String: BlockingJSONValue]?
}

/// « Passages »: how many times a rule may be lifted for the day, chosen beforehand. The ranges of one fixed-hours rule
/// carry the same `id`: one counter. Never needs the password.
struct BlockPasses: Hashable {
    enum Per: Hashable { case week, month, days(Int) }

    var id: UUID
    var count = 1
    var per: Per = .week
    /// The most that can be left: `count` = nothing is carried over.
    var keep = 1
    var unknown: [String: BlockingJSONValue]?
    /// What was read, when it is no setting this build knows: no pass, and written back unchanged.
    var raw: BlockingJSONValue?

    static let countRange = 1...10, dayRange = 2...90
    var isValid: Bool {
        guard raw == nil, Self.countRange.contains(count), (count...10).contains(keep) else { return false }
        if case .days(let n) = per { return Self.dayRange.contains(n) }
        return true
    }
}

/// The counter of one `BlockPasses.id`, in `BlockingDocument.passUses`. As for the pauses, the absolute end of the
/// period is kept: neither another time zone nor another date gives a pass back.
struct BlockPassUse: Codable, Hashable {
    var left: Int
    var period: String
    var periodEnd: Date
}

/// One rule. Kept at the top level of `blocking.json`: an older build ignores it (open) and keeps the key.
struct BlockUntilRule: Hashable, Identifiable {
    enum Need: String, Codable { case all, any }
    /// What was in force in the window during which the setting changed: that window keeps this much, never more.
    struct Kept: Codable, Hashable { var listIDs: [UUID]; var end: Date }

    var id = UUID()
    var listIDs: [UUID]
    var need: Need = .all
    var things: [BlockUntilThing]
    /// Monday 1 … Sunday 7: the days it blocks. A day goes from 4 h to 4 h.
    var weekdays: Set<Int> = Set(1...7)
    var startMinute = BlockUntilDay.turn
    /// Nil: until it is done, or the end of the day (4 h).
    var limitMinute: Int?
    var lock: BlockLock = .free
    var passwordProfileID: UUID?
    var passes: BlockPasses?
    /// The last change of the setting (trusted frame): a window that had begun does not get stricter.
    var since: Date?
    var kept: Kept?
    var unknown: [String: BlockingJSONValue]?

    /// A rule this build can apply. Any other is kept as read, and blocks nothing.
    var isValid: Bool {
        let minutes = 0..<1_440
        guard !listIDs.isEmpty, Set(listIDs).count == listIDs.count, (1...3).contains(things.count), things.allSatisfy({ $0.amount >= 1 }),
              !weekdays.isEmpty, weekdays.isSubset(of: Set(1...7)), minutes.contains(startMinute) else { return false }
        guard let limitMinute else { return lock != .locked }
        return minutes.contains(limitMinute) && BlockUntilDay.offset(limitMinute) > BlockUntilDay.offset(startMinute)
    }
    /// The passes that count: none under « Verrouillé ».
    var livePasses: BlockPasses? { lock == .locked ? nil : passes.flatMap { $0.isValid ? $0 : nil } }

    /// The same setting, whatever its marks.
    func sameSetting(as other: Self) -> Bool {
        var a = self, b = other
        a.since = nil; b.since = nil; a.kept = nil; b.kept = nil
        a.listIDs.sort { $0.uuidString < $1.uuidString }; b.listIDs.sort { $0.uuidString < $1.uuidString }
        return a == b
    }
}

/// One element of `untilRules`: a rule, or something unreadable kept as it is. The other rules stay read.
enum BlockUntilEntry: Codable, Equatable {
    case rule(BlockUntilRule), unreadable(BlockingJSONValue)

    var rule: BlockUntilRule? { if case .rule(let rule) = self { return rule }; return nil }

    init(from decoder: Decoder) throws {
        if let rule = try? BlockUntilRule(from: decoder), rule.isValid { self = .rule(rule) } else { self = .unreadable(try BlockingJSONValue(from: decoder)) }
    }
    func encode(to encoder: Encoder) throws {
        switch self {
        case .rule(let rule): try rule.encode(to: encoder)
        case .unreadable(let raw): try raw.encode(to: encoder)
        }
    }
}

/// A window in progress when the time zone changed: it keeps its day and its end, as the programs do (`heldPrograms`).
struct BlockUntilHold: Codable, Hashable {
    var day: String
    var start: Date
    var end: Date
    var dayEnd: Date
}

// MARK: - Reading and writing, never lossy

extension BlockingJSONValue {
    /// The keys of an object that `known` does not name.
    static func unknown(in decoder: Decoder, known: [String]) throws -> [String: BlockingJSONValue]? {
        let all = try decoder.container(keyedBy: BlockingJSONKey.self)
        var values: [String: BlockingJSONValue] = [:]
        for key in all.allKeys where !known.contains(key.stringValue) { values[key.stringValue] = try all.decode(BlockingJSONValue.self, forKey: key) }
        return values.isEmpty ? nil : values
    }
    static func write(_ unknown: [String: BlockingJSONValue]?, known: [String], to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: BlockingJSONKey.self)
        for (name, value) in unknown ?? [:] where !known.contains(name) { try c.encode(value, forKey: BlockingJSONKey(name)) }
    }
}

extension BlockUntilThing: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable { case kind, id, amount, per }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = Kind(try c.decode(String.self, forKey: .kind))
        id = try c.decode(String.self, forKey: .id)
        amount = try c.decodeIfPresent(Int.self, forKey: .amount) ?? 1
        per = try c.decodeIfPresent(Per.self, forKey: .per) ?? .day
        unknown = try BlockingJSONValue.unknown(in: decoder, known: CodingKeys.allCases.map(\.stringValue))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind.raw, forKey: .kind); try c.encode(id, forKey: .id)
        try c.encode(amount, forKey: .amount); try c.encode(per, forKey: .per)
        try BlockingJSONValue.write(unknown, known: CodingKeys.allCases.map(\.stringValue), to: encoder)
    }
}

extension BlockPasses: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable { case id, count, per, keep }
    private static let none = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// Never throws for a value it does not know: a list or a rule stays readable, with no pass (stricter).
    init(from decoder: Decoder) throws {
        do {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let count = try c.decode(Int.self, forKey: .count), text = try c.decode(String.self, forKey: .per)
            guard let per = Per(text) else { throw DecodingError.dataCorruptedError(forKey: .per, in: c, debugDescription: text) }
            let value = BlockPasses(id: try c.decode(UUID.self, forKey: .id), count: count, per: per, keep: try c.decodeIfPresent(Int.self, forKey: .keep) ?? count,
                                    unknown: try BlockingJSONValue.unknown(in: decoder, known: CodingKeys.allCases.map(\.stringValue)))
            guard value.isValid else { throw DecodingError.dataCorruptedError(forKey: .count, in: c, debugDescription: "out of range") }
            self = value
        } catch {
            self = BlockPasses(id: Self.none, count: 0, per: .week, keep: 0, raw: try BlockingJSONValue(from: decoder))
        }
    }
    func encode(to encoder: Encoder) throws {
        if let raw { return try raw.encode(to: encoder) }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(count, forKey: .count)
        try c.encode(per.text, forKey: .per); try c.encode(keep, forKey: .keep)
        try BlockingJSONValue.write(unknown, known: CodingKeys.allCases.map(\.stringValue), to: encoder)
    }
}

extension BlockPasses.Per {
    /// « week », « month », « days:14 ».
    var text: String { switch self { case .week: return "week"; case .month: return "month"; case .days(let n): return "days:\(n)" } }
    init?(_ text: String) {
        switch text {
        case "week": self = .week
        case "month": self = .month
        default:
            guard text.hasPrefix("days:"), let n = Int(text.dropFirst(5)) else { return nil }
            self = .days(n)
        }
    }
}

extension BlockUntilRule: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, listIDs, need, things, weekdays, startMinute, limitMinute, lock, passwordProfileID, passes, since, kept
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        listIDs = try c.decode([UUID].self, forKey: .listIDs)
        need = try c.decodeIfPresent(Need.self, forKey: .need) ?? .all
        things = try c.decode([BlockUntilThing].self, forKey: .things)
        weekdays = try c.decode(Set<Int>.self, forKey: .weekdays)
        startMinute = try c.decode(Int.self, forKey: .startMinute)
        limitMinute = try c.decodeIfPresent(Int.self, forKey: .limitMinute)
        lock = try c.decode(BlockLock.self, forKey: .lock)
        passwordProfileID = try c.decodeIfPresent(UUID.self, forKey: .passwordProfileID)
        passes = try c.decodeIfPresent(BlockPasses.self, forKey: .passes)
        since = try c.decodeIfPresent(Date.self, forKey: .since)
        kept = try c.decodeIfPresent(Kept.self, forKey: .kept)
        unknown = try BlockingJSONValue.unknown(in: decoder, known: CodingKeys.allCases.map(\.stringValue))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(listIDs, forKey: .listIDs); try c.encode(need, forKey: .need)
        try c.encode(things, forKey: .things); try c.encode(weekdays.sorted(), forKey: .weekdays)
        try c.encode(startMinute, forKey: .startMinute); try c.encodeIfPresent(limitMinute, forKey: .limitMinute)
        try c.encode(lock, forKey: .lock); try c.encodeIfPresent(passwordProfileID, forKey: .passwordProfileID)
        try c.encodeIfPresent(passes, forKey: .passes); try c.encodeIfPresent(since, forKey: .since); try c.encodeIfPresent(kept, forKey: .kept)
        try BlockingJSONValue.write(unknown, known: CodingKeys.allCases.map(\.stringValue), to: encoder)
    }
}

// MARK: - Days, weeks and windows

/// The day of these rules goes from 4 h to 4 h, their week from Monday 4 h to Monday 4 h. A day is named by its civil
/// date (`yyyy-MM-dd`): at 1 h in the morning it is still the day before.
enum BlockUntilDay {
    static let turn = 240

    /// Minutes since 4 h.
    static func offset(_ minute: Int) -> Int { (minute - turn + 1_440) % 1_440 }

    /// Civil midnight of the day that holds `now`.
    static func civil(at now: Date, calendar: Calendar) -> Date {
        let midnight = calendar.startOfDay(for: now)
        return now < moment(turn, on: midnight, calendar: calendar) ? add(-1, to: midnight, calendar: calendar) : midnight
    }
    static func key(_ civil: Date, calendar: Calendar) -> String { BlockingController.dayKey(civil, calendar: calendar) }
    static func civil(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var gregorian = Calendar(identifier: .gregorian); gregorian.timeZone = calendar.timeZone
        return gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])).map(gregorian.startOfDay)
    }
    static func add(_ days: Int, to civil: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: days, to: civil).map(calendar.startOfDay) ?? civil.addingTimeInterval(Double(days) * 86_400)
    }
    /// The instant of a minute of the day `civil`: before 4 h, it is on the next civil date.
    static func moment(_ minute: Int, on civil: Date, calendar: Calendar) -> Date {
        let date = minute < turn ? add(1, to: civil, calendar: calendar) : civil
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date, matchingPolicy: .nextTime,
                             repeatedTimePolicy: .first, direction: .forward) ?? date.addingTimeInterval(Double(minute) * 60)
    }
    static func end(of civil: Date, calendar: Calendar) -> Date { moment(turn, on: add(1, to: civil, calendar: calendar), calendar: calendar) }

    /// The first and the last day of the period that holds `civil`.
    static func span(_ per: BlockUntilThing.Per, of civil: Date, calendar: Calendar) -> (first: Date, last: Date) {
        guard per != .day else { return (civil, civil) }
        let bounds = PauseEngine.bounds(per == .week ? .week : .month, at: civil.addingTimeInterval(43_200), calendar: calendar)
        return (bounds.start, add(-1, to: calendar.startOfDay(for: bounds.end.addingTimeInterval(3_600)), calendar: calendar))
    }
}

extension BlockUntilRule {
    struct Window: Equatable {
        var day: String
        var start: Date
        var end: Date
        /// 4 h the next morning: until then a pass or a stop holds.
        var dayEnd: Date
        var listIDs: [UUID]
    }

    /// The windows from the day of `now` on, for eight days, whatever was done. `hold` replaces the ones it covers.
    func windows(at now: Date, calendar: Calendar, hold: BlockUntilHold? = nil) -> [Window] {
        let today = BlockUntilDay.civil(at: now, calendar: calendar)
        var all: [Window] = (0...8).compactMap { offset in
            let civil = BlockUntilDay.add(offset, to: today, calendar: calendar)
            guard weekdays.contains(BlockingSchedule.isoWeekday(civil, calendar: calendar)) else { return nil }
            let dayEnd = BlockUntilDay.end(of: civil, calendar: calendar), start = BlockUntilDay.moment(startMinute, on: civil, calendar: calendar)
            let end = limitMinute.map { min(dayEnd, BlockUntilDay.moment($0, on: civil, calendar: calendar)) } ?? dayEnd
            return end > start ? Window(day: BlockUntilDay.key(civil, calendar: calendar), start: start, end: end, dayEnd: dayEnd, listIDs: listIDs) : nil
        }
        if let hold, now < hold.end {
            all = all.compactMap { window in
                guard window.end > hold.end else { return nil }
                var window = window; window.start = max(window.start, hold.end)
                return window
            }
            all.insert(Window(day: hold.day, start: hold.start, end: hold.end, dayEnd: hold.dayEnd, listIDs: listIDs), at: 0)
        }
        // Never a surprise: created or changed during a window, the rule acts at the next one.
        return all.compactMap { window in
            guard let since, since >= window.start else { return window }
            guard let kept else { return nil }
            var window = window
            window.listIDs = listIDs.filter(kept.listIDs.contains); window.end = min(window.end, kept.end)
            return window.listIDs.isEmpty || window.end <= window.start ? nil : window
        }
    }
}

// MARK: - Done or not

/// What the engine is told of one thing. The engine knows no habit and no routine (`BlockingController.untilFacts`).
enum BlockUntilFact: Equatable {
    /// Not read yet, at launch: closed, ten seconds at most.
    case pending
    /// Deleted, or of a kind this build does not know.
    case missing
    /// Its file cannot be read.
    case unreadable
    /// « Nouvelle interface » is off.
    case off
    case known(BlockUntilProgress)
}

struct BlockUntilProgress: Equatable {
    /// `declared`: a « C’est fait » button. `measured`: Goalong sees it by itself (later lots), so no button.
    enum Source: String, Codable { case declared, measured }
    var title: String
    /// The days it was done, `yyyy-MM-dd` (a day goes from 4 h to 4 h).
    var doneDays: Set<String> = []
    /// The days it is planned, Monday 1 … Sunday 7.
    var weekdays: Set<Int> = Set(1...7)
    var source: Source = .declared
    /// A routine: its steps, and the one in progress.
    var steps = 0
    var place: BlockRoutineRule.Place?
    /// A measure: what each day gave, `yyyy-MM-dd` (4 h to 4 h), and why it cannot be verified now.
    var measures: [String: BlockUntilAmount] = [:]
    var blind: BlockUntilBlind?
}

enum BlockUntilReading: Equatable {
    enum Broken: Equatable { case missing, unreadable, off, late }
    /// Not done yet: the lists are closed.
    case closed
    case done
    /// The habit is not planned that day.
    case notPlanned
    /// It closes nothing, and its line says so.
    case broken(Broken)
}

extension BlockUntilThing {
    /// Days done in the period of `civil`, up to that day. Several marks on one day count once.
    func done(_ progress: BlockUntilProgress, on civil: Date, calendar: Calendar) -> Int {
        let first = BlockUntilDay.key(BlockUntilDay.span(per, of: civil, calendar: calendar).first, calendar: calendar)
        let last = BlockUntilDay.key(civil, calendar: calendar)
        return progress.doneDays.filter { $0 >= first && $0 <= last }.count
    }
}

extension BlockUntilRule {
    /// Where the rule stands on a day. `waits`: a thing not read yet still closes (the first seconds after launch).
    /// A thing that cannot be found or read is passed over; when nothing is left, the rule closes nothing.
    func reading(on day: String, calendar: Calendar, waits: Bool, marks: [BlockUntilMark]? = nil,
                 facts: (BlockUntilThing) -> BlockUntilFact) -> BlockUntilReading {
        guard let civil = BlockUntilDay.civil(day, calendar: calendar) else { return .broken(.missing) }
        var due: [Bool] = [], isPending = false, lost: BlockUntilReading.Broken?
        for thing in things {
            switch thing.state(facts(thing), on: civil, calendar: calendar, mark: .find(marks, thing, rule: id, on: civil, calendar: calendar)) {
            case .missing: lost = lost ?? .missing
            case .unreadable: lost = lost ?? .unreadable
            case .off: return .broken(.off)
            case .pending: isPending = true
            case .notPlanned: continue
            case .notYet, .blind: due.append(false)
            case .done: due.append(true)
            }
        }
        // What is known already may be enough, whatever the thing still to read.
        if need == .any, due.contains(true) { return .done }
        if need == .all, due.contains(false) { return .closed }
        if isPending { return waits ? .closed : .broken(.late) }
        guard !due.isEmpty else { return lost.map { .broken($0) } ?? .notPlanned }
        return need == .all ? .done : .closed
    }
}

// MARK: - Passes

enum BlockPassEngine {
    /// The period that holds `now`: its name and its end. Weeks and months turn at 4 h, like the days.
    static func bounds(_ per: BlockPasses.Per, at now: Date, calendar: Calendar) -> (key: String, end: Date) {
        let civil = BlockUntilDay.civil(at: now, calendar: calendar)
        switch per {
        case .week, .month:
            let span = BlockUntilDay.span(per == .week ? .week : .month, of: civil, calendar: calendar)
            return ("\(per.text):\(BlockUntilDay.key(span.first, calendar: calendar))", BlockUntilDay.end(of: span.last, calendar: calendar))
        case .days(let n):
            return ("\(per.text):\(BlockUntilDay.key(civil, calendar: calendar))", BlockUntilDay.end(of: BlockUntilDay.add(n - 1, to: civil, calendar: calendar), calendar: calendar))
        }
    }

    /// The counter now. The stored period goes on while its key is today's *or* its absolute end is not reached, as in
    /// `PauseEngine.current`; then each period gone by adds `count`, up to `keep`.
    static func current(_ stored: BlockPassUse?, _ passes: BlockPasses, now: Date, calendar: Calendar) -> BlockPassUse {
        let today = bounds(passes.per, at: now, calendar: calendar)
        guard var use = stored else { return BlockPassUse(left: min(passes.keep, passes.count), period: today.key, periodEnd: today.end) }
        use.left = min(max(0, use.left), passes.keep)
        if now < use.periodEnd {
            if use.period == today.key { use.periodEnd = max(use.periodEnd, today.end) }
            return use
        }
        // The same week or month read further west: it is not over there.
        if case .days = passes.per {} else if use.period == today.key { use.periodEnd = today.end; return use }
        while use.periodEnd <= now {
            var next = bounds(passes.per, at: use.periodEnd, calendar: calendar)
            // A period of n days begun further east lasts n days here too.
            if case .days(let n) = passes.per, next.end < use.periodEnd.addingTimeInterval(Double(n) * 86_400 - 7_200) {
                next.end = calendar.date(byAdding: .day, value: 1, to: next.end) ?? next.end.addingTimeInterval(86_400)
            }
            guard next.end > use.periodEnd else { break }
            if next.key != use.period { use.left = min(passes.keep, use.left + passes.count) }
            use.period = next.key; use.periodEnd = next.end
        }
        return use
    }

    /// Easier: passes added, more of them, more often, or more of them kept. Under « Mot de passe », asks it at any time.
    static func isWeaker(_ old: BlockPasses?, _ next: BlockPasses?) -> Bool {
        guard let next, next.isValid else { return false }
        guard let old, old.isValid else { return true }
        // Another id would be another counter, full again.
        return next.id != old.id || next.count > old.count || next.keep > old.keep || shortest(next.per) < shortest(old.per)
            || Double(next.count) / days(next.per) > Double(old.count) / days(old.per)
    }
    private static func days(_ per: BlockPasses.Per) -> Double { switch per { case .week: return 7; case .month: return 30; case .days(let n): return Double(n) } }
    private static func shortest(_ per: BlockPasses.Per) -> Double { if case .month = per { return 28 }; return days(per) }
}

extension BlockPassEngine {
    /// The ranges of `next` whose passes make a rule with fixed hours easier, each with the range it is read against
    /// (nil: a new range, whose passes were never there).
    static func weaker(_ current: [BlockProgramRange], _ next: [BlockProgramRange]) -> [(range: BlockProgramRange, old: BlockProgramRange?)] {
        next.compactMap { range in
            let old = current.first { $0.id == range.id } ?? current.first { $0.passes != nil && $0.passes?.id == range.passes?.id }
            return isWeaker(old?.passes, range.passes) ? (range: range, old: old) : nil
        }
    }
}

extension BlockingDocument {
    /// Passes that add up count from the day they are written, not from the first one taken. The others need nothing: a
    /// counter that is not stored is full.
    mutating func startPassCounters(now: Date, calendar: Calendar) {
        let ranges = lists.flatMap(\.program.ranges).compactMap(\.passes)
        let all = (untilRules ?? []).compactMap { $0.rule?.livePasses } + ranges
        for passes in all where passes.isValid && passes.keep > passes.count && passUses?[passes.id] == nil {
            var uses = passUses ?? [:]
            uses[passes.id] = BlockPassEngine.current(nil, passes, now: now, calendar: calendar)
            passUses = uses
        }
    }
}

extension BlockUntilRule {
    /// What makes the rule easier (note-d1, « Changer les réglages »). Nil: `next` only keeps or hardens it.
    static func weakening(_ old: Self, _ next: Self) -> String? {
        if next.lock.strength < old.lock.strength { return "Un niveau plus faible" }
        if old.lock == .password, next.lock == .password, next.passwordProfileID != old.passwordProfileID { return "Un autre mot de passe" }
        if !Set(old.listIDs).isSubset(of: next.listIDs) { return "Une liste en moins" }
        if !old.weekdays.isSubset(of: next.weekdays) { return "Un jour en moins" }
        if BlockUntilDay.offset(next.startMinute) > BlockUntilDay.offset(old.startMinute) { return "Un début plus tard" }
        func limit(_ rule: Self) -> Int { rule.limitMinute.map(BlockUntilDay.offset) ?? 1_440 }
        if limit(next) < limit(old) { return "Une heure limite plus tôt" }
        if BlockPassEngine.isWeaker(old.livePasses, next.livePasses) { return "Plus de passages" }
        // The same things, each asked at least as much. With « any », one more thing is one more way out.
        let same = old.things.allSatisfy { was in next.things.contains { $0.kind == was.kind && $0.id == was.id && $0.per == was.per && $0.amount >= was.amount } }
        if !same || (next.need == .any && (old.need == .all && old.things.count > 1 || next.things.count > old.things.count)) { return "Autre chose à faire, ou moins" }
        return nil
    }
}

extension BlockingRules {
    /// A rule « tant que » holds this list now: closed, whatever is left of its quota, its grace or its earned minutes.
    static func untilCloses(_ listID: UUID, in blocks: [BlockingActiveBlock], at date: Date) -> Bool {
        blocks.contains { if case .until = $0.origin { return $0.listIDs.contains(listID) && $0.start <= date && $0.end > date }; return false }
    }
    /// `quotaAllows`, once the rules « tant que » in `blocks` are counted. Every reader of the quota goes through it.
    static func quotaAllows(_ target: BlockingObservation, list: BlockList, usage: BlockDayUsage, at date: Date, blocks: [BlockingActiveBlock]) -> Bool {
        !untilCloses(list.id, in: blocks, at: date) && quotaAllows(target, list: list, usage: usage, at: date)
    }
}
#endif
