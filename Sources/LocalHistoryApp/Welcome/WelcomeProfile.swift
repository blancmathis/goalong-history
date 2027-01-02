#if os(macOS)
import AppKit
import Foundation

/// Two hours of the day, in minutes since midnight. An end before the start is on the next day.
struct WelcomeSpan: Codable, Equatable, Hashable {
    var start: Int
    var end: Int
    var minutes: Int { (end - start + 1_440) % 1_440 }
    var isValid: Bool { (0..<1_440).contains(start) && (0..<1_440).contains(end) && start != end }
}

/// What the person said of themselves at the first launch: `Profile/profile.json`. Nil: never answered.
struct MemberProfile: PageBook {
    static let current = 1
    var version = 1
    var firstName = ""
    /// Monday 1 … Sunday 7.
    var workDays: [Int]?
    var day: WelcomeSpan?
    /// The night before a day of work, and the night before a free day.
    var workNight: WelcomeSpan?
    var freeNight: WelcomeSpan?
    /// Identifiers of `WelcomeSite`: a known one, or a host typed by hand.
    var sites: [String] = []
    /// The sites chosen since, when the list created here still holds the former ones: it takes them with « Mettre à jour ».
    var chosen: [String]?
    /// The list and the ranges the first launch created, by `WelcomeRule`: only these are changed or removed by it.
    var listID: UUID?
    var ranges: [String: [UUID]] = [:]

    static let nameLimit = 40
    var isValid: Bool {
        firstName.count <= Self.nameLimit && [sites, chosen ?? []].allSatisfy { $0.count <= 200 } && (sites + (chosen ?? [])).allSatisfy { !$0.isEmpty && $0.count <= 253 }
            && (workDays ?? []).allSatisfy { (1...7).contains($0) } && [day, workNight, freeNight].allSatisfy { $0?.isValid != false }
    }
    mutating func choose(_ ids: [String]) {
        if listID == nil { sites = ids; chosen = nil } else { chosen = ids == sites ? nil : ids }
    }
}

struct WelcomeGoal: Codable, Equatable, Identifiable {
    enum When: String, Codable, CaseIterable { case weeks, months, years, date, open }
    /// What was written in « Objectifs » from this row: a change made there since is never undone from here.
    struct Saved: Codable, Equatable { var title: String; var why: String?; var due: String? }
    var id = UUID()
    /// The goal it became, once written.
    var goalID: UUID?
    var text = ""
    /// Nil: what the sentence says, or nothing.
    var when: When?
    var count = 3
    /// `HabitDay.key`, for a precise date.
    var date: String?
    var why: String?
    var saved: Saved?

    var title: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The reason, or nil when only spaces were typed.
    var reason: String? { why.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
    /// Letters too many. Nothing is cut: it is said under the field.
    var excess: Int { max(0, title.count - Goal.nameLimit) }
    var reasonExcess: Int { max(0, (reason?.count ?? 0) - Goal.sentenceLimit) }
    var isHealth: Bool { Self.holds(why, WelcomeModel.health) }

    static func holds(_ why: String?, _ reason: String) -> Bool { why?.range(of: reason, options: .caseInsensitive) != nil }
    /// A click on a proposed reason adds it to the words already there, or takes it back. Those words always stay.
    static func toggled(_ why: String?, _ reason: String) -> String? {
        var text = (why ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: reason, options: .caseInsensitive) {
            text.removeSubrange(range)
            let parts = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            text = parts.joined(separator: ", ")
            return text.isEmpty ? nil : WelcomeModel.sentence(text)
        }
        return text.isEmpty ? reason : text + ", " + reason.prefix(1).lowercased() + String(reason.dropFirst())
    }

    func due(today: HabitDay) -> HabitDay? {
        switch when {
        case .weeks: return today + 7 * count
        case .months: return GoalPhrase.after(today, months: count)
        case .years: return GoalPhrase.after(today, months: 12 * count)
        case .date: return date.flatMap(HabitDay.init(key:))
        case .open: return nil
        case nil: return GoalPhrase.read(title, today: today).due
        }
    }
}

struct WelcomeAnswers: Codable, Equatable {
    var firstName = ""
    var goals: [WelcomeGoal] = [WelcomeGoal()]
    var workDays: [Int] = [1, 2, 3, 4, 5]
    var day = WelcomeSpan(start: 9 * 60, end: 18 * 60)
    var workNight = WelcomeSpan(start: 23 * 60, end: 7 * 60)
    var freeNight = WelcomeSpan(start: 0, end: 8 * 60 + 30)
    var sites: [String] = []
    /// Typed in « Un autre site », not added yet.
    var otherSite: String?

    init() {}
    init(_ profile: MemberProfile) {
        firstName = profile.firstName; sites = profile.chosen ?? profile.sites
        if let value = profile.workDays { workDays = value }
        if let value = profile.day { day = value }
        if let value = profile.workNight { workNight = value }
        if let value = profile.freeNight { freeNight = value }
    }
}

/// The first launch in progress, to go on at the same place after a restart: `Profile/welcome.json`.
struct WelcomeDraft: PageBook {
    static let current = 1
    var version = 1
    var step = ""
    var done: [String] = []
    var answers = WelcomeAnswers()
    var isValid: Bool { answers.goals.count <= 100 && answers.sites.count <= 200 }
}

/// Reads and writes the two files away from the main thread, one write after the other.
@MainActor final class ProfileCenter: ObservableObject {
    static let shared = ProfileCenter(profiles: .standard(folder: "Profile", name: "profile"), drafts: .standard(folder: "Profile", name: "welcome"))
    /// Read by the views: the gallery puts its own here.
    static var current: ProfileCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: ProfileCenter?
    #endif

    @Published private(set) var profile = MemberProfile()
    @Published private(set) var isLoaded = false
    @Published private(set) var notice: String?
    private(set) var draft = WelcomeDraft()

    private let profiles: PageFileStore<MemberProfile>
    private let drafts: PageFileStore<WelcomeDraft>
    private let queue = DispatchQueue(label: "ai.goalong.profile", qos: .userInitiated)
    private var isLoading = false
    private var waiting: [() -> Void] = []
    private var isReadOnly = false
    /// The disk refused the last write: the next answer writes again, even the same one.
    private var mustWrite = false
    private var pending: DispatchWorkItem?
    private var quitObserver: NSObjectProtocol?

    init(profiles: PageFileStore<MemberProfile>, drafts: PageFileStore<WelcomeDraft>) {
        self.profiles = profiles; self.drafts = drafts
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }
    deinit { if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) } }

    func load(_ done: @escaping () -> Void = {}) {
        if isLoaded { return done() }
        waiting.append(done)
        guard !isLoading else { return }
        isLoading = true
        queue.async { [profiles, drafts] in
            let profile = Result { try profiles.load().book }, draft = (try? drafts.load().book) ?? WelcomeDraft()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.loaded(profile, draft) } }
        }
    }
    private func loaded(_ result: Result<MemberProfile, Error>, _ draft: WelcomeDraft) {
        switch result {
        case .success(let value): profile = value
        case .failure: isReadOnly = true; notice = Self.unreadable
        }
        self.draft = draft; isLoaded = true; isLoading = false
        let calls = waiting; waiting = []
        calls.forEach { $0() }
    }

    /// Written only when it changed. False: this version of the file cannot be written over.
    @discardableResult func change(_ edit: (inout MemberProfile) -> Void) -> Bool {
        var next = profile
        edit(&next)
        guard next != profile || mustWrite else { return true }
        guard !isReadOnly, next.isValid else { notice = isReadOnly ? Self.unreadable : Self.unsaved; return false }
        profile = next; notice = nil; mustWrite = false
        queue.async { [profiles] in
            do { try profiles.save(next) } catch { DispatchQueue.main.async { MainActor.assumeIsolated { self.notice = Self.unsaved; self.mustWrite = true } } }
        }
        return true
    }

    /// Loaded, and this version may write it.
    var canWrite: Bool { isLoaded && !isReadOnly }
    /// On the disk before the answer. False: nothing changed.
    func write(_ next: MemberProfile) -> Bool {
        guard canWrite, next.isValid else { return false }
        guard next != profile || mustWrite else { return true }
        guard queue.sync(execute: { (try? profiles.save(next)) != nil }) else { notice = Self.unsaved; return false }
        profile = next; notice = nil; mustWrite = false
        return true
    }
    /// The questions open again at `step`, with the answers as they are written.
    func start(at step: WelcomeStep) {
        keep(.init(step: step.rawValue, done: WelcomeStep.allCases.prefix { $0 != step }.map(\.rawValue), answers: WelcomeAnswers(profile)))
        keepNow()
    }

    /// Half a second after the last key: typing never waits for the disk.
    func keep(_ draft: WelcomeDraft) {
        guard draft != self.draft else { return }
        self.draft = draft
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writeDraft() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
    private func writeDraft() {
        pending?.cancel(); pending = nil
        queue.async { [drafts, draft] in try? drafts.save(draft) }
    }
    /// Now, without waiting for the disk.
    func keepNow() { if pending != nil { writeDraft() } }
    func clearDraft() { draft = WelcomeDraft(); writeDraft() }
    /// The app quits: what is waiting is written first.
    func flush() { keepNow(); queue.sync {} }

    static let unsaved = "Tes réponses n’ont pas pu être enregistrées. Vérifie la place libre sur ce Mac, puis réessaie."
    static let unreadable = "Tes réponses d’avant sont illisibles. Goalong les a gardées sans y toucher."
}

/// A site or an app that takes time away.
struct WelcomeSite: Identifiable, Equatable {
    /// The host shown, with its logo.
    let id: String
    let name: String
    var site: String
    var app: BlockAppRule?

    init(_ id: String, _ name: String, site: String? = nil, app: String? = nil) {
        self.id = id; self.name = name; self.site = site ?? id; self.app = app.map { BlockAppRule(bundleIdentifier: $0, name: name) }
    }

    static let catalog: [WelcomeSite] = [
        .init("youtube.com", "YouTube"), .init("instagram.com", "Instagram"), .init("tiktok.com", "TikTok"), .init("x.com", "X"),
        .init("facebook.com", "Facebook"), .init("snapchat.com", "Snapchat"), .init("linkedin.com", "LinkedIn"), .init("reddit.com", "Reddit"),
        .init("netflix.com", "Netflix"), .init("twitch.tv", "Twitch"),
        .init("whatsapp.com", "WhatsApp", site: "web.whatsapp.com", app: "net.whatsapp.WhatsApp"), .init("discord.com", "Discord", app: "com.hnc.Discord"),
        .init("chess.com", "Chess.com"), .init("news.ycombinator.com", "Hacker News"), .init("lemonde.fr", "Le Monde"), .init("amazon.fr", "Amazon"),
    ]
    /// « https://www.lequipe.fr/ »: its identifier. Nil: it is not a site.
    static func id(_ text: String) -> String? {
        guard let host = BlockingRules.normalizeSite(text), host.contains(".") else { return nil }
        return catalog.first { $0.id == host || $0.site == host }?.id ?? host
    }
    static func of(_ id: String) -> WelcomeSite { catalog.first { $0.id == id } ?? .init(id, id) }

    /// « YouTube, TikTok et 3 autres ».
    static func names(_ ids: [String], limit: Int = 3) -> String {
        let names = ids.map { of($0).name }
        guard names.count > limit else { return BlockRule.joined(names) }
        return names.prefix(limit - 1).joined(separator: ", ") + " et \(names.count - limit + 1) autres"
    }
}
#endif
