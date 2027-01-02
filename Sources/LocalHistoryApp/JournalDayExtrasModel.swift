#if os(macOS)
import Foundation
import LocalHistoryCore

/// « Micro ou caméra » of one day: when they were in use, by which application, for how long. A use, never « a meeting ».
struct JournalCalls: Equatable, Sendable {
    struct Moment: Identifiable, Equatable, Sendable {
        /// nil: macOS did not say which application.
        let application: String?
        let bundleIdentifier: String?
        var parts: [DateInterval]
        var microphone: Bool
        var camera: Bool

        var start: Date { parts.map(\.start).min() ?? .distantPast }
        var end: Date { parts.map(\.end).max() ?? .distantPast }
        var seconds: TimeInterval { GoalongSourceIntervals.unionSeconds(parts) }
        var id: String { "\(start.timeIntervalSince1970)|\(bundleIdentifier ?? application ?? "")" }

        fileprivate mutating func add(_ use: GoalongCallInterval) {
            parts.append(DateInterval(start: use.start, end: use.end))
            microphone = microphone || use.microphone
            camera = camera || use.camera
        }
    }
    /// Why there is nothing to list. Never shown as a zero.
    enum Absence: Equatable, Sendable { case off, paused, notMeasured, nothing, unreadable }

    let moments: [Moment]
    /// Two applications at the same time count once.
    let seconds: TimeInterval
    /// Some uses may be missing.
    let isPartial: Bool
    let absence: Absence?

    /// Two uses this close are one moment.
    static let near: TimeInterval = 60
    /// The two devices of one call never stop at the very same second.
    static let edge: TimeInterval = 5

    init(_ lane: GoalongCallLane, isStoppedNow: Bool, isMeasuredDay: Bool) {
        let uses = lane.intervals.filter { $0.end > $0.start }
        moments = Self.moments(uses)
        seconds = GoalongSourceIntervals.unionSeconds(uses.map { DateInterval(start: $0.start, end: $0.end) })
        isPartial = ![.ready, .noData, .disabled].contains(lane.status)
        guard moments.isEmpty else { absence = nil; return }
        switch lane.status {
        case .disabled, .permissionDenied, .unsupported: absence = .off
        case .failed: absence = .unreadable
        case .noData, .partial, .ready: absence = isStoppedNow ? .paused : isMeasuredDay ? .nothing : .notMeasured
        }
    }

    static func moments(_ uses: [GoalongCallInterval]) -> [Moment] {
        let ordered = uses.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        var result: [Moment] = []
        func join(_ use: GoalongCallInterval, _ matches: (Moment) -> Bool) {
            if let index = result.lastIndex(where: { matches($0) && use.start <= $0.end.addingTimeInterval(near) }) { result[index].add(use) }
            else {
                result.append(Moment(application: use.application, bundleIdentifier: use.bundleIdentifier,
                    parts: [DateInterval(start: use.start, end: use.end)], microphone: use.microphone, camera: use.camera))
            }
        }
        func isKnown(_ use: GoalongCallInterval) -> Bool { use.bundleIdentifier != nil || use.application != nil }
        for use in ordered where isKnown(use) {
            join(use) { $0.bundleIdentifier == use.bundleIdentifier && (use.bundleIdentifier != nil || $0.application == use.application) }
        }
        // The camera is known per device, never per application: it joins a moment only when one application had the
        // microphone during all of it. Otherwise it stays a line of its own, without a name.
        for use in ordered where !isKnown(use) {
            let hosts = !use.camera ? [] : result.indices.filter {
                (result[$0].bundleIdentifier != nil || result[$0].application != nil)
                    && use.start >= result[$0].start.addingTimeInterval(-edge) && use.end <= result[$0].end.addingTimeInterval(edge)
                    && result[$0].parts.contains { $0.start < use.end && use.start < $0.end }
            }
            if hosts.count == 1 { result[hosts[0]].add(use) }
            else { join(use) { $0.bundleIdentifier == nil && $0.application == nil } }
        }
        return result.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
    }

    /// Off the main thread: the monitor's own queue is waited for. nil: Goalong is suspended.
    static func read(root: URL, day: Date, isToday: Bool, isStoppedNow: Bool, localEnabled: Bool) -> JournalCalls? {
        guard !GoalongGlobalPause.isPaused(in: root) else { return nil }
        let config = try? RecorderConfig.load(from: root.appendingPathComponent("config.json"))
        let lane = GoalongCallPresenceMonitor.lane(root: root, day: day,
            enabled: localEnabled && config?.effectiveCaptureCallPresence != false, privacy: GoalongPrivacyPolicy.load(in: root))
        let key = GoalongSystemSourceFiles.dayKey(day)
        return JournalCalls(lane, isStoppedNow: isToday && isStoppedNow, isMeasuredDay: isToday || firstDay(root: root).map { key >= $0 } ?? false)
    }

    /// The oldest day with a use still on this Mac. Before it, an empty day proves nothing.
    static func firstDay(root: URL) -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("calls").path)) ?? []
        return names.filter { $0.hasSuffix(".jsonl") && $0.count == 16 }.map { String($0.dropLast(6)) }.min()
    }
}

/// « Mac allumé, sans clavier ni souris » of one day, or why it is not known.
enum JournalQuiet: Equatable, Sendable {
    case time(GoalongQuietTime)
    case notKept, notMeasured, nothing, unreadable

    init(_ value: GoalongQuietTime?) {
        guard let value else { self = .unreadable; return }
        if value.measuredSeconds > 0 { self = .time(value) }
        else { self = value.unmeasuredSeconds > 0 ? .notMeasured : .nothing }
    }
}

/// The words of the two lines. Pure, tested.
enum JournalExtrasText {
    static let calls = "Micro ou caméra"
    static let quiet = "Mac allumé, sans clavier ni souris"

    static func value(_ calls: JournalCalls?) -> String {
        guard let calls else { return "" }
        switch calls.absence {
        case nil: return "\(GoalongUIFormat.count(calls.moments.count, "moment")) · \(DashboardFormatters.duration(seconds: calls.seconds))"
        case .off?: return "Coupé"
        case .paused?: return "En pause"
        case .notMeasured?: return "Pas mesuré"
        case .nothing?: return "Rien d’enregistré"
        case .unreadable?: return "Illisible"
        }
    }
    static func sentence(_ absence: JournalCalls.Absence) -> String {
        switch absence {
        case .off: return "Goalong ne note pas quand le micro ou la caméra servent : ce choix est coupé. Les usages déjà notés restent cachés."
        case .paused: return "Rien d’enregistré aujourd’hui. L’enregistrement est arrêté : si le micro ou la caméra servent, Goalong ne le voit pas."
        case .notMeasured: return "Goalong n’a pas de mesure pour ce jour : il date d’avant, ou son détail n’est plus gardé."
        case .nothing: return "Aucun usage du micro ou de la caméra n’est enregistré pour ce jour."
        case .unreadable: return "Goalong n’a pas pu lire les usages du micro et de la caméra."
        }
    }
    static func name(_ moment: JournalCalls.Moment) -> String {
        (moment.application ?? moment.bundleIdentifier).map(GoalongActivityPresentation.displayName) ?? "App inconnue"
    }
    static func device(_ moment: JournalCalls.Moment) -> String {
        switch (moment.microphone, moment.camera) {
        case (true, true): return "Micro et caméra"
        case (false, true): return "Caméra"
        default: return "Micro"
        }
    }
    static func more(_ count: Int) -> String { count == 1 ? "Voir l’autre moment" : "Voir les \(count) autres moments" }

    /// Not read (everything is suspended): nothing is said.
    static func value(_ quiet: JournalQuiet?, isReading: Bool) -> String {
        switch quiet {
        case nil: return isReading ? "Lecture…" : ""
        case let .time(time)?: return time.seconds > 0 ? DashboardFormatters.duration(seconds: time.seconds) : "Aucun"
        case .notKept?: return "Plus gardé"
        case .notMeasured?: return "Pas mesuré"
        case .nothing?: return "Rien d’enregistré"
        case .unreadable?: return "Illisible"
        }
    }
    static func sentence(_ quiet: JournalQuiet) -> String {
        switch quiet {
        case let .time(time):
            guard time.seconds > 0 else { return "Aucun moment de plus d’une minute sans clavier ni souris." }
            return "Plus d’une minute sans clavier ni souris, sur \(DashboardFormatters.duration(seconds: time.measuredSeconds)) à l’écran. "
                + "Tu peux lire ou réfléchir : ce temps reste compté dans ta journée. Les vidéos et les appels reconnus n’y sont pas."
        case .notKept: return "Le détail de ce jour n’est plus gardé sur ce Mac."
        case .notMeasured: return "Ce jour date d’avant cette mesure."
        case .nothing: return "Rien d’enregistré à l’écran pour ce jour."
        case .unreadable: return "Goalong n’a pas pu lire toute la journée."
        }
    }
    /// « Surtout : Xcode 12 min · Figma 8 min ». Three at most, a minute at least.
    static func places(_ time: GoalongQuietTime) -> String? {
        let main = time.applications.filter { $0.seconds >= 60 }.prefix(3)
        guard !main.isEmpty else { return nil }
        return "Surtout : " + main.map { "\(GoalongActivityPresentation.displayName($0.name)) \(DashboardFormatters.duration(seconds: $0.seconds))" }.joined(separator: " · ")
    }

    static let partial = "Il peut en manquer : la mesure de ce jour est incomplète."
    static let older = "Une partie du jour date d’avant cette mesure."
    static let stopped = "L’enregistrement s’est arrêté une partie du jour : rien n’est mesuré pendant ce temps."
    /// Five minutes of pause or stop: shorter ones change nothing here.
    static func wasStopped(_ blocks: GoalongDayBlocks) -> Bool {
        var gaps = blocks.rows.compactMap { row -> GoalongDayBlocks.Gap? in if case let .gap(gap) = row { return gap }; return nil }
        if let trailing = blocks.trailing { gaps.append(trailing) }
        return gaps.filter { $0.kind == .paused || $0.kind == .off }.reduce(0) { $0 + $1.seconds } >= 300
    }
}

/// Reads the two lines under the day. The microphone line follows the day; the time without a gesture follows it too,
/// read behind the page and less often while its line is closed. It writes nothing.
@MainActor final class JournalDayExtrasModel: ObservableObject {
    @Published private(set) var calls: JournalCalls?
    @Published private(set) var quiet: JournalQuiet?
    @Published private(set) var isReadingQuiet = false
    /// Reads not finished yet (the gallery waits for them).
    private(set) static var inFlight = 0

    private var callsRequest = 0
    private var quietToken: GoalongWorkStateModel.LoadToken?
    private var lastQuietRead = Date.distantPast
    private var quietDay: Date?

    func readCalls(_ day: JournalDay, isToday: Bool, isStoppedNow: Bool, localEnabled: Bool,
                   root: URL = AppPaths.applicationSupportDirectory) async {
        callsRequest += 1
        let id = callsRequest, date = day.date
        Self.inFlight += 1
        let found = await Task.detached(priority: .userInitiated) {
            JournalCalls.read(root: root, day: date, isToday: isToday, isStoppedNow: isStoppedNow, localEnabled: localEnabled)
        }.value
        Self.inFlight -= 1
        if id == callsRequest, calls != found { calls = found }
    }

    /// Open, closed: how long a read of today is kept.
    static let openPause: TimeInterval = 120, closedPause: TimeInterval = 600
    /// Once per day shown, then while today goes on, `pause` apart at least.
    func readQuiet(_ day: JournalDay, now: Date, every pause: TimeInterval = openPause, force: Bool = false, root: URL = AppPaths.applicationSupportDirectory) {
        // Another day: what was read is not about it.
        if let quietDay, quietDay != day.date { leaveQuiet(); quiet = nil; lastQuietRead = .distantPast }
        quietDay = day.date
        guard day.hasDetail else { quiet = .notKept; return }
        guard force || Date().throttleElapsed(since: lastQuietRead) >= pause else { return }
        lastQuietRead = Date()
        quietToken?.cancel()
        let token = GoalongWorkStateModel.LoadToken(), date = day.date
        quietToken = token
        isReadingQuiet = true
        Self.inFlight += 1
        Task { [weak self] in
            let (found, isPaused): (GoalongQuietTime?, Bool) = await withCheckedContinuation { continuation in
                GoalongWorkStateModel.readQueue.async {
                    var value: GoalongQuietTime?
                    // Today's journal is being written: a read it interrupts is done again.
                    for _ in 0..<3 where value == nil && !token.isCancelled {
                        value = GoalongQuietTime.read(root: root, day: date, now: now, shouldContinue: { !token.isCancelled })
                    }
                    continuation.resume(returning: (value, GoalongGlobalPause.isPaused(in: root)))
                }
            }
            Self.inFlight -= 1
            guard let self, !token.isCancelled else { return }
            self.isReadingQuiet = false
            guard !isPaused else { self.quiet = nil; return }
            // A refresh that failed keeps what was read before.
            if found == nil, case .time? = self.quiet { return }
            self.quiet = JournalQuiet(found)
        }
    }

    /// The page is left: a read in progress stops, and the next opening reads again.
    func leaveQuiet() {
        guard isReadingQuiet else { return }
        quietToken?.cancel(); quietToken = nil; isReadingQuiet = false; lastQuietRead = .distantPast
    }
}
#endif
