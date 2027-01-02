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
    /// The day as the sheet « Classer » reads it. Nil when nothing is left that an application or a site can answer for.
    let toClassify: GoalongTrendDay?

    init(_ day: GoalongLocalAnalytics.Day) {
        date = day.date
        blocks = GoalongDayBlocks(day)
        work = day.seconds(.work); other = day.seconds(.other); unclassified = day.seconds(.unclassified)
        eventCount = day.eventCount
        isIncomplete = day.state == .incomplete
        hasDetail = day.origin == .journal && day.hasDetailedSource
        let trend = unclassified >= 60 ? GoalongTrendDay(day) : nil
        toClassify = trend.flatMap { JournalClassify([$0]).places.isEmpty ? nil : $0 }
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
        if let host, !host.isEmpty {
            if newTabs.contains(host.lowercased()) { return "Nouvel onglet" }
            if host.lowercased() == "profile-picker" { return "Choix du profil" }
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return GoalongActivityPresentation.displayName(application ?? "")
    }
    static func name(_ place: GoalongDayBlocks.Place) -> String { name(application: place.application, host: place.host) }

    /// The inner page of a browser is not a site.
    private static let newTabs: Set<String> = ["newtab", "new-tab-page", "new-tab-page-third-party"]

    static func title(_ block: GoalongDayBlocks.Block) -> String {
        if block.isMixed { return "Divers" }
        if let task = block.task?.trimmingCharacters(in: .whitespacesAndNewlines), !task.isEmpty { return task }
        return block.places.first.map(name) ?? GoalongActivityPresentation.displayName("")
    }
    /// One application or site names the row: its icon and its window title are on the first line.
    static func isOnePlace(_ block: GoalongDayBlocks.Block) -> Bool { !block.isMixed && block.task == nil && block.places.count == 1 }

    /// A window title that only repeats the name beside it says nothing.
    static func windowTitle(_ title: String?, besides name: String, application: String? = nil, host: String? = nil) -> String? {
        guard let title = title.map({ JournalWindowTitle.clean($0, application: application, host: host) }), !title.isEmpty,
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

    /// What is said at the end of today’s rows. Without an access macOS still names the application in front: the journal
    /// goes on, and only a journal that really stopped is said to be off.
    static func ongoing(_ issue: GoalongRecordingStateNotice.Kind?, journalStopped: Bool) -> GoalongDayBlocks.GapKind? {
        switch issue {
        case .paused?: return .paused
        case .off?: return .off
        case .permissions?: return journalStopped ? .off : nil
        case .input?, nil: return nil
        }
    }

    /// What an access taken back by macOS really costs.
    static func missingAccess(titles: Bool) -> (title: String, text: String) {
        titles ? ("Les titres et les sites ne sont plus notés", "Il manque l’accès Accessibilité. Tes apps et leur temps sont encore notés.")
            : ("Il manque un accès à Goalong", "Tes apps sont encore notées, mais une partie de ton activité peut manquer.")
    }
    static func missesTitles(_ runtime: RuntimePresentation) -> Bool {
        !runtime.accessibilityGranted || runtime.captureHealth?.state == .accessibilityContextUnavailable
    }

    static func date(_ day: Date, now: Date, calendar: Calendar = .current) -> String {
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        return HomeDate.text(day, sameYear ? "EEEE d MMMM" : "EEEE d MMMM yyyy", calendar)
    }

    /// The filter behind the loupe: the words of one day, never another one.
    static func matches(_ row: GoalongDayBlocks.Row, _ raw: String, titles: [String: String]) -> Bool { found(row, raw, titles: titles) != nil }
    /// The row with only the windows that match: what is shown, opened and counted is what was asked for.
    static func found(_ row: GoalongDayBlocks.Row, _ raw: String, titles: [String: String]) -> GoalongDayBlocks.Row? {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return row }
        guard let block = row.block else { return nil }
        if let kept = block.keeping({ matches($0, query, titles: titles) }) { return .block(kept) }
        // « Divers » is only the name of the row.
        return title(block).localizedStandardContains(query) ? row : nil
    }
    private static func matches(_ visit: GoalongDayBlocks.Visit, _ query: String, titles: [String: String]) -> Bool {
        let name = name(application: visit.application, host: visit.host)
        let title = windowTitle(visit.contextKey.flatMap { titles[$0] }, besides: "", application: visit.application, host: visit.host)
        return [name, visit.application, visit.host, visit.task, title].contains { $0?.localizedStandardContains(query) == true }
    }
}

/// A window title without what the browser adds to it: its name, its profile, its memory warning. For the screen only: the
/// journal keeps the title it read.
enum JournalWindowTitle {
    private static let browsers = "Google Chrome(?: (?:Beta|Dev|Canary))?|Chromium|Brave(?: Browser)?|Microsoft\u{200B}? Edge|Mozilla Firefox|Firefox|Safari|Vivaldi|Opera|Arc|Aside"
    private static let memory = "(?:^|\\s[-–—]\\s)(?:High memory usage|Utilisation (?:élevée de (?:la )?mémoire|(?:de (?:la )?)?mémoire élevée))(?:\\s?[-–—:]\\s?[0-9.,]+\\s?[KMG][Bo])?"
    private static let suffix = "(?:^|\\s[-–—]\\s)(?:" + browsers + ")(?:\\s[-–—]\\s[^–—]{1,40})?$"

    static func clean(_ raw: String, application: String?, host: String?) -> String {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let isBrowser = host?.isEmpty == false || application?.range(of: "^(?:" + browsers + ")", options: .regularExpression) != nil
        guard isBrowser else { return title }
        title = title.replacingOccurrences(of: suffix, with: "", options: .regularExpression)
        return title.replacingOccurrences(of: memory, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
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
