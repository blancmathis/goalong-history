#if os(macOS)
import Foundation
import LocalHistoryCore

/// One app or one site, as « Moins de » names it.
struct LessThing: Codable, Hashable {
    static let nameLimit = 80
    var name: String
    /// One of the two, never both.
    var bundle: String?
    var site: String?

    static func app(_ app: BlockAppRule) -> Self { Self(name: String(app.name.prefix(nameLimit)), bundle: app.bundleIdentifier) }
    static func site(_ host: String) -> Self {
        let host = LessRules.host(host)
        return Self(name: String(GoalongActivityPresentation.displayName(host).prefix(nameLimit)), site: host)
    }

    var isValid: Bool { !name.isEmpty && (bundle?.isEmpty == false) != (site?.isEmpty == false) }
    var key: String { site.map { "site:" + $0 } ?? "app:" + (bundle ?? "") }
    var item: BlockingItem { site.map(BlockingItem.site) ?? .app(rule) }
    private var rule: BlockAppRule { BlockAppRule(bundleIdentifier: bundle ?? "", name: name) }

    /// The same thing as a list of Blocage: to find a list that is already there, and to fill its editor. Never written here.
    var list: BlockList {
        BlockList(name: name, sites: site.map { [BlockSiteRule(pattern: $0)] } ?? [], apps: site == nil ? [rule] : [])
    }
}

/// « 30 min de YouTube par jour, au plus »: Goalong says it when it is over. A maximum that blocks is a rule of Blocage,
/// and only there.
struct LessLimit: Codable, Equatable, Identifiable {
    /// A maximum of before, and its last day: a change never rewrites the days behind.
    struct Past: Codable, Equatable { var minutes: Int; var until: HabitDay }
    static let range = 1...1_440, kept = 30

    var id = UUID()
    var thing: LessThing
    var minutes: Int
    var created: HabitDay
    var before: [Past]?
    /// The day it was already over when the person chose it: nothing is said that day.
    var quiet: HabitDay?

    func maximum(on day: HabitDay) -> Int { before?.first { day <= $0.until }?.minutes ?? minutes }

    /// A lower maximum counts at once, a higher one from tomorrow. The day it is made, it is simply corrected.
    mutating func set(_ value: Int, today: HabitDay) {
        guard today > created else { minutes = value; before = nil; return }
        let now = maximum(on: today), eve = maximum(on: today - 1)
        guard value != minutes || value != now else { return }
        var past = (before ?? []).filter { $0.until < today - 1 && $0.until >= today - Self.kept }
        past.append(Past(minutes: eve, until: today - 1))
        if value > now { past.append(Past(minutes: now, until: today)) }
        before = past; minutes = value
    }
}

/// `Goals/less.json`. A file of its own: an older Goalong writes `goals.json` whole and would drop what it does not know.
struct LessBook: PageBook {
    static let current = 1, most = 100
    var version = Self.current
    var limits: [LessLimit] = []

    var isValid: Bool {
        limits.count <= Self.most && Set(limits.map(\.id)).count == limits.count && limits.allSatisfy { limit in
            limit.thing.isValid && ([limit.minutes] + (limit.before ?? []).map(\.minutes)).allSatisfy { LessLimit.range.contains($0) }
        }
    }
    func limit(_ id: UUID?) -> LessLimit? { limits.first { $0.id == id } }
    func limit(of thing: LessThing) -> LessLimit? { limits.first { $0.thing.key == thing.key } }
}

/// What Goalong saw of one day: seconds in front, by app and by site.
struct LessReading: Equatable {
    struct Use: Equatable { var name: String; var seconds: TimeInterval }
    /// False: Goalong saw nothing of that day. It is not a day at zero.
    var isMeasured = false
    /// Time that Goalong could not see, inside a measured day.
    var unseen: TimeInterval = 0
    /// By bundle, a browser with all its sites.
    var apps: [String: Use] = [:]
    /// By host.
    var sites: [String: TimeInterval] = [:]
    var browsers: Set<String> = []

    func seconds(_ thing: LessThing) -> TimeInterval {
        guard let site = thing.site else { return apps[thing.bundle ?? ""]?.seconds ?? 0 }
        return sites.reduce(0) { $0 + (LessRules.belongs($1.key, to: site) ? $1.value : 0) }
    }
}

enum LessRules {
    /// The state of a day. `unsure`: under the maximum in what Goalong saw, but it did not see enough to say so.
    enum Mark: Equatable { case before, unread, unmeasured, unsure, under, over }
    struct Day: Equatable, Identifiable {
        let day: HabitDay
        let seconds: TimeInterval
        let maximum: Int
        let mark: Mark
        var id: Int { day.number }
        var minutes: Int { Int((seconds / 60).rounded(.down)) }
        var fraction: Double { maximum > 0 ? min(1, seconds / Double(maximum * 60)) : 1 }
        var isKnown: Bool { mark == .under || mark == .over }
    }

    static func host(_ value: String) -> String { SharingSubjectKey.normalizedHost(value) }
    /// « m.youtube.com » is YouTube; « notyoutube.com » is not.
    static func belongs(_ host: String, to site: String) -> Bool { host == site || host.hasSuffix("." + site) }

    static func reading(_ day: GoalongLocalAnalytics.Day) -> LessReading {
        var value = LessReading()
        value.isMeasured = day.state == .ready && (day.activeSeconds > 0 || day.seconds(.idle) > 0)
        guard value.isMeasured else { return value }
        for segment in day.segments {
            guard segment.kind.isActive else {
                if segment.kind == .concealed || (segment.kind == .unobserved && !FocusCommitmentRules.isKnown(segment)) { value.unseen += segment.seconds }
                continue
            }
            if let bundle = segment.bundleIdentifier {
                value.apps[bundle, default: .init(name: segment.application ?? bundle, seconds: 0)].seconds += segment.seconds
            }
            guard let host = segment.host.map(Self.host), !host.isEmpty else { continue }
            value.sites[host, default: 0] += segment.seconds
            if let bundle = segment.bundleIdentifier { value.browsers.insert(bundle) }
        }
        return value
    }

    static func day(_ limit: LessLimit, _ day: HabitDay, _ reading: LessReading?, today: HabitDay) -> Day {
        let maximum = limit.maximum(on: day), seconds = reading?.seconds(limit.thing) ?? 0, top = Double(maximum * 60)
        let mark: Mark
        if day < limit.created { mark = .before } else if let reading {
            if !reading.isMeasured { mark = .unmeasured } else if seconds > top { mark = .over } else {
                mark = day < today && seconds + reading.unseen > top ? .unsure : .under
            }
        } else { mark = .unread }
        return Day(day: day, seconds: seconds, maximum: maximum, mark: mark)
    }

    /// The seven days before today, the oldest first. Today is not over: it is not one of them.
    static func week(_ limit: LessLimit, _ readings: [HabitDay: LessReading], today: HabitDay) -> [Day] {
        (1...7).reversed().map { day(limit, today - $0, readings[today - $0], today: today) }
    }

    /// The seconds before the next maximum can be reached, a minute at least: the clock goes no faster. Nil: nothing to wait for.
    static func wait(_ limits: [LessLimit], _ reading: LessReading, today: HabitDay) -> TimeInterval? {
        guard reading.isMeasured else { return limits.isEmpty ? nil : 300 }
        let left = limits.filter { $0.quiet != today }.map { Double($0.maximum(on: today) * 60) - reading.seconds($0.thing) }.filter { $0 >= 0 }
        return left.min().map { max(60, $0) }
    }

    /// What took the most time today and has no maximum yet: at least five minutes, four at most.
    static func ideas(_ reading: LessReading?, without taken: Set<String>) -> [LessThing] {
        guard let reading, reading.isMeasured else { return [] }
        let own = ["ai.goalong.", "com.apple.finder", "com.apple.loginwindow"]
        let apps = reading.apps.filter { bundle, _ in !reading.browsers.contains(bundle) && !own.contains(where: bundle.hasPrefix) }
            .map { (LessThing(name: String($0.value.name.prefix(LessThing.nameLimit)), bundle: $0.key), $0.value.seconds) }
        let sites = reading.sites.filter { BlockingRules.normalizeSite($0.key) != nil }.map { (LessThing.site($0.key), $0.value) }
        return (apps + sites).filter { $0.1 >= 300 && $0.0.isValid && !taken.contains($0.0.key) }
            .sorted { ($1.1, $0.0.key) < ($0.1, $1.0.key) }.prefix(4).map { $0.0 }
    }
}

enum LessText {
    static func minutes(_ value: Int) -> String { DashboardFormatters.duration(minutes: value) }

    /// « Encore 12 min », « Temps écoulé », « 5 min de trop », « Pas de mesure ». Nothing while the day is being read.
    static func rest(_ day: LessRules.Day) -> String {
        switch day.mark {
        case .unread, .before: return ""
        case .unmeasured: return "Pas de mesure"
        case .unsure, .under, .over:
            let left = day.maximum - day.minutes
            return left > 0 ? "Encore \(minutes(left))" : left == 0 ? "Temps écoulé" : "\(minutes(-left)) de trop"
        }
    }
    /// « 18 min sur 30 min aujourd’hui, encore 12 min ».
    static func today(_ day: LessRules.Day) -> String {
        switch day.mark {
        case .unread, .before: return "Au maximum \(minutes(day.maximum)) par jour"
        case .unmeasured: return "Pas de mesure aujourd’hui, au maximum \(minutes(day.maximum)) par jour"
        case .unsure, .under, .over: return "\(minutes(day.minutes)) sur \(minutes(day.maximum)) aujourd’hui, \(rest(day).lowercased())"
        }
    }
    static func past(_ day: LessRules.Day) -> String {
        switch day.mark {
        case .before: return "Pas encore de maximum"
        case .unread: return "Lecture en cours"
        case .unmeasured: return "Pas de mesure"
        case .unsure: return "\(minutes(day.minutes)) vues, mesure incomplète"
        case .under: return "\(minutes(day.minutes)), sous le maximum"
        case .over: return "\(minutes(day.minutes)), au-dessus de \(minutes(day.maximum))"
        }
    }
    /// « 4 jours sur 5 sous le maximum · 2 jours sans mesure complète ». A day not measured is never a day that went well.
    static func week(_ days: [LessRules.Day]) -> String? {
        let known = days.filter(\.isKnown), under = known.filter { $0.mark == .under }.count, unknown = days.filter { $0.mark == .unmeasured || $0.mark == .unsure }.count
        let parts = [known.isEmpty ? nil : "\(FrenchCount.count(under, "jour", "jours")) sur \(known.count) sous le maximum",
                     unknown == 0 ? nil : FrenchCount.count(unknown, "jour", "jours") + " sans mesure complète"].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// A higher maximum waits for tomorrow.
    static func tomorrow(_ limit: LessLimit, today: HabitDay) -> String? {
        limit.maximum(on: today) == limit.minutes ? nil : "À partir de demain : \(minutes(limit.minutes)) par jour."
    }
}
#endif
