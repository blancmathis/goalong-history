#if os(macOS)
import Foundation
import LocalHistoryCore

/// « This counts for that goal », said by hand in Journal › Jour: one window, or always for a task, a site, an application.
struct GoalTimeLink: Codable, Equatable, Sendable {
    /// The most precise first: it answers before the others.
    enum Scope: String, Codable, CaseIterable, Sendable { case window, task, site, application }
    let scope: Scope
    /// The key of the window (a hash, never its title), the task, the site or the application.
    let target: String
    /// Nil: for a window, no goal at all; for the others, the rule was taken back and the less precise ones answer.
    let goalID: UUID?
    /// The time before belongs to the answer before: a goal that ended keeps what it had. Nil: all of the time.
    var from: Date?
    /// When it was said. Said after a pause of the goal, it also counts what the person did during that pause.
    var made: Date?

    static func target(task: String) -> String { task.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

/// A goal paused, finished or deleted: nothing counts for it in between.
struct GoalTimeStop: Codable, Equatable, Sendable {
    let from: Date
    var until: Date?
}

/// `Goals/goal-time.json`. A file of its own: an older Goalong writes `goals.json` and the answers of the Journal whole,
/// and would drop what it does not know. No duration is kept here: the journal of the Mac stays the only measure.
struct GoalTimeBook: PageBook {
    static let current = 1
    static let maximumLinks = 12_000
    /// « Annuler » right after an end: as if it had not happened.
    static let undoWindow: TimeInterval = 60
    var version = 1
    /// Oldest answer first.
    var links: [GoalTimeLink] = []
    /// By identifier of the goal, oldest first; only the last one can be open.
    var stops: [String: [GoalTimeStop]] = [:]

    var isValid: Bool {
        guard links.count <= Self.maximumLinks, links.allSatisfy({ !$0.target.isEmpty && $0.target.utf8.count <= 1_024 }) else { return false }
        for (key, values) in stops {
            guard UUID(uuidString: key) != nil else { return false }
            var last = Date.distantPast
            for (index, stop) in values.enumerated() {
                guard stop.from >= last, stop.until != nil || index == values.count - 1 else { return false }
                last = stop.until ?? stop.from
                guard last >= stop.from else { return false }
            }
        }
        return true
    }

    var goals: Set<UUID> { Set(links.compactMap(\.goalID)) }
    func stoppedAt(_ goal: UUID) -> Date? { stops[goal.uuidString]?.last.flatMap { $0.until == nil ? $0.from : nil } }

    /// The answer of the person. `day`: the beginning of the day they were looking at. An answer that named a goal
    /// still going is corrected everywhere; one that named an ended goal keeps the time before that day.
    mutating func set(_ scope: GoalTimeLink.Scope, _ target: String, goal: UUID?, shown day: Date, now: Date) {
        guard !target.isEmpty else { return }
        var past: [GoalTimeLink] = [], from: Date?
        for link in links where link.scope == scope && link.target == target {
            guard let old = link.goalID, let end = stoppedAt(old) else { continue }
            past.append(link)
            from = min(end, day)
        }
        if let from { past.removeAll { ($0.from ?? .distantPast) >= from } }
        links.removeAll { $0.scope == scope && $0.target == target }
        links += past
        if goal != nil || scope == .window || !past.isEmpty {
            links.append(GoalTimeLink(scope: scope, target: target, goalID: goal, from: from, made: now))
        }
    }

    /// Notes when a goal stops and when it goes on, for those that have answers.
    mutating func follow(_ goals: [Goal], now: Date) {
        let linked = self.goals
        for goal in goals where linked.contains(goal.id) {
            let key = goal.id.uuidString
            var own = stops[key] ?? []
            let isOpen = stoppedAt(goal.id) != nil
            if goal.status == .active, isOpen, let last = own.popLast() {
                // Dates, not a gap: a clock set back writes no stop that ends before it starts.
                if last.from.addingTimeInterval(Self.undoWindow) <= now { own.append(GoalTimeStop(from: last.from, until: now)) }
            } else if goal.status != .active, !isOpen {
                // Ended while nobody looked (an older Goalong): all of that day counts, not the next one.
                let end = goal.closed.flatMap { $0 < HabitDay(now) ? ($0 + 1).start() : nil } ?? now
                own.append(GoalTimeStop(from: max(end, own.last?.until ?? end)))
            } else { continue }
            stops[key] = own.isEmpty ? nil : own
        }
    }

    /// The Journal gave the task another name. A name that already has its answer keeps it.
    mutating func renameTask(_ old: String, to new: String) {
        let old = GoalTimeLink.target(task: old), new = GoalTimeLink.target(task: new)
        guard old != new, !new.isEmpty else { return }
        let taken = links.contains { $0.scope == .task && $0.target == new }
        links = links.compactMap { link in
            guard link.scope == .task, link.target == old else { return link }
            return taken ? nil : GoalTimeLink(scope: .task, target: new, goalID: link.goalID, from: link.from, made: link.made)
        }
    }
}

/// Which goal a time counts for. No clock and no file: the same answers and the same time give the same goal.
struct GoalTimeRules: Equatable, Sendable {
    /// What was on screen.
    struct Subject: Sendable {
        let key: String?, application: String?, bundleIdentifier: String?, host: String?, task: String?

        init(_ segment: GoalongLocalAnalytics.Segment) {
            key = segment.contextKey; application = segment.application; bundleIdentifier = segment.bundleIdentifier
            host = segment.host; task = segment.task
        }
        init(_ visit: GoalongDayBlocks.Visit) {
            key = visit.contextKey; application = visit.application; bundleIdentifier = visit.bundleIdentifier
            host = visit.host; task = visit.task
        }
        /// A slot of the calendar: only its name is known.
        init(task: String) { key = nil; application = nil; bundleIdentifier = nil; host = nil; self.task = task }
        /// The most precise first. A page answers for its site, never for the browser.
        var targets: [(scope: GoalTimeLink.Scope, target: String)] {
            var found: [(scope: GoalTimeLink.Scope, target: String)] = []
            if let key { found.append((.window, key)) }
            if let task { found.append((.task, GoalTimeLink.target(task: task))) }
            if let host, !host.isEmpty { found.append((.site, GoalongWorkRule.siteTarget(host))) }
            else if let application, !application.isEmpty {
                found.append((.application, GoalongWorkRule.applicationTarget(application: application, bundleIdentifier: bundleIdentifier)))
            }
            return found
        }
    }
    struct Share: Equatable, Sendable {
        let goal: UUID, start: Date, end: Date
        /// When the answer was given.
        var made: Date?
    }

    /// By scope and target, the newest answer first.
    private let links: [String: [GoalTimeLink]]
    private let stops: [UUID: [GoalTimeStop]]
    /// The goals that have, or had, an answer.
    let goals: Set<UUID>

    init(_ book: GoalTimeBook = GoalTimeBook()) {
        links = Dictionary(grouping: book.links.reversed()) { Self.key($0.scope, $0.target) }
        stops = Dictionary(book.stops.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } }, uniquingKeysWith: { first, _ in first })
        goals = book.goals
    }
    private static func key(_ scope: GoalTimeLink.Scope, _ target: String) -> String { scope.rawValue + "|" + target }

    /// The goal of the rule kept for this task, site or application.
    func rule(_ scope: GoalTimeLink.Scope, _ target: String) -> UUID? { links[Self.key(scope, target)]?.first?.goalID }

    /// The parts of this time that count for a goal. Never longer than the time itself, and never twice.
    func shares(_ subject: Subject, from start: Date, to end: Date) -> [Share] {
        guard !links.isEmpty, end > start else { return [] }
        return answers(subject.targets[...], start, end).flatMap { running($0) }.sorted { $0.start < $1.start }
    }
    private func answers(_ targets: ArraySlice<(scope: GoalTimeLink.Scope, target: String)>, _ start: Date, _ end: Date) -> [Share] {
        guard start < end, let first = targets.first else { return [] }
        var found: [Share] = [], end = end
        for link in links[Self.key(first.scope, first.target)] ?? [] {
            let from = max(start, link.from ?? start)
            guard from < end else { continue }
            if let goal = link.goalID { found.append(Share(goal: goal, start: from, end: end, made: link.made)) }
            else if link.scope != .window { found += answers(targets.dropFirst(), from, end) }
            end = from
            if end <= start { return found }
        }
        return found + answers(targets.dropFirst(), start, end)
    }
    /// Without the time the goal was stopped: it goes to no other goal.
    private func running(_ share: Share) -> [Share] {
        var start = share.start, found: [Share] = []
        for stop in stops[share.goal] ?? [] {
            guard stop.from < share.end else { break }
            // A pause that was over when the person said it: they chose this time knowing it.
            if let made = share.made, let until = stop.until, until <= made { continue }
            if stop.from > start { found.append(Share(goal: share.goal, start: start, end: stop.from, made: share.made)) }
            start = max(start, stop.until ?? .distantFuture)
        }
        if start < share.end { found.append(Share(goal: share.goal, start: start, end: share.end, made: share.made)) }
        return found
    }

    /// What a window counted for when it came up. Only work counts for a goal.
    func goal(of visit: GoalongDayBlocks.Visit) -> UUID? {
        guard visit.kind == .work else { return nil }
        return shares(Subject(visit), from: visit.start, to: visit.start + 1).first?.goal
    }
    /// The goal of all of these windows; nil when they differ, or when one has none.
    func goal(of visits: [GoalongDayBlocks.Visit]) -> UUID? {
        guard !goals.isEmpty, let first = visits.first, let goal = goal(of: first) else { return nil }
        return visits.dropFirst().allSatisfy { self.goal(of: $0) == goal } ? goal : nil
    }
}

/// Where the time of a goal comes from: an application, a site, or a task.
struct GoalTimeSource: Equatable, Identifiable, Sendable {
    let id: String
    let application: String?, bundleIdentifier: String?, host: String?, task: String?
    var seconds: TimeInterval
}

/// One day reduced to the time of each goal. It comes from the same day as the Journal, after the same answers.
struct GoalTimeDay: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        var seconds: TimeInterval = 0
        var places: [String: GoalTimeSource] = [:]
        var tasks: [String: GoalTimeSource] = [:]
    }
    let date: HabitDay
    /// Something was seen that day. Otherwise nothing is known of it: that is not a zero.
    let isMeasured: Bool
    let isPartial: Bool
    let parts: [UUID: Part]

    init(_ day: GoalongLocalAnalytics.Day, date: HabitDay, rules: GoalTimeRules) {
        self.date = date
        isMeasured = day.state != .noSource && day.activeSeconds > 0
        isPartial = day.state == .incomplete
        var parts: [UUID: Part] = [:]
        for segment in day.segments where segment.kind == .work {
            let subject = GoalTimeRules.Subject(segment)
            for share in rules.shares(subject, from: segment.start, to: segment.end) {
                parts[share.goal, default: Part()].add(share.end.timeIntervalSince(share.start), subject)
            }
        }
        self.parts = parts
    }
}

extension GoalTimeDay.Part {
    fileprivate mutating func add(_ value: TimeInterval, _ subject: GoalTimeRules.Subject) {
        seconds += value
        let site = subject.host.flatMap { $0.isEmpty ? nil : GoalongWorkRule.siteTarget($0) }
        let place = site.map { "site:" + $0 }
            ?? "app:" + GoalongWorkRule.applicationTarget(application: subject.application ?? "", bundleIdentifier: subject.bundleIdentifier)
        places[place, default: GoalTimeSource(id: place, application: subject.application, bundleIdentifier: subject.bundleIdentifier,
                                              host: site, task: nil, seconds: 0)].seconds += value
        if let task = subject.task {
            let id = "task:" + GoalTimeLink.target(task: task)
            tasks[id, default: GoalTimeSource(id: id, application: nil, bundleIdentifier: nil, host: nil, task: task, seconds: 0)].seconds += value
        }
    }
    fileprivate mutating func add(_ other: Self) {
        seconds += other.seconds
        for (id, source) in other.places { if places[id] == nil { places[id] = source } else { places[id]?.seconds += source.seconds } }
        for (id, source) in other.tasks { if tasks[id] == nil { tasks[id] = source } else { tasks[id]?.seconds += source.seconds } }
    }
}

/// What the page of a goal says of its time.
struct GoalTimeSummary: Equatable {
    /// Nil: today is not measured (yet), or is not one of these days.
    let today: TimeInterval?
    /// Nil: none of these days was measured.
    let week: TimeInterval?
    /// Days before today without any measure, and days read only in part.
    let unmeasured: [HabitDay], partial: [HabitDay]
    /// The longest first.
    let places: [GoalTimeSource], tasks: [GoalTimeSource]

    init(_ days: [GoalTimeDay], goals: Set<UUID>, today: HabitDay) {
        func time(_ day: GoalTimeDay) -> GoalTimeDay.Part {
            day.parts.reduce(into: GoalTimeDay.Part()) { if goals.contains($1.key) { $0.add($1.value) } }
        }
        let measured = days.filter(\.isMeasured)
        self.today = measured.first { $0.date == today }.map { time($0).seconds }
        let all = measured.reduce(into: GoalTimeDay.Part()) { $0.add(time($1)) }
        week = measured.isEmpty ? nil : all.seconds
        unmeasured = days.filter { !$0.isMeasured && $0.date != today }.map(\.date)
        partial = measured.filter(\.isPartial).map(\.date)
        func sorted(_ values: [String: GoalTimeSource]) -> [GoalTimeSource] {
            values.values.sorted { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds }
        }
        places = sorted(all.places); tasks = sorted(all.tasks)
    }
}

extension GoalRules {
    /// The goal and everything under it, ended or not: the time of a small goal is time of the big one.
    func family(_ id: UUID) -> Set<UUID> {
        var found: Set<UUID> = [id], next = [id]
        while let parent = next.popLast() {
            for child in book.goals where child.parentID == parent && found.insert(child.id).inserted { next.append(child.id) }
        }
        return found
    }
    /// The goals of this side on the page, with everything under them.
    func family(_ side: GoalSide) -> Set<UUID> {
        tops.filter { $0.side == side }.reduce(into: Set<UUID>()) { $0.formUnion(family($1.id)) }
    }
    /// Today and the six days before, oldest first: « en 7 jours ».
    var lastSevenDays: [HabitDay] { (0..<7).reversed().map { today - $0 } }
    /// The days its page adds up: this week so far; for a goal that ended, the week it ended in.
    func timeDays(_ goal: Goal) -> [HabitDay] {
        let last = goal.status == .active ? today : min(goal.closed ?? today, today)
        return last.week.filter { $0 <= last }
    }
}
#endif
