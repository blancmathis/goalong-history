#if os(macOS)
import Foundation

struct BlockTriggers: Codable, Hashable {
    var apps: [BlockAppRule] = []
    /// Reserved until the App Intents packaging/discovery gate passes. `true` is refused.
    var focus = false
    init(apps: [BlockAppRule] = [], focus: Bool = false) { self.apps = apps; self.focus = focus }
    enum CodingKeys: String, CodingKey { case apps, focus }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apps = try c.decodeIfPresent([BlockAppRule].self, forKey: .apps) ?? []
        focus = try c.decodeIfPresent(Bool.self, forKey: .focus) ?? false
    }
}

struct BlockEarn: Codable, Hashable {
    var workMinutes = 25
    var rewardMinutes = 5
    var capMinutes = 60
    init(workMinutes: Int = 25, rewardMinutes: Int = 5, capMinutes: Int = 60) {
        self.workMinutes = workMinutes; self.rewardMinutes = rewardMinutes; self.capMinutes = capMinutes
    }
    enum CodingKeys: String, CodingKey { case workMinutes, rewardMinutes, capMinutes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workMinutes = try c.decodeIfPresent(Int.self, forKey: .workMinutes) ?? 25
        rewardMinutes = try c.decodeIfPresent(Int.self, forKey: .rewardMinutes) ?? 5
        capMinutes = try c.decodeIfPresent(Int.self, forKey: .capMinutes) ?? 60
    }
    var valid: Bool {
        (10...120).contains(workMinutes) && (1...30).contains(rewardMinutes)
            && (5...240).contains(capMinutes)
    }
    func rewardSeconds(focusedSeconds: Double) -> Double {
        guard valid, focusedSeconds.isFinite, focusedSeconds >= 0 else { return 0 }
        return min(Double(capMinutes * 60), floor(focusedSeconds / Double(workMinutes * 60)) * Double(rewardMinutes * 60))
    }
}

/// T-060 L3: a soft limit on a list with a daily quota. `warnMinutes`: one quiet banner a day when that much quota is left.
/// `graceMinutes`: once the quota is used, one grace a day (« Finir en cours »). `graceSites`: during the grace, only these
/// addresses stay open (empty = everything the quota allowed).
struct BlockSoftLimit: Codable, Hashable {
    static let minutesRange = 1...30
    var warnMinutes: Int?
    var graceMinutes: Int?
    var graceSites: [BlockSiteRule] = []
    init(warnMinutes: Int? = nil, graceMinutes: Int? = nil, graceSites: [BlockSiteRule] = []) {
        self.warnMinutes = warnMinutes; self.graceMinutes = graceMinutes; self.graceSites = graceSites
    }
    enum CodingKeys: String, CodingKey { case warnMinutes, graceMinutes, graceSites }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        warnMinutes = try c.decodeIfPresent(Int.self, forKey: .warnMinutes)
        graceMinutes = try c.decodeIfPresent(Int.self, forKey: .graceMinutes)
        graceSites = try c.decodeIfPresent([BlockSiteRule].self, forKey: .graceSites) ?? []
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(warnMinutes, forKey: .warnMinutes); try c.encodeIfPresent(graceMinutes, forKey: .graceMinutes)
        if !graceSites.isEmpty { try c.encode(graceSites, forKey: .graceSites) }
    }
    var valid: Bool {
        (warnMinutes.map { Self.minutesRange.contains($0) } ?? true) && (graceMinutes.map { Self.minutesRange.contains($0) } ?? true)
            && graceSites.count <= 200 && graceSites.allSatisfy { BlockingRules.normalize($0.pattern) != nil }
            && Set(graceSites.map(\.pattern)).count == graceSites.count
            && (graceSites.isEmpty || graceMinutes != nil)
    }
    /// Nil = `next` only removes or hardens. Raising or adding a grace, widening or emptying its sites = weaker.
    static func weakening(_ current: BlockSoftLimit?, _ next: BlockSoftLimit?) -> String? {
        guard let minutes = next?.graceMinutes else { return nil }
        guard let old = current?.graceMinutes, minutes <= old else { return "le sursis peut seulement baisser ou être retiré." }
        let oldSites = Set((current?.graceSites ?? []).map(\.pattern)), newSites = Set((next?.graceSites ?? []).map(\.pattern))
        if !oldSites.isEmpty, newSites.isEmpty || !newSites.isSubset(of: oldSites) {
            return "les sites permis pendant le sursis peuvent seulement être retirés."
        }
        return nil
    }
}

/// Local presentation data only. No target, URL, title, session intent or Jev verdict is retained.
struct BlockingListFeedback: Equatable, Hashable {
    var listID: UUID
    var reason: String?
    var attemptsToday: Int
    var earnedMinutesToday: Double
    var reasonLine: String? { reason.map { "« \($0) »" } }
    /// A fact, not a reproach (PRODUCT: never judge the person): how many times the item was opened today.
    var attemptLine: String? { attemptsToday >= 2 ? SlowDownText.attempt(attemptsToday) : nil }
    var earnedLine: String? { earnedMinutesToday > 0 ? BlockingFormat.earnedBreak(minutes: Int(earnedMinutesToday)) : nil }
}

/// Presentation model kept outside SwiftUI so the engine/UI handoff remains independent.
struct BlockingVeilPresentation: Equatable {
    enum Reason: Equatable {
        case site(String)
        case unsupportedBrowser(String)
        case quotaUsed(String, minutes: Int)
    }
    var reason: Reason
    var listName: String
    var start: Date
    var end: Date
    var lock: BlockLock
    var breakMinutes: Int?
    var breaksLeft = 0
    var feedback: BlockingListFeedback?
    /// No break left, but the password block grants one more (« Pause supplémentaire… »).
    var extraBreak = false
    /// D1b: « Pauses : 7 min sur 10 aujourd’hui ». Nil = no pause here.
    var pauseBudget: String?
    /// D1b: a pause runs, but another rule keeps this blocked (« … bloque encore. »).
    var heldBy: String?
    /// T-060 L1: a cover list veils the page and never closes the tab.
    var keepsTab = false
    /// T-060 L3: the day's grace still to take (« Finir en cours (+N min) »). Nil = none.
    var graceMinutes: Int?
    /// T-060 L3: a grace runs, but only for some sites; this page is not one of them.
    var graceSitesOnly = false
    /// T-063: the list shown, its code field and its open buttons.
    var screen = BlockScreenOffer()
}

extension BlockingRules {
    static func normalizeReason(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...140).contains(value.count) ? value : nil
    }
    static func validTriggers(_ triggers: BlockTriggers, list: BlockList) -> Bool {
        guard !triggers.focus, triggers.apps.count <= 200,
              Set(triggers.apps.map(\.bundleIdentifier)).count == triggers.apps.count else { return false }
        return triggers.apps.allSatisfy { app in
            let id = app.bundleIdentifier
            guard app.windowTitle == nil else { return false }
            guard !id.isEmpty, id == id.trimmingCharacters(in: .whitespacesAndNewlines),
                  !isNeverBlocked(id), !app.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            let appMatch = list.apps.contains { $0.bundleIdentifier == id }
            return list.mode == .block ? !appMatch : appMatch
        }
    }
    static func effectiveQuotaSeconds(_ list: BlockList, usage: BlockDayUsage) -> Double? {
        list.quotaMinutesPerDay.map { Double($0 * 60) + (usage.earnedSeconds?[list.id] ?? 0) }
    }
    /// T-060 L3: the end of list `list`'s grace today, once it was taken. Nil = not taken, or no grace any more.
    static func graceEnd(_ list: BlockList, usage: BlockDayUsage) -> Date? {
        guard let minutes = list.softLimit?.graceMinutes, let start = usage.graceStarts?[list.id] else { return nil }
        return start.addingTimeInterval(TimeInterval(minutes * 60))
    }
    static func graceRunning(_ list: BlockList, usage: BlockDayUsage, at date: Date) -> Bool {
        guard let start = usage.graceStarts?[list.id], let end = graceEnd(list, usage: usage) else { return false }
        return start <= date && date < end
    }
    /// The grace can still be taken today: a quota list with a grace, quota used, grace not taken yet.
    static func graceAvailable(_ list: BlockList, usage: BlockDayUsage) -> Bool {
        guard list.softLimit?.graceMinutes != nil, usage.graceStarts?[list.id] == nil,
              let quota = effectiveQuotaSeconds(list, usage: usage) else { return false }
        return quotaSecondsUsedTotal(list.id, usage: usage) >= quota
    }
    /// r59: the day's quota use of a list on every device: this Mac plus the other devices imported.
    static func quotaSecondsUsedTotal(_ id: UUID, usage: BlockDayUsage) -> Double {
        (usage.quotaSecondsUsed[id] ?? 0) + (usage.otherDevicesSeconds?[id] ?? 0)
    }
    /// Bound of `otherDevicesSeconds` per list (also checked when the file is read).
    static let otherDevicesSecondsCap: Double = 24 * 3600
    /// The quota (or its running grace) still lets `target` through list `list`. A list without quota: true.
    /// During a grace with sites, only an address that matches them passes; everything else of the list is blocked.
    static func quotaAllows(_ target: BlockingObservation, list: BlockList, usage: BlockDayUsage, at date: Date) -> Bool {
        guard let quota = effectiveQuotaSeconds(list, usage: usage) else { return true }
        if quotaSecondsUsedTotal(list.id, usage: usage) < quota { return true }
        guard graceRunning(list, usage: usage, at: date) else { return false }
        let sites = list.softLimit?.graceSites ?? []
        return sites.isEmpty || (target.isBrowser && target.url.map { url in sites.contains { matches($0, url: url) } } == true)
    }
    static func validPlusUsage(_ usage: BlockDayUsage) -> Bool {
        (usage.blocked?.values.allSatisfy { $0 >= 0 } ?? true)
            && (usage.earnedSeconds?.values.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 240 * 60 } ?? true)
            && (usage.earnedSessionIDs.map { $0.count <= 4096 && Set($0).count == $0.count } ?? true)
            && (usage.softWarned.map { $0.count <= 4096 && Set($0).count == $0.count } ?? true)
            && (usage.otherDevicesSeconds?.values.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= otherDevicesSecondsCap } ?? true)
    }
    /// Work-phase elapsed time, excluding breaks and skipped work; no inferred work/AI score.
    static func earnedWorkSeconds(_ session: FocusSession) -> Double {
        guard session.valid, let stop = session.events.last, stop.kind == .stop,
              stop.reason == .completed, stop.at >= session.startedAt else { return 0 }
        return FocusMeasurement.workIntervals(session, until: stop.at).reduce(0) { $0 + $1.duration }
    }
}
#endif
