#if os(macOS)
import Foundation
import LocalHistoryCore

/// Reads what the rules « tant que je n’ai pas fait… » measure (T-deblocage D2): time at work, focus sessions, guided
/// workouts. It reads only while a rule waits for a measure, off the main thread, and a finished day only once.
@MainActor final class UntilMeasures {
    struct Wants: Equatable {
        var things: [BlockUntilThing] = []
        /// A rule has a measure, done or not: the timer stays, and does nothing while `things` is empty.
        var hasRules = false
        /// A rule closes its lists now, or in ten minutes at most.
        var isClosing = false
    }
    /// Where work was seen in the days read.
    struct Places: Equatable, Sendable {
        var apps: Set<String> = []
        var hosts: Set<String> = []
    }
    /// One civil day, cut at 4 h: the night belongs to the day before.
    struct Slice: Equatable, Sendable {
        var night = BlockUntilAmount()
        var day = BlockUntilAmount()
        var places = Places()
    }
    /// Nil: it could not be read.
    struct Reading: Equatable, Sendable {
        var work: [String: BlockUntilAmount]?
        var sessions: [String: BlockUntilAmount]?
        var minutes: [String: BlockUntilAmount]?
        var runs: [String: BlockUntilAmount]?
        var places = Places()
    }
    struct Source {
        var work: @Sendable (HabitDay, GoalongWorkVerdicts) async throws -> GoalongLocalAnalytics.Day
        var sessions: @Sendable (HabitDay) throws -> [FocusSession]
        var runs: @Sendable () throws -> [TrainingRun]
        var verdicts: @MainActor () -> GoalongWorkVerdicts
        /// Why no minute can be read now.
        var stopped: @MainActor () -> BlockUntilBlind?
        var hasDefinition: @MainActor () -> Bool
        var clock: @MainActor () -> Date
    }

    static let shared = UntilMeasures(source: .standard)
    /// A goal reached opens 60 s later at most: the timer, its tolerance and the reading.
    static let tick: TimeInterval = 30
    /// Far from the hours of the rule: only to note a goal already reached.
    static let slowTick: TimeInterval = 300

    var wants: (() -> Wants)?
    var onChange: (() -> Void)?
    var places: Places { reading.places }

    private let source: Source
    private var reading = Reading()
    /// The kinds read once at least.
    private var known: Set<BlockUntilThing.Kind> = []
    /// Finished civil days: they change only with the classification.
    private var slices: [HabitDay: Slice] = [:]
    private var verdicts: GoalongWorkVerdicts?
    /// What a sheet shows before the rule is written.
    private var drafts: [BlockUntilThing] = []
    private var task: Task<Void, Never>?
    private var timer: Timer?
    private var readAt: Date?
    /// « Vérifier maintenant »: the click takes the result itself, so the app comes back in front.
    private var checkedAt: Date?

    init(source: Source) { self.source = source }

    // MARK: What the engine reads

    func fact(_ thing: BlockUntilThing) -> BlockUntilFact {
        var progress = BlockUntilProgress(title: thing.measuredTitle ?? "", source: .measured)
        // The recording is asked now: « Reprendre » counts at once.
        if thing.kind == .work { progress.blind = source.stopped() }
        guard known.contains(thing.kind) else { return progress.blind == nil ? .pending : .known(progress) }
        let days: [String: BlockUntilAmount]?
        switch thing.kind {
        case .work: days = reading.work
        case .focus: days = thing.countsMinutes ? reading.minutes : reading.sessions
        case .training: days = reading.runs
        case .habit, .routine, .other: return .missing
        }
        guard let days else { progress.blind = progress.blind ?? .unreadable; return .known(progress) }
        progress.measures = days
        // Without a definition no minute is « travail », and it is not zero.
        if thing.kind == .work, progress.blind == nil, !source.hasDefinition(), !days.values.contains(where: { $0.value > 0 }) { progress.blind = .undefined }
        return .known(progress)
    }

    // MARK: When it reads

    /// A rule was written, or the module starts: reads now, and sets the timer when a rule needs it.
    func sync() {
        let wants = self.wants?() ?? .init()
        if wants.hasRules, timer == nil {
            let value = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in Task { @MainActor in self?.beat() } }
            value.tolerance = 3
            RunLoop.main.add(value, forMode: .common); timer = value
        }
        if !wants.hasRules { timer?.invalidate(); timer = nil }
        read(wants.things)
    }
    /// The sheet shows a measure: what it says of it must be read.
    func prepare(_ things: [BlockUntilThing]) {
        drafts = things.filter(\.kind.isMeasured)
        if drafts.contains(where: { !known.contains($0.kind) }) { read(drafts) }
    }
    private func beat() {
        let wants = self.wants?() ?? .init()
        guard wants.hasRules else { timer?.invalidate(); timer = nil; return }
        // Nobody came back for the result of a click: the screen is gone.
        if let checkedAt, abs(source.clock().timeIntervalSince(checkedAt)) >= 30 { self.checkedAt = nil }
        if !wants.isClosing, let readAt, abs(source.clock().timeIntervalSince(readAt)) < Self.slowTick { return }
        read(wants.things)
    }
    /// « Vérifier maintenant ». True while it reads: ask again in a second.
    func checkNow() -> Bool {
        let now = source.clock()
        if let checkedAt, task == nil, abs(now.timeIntervalSince(checkedAt)) < 30 { self.checkedAt = nil; return false }
        if checkedAt == nil || task == nil { checkedAt = now }
        if task == nil { read(wants?().things ?? []) }
        if task == nil { checkedAt = nil }
        return task != nil
    }

    private func read(_ things: [BlockUntilThing]) {
        guard task == nil, !things.isEmpty else { return }
        let now = source.clock(), calendar = Calendar.current, civil = HabitDay(now), today = HabitDay(BlockUntilDay.civil(at: now, calendar: calendar))
        let first = things.contains { $0.per != .day } ? today.monday : today
        let kinds = Set(things.map(\.kind)), verdicts = source.verdicts()
        let readWork = source.work, readSessions = source.sessions, readRuns = source.runs
        if self.verdicts != verdicts { slices = [:]; self.verdicts = verdicts }
        slices = slices.filter { $0.key >= first && $0.key < civil }
        // A paused recording gives no minute: what was read stays, and the thing says why.
        let readsWork = kinds.contains(.work) && source.stopped() == nil, cached = slices, before = reading
        task = Task { [weak self] in
            var next = before, days = cached, failed = false
            if readsWork {
                var day = first
                while day <= civil {
                    if days[day] == nil {
                        guard let read = try? await readWork(day, verdicts) else { failed = true; break }
                        let turn = Self.turn(of: day, calendar: calendar)
                        days[day] = await Task.detached(priority: .utility) { UntilMeasures.slice(read, turn: turn, until: now) }.value
                    }
                    day = day + 1
                }
                next.work = failed ? nil : Self.work(days, from: first, to: today)
                if !failed { next.places = days.values.reduce(into: Places()) { $0.apps.formUnion($1.places.apps); $0.hosts.formUnion($1.places.hosts) } }
            }
            if kinds.contains(.focus) || kinds.contains(.training) {
                let files = await Task.detached(priority: .utility) { () -> (sessions: [FocusSession]?, runs: [TrainingRun]?) in
                    let sessions: [FocusSession]? = kinds.contains(.focus) ? (try? (0...(civil - first)).flatMap { try readSessions(first + $0) }) : nil
                    let runs: [TrainingRun]? = kinds.contains(.training) ? (try? readRuns()) : nil
                    return (sessions: sessions, runs: runs)
                }.value
                if kinds.contains(.focus) {
                    next.sessions = files.sessions.map { Self.sessions($0, now: now, calendar: calendar).counts }
                    next.minutes = files.sessions.map { Self.sessions($0, now: now, calendar: calendar).minutes }
                }
                if kinds.contains(.training) { next.runs = files.runs.map { Self.runs($0, calendar: calendar) } }
            }
            self?.finish(next, days: days.filter { $0.key < civil }, kinds: readsWork ? kinds : kinds.subtracting([.work]))
        }
    }
    private func finish(_ next: Reading, days: [HabitDay: Slice], kinds: Set<BlockUntilThing.Kind>) {
        task = nil; readAt = source.clock(); slices = days
        let isNew = next != reading || !kinds.isSubset(of: known)
        reading = next; known.formUnion(kinds)
        // A click waits for it: `checkNow` gives it the result.
        if isNew, checkedAt == nil { onChange?() }
    }

    // MARK: The calculation

    nonisolated static func turn(of day: HabitDay, calendar: Calendar) -> Date {
        BlockUntilDay.moment(BlockUntilDay.turn, on: day.start(calendar: calendar), calendar: calendar)
    }
    /// A civil day cut at 4 h, in minutes. What is ahead of `now` is not unseen.
    nonisolated static func slice(_ day: GoalongLocalAnalytics.Day, turn: Date, until now: Date) -> Slice {
        var value = Slice()
        for segment in day.segments {
            let end = min(segment.end, now)
            guard end > segment.start else { continue }
            let night = max(0, min(end, turn).timeIntervalSince(segment.start)) / 60
            let rest = max(0, end.timeIntervalSince(max(segment.start, turn))) / 60
            if segment.kind == .work {
                value.night.value += night; value.day.value += rest
                if let app = segment.bundleIdentifier { value.places.apps.insert(app.lowercased()) }
                if let host = segment.host { value.places.hosts.insert(host.lowercased()) }
            } else if !FocusCommitmentRules.isKnown(segment) {
                value.night.unseen += night; value.day.unseen += rest
            }
        }
        // A browser is a place of work only through its sites.
        for segment in day.segments where segment.host != nil { if let app = segment.bundleIdentifier { value.places.apps.remove(app.lowercased()) } }
        return value
    }
    /// Each day of the engine: its own part, and the night after it.
    nonisolated static func work(_ days: [HabitDay: Slice], from first: HabitDay, to last: HabitDay) -> [String: BlockUntilAmount] {
        var all: [String: BlockUntilAmount] = [:], day = first
        while day <= last {
            let own = days[day]?.day ?? .init(), night = days[day + 1]?.night ?? .init()
            all[day.key] = .init(value: own.value + night.value, unseen: own.unseen + night.unseen)
            day = day + 1
        }
        return all
    }
    /// Finished sessions, on the day they started (4 h to 4 h), breaks left out. One counts from 15 minutes, as in Habitudes.
    nonisolated static func sessions(_ all: [FocusSession], now: Date, calendar: Calendar) -> (counts: [String: BlockUntilAmount], minutes: [String: BlockUntilAmount]) {
        var counts: [String: BlockUntilAmount] = [:], minutes: [String: BlockUntilAmount] = [:], seen = Set<UUID>()
        for session in all where session.endedAt.map({ $0 <= now }) == true && seen.insert(session.id).inserted {
            let day = BlockUntilDay.key(BlockUntilDay.civil(at: session.startedAt, calendar: calendar), calendar: calendar)
            let seconds = FocusMeasurement.unionSeconds(FocusMeasurement.workIntervals(session, until: now))
            minutes[day, default: .init()].value += seconds / 60
            if seconds >= 900 { counts[day, default: .init()].value += 1 }
        }
        return (counts, minutes)
    }
    nonisolated static func runs(_ all: [TrainingRun], calendar: Calendar) -> [String: BlockUntilAmount] {
        all.filter(\.finished).reduce(into: [:]) { days, run in
            days[BlockUntilDay.key(BlockUntilDay.civil(at: run.startedAt, calendar: calendar), calendar: calendar), default: .init()].value += 1
        }
    }
}

extension UntilMeasures.Source {
    private struct Damaged: Error {}
    /// The same readings as Habitudes, Concentration and Entraînement. Nothing leaves the Mac.
    static let standard = Self(
        work: { day, verdicts in try await GoalongAnalyticsReader.shared.focusDay(day.start(), verdicts: verdicts) },
        sessions: { try FocusStore.standard.sessions($0.key) },
        runs: {
            let url = AppPaths.applicationSupportDirectory.appendingPathComponent("Training", isDirectory: true).appendingPathComponent("runs.json")
            switch KeptJSONFile<TrainingRuns>(url: url).load() {
            case .missing: return []
            case .value(let value): return value.runs
            case .damaged: throw Damaged()
            }
        },
        verdicts: { GoalongWorkStore.shared.verdicts },
        stopped: {
            if GoalongGlobalPause.load().blocksActivity { return .paused }
            return GoalongCapabilityConsentStore.shared.isEnabled(.localComputerHistory) ? nil : .recordingOff
        },
        hasDefinition: { GoalongWorkStore.shared.definition.hasWorkCriteria },
        clock: { GoalongToday.now })
}
#endif
