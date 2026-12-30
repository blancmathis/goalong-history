#if os(macOS)
import Combine
import Foundation
import LocalHistoryCore

/// Which time counts for which goal, and its file. It belongs to the goals: `GoalsCenter.time`.
@MainActor final class GoalTimeCenter: ObservableObject {
    @Published private(set) var rules = GoalTimeRules()
    /// The file was damaged, or cannot be written: said where one chooses and where one reads.
    @Published private(set) var notice: String?
    /// True while the file belongs to a later version, or could not be read: nothing is written.
    private(set) var isReadOnly = false
    private(set) var book = GoalTimeBook()
    private let store: PageFileStore<GoalTimeBook>
    private let clock: () -> Date
    var now: Date { clock() }
    private static let unsaved = "Goalong n’a pas pu enregistrer pour quel objectif ce temps compte. Rien n’a changé ; réessaie."

    init(store: PageFileStore<GoalTimeBook>, clock: @escaping () -> Date) {
        self.store = store; self.clock = clock
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier du temps des objectifs était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier du temps des objectifs était abîmé. Il est gardé à côté. Tes mesures sont intactes ; redis pour quel objectif elles comptent."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<GoalTimeBook>.Failure == .newer
                ? "Le temps des objectifs a été écrit par une version plus récente de Goalong. Mets Goalong à jour pour le voir."
                : "Goalong n’a pas pu lire le temps des objectifs. Le fichier n’a pas été touché."
        }
        rules = GoalTimeRules(book)
    }

    /// False: nothing was saved, and the page says it.
    @discardableResult func change(_ edit: (inout GoalTimeBook) -> Void) -> Bool {
        guard !isReadOnly else { return false }
        var next = book
        edit(&next)
        guard next != book else { return true }
        do { try store.save(next) } catch { notice = Self.unsaved; return false }
        if notice == Self.unsaved { notice = nil }
        show(next)
        return true
    }

    /// A goal stopped, or goes on. It holds here even when the disk refuses it: the goal itself says the same at the next start.
    func follow(_ goals: [Goal]) {
        guard !isReadOnly else { return }
        var next = book
        next.follow(goals, now: clock())
        guard next != book else { return }
        try? store.save(next)
        show(next)
    }
    func renameTask(_ old: String, to new: String) { change { $0.renameTask(old, to: new) } }

    private func show(_ next: GoalTimeBook) { book = next; rules = GoalTimeRules(next) }
}

/// The days of a goal, through the reader and the caches of the Journal: a few days, never the weeks before.
actor GoalTimeReader {
    private let analytics: GoalongAnalyticsReader
    init(analytics: GoalongAnalyticsReader) { self.analytics = analytics }

    func days(_ dates: [HabitDay], verdicts: GoalongWorkVerdicts, rules: GoalTimeRules) async throws -> [GoalTimeDay] {
        try await read(dates, verdicts: verdicts) { GoalTimeDay($0, date: $1, rules: rules) }
    }
    /// Each day reduced at once to what the caller needs of it.
    func read<Value: Sendable>(_ dates: [HabitDay], verdicts: GoalongWorkVerdicts,
                               _ reduce: @Sendable (GoalongLocalAnalytics.Day, HabitDay) -> Value) async throws -> [Value] {
        var values: [Value] = []
        for date in dates {
            try Task.checkCancellation()
            values.append(reduce(try await analytics.focusDay(date.start(), verdicts: verdicts), date))
        }
        return values
    }
}

/// What the card « Temps » of one goal shows, or the totals of the two sides in the list. What is on screen stays there while it is read again.
@MainActor final class GoalTimeModel: ObservableObject {
    @Published private(set) var summary: GoalTimeSummary?
    /// The last seven days of each side that has an answer.
    @Published private(set) var sides: [GoalSide: GoalTimeSummary] = [:]
    /// All of the recording is suspended: nothing is read.
    @Published private(set) var suspended = false
    @Published private(set) var failed = false
    /// Reads running, and reads ended (the gallery waits for them).
    private(set) static var inFlight = 0
    private(set) static var settled = 0

    private let reader: GoalTimeReader
    private var operation = 0
    init(reader: GoalongAnalyticsReader) { self.reader = GoalTimeReader(analytics: reader) }

    func load(_ days: [HabitDay], goals: Set<UUID>, today: HabitDay, verdicts: GoalongWorkVerdicts, rules: GoalTimeRules) async {
        await read(days, verdicts: verdicts, rules: rules) { read in
            let next = GoalTimeSummary(read, goals: goals, today: today)
            if self.summary != next { self.summary = next }
        }
    }
    func load(_ days: [HabitDay], sides: [GoalSide: Set<UUID>], today: HabitDay, verdicts: GoalongWorkVerdicts, rules: GoalTimeRules) async {
        await read(days, verdicts: verdicts, rules: rules) { read in
            let next = sides.mapValues { GoalTimeSummary(read, goals: $0, today: today) }
            if self.sides != next { self.sides = next }
        }
    }

    private func read(_ days: [HabitDay], verdicts: GoalongWorkVerdicts, rules: GoalTimeRules, show: ([GoalTimeDay]) -> Void) async {
        operation += 1
        let id = operation
        Self.inFlight += 1
        defer { Self.inFlight -= 1; Self.settled += 1 }
        do {
            let read = try await reader.days(days, verdicts: verdicts, rules: rules)
            guard id == operation, !Task.isCancelled else { return }
            show(read)
            if suspended { suspended = false }
            if failed { failed = false }
        } catch is CancellationError {
            return
        } catch GoalongGlobalPause.PauseError.active, GoalongGlobalPause.PauseError.unreadable {
            if id == operation { suspended = true; failed = false }
        } catch {
            if id == operation { failed = true }
        }
    }
}
#endif
