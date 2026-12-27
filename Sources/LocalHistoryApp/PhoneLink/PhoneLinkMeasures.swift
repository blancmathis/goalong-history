#if os(macOS)
import Foundation
import LocalHistoryCore

/// T-mobile D3: where the measured pages of the v2 read. The same readers and centers as the Mac's pages; the window may
/// be closed. Tests put their own.
struct PhoneLinkMeasureSources {
    /// How old a measure may be before a phone's question reads it again.
    static let freshness: TimeInterval = 60

    var days: GoalongAnalyticsReader = .shared
    var trends = GoalongTrendsReader(analytics: .shared)
    var verdicts: @MainActor () -> GoalongWorkVerdicts = { GoalongWorkStore.shared.verdicts }
    var habits: @MainActor () -> HabitsCenter = { HabitsCenter.current }
    var routines: @MainActor () -> RoutinesCenter = { RoutinesCenter.current }
    var training: @MainActor () -> TrainingStore = { TrainingStore.shared }
    /// The folder of the day plans.
    var plans: @MainActor () -> URL = { FocusStore.standard.directory }
    var agenda: GoalongCalendarSource = .shared
    var readsAgenda: @MainActor () -> Bool = { CalendarModel.readsAgenda() }
    /// The readers count the days in this calendar.
    var calendar: () -> Calendar = { .current }
    /// How long an answer waits for a read that began, before it says `reading`.
    var patience: Duration = .milliseconds(700)
}

/// What one phone asks of a page, with what the member lets it have.
struct PhoneLinkAsk {
    let query: [String: String]
    let sharing: PhoneLinkSharing
    /// False for the tags of `/v2/now`: the reads start, nobody waits for them.
    let waits: Bool

    /// A parameter that is a whole number of this list, `standard` when absent.
    func number(_ name: String, _ standard: Int, in allowed: (Int) -> Bool) throws -> Int {
        guard let text = query[name] else { return standard }
        guard let value = Int(text), allowed(value) else { throw PhoneLinkRefusal(.badRequest, "Paramètre \(name) invalide.") }
        return value
    }
    func day(_ name: String, _ standard: HabitDay, in allowed: ClosedRange<Int>) throws -> HabitDay {
        guard let text = query[name] else { return standard }
        guard let value = HabitDay(key: text), allowed.contains(value - standard) else { throw PhoneLinkRefusal(.badRequest, "Paramètre \(name) invalide.") }
        return value
    }
}

/// A page made of measures: it takes time the first time, and some of it may need another right than the page's own.
@MainActor protocol PhoneLinkMeasuredPage: PhoneLinkV2Page {
    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto
}
extension PhoneLinkMeasuredPage {
    /// Without a phone: what needs no right but the page's own.
    func photo(_ query: [String: String]) async throws -> PhoneLinkPhoto {
        try await photo(PhoneLinkAsk(query: query, sharing: PhoneLinkSharing(allowedAt: .distantPast, journal: right == .journal, checkins: false, health: false), waits: true))
    }
}

/// Measures kept in memory, by what was asked. Nothing runs by itself: a read starts when a phone asks and the measure is
/// older than a minute, or was read before a change. The reads are the caller's, off the main thread.
@MainActor final class PhoneLinkReading<Key: Hashable & Sendable, Value: Sendable> {
    enum Failure: Equatable { case paused, unreadable }
    struct Answer {
        var value: Value?
        /// The hour of `value`.
        var at: Date?
        /// A read is under way and nothing else can be said, or the answer waited for it in vain.
        var isReading = false
        var failure: Failure?
    }
    /// Shows a part of a first read; the rest follows.
    typealias Publish = @Sendable (Value) async -> Void
    typealias Read = @Sendable (Publish) async throws -> Value

    private struct Held {
        var value: Value?
        var failure: Failure?
        let at: Date
        let generation: Int
        let admission: DerivedHistoryWriteBarrier.Admission
        /// False while a first read goes on.
        var isWhole = true
        var use = 0
    }
    private let clock: () -> Date
    private let patience: Duration
    private let limit: Int
    private let freshness: TimeInterval
    private var held: [Key: Held] = [:]
    private var running: Set<Key> = []
    private var waiting: [UUID: (key: Key, go: CheckedContinuation<Void, Never>)] = [:]
    private var generation = 0
    private var uses = 0
    /// Reads started, for the tests.
    private(set) var reads = 0

    /// `freshness` 0: small files, read at each question; the last ones answer who does not wait.
    init(clock: @escaping () -> Date, patience: Duration, limit: Int = 8, freshness: TimeInterval = PhoneLinkMeasureSources.freshness) {
        self.clock = clock; self.patience = patience; self.limit = limit; self.freshness = freshness
    }

    /// Something these measures depend on changed: the next question reads again.
    func expire() { generation += 1 }

    func answer(_ key: Key, waits: Bool, read: @escaping Read) async -> Answer {
        drop()
        let old = held[key]
        if old.map({ $0.isWhole && $0.generation == generation && clock().throttleElapsed(since: $0.at) < freshness }) != true {
            start(key, read)
            if waits, running.contains(key) { await wait(key); drop() }
        }
        let isRunning = running.contains(key)
        guard var now = held[key] else { return Answer(isReading: true) }
        uses += 1; now.use = uses; held[key] = now
        return Answer(value: now.value, at: now.at, isReading: !now.isWhole || isRunning && waits, failure: now.failure)
    }

    /// What was measured before an erasure is not shown after it.
    private func drop() { held = held.filter { DerivedHistoryWriteBarrier.shared.isCurrent($0.value.admission) } }

    private func start(_ key: Key, _ read: @escaping Read) {
        guard !running.contains(key), let admission = DerivedHistoryWriteBarrier.shared.admission() else { return }
        running.insert(key); reads += 1
        let at = clock(), generation = generation
        Task.detached(priority: .userInitiated) { [weak self] in
            var next = Held(at: at, generation: generation, admission: admission)
            do {
                next.value = try await read { [weak self] part in await self?.show(part, key, Held(value: part, at: at, generation: generation, admission: admission, isWhole: false)) }
            } catch GoalongGlobalPause.PauseError.active, GoalongGlobalPause.PauseError.unreadable { next.failure = .paused
            } catch is CancellationError { await self?.end(key, nil); return
            } catch GoalongGlobalPause.PauseError.changed { await self?.end(key, nil); return
            } catch { next.failure = .unreadable }
            await self?.end(key, next)
        }
    }
    private func show(_ part: Value, _ key: Key, _ next: Held) {
        // A whole measure stays until the next whole one.
        if held[key]?.isWhole != true || held[key]?.value == nil { held[key] = next }
    }
    private func end(_ key: Key, _ next: Held?) {
        running.remove(key)
        if var next {
            // A file that cannot be read once: the last figures stay, with their hour.
            if next.failure == .unreadable, let value = held[key]?.value {
                next = Held(value: value, failure: .unreadable, at: next.at, generation: next.generation, admission: next.admission)
            }
            uses += 1; next.use = uses; held[key] = next
        }
        while held.count > limit, let oldest = held.filter({ !running.contains($0.key) }).min(by: { $0.value.use < $1.value.use })?.key { held[oldest] = nil }
        for (id, one) in waiting where one.key == key { waiting[id] = nil; one.go.resume() }
    }
    private func wait(_ key: Key) async {
        let id = UUID(), patience = patience
        await withCheckedContinuation { go in
            waiting[id] = (key, go)
            Task { [weak self] in
                try? await Task.sleep(for: patience)
                self?.waiting.removeValue(forKey: id)?.go.resume()
            }
        }
    }
}

/// With the window closed nobody asks for the measures of the habits, nor turns their day at midnight: once a minute at
/// most, when a phone looks.
@MainActor struct PhoneLinkHabitsAsk {
    private var askedAt: Date?
    mutating func ask(_ habits: HabitsCenter, _ now: Date) {
        guard askedAt.map({ now.throttleElapsed(since: $0) >= PhoneLinkMeasureSources.freshness }) ?? true || habits.rules.today != HabitDay(now) else { return }
        askedAt = now
        habits.refresh()
    }
    /// Measured habits not read yet, or not since the day turned: their marks would say « not measured ».
    static func isWaiting(_ habits: HabitsCenter) -> Bool {
        let measures = habits.rules.measures, isRead = measures.isLoaded && measures.first == habits.rules.today - (HabitsCenter.window - 1)
        return !habits.isReadOnly && !isRead && habits.habits.contains { $0.kind != .simple }
    }
}

/// The parts the pages share.
enum PhoneLinkMeasures {
    /// The routines as they stand. Not `RoutinesCenter.refresh`: it closes a place left yesterday, and a phone that looks writes nothing.
    @MainActor static func routines(_ center: RoutinesCenter, _ now: Date) -> RoutineRules {
        let moment = RoutinesCenter.moment(now)
        return RoutineRules(book: center.book, today: moment.day, minute: moment.minute)
    }
    static let titleLimit = 140
    static func title(_ text: String) -> String { String(text.prefix(titleLimit)) }
    /// Whole seconds.
    static func seconds(_ value: TimeInterval) -> Int { Int(value.rounded()) }
    static func minute(_ date: Date, _ calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
    static func mark(_ mark: HabitMark) -> Any {
        switch mark {
        case .rest: return "rest"
        case .ahead: return "ahead"
        case .done: return "done"
        case .part(let share): return ["m": "part", "share": PhoneLinkJSON.number((share * 100).rounded(.down) / 100)] as [String: Any]
        case .missed: return "missed"
        case .open: return "open"
        case .unmeasured: return "unmeasured"
        }
    }
    /// An application or a site: never an address, never a window.
    static func place(site host: String?, application: String?, bundle: String?) -> [String: Any] {
        if let host, !host.isEmpty { return ["kind": "site", "key": host, "name": host] }
        // Without a name the phone says it in its language.
        let name = application.map(GoalongActivityPresentation.displayName).flatMap { $0 == GoalongActivityPresentation.displayName("") ? nil : title($0) }
        return ["kind": "app", "key": PhoneLinkJSON.orNull(bundle), "name": PhoneLinkJSON.orNull(name)]
    }
    /// Lists with a daily time, to the minute, as `/v2/goals` gives them.
    static func limits(_ values: [HomeLimit]) -> [[String: Any]] {
        values.map { ["listId": $0.list.id.uuidString, "name": $0.list.name, "used": Int(($0.used / 60).rounded(.down)) * 60, "limit": Int($0.limit)] }
    }
}
#endif
