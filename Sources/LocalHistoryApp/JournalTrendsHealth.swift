#if os(macOS)
import Combine
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI

/// One day of the Apple Santé import, reduced to what a trend needs.
struct JournalHealthDay: Equatable, Sendable {
    let date: Date
    /// The import counts sleep per civil day, cut at midnight, and keeps no hour: a night cannot be put on its morning.
    var sleep: TimeInterval?
    /// Under it, the day only holds the hour before midnight of the next night: shown, but out of the means.
    static let shortestNight: TimeInterval = 2 * 3_600
    var steps: Double?
    /// Resting heart rate, in beats per minute.
    var pulse: Double?
    var workouts = 0

    /// The same figures as the other pages (`GoalongHealthSource`), and the resting pulse they do not show.
    static func decode(_ data: Data, date: Date) throws -> JournalHealthDay {
        let lane = try GoalongHealthSource.decode(data)
        let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let day = (envelope?["days"] as? [[String: Any]])?.first
        let metrics = (day?["health"] as? [String: Any])?["metrics"] as? [[String: Any]] ?? []
        let pulse = metrics.first { $0["key"] as? String == "restingHeartRateBPM" }?["value"] as? Double
        // Imported before its end: its sleep and its steps would be too small for a mean.
        let isWhole = (day?["telemetry"] as? [String: Any])?["state"] as? String != "in-progress"
        return JournalHealthDay(date: date, sleep: isWhole ? lane.sleepSeconds.flatMap { $0 > 0 ? $0 : nil } : nil, steps: isWhole ? lane.steps : nil,
                                pulse: pulse.flatMap { $0 > 0 ? $0 : nil }, workouts: lane.workoutCount)
    }
}

/// Reads the imported days of the last twelve months, one small file each. Creates nothing.
actor JournalHealthReader {
    struct Result: Equatable, Sendable {
        var days: [JournalHealthDay] = []
        /// Files that could not be read: they are said, never counted as zero.
        var unreadable = 0
    }
    private struct Held { let stamp: String; let day: JournalHealthDay? }
    private let root: URL
    private var held: [String: Held] = [:]
    /// Files read from the disk, for the tests.
    private(set) var reads = 0

    init(root: URL) { self.root = root }

    func read(now: Date, calendar: Calendar) throws -> Result {
        let pause = try GoalongGlobalPause.admit(in: root)
        guard let first = GoalongTrends.monthStarts(count: JournalTrendsModel.span, now: now, calendar: calendar).first else { return Result() }
        // No folder: nothing was ever imported.
        let keys = (try? GoalongHealthArchive.dates(root: root)) ?? []
        var result = Result(), kept: [String: Held] = [:]
        for key in keys.sorted() {
            try Task.checkCancellation()
            guard let date = GoalongDayParser.date(key, timeZone: calendar.timeZone), date >= first, date <= now else { continue }
            let stamp = stamp(key)
            let value: Held
            if let before = held[key], before.stamp == stamp { value = before } else {
                reads += 1
                value = autoreleasepool {
                    Held(stamp: stamp, day: (try? GoalongHealthArchive.read(day: key, root: root)).flatMap { try? JournalHealthDay.decode($0, date: date) })
                }
            }
            kept[key] = value
            if let day = value.day { result.days.append(day) } else { result.unreadable += 1 }
        }
        try GoalongGlobalPause.revalidate(pause, in: root)
        held = kept
        return result
    }
    private func stamp(_ key: String) -> String {
        let values = try? root.appendingPathComponent("health/" + key + ".json")
            .resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey])
        return "\(values?.fileResourceIdentifier as Any)|\(values?.fileSize ?? -1)|\(values?.contentModificationDate as Any)"
    }
}

/// What the subjects « Sommeil » and « Santé » draw from.
@MainActor final class JournalHealthModel: ObservableObject {
    @Published private(set) var days: [JournalHealthDay] = []
    @Published private(set) var unreadable = 0
    /// Reads running (the gallery waits for 0).
    private(set) static var inFlight = 0
    private let reader: JournalHealthReader
    private var operation = 0
    init(reader: JournalHealthReader) { self.reader = reader }

    var isImported: Bool { !days.isEmpty }

    func load(now: Date, calendar: Calendar = .current) async {
        operation += 1
        let id = operation
        Self.inFlight += 1
        defer { Self.inFlight -= 1 }
        // Suspended or cancelled: what is on screen stays.
        guard let result = try? await reader.read(now: now, calendar: calendar), id == operation, !Task.isCancelled else { return }
        if days != result.days { days = result.days }
        if unreadable != result.unreadable { unreadable = result.unreadable }
    }
}

/// The answers to « Questions du soir » that say how a day went.
struct JournalEvening: Equatable {
    let date: Date
    /// Out of 5.
    var energy: Int?
    var day: Int?
    var moved: String?

    static func all(_ book: CheckinBook, calendar: Calendar = .current) -> [JournalEvening] {
        func scale(_ answer: CheckinAnswer?) -> Int? { if case .scale(let value)? = answer { return value }; return nil }
        func text(_ answer: CheckinAnswer?) -> String? { if case .text(let value)? = answer { return value }; return nil }
        var days: [Date: JournalEvening] = [:]
        for record in book.records where record.kind == .evening {
            guard let date = GoalongDayParser.date(record.day.key, timeZone: calendar.timeZone) else { continue }
            let value = JournalEvening(date: date, energy: scale(record.answers["energy"]), day: scale(record.answers["day"]), moved: text(record.answers["moved"]))
            if value.energy != nil || value.day != nil || value.moved != nil { days[date] = value }
        }
        return days.values.sorted { $0.date < $1.date }
    }
}
#endif
