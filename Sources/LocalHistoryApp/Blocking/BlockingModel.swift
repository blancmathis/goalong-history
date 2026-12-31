#if os(macOS)
import Foundation

/// The member's own lists. Never filled by the work agent, Jev or analytics (docs/BLOCKING.md).
struct BlockList: Codable, Identifiable, Equatable, Hashable {
    enum Mode: String, Codable, CaseIterable { case block, allowOnly }

    var id: UUID
    var name: String
    var mode: Mode
    var sites: [BlockSiteRule]
    var exceptions: [BlockSiteRule]?
    var keywords: [String]?
    var reason: String?
    var triggers: BlockTriggers?
    var earn: BlockEarn?
    var apps: [BlockAppRule]
    var program: BlockProgram
    /// Minutes the list allows per local day while it is active, before it blocks.
    var quotaMinutesPerDay: Int?
    var breaks: BlockBreaks?
    /// T-060 L3: warning before the quota ends, and one daily grace once it is used. Nil = neither.
    var softLimit: BlockSoftLimit?
    /// T-063 point 2: buttons of the block screen (cover and site veil) that open an app or an address, on a click only.
    var openActions: [BlockOpenAction]?
    /// T-portage F2: the lists of one rule with several limits carry the same value. Only the editors read it
    /// (`BlockListGroup`): the engine blocks each list by itself, and a build without it does exactly the same.
    var group: UUID?
    /// T-060 L1: `cover` lays a Goalong panel over the app (or a veil over the page) and never closes it.
    /// Strength: `slowDown < cover < block`; under a lock only a stronger action is accepted.
    enum Action: String, Codable { case block, slowDown, cover
        var strength: Int { switch self { case .slowDown: return 0; case .cover: return 1; case .block: return 2 } }
    }
    var action: Action?
    var slowDownSeconds: Int?
    var continueMinutes: Int?
    var effectiveAction: Action { action ?? .block }
    var delaySeconds: Int { slowDownSeconds ?? 10 }
    var allowanceMinutes: Int { continueMinutes ?? 10 }

    init(id: UUID = UUID(), name: String, mode: Mode = .block, sites: [BlockSiteRule] = [],
         apps: [BlockAppRule] = [], program: BlockProgram = BlockProgram(),
         quotaMinutesPerDay: Int? = nil, breaks: BlockBreaks? = nil, action: Action? = nil,
         slowDownSeconds: Int? = nil, continueMinutes: Int? = nil,
         exceptions: [BlockSiteRule]? = nil, keywords: [String]? = nil,
         reason: String? = nil, triggers: BlockTriggers? = nil, earn: BlockEarn? = nil, softLimit: BlockSoftLimit? = nil) {
        self.id = id; self.name = name; self.mode = mode; self.sites = sites; self.apps = apps
        self.program = program; self.quotaMinutesPerDay = quotaMinutesPerDay; self.breaks = breaks
        self.action = action; self.slowDownSeconds = slowDownSeconds; self.continueMinutes = continueMinutes
        self.exceptions = exceptions; self.keywords = keywords
        self.reason = reason; self.triggers = triggers; self.earn = earn; self.softLimit = softLimit
    }

    var isEmpty: Bool { sites.isEmpty && apps.isEmpty && (keywords ?? []).isEmpty && mode == .block }
}

/// T-060 L1: `cover` is written as `"action": "block", "cover": true`. A build before L1 ignores the extra key and
/// reads a block (stronger, never weaker) instead of failing on an unknown action and setting the whole file aside.
/// `"action": "cover"` is read too (CLI input).
extension BlockList {
    private enum CodingKeys: String, CodingKey {
        case id, name, mode, sites, exceptions, keywords, reason, triggers, earn, apps, program
        case quotaMinutesPerDay, breaks, action, slowDownSeconds, continueMinutes, cover, softLimit, openActions, group
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        mode = try c.decode(Mode.self, forKey: .mode)
        sites = try c.decode([BlockSiteRule].self, forKey: .sites)
        exceptions = try c.decodeIfPresent([BlockSiteRule].self, forKey: .exceptions)
        keywords = try c.decodeIfPresent([String].self, forKey: .keywords)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        triggers = try c.decodeIfPresent(BlockTriggers.self, forKey: .triggers)
        earn = try c.decodeIfPresent(BlockEarn.self, forKey: .earn)
        apps = try c.decode([BlockAppRule].self, forKey: .apps)
        program = try c.decode(BlockProgram.self, forKey: .program)
        quotaMinutesPerDay = try c.decodeIfPresent(Int.self, forKey: .quotaMinutesPerDay)
        breaks = try c.decodeIfPresent(BlockBreaks.self, forKey: .breaks)
        action = try c.decodeIfPresent(Action.self, forKey: .action)
        slowDownSeconds = try c.decodeIfPresent(Int.self, forKey: .slowDownSeconds)
        continueMinutes = try c.decodeIfPresent(Int.self, forKey: .continueMinutes)
        softLimit = try c.decodeIfPresent(BlockSoftLimit.self, forKey: .softLimit)
        // A button is never a protection: an unreadable one is dropped, never the whole file.
        openActions = (try? c.decodeIfPresent([BlockingLenient<BlockOpenAction>].self, forKey: .openActions))
            .flatMap { $0 }.map { $0.compactMap(\.value) }
        // Like a button, never a protection: an unreadable one is dropped.
        group = (try? c.decodeIfPresent(UUID.self, forKey: .group)).flatMap { $0 }
        if try c.decodeIfPresent(Bool.self, forKey: .cover) == true {
            // Only a block (or absent action) carries the flag; a slow-down list with it is not a document this code wrote.
            guard action == nil || action == .block || action == .cover else {
                throw DecodingError.dataCorruptedError(forKey: .cover, in: c, debugDescription: "cover needs action block")
            }
            action = .cover
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(mode, forKey: .mode)
        try c.encode(sites, forKey: .sites)
        try c.encodeIfPresent(exceptions, forKey: .exceptions); try c.encodeIfPresent(keywords, forKey: .keywords)
        try c.encodeIfPresent(reason, forKey: .reason); try c.encodeIfPresent(triggers, forKey: .triggers)
        try c.encodeIfPresent(earn, forKey: .earn)
        try c.encode(apps, forKey: .apps); try c.encode(program, forKey: .program)
        try c.encodeIfPresent(quotaMinutesPerDay, forKey: .quotaMinutesPerDay); try c.encodeIfPresent(breaks, forKey: .breaks)
        if action == .cover {
            try c.encode(Action.block, forKey: .action); try c.encode(true, forKey: .cover)
        } else {
            try c.encodeIfPresent(action, forKey: .action)
        }
        try c.encodeIfPresent(slowDownSeconds, forKey: .slowDownSeconds); try c.encodeIfPresent(continueMinutes, forKey: .continueMinutes)
        try c.encodeIfPresent(softLimit, forKey: .softLimit)
        if let openActions, !openActions.isEmpty { try c.encode(openActions, forKey: .openActions) }
        try c.encodeIfPresent(group, forKey: .group)
    }
}

/// T-063 point 2: « Ouvrir Context Room » on the block screen. Opens one app (by bundle id) or one address
/// (https, or http on loopback), only when the member clicks. An app or a site still blocked stays blocked.
struct BlockOpenAction: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var bundleIdentifier: String?
    var url: String?

    init(id: UUID = UUID(), title: String, bundleIdentifier: String? = nil, url: String? = nil) {
        self.id = id; self.title = title; self.bundleIdentifier = bundleIdentifier; self.url = url
    }
    private enum CodingKeys: String, CodingKey { case id, title, bundleIdentifier, url }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        bundleIdentifier = try c.decodeIfPresent(String.self, forKey: .bundleIdentifier)
        url = try c.decodeIfPresent(String.self, forKey: .url)
    }

    static let maxCount = 4
    /// Exactly one target. An address is https, or http on 127.0.0.1/localhost/[::1], without user or password.
    var validationError: String? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.count > 40 { return "Un bouton d’ouverture a besoin d’un titre de 1 à 40 caractères." }
        let app = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmptyOpenAction
        let address = url?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmptyOpenAction
        switch (app, address) {
        case (nil, nil), (.some, .some): return "« \(name) » ouvre soit une app, soit une adresse."
        case (let id?, nil):
            return id.contains(".") && !id.contains(" ") ? nil : "« \(name) » : identifiant d’app invalide."
        case (nil, let value?):
            return Self.openableURL(value) == nil ? "« \(name) » : adresse https, ou http locale (127.0.0.1)." : nil
        }
    }
    static func openableURL(_ value: String) -> URL? {
        guard let parts = URLComponents(string: value), parts.user == nil, parts.password == nil,
              let host = parts.host?.lowercased(), !host.isEmpty, let url = parts.url else { return nil }
        switch parts.scheme?.lowercased() {
        case "https": return parts.port == nil || parts.port == 443 ? url : nil
        case "http": return ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) ? url : nil
        default: return nil
        }
    }
}

private extension String { var nilIfEmptyOpenAction: String? { isEmpty ? nil : self } }

/// Presentation only (never stored, never compared with `activeBlocks`): what the block screen offers.
struct BlockScreenOffer: Hashable {
    var listID: UUID?
    /// The block's password can give « 5 min », « 15 min » or « Désactiver cette fois » here.
    var codeRelease = false
    /// Nothing locks what closes it now (« Libre »): one click is « Désactiver cette fois », no password (D74).
    var freeStop = false
    var openActions: [BlockOpenAction] = []
    /// The routine that blocks this list alone, and the way to it.
    var routine: BlockRoutineOffer?
    /// The rule « tant que » that closes this list alone (T-deblocage D1b).
    var until: BlockUntilOffer?
    /// « Passer cette fois », for a rule with fixed hours.
    var pass: BlockPassOffer?
}

/// A normalized `host[/path]` or explicit loopback `host:port[/path]`. Domain rules include
/// subdomains; loopback authorities match exactly. Paths match on a segment boundary.
struct BlockSiteRule: Codable, Hashable, Identifiable {
    var pattern: String
    var id: String { pattern }
    var host: String { pattern.split(separator: "/", maxSplits: 1).first.map(String.init) ?? pattern }
}

struct BlockAppRule: Codable, Hashable, Identifiable {
    var bundleIdentifier: String
    var name: String
    /// T-060 L4: the rule holds only while the focused window's title matches. Absent = the whole app.
    /// Several rules for one app = OR. Older builds ignore the key (the rule then covers the whole app).
    var windowTitle: BlockWindowTitleFilter? = nil
    var id: String { bundleIdentifier + (windowTitle.map { "|" + $0.key } ?? "") }
}

/// T-060 L4: a window-title condition on an app rule. `prefix`/`contains` ignore case and accents;
/// `regex` is an ICU pattern of at most 256 characters, matched on the first 1024 characters of the title.
struct BlockWindowTitleFilter: Codable, Hashable {
    enum Match: String, Codable, CaseIterable { case prefix, contains, regex }
    var match: Match
    var pattern: String
    /// Stable identity of the condition (never the title itself).
    var key: String { match.rawValue + ":" + pattern }
}

struct BlockProgram: Codable, Hashable {
    var ranges: [BlockProgramRange] = []
    /// While in the future, the list and its program can only get stricter.
    var lockedUntil: Date?

    func isLocked(at now: Date) -> Bool { lockedUntil.map { $0 > now } ?? false }
}

struct BlockProgramRange: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    /// ISO weekdays: 1 = Monday … 7 = Sunday.
    var weekdays: Set<Int>
    /// Minutes since local midnight, 0…1440. `end <= start` ends the next day.
    var startMinute: Int
    var endMinute: Int
    /// Absent in older documents: an independently stoppable free range.
    var lock: BlockLock?
    /// The rule's pauses (T-050 D1). Absent = no pause during this range.
    var pause: PausePolicy?
    /// T-060 L2: the password profile of « Mot de passe » and of a password pause. Nil = the global password.
    var passwordProfileID: UUID?
    /// T-portage T1: « Prévenir avant », in minutes. Absent = no banner. Only `ClosingNotices` reads it, the engine never does.
    var warnMinutes: Int?
    /// T-deblocage D1b: the rule's passes. Every range of one rule carries the same id. Absent = none.
    var passes: BlockPasses?

    var effectiveLock: BlockLock { lock ?? .free }

    var crossesMidnight: Bool { endMinute <= startMinute }
    var durationMinutes: Int { crossesMidnight ? 1_440 - startMinute + endMinute : endMinute - startMinute }
}

struct BlockBreaks: Codable, Hashable {
    var count: Int
    var minutes: Int
    /// T-portage E1: as `PausePolicy.stopsTimer`. Nil = the timer goes on.
    var stopsTimer: Bool?
    var timerStops: Bool {
        get { stopsTimer == true }
        set { stopsTimer = newValue ? true : nil }
    }
}

enum BlockLock: String, Codable, CaseIterable {
    /// « Libre »: Arrêter ends it.
    case free
    /// « Difficile »: retype a random text to stop.
    case typing
    /// « Mot de passe »: the global blocking password is required to stop.
    case password
    /// « Verrouillé »: cannot be stopped before its end.
    case locked

    var strength: Int {
        switch self { case .free: return 0; case .typing: return 1; case .password: return 2; case .locked: return 3 }
    }
    var protectsLists: Bool { self == .password || self == .locked }
}

struct BlockSession: Codable, Identifiable, Hashable {
    /// `routine` and `until` are only ever computed (`routineBlocks`, `untilBlocks`): a document that holds one is refused.
    enum Origin: Codable, Hashable { case manual, program(UUID), commitment(UUID), trigger(UUID), focus, routine(UUID), until(UUID) }
    var id: UUID = UUID()
    var listIDs: [UUID]
    var start: Date
    var end: Date
    var lock: BlockLock
    var origin: Origin = .manual
    /// The session's pauses (T-050 D1). Absent = the former pauses of each list (`BlockList.breaks`).
    var pause: PausePolicy?
    /// T-060 L2: the password profile (a held window copies its range's). Nil = the global password.
    var passwordProfileID: UUID?
}

struct BlockDayUsage: Codable, Hashable {
    /// Local day, `yyyy-MM-dd`.
    var day: String
    var quotaSecondsUsed: [UUID: Double] = [:]
    var breaksTaken: [UUID: Int] = [:]
    var breakEnds: [UUID: Date] = [:]
    var slowDownShown: [UUID: Int]?
    var renounced: [UUID: Int]?
    var continued: [UUID: Int]?
    var blocked: [UUID: Int]?
    var earnedSeconds: [UUID: Double]?
    /// Reward and receipt are saved in the same Blocking document, so replay cannot pay twice.
    var earnedSessionIDs: [UUID]?
    /// T-060 L3: when each list's daily grace started (one per local day), and the lists already warned today.
    var graceStarts: [UUID: Date]?
    var softWarned: [UUID]?
    /// r59: quota seconds of the same day counted on other devices (imported by `goalong device-usage import`),
    /// summed per list. Only ever raised within a day: a smaller import never hands quota back.
    var otherDevicesSeconds: [UUID: Double]?
}

/// T-057 F2 (bugs-temps-02): the usage day kept across a zone change, with its absolute bounds (wall frame). Saved, so
/// a relaunch before the old midnight never hands back a used quota or break.
struct BlockUsageDayCarry: Codable, Hashable {
    var day: String
    var start: Date
    var end: Date
}

struct BlockFreeze: Codable, Hashable {
    enum Mode: String, Codable, CaseIterable { case shield, lockScreen }
    var start: Date
    var end: Date
    var mode: Mode
    var allowedApps: [BlockAppRule] = []
}

struct BlockingDocument: Codable, Equatable {
    static let currentVersion = 1
    var version = BlockingDocument.currentVersion
    var lists: [BlockList] = []
    var sessions: [BlockSession] = []
    var usage: BlockDayUsage?
    var freeze: BlockFreeze?
    var clock: BlockingClockState?
    var programSkips: [UUID: Date]?
    var heldPrograms: [BlockSession]?
    var usageHistory: [String: BlockDayUsage]?
    var passwordLock: BlockPasswordLock?
    /// T-060 L2: named passwords of their own. Nil or empty = only the global password (`passwordLock`).
    var passwordProfiles: [BlockPasswordProfile]?
    /// Use of the rules' pause budgets, by `PausePolicy.id` (T-050 D1). The former list pauses stay in `usage`.
    var pauses: [UUID: PauseUsage]?
    /// 1 once the lists' `BlockBreaks` were copied onto their ranges (T-050 D1, point 10).
    var pauseMigration: Int?
    /// Nil outside a zone change, and in a file of an older build.
    var usageDayCarry: BlockUsageDayCarry?
    /// T-063: short passes opened with the block's password on the block screen (« 5 min », « 15 min »), by block id.
    /// Each value is the pass's end. An older build ignores them (stricter). Nil when there is none.
    var passwordPasses: [UUID: Date]?
    /// T-portage E1: the pauses that stop the timer of the running focus session, saved with the pause and with the
    /// longer block. An older build keeps them unread (`unknownKeys`). Nil when no pause ever stopped a timer.
    var timerPauses: [FocusTimerPause]?
    /// T-deblocage D1b: the rules « tant que je n’ai pas fait… », the counters of the passes by `BlockPasses.id`, and the
    /// windows held across a time-zone change. An older build blocks nothing with them and keeps them (`unknownKeys`).
    var untilRules: [BlockUntilEntry]?
    var passUses: [UUID: BlockPassUse]?
    var untilHeld: [UUID: BlockUntilHold]?
    /// T-deblocage D2: the measured things reached or declared in a period in progress. An older build keeps them unread.
    var untilMarks: [BlockUntilMark]?
    /// Top-level keys this build does not know (a newer build wrote them), written back unchanged (T-057
    /// bugs-donnees-04): after a rollback to an older build, the next build still finds its pauses used and its migrations
    /// done. Nil when there is none.
    var unknownKeys: [String: BlockingJSONValue]?

    enum CodingKeys: String, CodingKey {
        case version, lists, sessions, usage, freeze, clock, programSkips, heldPrograms, usageHistory, passwordLock
        case pauses, pauseMigration, usageDayCarry, passwordProfiles, passwordPasses, timerPauses
        case untilRules, passUses, untilHeld, untilMarks
    }
    init(version: Int = currentVersion, lists: [BlockList] = [], sessions: [BlockSession] = [],
         usage: BlockDayUsage? = nil, freeze: BlockFreeze? = nil, clock: BlockingClockState? = nil,
         programSkips: [UUID: Date]? = nil, heldPrograms: [BlockSession]? = nil,
         usageHistory: [String: BlockDayUsage]? = nil, passwordLock: BlockPasswordLock? = nil) {
        self.version = version; self.lists = lists; self.sessions = sessions; self.usage = usage
        self.freeze = freeze; self.clock = clock; self.programSkips = programSkips
        self.heldPrograms = heldPrograms; self.usageHistory = usageHistory; self.passwordLock = passwordLock
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        lists = try c.decode([BlockList].self, forKey: .lists)
        sessions = try c.decode([BlockSession].self, forKey: .sessions)
        usage = try c.decodeIfPresent(BlockDayUsage.self, forKey: .usage)
        freeze = try c.decodeIfPresent(BlockFreeze.self, forKey: .freeze)
        clock = try c.decodeIfPresent(BlockingClockState.self, forKey: .clock)
        programSkips = try c.decodeIfPresent([UUID: Date].self, forKey: .programSkips)
        heldPrograms = try c.decodeIfPresent([BlockSession].self, forKey: .heldPrograms)
        usageHistory = try c.decodeIfPresent([String: BlockDayUsage].self, forKey: .usageHistory)
        // A damaged credential must not make the store recover an older, weaker document.
        passwordLock = try? c.decodeIfPresent(BlockPasswordLock.self, forKey: .passwordLock)
        // Same for a profile: an unreadable entry is dropped (its rules then count as « Verrouillé »).
        passwordProfiles = (try? c.decodeIfPresent([BlockingLenient<BlockPasswordProfile>].self, forKey: .passwordProfiles))
            .flatMap { $0 }.map { $0.compactMap(\.value) }
        pauses = try c.decodeIfPresent([UUID: PauseUsage].self, forKey: .pauses)
        pauseMigration = try c.decodeIfPresent(Int.self, forKey: .pauseMigration)
        usageDayCarry = try? c.decodeIfPresent(BlockUsageDayCarry.self, forKey: .usageDayCarry)
        // An unreadable pass is dropped: the block simply stays on (never weaker).
        passwordPasses = (try? c.decodeIfPresent([UUID: Date].self, forKey: .passwordPasses)) ?? nil
        // Unreadable, the blocks keep the ends they were saved with.
        timerPauses = (try? c.decodeIfPresent([FocusTimerPause].self, forKey: .timerPauses)) ?? nil
        // Never a reason to set the whole file aside: what cannot be read is kept as it is.
        if c.contains(.untilRules) {
            var seen = Set<UUID>()
            let entries = try (try? c.decode([BlockUntilEntry].self, forKey: .untilRules)) ?? [.unreadable(c.decode(BlockingJSONValue.self, forKey: .untilRules))]
            untilRules = entries.filter { $0.rule.map { seen.insert($0.id).inserted } ?? ($0 != .unreadable(.null)) }
        }
        passUses = (try? c.decodeIfPresent([UUID: BlockPassUse].self, forKey: .passUses)) ?? nil
        untilHeld = (try? c.decodeIfPresent([UUID: BlockUntilHold].self, forKey: .untilHeld)) ?? nil
        // Mark by mark: an unreadable one is dropped (its rule closes again), the others stay.
        untilMarks = (try? c.decodeIfPresent([BlockingLenient<BlockUntilMark>].self, forKey: .untilMarks))
            .flatMap { $0 }.map { $0.compactMap(\.value) }
        let all = try decoder.container(keyedBy: BlockingJSONKey.self)
        var unknown: [String: BlockingJSONValue] = [:]
        for key in all.allKeys where CodingKeys(stringValue: key.stringValue) == nil {
            unknown[key.stringValue] = try all.decode(BlockingJSONValue.self, forKey: key)
        }
        unknownKeys = unknown.isEmpty ? nil : unknown
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: BlockingJSONKey.self)
        func key(_ known: CodingKeys) -> BlockingJSONKey { BlockingJSONKey(known.stringValue) }
        try c.encode(version, forKey: key(.version))
        try c.encode(lists, forKey: key(.lists))
        try c.encode(sessions, forKey: key(.sessions))
        try c.encodeIfPresent(usage, forKey: key(.usage))
        try c.encodeIfPresent(freeze, forKey: key(.freeze))
        try c.encodeIfPresent(clock, forKey: key(.clock))
        try c.encodeIfPresent(programSkips, forKey: key(.programSkips))
        try c.encodeIfPresent(heldPrograms, forKey: key(.heldPrograms))
        try c.encodeIfPresent(usageHistory, forKey: key(.usageHistory))
        try c.encodeIfPresent(passwordLock, forKey: key(.passwordLock))
        try c.encodeIfPresent(passwordProfiles, forKey: key(.passwordProfiles))
        try c.encodeIfPresent(pauses, forKey: key(.pauses))
        try c.encodeIfPresent(pauseMigration, forKey: key(.pauseMigration))
        try c.encodeIfPresent(usageDayCarry, forKey: key(.usageDayCarry))
        try c.encodeIfPresent(passwordPasses, forKey: key(.passwordPasses))
        try c.encodeIfPresent(timerPauses, forKey: key(.timerPauses))
        try c.encodeIfPresent(untilRules, forKey: key(.untilRules))
        try c.encodeIfPresent(passUses, forKey: key(.passUses))
        try c.encodeIfPresent(untilHeld, forKey: key(.untilHeld))
        try c.encodeIfPresent(untilMarks, forKey: key(.untilMarks))
        // A known key always wins: an unknown value never replaces what this build writes.
        for (name, value) in unknownKeys ?? [:] where CodingKeys(stringValue: name) == nil {
            try c.encode(value, forKey: BlockingJSONKey(name))
        }
    }
}

struct BlockingJSONKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ name: String) { stringValue = name }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Any JSON value, kept as read (`BlockingDocument.unknownKeys`).
indirect enum BlockingJSONValue: Codable, Hashable {
    case null, bool(Bool), int(Int64), double(Double), string(String), array([BlockingJSONValue]), object([String: BlockingJSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(Int64.self) { self = .int(value) }
        else if let value = try? c.decode(Double.self) { self = .double(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode([BlockingJSONValue].self) { self = .array(value) }
        else { self = .object(try c.decode([String: BlockingJSONValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .int(let value): try c.encode(value)
        case .double(let value): try c.encode(value)
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }
}

/// One thing blocking right now, as the page shows it: a manual session or a program window.
struct BlockingActiveBlock: Identifiable, Hashable {
    var id: UUID
    var listIDs: [UUID]
    var start: Date
    var end: Date
    var lock: BlockLock
    var origin: BlockSession.Origin
    /// Per list: breaks left today, current break end, quota seconds left today.
    var breaksLeft: [UUID: Int] = [:]
    var breakEnds: [UUID: Date] = [:]
    var quotaSecondsLeft: [UUID: Double] = [:]
    /// Per list: the pauses this block allows (T-050 D1). Absent = no pause.
    var pauses: [UUID: PausePolicy] = [:]
    /// Feedback for the particular list selected by enforcement, including multi-list sessions.
    var feedback: BlockingListFeedback?
    /// T-060 L2: the password that stops it (« Mot de passe ») or opens its password pause. Nil = the global one.
    var passwordProfileID: UUID?
    /// T-063: set by `enforce` on the copy shown on the block screen only.
    var screen: BlockScreenOffer?
}

/// Decodes one array element, or nil when it is unreadable.
struct BlockingLenient<Value: Decodable>: Decodable {
    var value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

struct BlockingBrowserSupport: Identifiable, Hashable {
    var bundleIdentifier: String
    var name: String
    var supported: Bool
    var id: String { bundleIdentifier }
}

enum BlockingProtectionLevel: String, Codable, CaseIterable { case standard, strict }

struct BlockingProtectionState: Hashable {
    enum Component: Hashable { case notInstalled, awaitingApproval, running, failed(String) }
    var level: BlockingProtectionLevel = .standard
    var component: Component = .notInstalled
    var launchAtLogin = false
    /// The kill guard (spec K); `.running` makes the level strict.
    var guardian: Component = .notInstalled
}

struct BlockingFrictionPresentation: Equatable {
    var listID: UUID
    var key: String
    var name: String
    var shownAt: Date
    var readyAt: Date
    var occurrence: Int
    static func key(_ target: BlockingObservation, listID: UUID) -> String {
        let destination = target.isBrowser ? "host:" + (BlockingRules.normalize(target.url ?? "")?.split(separator: "/").first.map(String.init) ?? "") : "app:" + target.bundleIdentifier
        return listID.uuidString + "|" + destination
    }
}

enum BlockingEditCheck: Equatable {
    case allowed
    case refused(String)
}

/// A fixed catalog the member taps to add. Never computed from history or the work agent.
struct BlockSuggestion: Identifiable, Hashable {
    var id: String
    var title: String
    var symbol: String
    var sites: [String]
    var apps: [BlockAppRule] = []

    static let catalog: [BlockSuggestion] = [
        BlockSuggestion(id: "social", title: "Réseaux sociaux", symbol: "person.2",
                        sites: ["x.com", "instagram.com", "facebook.com", "tiktok.com", "linkedin.com",
                                "threads.net", "bsky.app", "snapchat.com"]),
        BlockSuggestion(id: "video", title: "Vidéo", symbol: "play.rectangle",
                        sites: ["youtube.com", "netflix.com", "twitch.tv", "primevideo.com",
                                "disneyplus.com", "canalplus.com", "dailymotion.com"]),
        BlockSuggestion(id: "news", title: "Actualités", symbol: "newspaper",
                        sites: ["lemonde.fr", "lefigaro.fr", "bfmtv.com", "liberation.fr",
                                "francetvinfo.fr", "20minutes.fr", "news.google.com"]),
        BlockSuggestion(id: "forums", title: "Forums", symbol: "bubble.left.and.bubble.right",
                        sites: ["reddit.com", "news.ycombinator.com", "jeuxvideo.com", "9gag.com"]),
        BlockSuggestion(id: "shopping", title: "Achats", symbol: "bag",
                        sites: ["amazon.fr", "amazon.com", "leboncoin.fr", "vinted.fr", "aliexpress.com",
                                "temu.com", "zalando.fr"]),
        BlockSuggestion(id: "messages", title: "Messageries", symbol: "message",
                        sites: ["web.whatsapp.com", "messenger.com", "discord.com", "web.telegram.org"],
                        apps: [BlockAppRule(bundleIdentifier: "net.whatsapp.WhatsApp", name: "WhatsApp"),
                               BlockAppRule(bundleIdentifier: "com.hnc.Discord", name: "Discord"),
                               BlockAppRule(bundleIdentifier: "ru.keepcoder.Telegram", name: "Telegram"),
                               BlockAppRule(bundleIdentifier: "com.apple.MobileSMS", name: "Messages")]),
    ]
}
#endif
