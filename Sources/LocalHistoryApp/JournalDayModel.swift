#if os(macOS)
import Combine
import Foundation
import LocalHistoryCore

/// One day as Journal shows it: the rows (LocalHistoryCore), its totals, and what the Mac still knows of it.
struct JournalDay: Equatable, Sendable {
    let date: Date
    let blocks: GoalongDayBlocks
    let work: TimeInterval
    let other: TimeInterval
    let unclassified: TimeInterval
    let eventCount: Int
    /// The day was read only in part.
    let isIncomplete: Bool
    /// The windows of the day are still on this Mac (an old day keeps only its summary).
    let hasDetail: Bool

    init(_ day: GoalongLocalAnalytics.Day) {
        date = day.date
        blocks = GoalongDayBlocks(day)
        work = day.seconds(.work); other = day.seconds(.other); unclassified = day.seconds(.unclassified)
        eventCount = day.eventCount
        isIncomplete = day.state == .incomplete
        hasDetail = day.origin == .journal && day.hasDetailedSource
    }

    var isEmpty: Bool { blocks.rows.isEmpty }
    var contextKeys: Set<String> { Set(blocks.blocks.flatMap { $0.visits.compactMap(\.contextKey) }) }

    /// Work, outside work, to classify: only what the day has.
    var totals: [(kind: GoalongLocalAnalytics.Kind, seconds: TimeInterval)] {
        [(GoalongLocalAnalytics.Kind.work, work), (.other, other), (.unclassified, unclassified)].filter { $0.1 > 0 }.map { (kind: $0.0, seconds: $0.1) }
    }
}

/// The words of a row. Pure, tested: nothing here comes from anywhere but the measures.
enum JournalText {
    static func kind(_ kind: GoalongLocalAnalytics.Kind) -> String {
        switch kind {
        case .work: return "Travail"
        case .other: return "Hors travail"
        default: return "À classer"
        }
    }
    static func range(_ start: Date, _ end: Date) -> String { "\(GoalongUIFormat.time(start)) – \(GoalongUIFormat.time(end))" }

    static func name(application: String?, host: String?) -> String {
        if let host, !host.isEmpty { return host }
        return GoalongActivityPresentation.displayName(application ?? "")
    }
    static func name(_ place: GoalongDayBlocks.Place) -> String { name(application: place.application, host: place.host) }

    static func title(_ block: GoalongDayBlocks.Block) -> String {
        if block.isMixed { return "Divers" }
        if let task = block.task?.trimmingCharacters(in: .whitespacesAndNewlines), !task.isEmpty { return task }
        return block.places.first.map(name) ?? GoalongActivityPresentation.displayName("")
    }
    /// One application or site names the row: its icon and its window title are on the first line.
    static func isOnePlace(_ block: GoalongDayBlocks.Block) -> Bool { !block.isMixed && block.task == nil && block.places.count == 1 }

    /// A window title that only repeats the name beside it says nothing.
    static func windowTitle(_ title: String?, besides name: String) -> String? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              title.caseInsensitiveCompare(name) != .orderedSame else { return nil }
        return title
    }

    /// « Discord ×3 · 3 min »
    static func detour(_ place: GoalongDayBlocks.Place) -> String {
        let duration = DashboardFormatters.duration(seconds: place.seconds)
        return place.count > 1 ? "\(name(place)) ×\(place.count) · \(duration)" : "\(name(place)) \(duration)"
    }
    /// A detour is an interruption when all of it is outside work; else nobody said so.
    static func detours(_ places: [GoalongDayBlocks.Place]) -> String {
        places.allSatisfy { $0.kind == .other } ? "Interruptions" : "Autre temps"
    }

    static func gap(_ kind: GoalongDayBlocks.GapKind, ongoing: Bool = false) -> String {
        switch kind {
        case .away: return "Hors écran"
        case .hidden: return "Privé"
        case .paused: return "Enregistrement en pause"
        case .off: return ongoing ? "L’enregistrement est coupé" : "L’enregistrement était coupé"
        }
    }

    static func date(_ day: Date, now: Date, calendar: Calendar = .current) -> String {
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        return HomeDate.text(day, sameYear ? "EEEE d MMMM" : "EEEE d MMMM yyyy", calendar)
    }

    /// The filter behind the loupe: the words of one day, never another one.
    static func matches(_ row: GoalongDayBlocks.Row, _ raw: String, titles: [String: String]) -> Bool {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        guard let block = row.block else { return false }
        if title(block).localizedStandardContains(query) { return true }
        return block.visits.contains { visit in
            [visit.application, visit.host, visit.task, visit.contextKey.flatMap { titles[$0] }]
                .contains { $0?.localizedStandardContains(query) == true }
        }
    }
}

/// What Journal › Jour shows: its own read of one day (same reader as the other pages), turned into rows off the main
/// thread, and the window titles read from the Mac's journal. It writes nothing.
@MainActor final class JournalDayModel: ObservableObject {
    let analytics: GoalongAnalyticsModel
    @Published private(set) var day: JournalDay?
    @Published private(set) var titles: [String: String] = [:]
    @Published private(set) var paused = false
    @Published private(set) var readError: String?
    /// Days being built and titles being read (the gallery waits for them).
    private(set) static var inFlight = 0

    private var subscriptions = Set<AnyCancellable>()
    private var build = 0
    private var titlesDay: Date?
    /// Asked and not found: a window without a title is not asked again.
    private var asked: Set<String> = []
    private var titlesToken: GoalongWorkStateModel.LoadToken?
    private var lastTitlesRead = Date.distantPast

    init(reader: GoalongAnalyticsReader) {
        analytics = GoalongAnalyticsModel(reader: reader)
        analytics.$payload.sink { [weak self] in self?.rebuild($0) }.store(in: &subscriptions)
        analytics.$paused.removeDuplicates().sink { [weak self] in self?.paused = $0 }.store(in: &subscriptions)
        analytics.$error.removeDuplicates().sink { [weak self] in self?.readError = $0 }.store(in: &subscriptions)
    }

    func day(on date: Date) -> JournalDay? {
        guard let day, Calendar.current.isDate(day.date, inSameDayAs: date) else { return nil }
        return day
    }

    private func rebuild(_ payload: GoalongAnalyticsPayload?) {
        build += 1
        let id = build
        guard let source = payload?.current.days.last else { return }
        Self.inFlight += 1
        Task { [weak self] in
            let value = await Task.detached(priority: .userInitiated) { JournalDay(source) }.value
            Self.inFlight -= 1
            guard let self, id == self.build, self.day != value else { return }
            self.day = value
        }
    }

    /// The titles of the windows shown, once per day, then only when a window without a title appears.
    func readTitles(root: URL = AppPaths.applicationSupportDirectory) {
        guard let day, day.hasDetail, !paused else { return }
        let keys = day.contextKeys
        if titlesDay != day.date {
            titlesToken?.cancel()
            titlesDay = day.date; titles = [:]; asked = []; lastTitlesRead = .distantPast
        }
        guard !keys.subtracting(asked).isEmpty, Date().throttleElapsed(since: lastTitlesRead) >= 60 else { return }
        lastTitlesRead = Date()
        titlesToken?.cancel()
        let token = GoalongWorkStateModel.LoadToken(), date = day.date
        titlesToken = token
        Self.inFlight += 1
        Task { [weak self] in
            let found: [String: String]? = await withCheckedContinuation { continuation in
                GoalongWorkStateModel.readQueue.async {
                    let observation = GoalongWorkClassification.observe(root: root, day: date, shouldContinue: { !token.isCancelled })
                    continuation.resume(returning: observation?.labels.compactMapValues(\.title))
                }
            }
            Self.inFlight -= 1
            guard let self, !token.isCancelled, self.titlesDay == date, !self.paused, let found else { return }
            self.asked.formUnion(keys)
            if self.titles != found { self.titles = found }
        }
    }
}
#endif
