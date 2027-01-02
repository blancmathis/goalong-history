#if os(macOS)
import Foundation
import LocalHistoryCore

/// T-mobile D3: `GET /v2/journal?day=`. The rows of the Mac's Journal › Jour (`JournalDay`, `GoalongDayBlocks`): hours,
/// applications, sites and tasks. Never a window title, a page address or a typed text.
@MainActor final class PhoneLinkJournalPage: PhoneLinkV2Page {
    let name = "journal"
    let right = PhoneLinkRight.journal
    static let maximumBytes = 256 * 1024
    static let rowLimit = 400
    static let placeLimit = 5
    static let window = -3_660...0

    let environment: PhoneLinkService.Environment
    var sources: PhoneLinkMeasureSources { environment.measures }
    struct Measured: Sendable {
        let day: JournalDay
        /// False: no trace of this day, not a day at zero.
        let isMeasured: Bool
    }
    private let days: PhoneLinkReading<HabitDay, Measured>
    /// The window titles of a day, read for a correction only.
    let titles: PhoneLinkReading<HabitDay, [String: String]>
    private var verdicts: GoalongWorkVerdicts?

    init(_ environment: PhoneLinkService.Environment) {
        self.environment = environment
        days = PhoneLinkReading(clock: environment.wallClock, patience: environment.measures.patience, limit: 4)
        titles = PhoneLinkReading(clock: environment.wallClock, patience: .seconds(3), limit: 1)
    }

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
        let now = environment.wallClock(), calendar = sources.calendar(), today = HabitDay(now, calendar: calendar)
        let day = try ask.day("day", today, in: Self.window)
        let next = sources.verdicts(), work = sources.work()
        let habits = environment.habits()
        environment.habitsAsk.ask(habits, now)
        let answer = await read(day, next, waits: ask.waits), tasks = Array(work.knownTasks.prefix(Self.taskLimit)).map(PhoneLinkMeasures.title), canCorrect = refusal(now) == nil
        guard let measured = answer.value else {
            let state: PhoneLinkPhoto.State = answer.failure == .paused ? .off : answer.failure == .unreadable ? .error : .reading
            return PhoneLinkPhoto(state, day: day.key, asOf: answer.at ?? now)
        }
        let blocking = environment.blocking(), waitsForHabits = PhoneLinkHabitsAsk.isWaiting(habits)
        let limits = day == today ? blocking.map { HomeLimit.make($0.lists, usage: $0.todayUsage()) } ?? [] : []
        let checkins = ask.sharing.checkins ? environment.now.checkin().records(on: day) : nil
        let rules = habits.isReadOnly ? nil : habits.rules, zone = environment.timeZone()
        return await Task.detached(priority: .userInitiated) {
            var object = Self.object(measured.day, isMeasured: measured.isMeasured, zone)
            object["day"] = day.key
            // For « Compte pour »: the names used most, and false when the Mac would warn first.
            object["tasks"] = tasks; object["canCorrect"] = canCorrect
            object["checkins"] = PhoneLinkJSON.orNull(checkins.map { $0.map(Self.checkin) })
            object["habits"] = PhoneLinkJSON.orNull(rules.map { rules in
                rules.book.habits.filter { !$0.isStopped(on: day) }.map { ["id": $0.id.uuidString, "name": $0.name, "m": PhoneLinkMeasures.mark(rules.mark($0, day)), "session": PhoneLinkHomePage.session($0, rules, day)] as [String: Any] }
            })
            object["limits"] = PhoneLinkMeasures.limits(limits)
            let state: PhoneLinkPhoto.State = answer.isReading || waitsForHabits ? .reading : answer.failure != nil ? .partial : .ready
            return PhoneLinkPhoto(state, day: day.key, asOf: answer.at ?? now, data: PhoneLinkPhoto.fit(object, list: "rows", maximum: Self.maximumBytes))
        }.value
    }

    func read(_ day: HabitDay, _ next: GoalongWorkVerdicts, waits: Bool) async -> PhoneLinkReading<HabitDay, Measured>.Answer {
        let calendar = sources.calendar(), reader = sources.days
        if verdicts != next { verdicts = next; days.expire() }
        return await days.answer(day, waits: waits) { _ in
            let value = try await reader.focusDay(day.start(calendar: calendar), verdicts: next)
            return Measured(day: JournalDay(value), isMeasured: value.state != .noSource)
        }
    }

    nonisolated static func object(_ day: JournalDay, isMeasured: Bool, _ zone: TimeZone) -> [String: Any] {
        func seconds(_ value: TimeInterval) -> Any { isMeasured ? PhoneLinkMeasures.seconds(value) as Any : NSNull() }
        let rows = day.blocks.rows
        var object: [String: Any] = [
            "work": seconds(day.work), "other": seconds(day.other), "unclassified": seconds(day.unclassified),
            "incomplete": day.isIncomplete, "hasDetail": day.hasDetail,
            "rows": rows.prefix(rowLimit).enumerated().map { row($1, id: "r\($0 + 1)", zone) },
            // Its end is the hour of the read: not said, it would change all the time.
            "trailing": PhoneLinkJSON.orNull(day.blocks.trailing.map { ["start": PhoneLinkJSON.iso($0.start, zone), "reason": reason($0.kind)] }),
        ]
        if rows.count > rowLimit { object["truncated"] = true }
        return object
    }
    nonisolated static func row(_ row: GoalongDayBlocks.Row, id: String, _ zone: TimeZone) -> [String: Any] {
        var value: [String: Any] = ["id": id, "start": PhoneLinkJSON.iso(row.start, zone), "end": PhoneLinkJSON.iso(row.end, zone)]
        switch row {
        case .gap(let gap): value["kind"] = "gap"; value["reason"] = reason(gap.kind)
        case .block(let block):
            let places = block.places.prefix(placeLimit).map { place -> [String: Any] in
                var value = PhoneLinkMeasures.place(site: place.host, application: place.application, bundle: place.bundleIdentifier)
                value["seconds"] = PhoneLinkMeasures.seconds(place.seconds)
                return value
            }
            let task = block.task?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            value["kind"] = "block"; value["seconds"] = PhoneLinkMeasures.seconds(block.seconds); value["class"] = kind(block.kind)
            value["mixed"] = block.isMixed; value["places"] = places
            value["rev"] = rev(block, zone); value["canCorrect"] = JournalCount.canChange(block.visits)
            value["task"] = task.isEmpty ? NSNull() : PhoneLinkMeasures.title(task)
            // As `JournalText.title`; « Divers » and an unnamed application are for the phone to say.
            value["title"] = block.isMixed ? NSNull() : task.isEmpty ? places.first?["name"] ?? NSNull() : PhoneLinkMeasures.title(task)
        }
        return value
    }
    nonisolated static func kind(_ kind: GoalongLocalAnalytics.Kind) -> String {
        switch kind {
        case .work: return "work"
        case .other: return "other"
        case .concealed: return "private"
        default: return "unclassified"
        }
    }
    nonisolated private static func reason(_ kind: GoalongDayBlocks.GapKind) -> String {
        switch kind {
        case .away: return "idle"
        case .paused: return "paused"
        case .off: return "off"
        case .hidden: return "private"
        }
    }
    nonisolated private static func checkin(_ record: CheckinRecord) -> [String: Any] {
        ["kind": record.kind.rawValue, "minute": record.minute, "answers": record.answers.filter { id, _ in record.kind.questions.contains { $0.id == id } }.sorted { $0.key < $1.key }.map { id, answer -> [String: Any] in
            switch answer {
            case .scale(let value): return ["id": id, "scale": value]
            case .text(let text): return ["id": id, "text": text]
            case .picks: return ["id": id, "text": answer.words]
            }
        }]
    }
}
#endif
