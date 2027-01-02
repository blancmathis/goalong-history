#if os(macOS)
import AppKit
import Combine
import Foundation
import GoalongGuardCore
import LocalHistoryCore
import LocalHistoryQueryCLI

/// Owns the module while it is on. Created by `BlockingRuntime` only when
/// `goalong.module.blocking.enabled` is true; destroyed when it is turned off.
/// Contract for the page: docs/BLOCKING.md « API for the UI ».
@MainActor final class BlockingController: ObservableObject {
    @Published private(set) var lists: [BlockList]
    /// Exact at every sample. Its quota left is display only (enforcement reads the usage), and moves every 0.75 s while a
    /// limited app is used: an open page redraws (about 50 ms) only when what it shows changes.
    private(set) var activeBlocks: [BlockingActiveBlock] = [] {
        willSet {
            guard !Self.looksTheSame(activeBlocks, newValue) else { return }
            objectWillChange.send(); activeBlocksWillChange.send(newValue)
        }
    }
    let activeBlocksWillChange = PassthroughSubject<[BlockingActiveBlock], Never>()
    /// The quota left counts by half-minute, and to the second in its last minute.
    static func looksTheSame(_ old: [BlockingActiveBlock], _ new: [BlockingActiveBlock]) -> Bool {
        func shown(_ block: BlockingActiveBlock) -> BlockingActiveBlock {
            var block = block
            block.quotaSecondsLeft = block.quotaSecondsLeft.mapValues { $0 <= 60 ? -$0 : ($0 / 30).rounded(.up) }
            return block
        }
        return old.count == new.count && zip(old, new).allSatisfy { shown($0) == shown($1) }
    }
    /// Program ranges stopped by the member until their end (read by the page « Blocages »; no write).
    var stoppedProgramRanges: Set<UUID> { Set(stoppedProgramRangeEnds.keys) }
    /// The same ranges, each with the end of its stop, in the controller's frame (read by the phone link; no write).
    var stoppedProgramRangeEnds: [UUID: Date] {
        let now = clock()
        return (document.programSkips ?? [:]).filter { $0.value > now }
    }
    @Published private(set) var scheduledBlocks: [BlockSession] = []
    @Published private(set) var hasPassword = false
    /// T-060 L2: the password profiles, without any secret (name and « défini »), for the pages.
    @Published private(set) var passwordProfiles: [BlockPasswordProfileSummary] = []
    @Published private(set) var quitRequiresPassword = false
    @Published private(set) var freeze: BlockFreeze?
    /// A screen of Blocage is up now: nothing else comes over it.
    var showsScreen: Bool { freeze != nil || backend?.showsScreen == true }
    @Published private(set) var nextProgramStart: (listID: UUID, date: Date)?
    @Published private(set) var siteBlockingAvailable = true
    @Published private(set) var browsers: [BlockingBrowserSupport] = []
    @Published private(set) var protection = BlockingProtectionState()
    @Published var error: String?
    /// P3 (T-059): the proof of a protected rule's stop, read before any weakening write.
    var stopGrant: RuleStopGrant = .shared
    /// Asks the member for a stop (the app sets a modal alert; nil in tests = refuse without asking).
    var askStop: ((BlockLock) -> Bool)?
    /// T-060 L2: the same, when the stop names a password profile (one step per password). Nil = refuse.
    var askProfileStop: ((BlockLock, Set<UUID?>) -> Bool)?
    /// The list a harmless deletion just removed, until « Annuler » times out (lot 2b).
    @Published private(set) var undoableDeletion: BlockList?
    private var undoTask: Task<Void, Never>?
    @Published private(set) var friction: BlockingFrictionPresentation?
    /// Published for anything but the quota seconds, which move at every sample: `activeBlocks` shows those.
    private(set) var frictionUsage: BlockDayUsage? {
        willSet {
            var old = frictionUsage, new = newValue
            old?.quotaSecondsUsed = [:]; new?.quotaSecondsUsed = [:]
            if old != new { objectWillChange.send() }
        }
    }
    @Published private(set) var attemptsToday: [UUID: Int] = [:]
    @Published private(set) var earnedMinutesToday: [UUID: Double] = [:]
    var totalAttemptsToday: Int {
        attemptsToday.values.reduce(0) { total, count in total > Int.max - count ? Int.max : total + count }
    }
    private var frictionTarget: BlockingObservation?
    private var frictionAllowances: [String: Date] = [:]
    private var suppressedAppFriction: Set<String> = []

    private var document: BlockingDocument
    /// The Mac wall clock. Read only by `clock()`: decisions never see it raw (T-044 r5).
    private let wallClock: () -> Date
    private let store: BlockingStore?
    private let backend: BlockingEnforcementBackend?
    /// Fixed copy of `calendarProvider()`. `followTimeZone` swaps it after a zone change, once it has held
    /// the locked windows in progress and the usage day in progress (docs/BLOCKING.md, « Time zone »).
    private var calendar: Calendar
    private let calendarProvider: () -> Calendar
    /// Usage day kept across a zone change until its old midnight, so quotas and breaks never reset early.
    /// Kept in the document (T-057 F2, bugs-temps-02): a relaunch keeps it.
    private var usageDayCarry: (day: String, start: Date, end: Date)? {
        get { document.usageDayCarry.map { ($0.day, $0.start, $0.end) } }
        set { document.usageDayCarry = newValue.map { BlockUsageDayCarry(day: $0.day, start: $0.start, end: $0.end) } }
    }
    private var systemObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private let continuous: () -> Double
    private let boot: () -> String
    private let runsTimers: Bool
    /// How often the timer re-reads the running apps while an app trigger exists. Tests shorten it.
    private let appTriggerPollSeconds: TimeInterval
    private let runningApps: () -> Set<String>
    private var suppressedTriggers: Set<UUID> = []
    private var lastAttemptAt: [String: Date] = [:]
    private var presentedAttempt: String?
    private var presentedAppAttempts: [Int32: String] = [:]
    private var timer: Timer?
    private var lastClock: BlockingClockState?
    private var lastSavedAt = Date.distantPast
    private var lastRefresh = Date.distantPast
    /// T-060 B: blocks already announced (block id + list id + start), and the last look ahead.
    private var upcomingWarned: Set<String> = []
    private var lastUpcomingCheck = Date.distantPast
    private var storeFailed = false
    /// Last end written for uninstall.sh; `.none` until the first refresh writes it.
    private var lockMarker: Date?? = .none
    /// Last end written to `guard-until` (spec K); a deleted file is rewritten while a severe block runs.
    private var guardMarker: Date?? = .none
    /// Read by `BlockingRuntime` only, to hand it to the red screen's keeper when the module is switched off.
    let guardClient: GoalongGuardClienting?
    /// A protected red-screen range in progress (wall frame), set by `BlockingRuntime`: it arms the guard exactly like a
    /// severe block (T-048 B4). `.unknown` until the red screen has reported at launch: a marker it left stays.
    var redScreen: RedScreenGuardDemand = .until(nil)
    /// The launch-at-login notice last shown in `error`: cleared there once the component is fine again.
    private var protectionNotice: String?
    private var lastGood: BlockingDocument?
    private(set) var lastObservation: BlockingObservation?
    /// The last regular app in front that no list stopped: the cover's « Revenir à » target (T-060 L1).
    private(set) var lastAllowedApp: BlockingCoverReturn?
    private var unreadableSince: [Int32: Date] = [:]
    /// T-060 L4: first sample whose window title could not be read, for an allowOnly title condition.
    private var titleUnreadableSince: [Int32: Date] = [:]
    var onObservationRequirementChanged: ((Bool) -> Void)?
    /// Called after each refresh, sample or allowance: the timer capsule re-reads `timerInput`.
    var onTimerInputChanged: (() -> Void)?
    /// True while the running Concentration session blocks this list, breaks included.
    var focusSessionUsesList: (UUID) -> Bool = { _ in false }
    /// The routines that block lists until they are done (T-portage E2): read at each decision, never stored here.
    var routineRules: () -> [BlockRoutineRule] = { [] }
    /// T-deblocage D1b: what is known of the thing a rule « tant que » waits for. Nil until it is wired: not read yet.
    var untilFacts: ((BlockUntilThing) -> BlockUntilFact)?
    /// The same, read whatever the interface: asked for a rule that is not « Libre » when `untilFacts` says `.off`.
    var untilFactsWhenOff: ((BlockUntilThing) -> BlockUntilFact)?
    /// « C’est fait » (true) or its undo, on a day `yyyy-MM-dd`. False: not written.
    var markUntil: ((BlockUntilThing, String, Bool) -> Bool)?
    /// D2, the measures (`UntilMeasures`): reads them again now (true while it reads), a rule was written, where the member
    /// works, and « Reprendre » the recording.
    var untilCheck: (() -> Bool)?
    var untilRulesChanged: (() -> Void)?
    var untilWorkPlaces: (() -> UntilMeasures.Places)?
    /// The things of a rule being written: their figures are read once.
    var untilPrepare: (([BlockUntilThing]) -> Void)?
    var untilResume: (() -> Bool)?
    /// The trusted instant this controller started.
    private(set) var startedAt = Date.distantPast
    /// A block owned by the running focus session's phase (its timer moves it, « + 15 min » does not).
    var isFocusBlock: (UUID) -> Bool = { _ in false }
    /// T-portage E1: the work phase that runs now, for a pause that stops its timer. Nil: no session, or its rest.
    var focusWork: () -> FocusWork? = { nil }
    /// A pause just stopped the timer, or gave time back: the focus session reads `focusTimerPauses`.
    var onFocusTimerPause: (() -> Void)?
    /// The pause a click on list `listID` would take stops the timer of the running session.
    func pauseStopsTimer(listID: UUID) -> Bool { pausePool(for: listID)?.policy.timerStops ?? false }
    /// The timer pauses of a focus session (trusted frame).
    func focusTimerPauses(of session: UUID) -> [FocusTimerPause] { (document.timerPauses ?? []).filter { $0.sessionID == session } }
    /// The pause of list `listID` just granted stops the timer of the running session, when it targets one of its lists.
    /// Changes the document only: the caller's `commit` saves the pause, the pause of the timer and the longer block together.
    private func stopTimer(policy: PausePolicy, listID: UUID, from start: Date, to end: Date?) -> Bool {
        guard policy.timerStops, let end, let work = focusWork() else { return false }
        let targeted = work.listIDs.contains(listID)
            || activeBlocks.contains { block in block.listIDs.contains { work.listIDs.contains($0) && block.pauses[$0]?.id == policy.id } }
        return targeted && document.startTimerPause(work, poolID: policy.id, listID: listID, from: start, to: end)
    }
    private var observing = false
    private var quitAuthorization: (blocks: Set<BlockingActiveBlock>, keys: Set<UUID?>, expires: Date)?
    var hasTimer: Bool { timer != nil }
    var snapshot: BlockingDocument { document }
    var needsObservation: Bool {
        guard !activeBlocks.isEmpty || freeze != nil || nextProgramStart.map({ $0.date.timeIntervalSince(clock()) <= 60 }) == true else { return false }
        return freeze != nil || lists.contains { list in
            (activeBlocks.contains { $0.listIDs.contains(list.id) }
             || document.sessions.contains { $0.listIDs.contains(list.id) && $0.start > clock() && $0.start.timeIntervalSince(clock()) <= 60 }
             || BlockingSchedule.nextStart(of: list.program, after: clock(), calendar: calendar).map({ $0.timeIntervalSince(clock()) <= 60 }) == true
             || computedStarts(after: clock()).contains { $0.listIDs.contains(list.id) && $0.date.timeIntervalSince(clock()) <= 60 })
             && (list.mode == .allowOnly || !list.apps.isEmpty || !list.sites.isEmpty || !(list.keywords ?? []).isEmpty)
        }
    }
    /// Read for each blocking request; upcoming lists do not read titles.
    /// T-060 L4: window-title conditions of active lists, by app; only these apps get their title read.
    var activeWindowTitleFilters: [String: [BlockWindowTitleFilter]] {
        let now = clock()
        return BlockingRules.windowTitleFilters(lists.filter { list in
            activeBlocks.contains { $0.listIDs.contains(list.id) && $0.start <= now && $0.end > now }
        })
    }
    var activeKeywords: [String] {
        let now = clock()
        return Array(Set(lists.filter { list in
            activeBlocks.contains { $0.listIDs.contains(list.id) && $0.start <= now && $0.end > now }
        }.flatMap { $0.keywords ?? [] })).sorted()
    }

    init(document: BlockingDocument = BlockingDocument(), clock: @escaping () -> Date = Date.init, // wall: the raw clock, read only by `clock()`
         store: BlockingStore? = nil, backend: BlockingEnforcementBackend? = nil,
         calendar: Calendar = .autoupdatingCurrent, calendarProvider: (() -> Calendar)? = nil, continuous: @escaping () -> Double = BlockingClock.continuous,
         boot: @escaping () -> String = BlockingClock.bootID, runsTimers: Bool = false,
         appTriggerPollSeconds: TimeInterval = 5,
         guardClient: GoalongGuardClienting? = nil, redScreen: RedScreenGuardDemand = .until(nil),
         runningApps: @escaping () -> Set<String> = {
             Set(NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.compactMap(\.bundleIdentifier))
         }) {
        self.document = document; self.lists = document.lists; self.freeze = document.freeze
        self.wallClock = clock; self.store = store; self.backend = backend
        let provider = calendarProvider ?? { calendar }
        self.calendarProvider = provider; self.calendar = Self.frozen(provider())
        self.continuous = continuous; self.boot = boot; self.runsTimers = runsTimers; self.appTriggerPollSeconds = appTriggerPollSeconds
        self.runningApps = runningApps
        self.guardClient = guardClient; self.redScreen = redScreen
        if let store {
            do {
                // T-057 L4 (blocage-04): what is over is judged in the trusted frame of the samples kept.
                let loaded = try store.loadRecovering(now: clock(), // wall: the raw clock passed in, lowered by the samples
                                                      trusted: { BlockingClock.trusted(wall: clock(), continuous: continuous(), boot: boot(), last: $0) }) // wall: measured from a kept sample
                self.document = loaded.document
                switch loaded.recovery {
                case .none: break
                case .previous: self.error = "Le fichier de blocage était abîmé : Goalong a repris sa copie de secours. La dernière modification peut manquer."
                case .reset: self.error = "Le fichier de blocage et sa copie de secours étaient illisibles : Goalong repart sans listes. Les fichiers abîmés restent dans son dossier."
                }
                if loaded.restored > 0 { self.error = ProtectedFloor.restoredText }
                if loaded.copyUnavailable { self.error = ProtectedFloor.unavailableText }
            } catch { failStore() }
        }
        let migratedDays = migrateLegacyDayKeys()
        if migratePauses() || migratedDays, let store, !storeFailed {
            let wall = clock() // wall: the raw clock passed in, lowered by the loaded sample
            let now = min(wall, BlockingClock.trusted(wall: wall, continuous: continuous(), boot: boot(), last: self.document.clock))
            do { try store.save(self.document, now: now) } catch { failStore() }
        }
        lastGood = self.document
        lastClock = BlockingClock.upgraded(self.document.clock, wall: wallClock(), continuous: continuous(), boot: boot()) // wall: the format upgrade sample
        self.document.clock = lastClock
        startedAt = self.clock()
        backend?.appStillBlocked = { [weak self] target in
            guard let self else { return false }
            self.refresh(enforceLast: false)
            let now = self.clock(), usage = self.todayUsage()
            return self.lists.contains { list in
                list.effectiveAction == .block &&
                self.activeBlocks.contains { $0.listIDs.contains(list.id) }
                    && self.pauseEnd(of: list.id, at: now) == nil
                    && (list.quotaMinutesPerDay == nil || !BlockingRules.quotaAllows(target, list: list, usage: usage, at: now, blocks: self.activeBlocks))
                    && BlockingRules.wouldBlock(target, list: list)
            }
        }
        guardClient?.onChange = { [weak self] in self?.refresh(enforceLast: false) }
        backend?.siteActionStillRequired = { [weak self] in self?.siteActionStillRequired($0) == true }
        backend?.codeRelease = { [weak self] typed, listID, what in
            guard let self else { return .refused(reason: "Goalong ne peut pas vérifier le code maintenant.") }
            return await self.releaseWithPasswordPrepared(typed, listID: listID, what, over: self.screenTargets[listID])
        }
        backend?.screenAct = { [weak self] act, asked, target in self?.answer(act, asked: asked, target: target) }
        backend?.siteActionDeadline = { [weak self] target in self.flatMap { c in c.siteActionDeadline(target).map(c.wallFrame) } }
        backend?.onBlockPresented = { [weak self] target, id in self?.recordBlockedPresentation(target, listID: id) }
        if runsTimers {
            for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSCalendarDayChanged, Notification.Name("NSSystemClockDidChangeNotification")] {
                systemObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    if name == .NSSystemTimeZoneDidChange { NSTimeZone.resetSystemTimeZone() }
                    MainActor.assumeIsolated { self?.refresh() }
                })
            }
            // Timers do not fire during sleep: refresh on wake so a program or session due meanwhile starts at once.
            for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
                workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                })
            }
        }
        refresh()
    }

    func shutdown() {
        refresh(enforceLast: false)
        if !hasLocks {
            let hadSessions = !document.sessions.isEmpty
            // Quitting before a one-off start must preserve the scheduled commitment. A started « Difficile »
            // block survives too: only its typed text ends it (C8-01).
            document.sessions.removeAll { $0.start <= clock() && $0.lock == .free }
            if hadSessions, let store {
                do { try store.save(document, now: clock()) } catch { failStore() }
            }
        }
        timer?.invalidate(); timer = nil
        systemObservers.forEach(NotificationCenter.default.removeObserver); systemObservers.removeAll()
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver); workspaceObservers.removeAll()
        onObservationRequirementChanged?(false); onObservationRequirementChanged = nil
        onTimerInputChanged = nil
        clearFriction(); frictionAllowances.removeAll()
        backend?.shutdown()
        backend?.onBlockPresented = nil
    }

    /// Anything the member committed to and cannot undo before its end.
    var hasLocks: Bool { lockedUntil != nil }
    /// Why the Blocage module cannot be switched off now, or nil. A lock refuses it; so does any started block
    /// or program window other than « Libre »: switching off once stopped a « Difficile » block without its
    /// typed text (C8-04). Typing the text ends the block and reopens the switch.
    var moduleOffRefusal: String? {
        if hasLocks { return "Le module ne peut pas être désactivé pendant un verrou." }
        let now = clock()
        let running = activeBlocks.contains { $0.lock != .free && $0.start <= now && $0.end > now }
            || document.sessions.contains { $0.lock != .free && $0.start <= now && $0.end > now }
        return running ? tu("Le module ne peut pas être désactivé pendant un blocage « Difficile » : arrêtez-le d’abord en retapant le texte.") : nil
    }
    /// T-059 lot 2: the strongest stop of a protected rule that switching the module off would stop: any list range
    /// (running or not) and any session not over. Nil = nothing protected.
    var moduleOffRuleStop: BlockLock? {
        let now = clock()
        let locks = lists.flatMap { $0.program.ranges.map { effectiveLock($0) } }
            + document.sessions.filter { $0.end > now }.map { effectiveLock($0) }
        // D1b: a rule « tant que », at any time, as a protected range.
        let until: [BlockLock] = untilRules.map { effectiveLock($0.lock, key: $0.passwordProfileID) }
        return (locks + until).filter { $0 != .free }.max { $0.strength < $1.strength }
    }
    /// T-060 L2: the passwords the module switch's stop names (nil = the global password).
    var moduleOffRuleKeys: Set<UUID?> {
        let now = clock()
        let until: [UUID?] = untilRules.filter { effectiveLock($0.lock, key: $0.passwordProfileID) == .password }.map(\.passwordProfileID)
        return Set(lists.flatMap { $0.program.ranges.filter { effectiveLock($0) == .password }.map(\.passwordProfileID) }
            + document.sessions.filter { $0.end > now && effectiveLock($0) == .password }.map(\.passwordProfileID)).union(until)
    }
    /// The module switch passes the protected rules' stop (`stopGrant`); « Verrouillé » refuses. Nil = it may go off.
    var moduleOffRuleRefusal: String? {
        guard let lock = moduleOffRuleStop else { return nil }
        if lock == .locked { return RuleStopGrant.lockedText }
        return stopGrant.covers(lock, keys: moduleOffRuleKeys) ? nil : tu("Une règle protégée (« \(lock.title) ») tourne dans \(GoalongPageName.blocking) : passez son arrêt pour le désactiver.")
    }
    /// End of the latest commitment. A store error is not a lock: it refuses edits, never quitting.
    var lockedUntil: Date? {
        let now = clock()
        let ends = activeBlocks.filter { $0.lock.protectsLists }.map(\.end)
            + document.sessions.filter { effectiveLock($0).protectsLists }.map(\.end)
            + lists.compactMap { $0.program.lockedUntil } + [freeze?.end].compactMap { $0 }
        return ends.filter { $0 > now }.max()
    }

    /// End of the latest severe block already running: a locked or password block, a started locked
    /// session, a locked program or a freeze. Only then does the guard reopen a killed Goalong (spec K §2).
    /// Unlike `lockedUntil`, a locked session that has not started yet arms nothing.
    var severeUntil: Date? {
        let now = clock()
        let ends = activeBlocks.filter { $0.lock.protectsLists && $0.start <= now }.map(\.end)
            + document.sessions.filter { $0.start <= now && effectiveLock($0).protectsLists }.map(\.end)
            + lists.compactMap { $0.program.lockedUntil } + [freeze?.end].compactMap { $0 }
        return ends.filter { $0 > now }.max()
    }
    /// The one « protégé » predicate (`GoalongProtection`, trusted frame): the latest severe block or protected
    /// red-screen range. « Quitter » and SIGTERM read it.
    var protectedUntil: Date? { protection(redScreenCounts: true, keptMarker: true) }
    /// End the guard holds: the same predicate, a protected red-screen range counting only with the member's consent
    /// to the current `GuardConsent.text` (T-048 B5). A block arms it as before.
    /// (`refresh` keeps the launch marker for the guard itself.)
    var guardUntil: Date? { protection(redScreenCounts: guardClient?.hasConsent ?? true, keptMarker: false) }
    private func protection(redScreenCounts: Bool, keptMarker: Bool) -> Date? {
        let severe = severeUntil
        var red: Date?
        if redScreenCounts, case .until(let end?, _) = redScreen { red = trusted(end) }
        if keptMarker { red = red ?? keptRedScreenMarker(severe: severe) }
        return GoalongProtection.until(severe: severe, redScreen: red, now: clock())
    }
    /// Launch, before the red screen reports: the `guard-until` its protected range left (`GoalongProtection.kept`).
    private func keptRedScreenMarker(severe: Date?) -> Date? {
        guard case .unknown = redScreen, let store, !storeFailed else { return nil }
        let wall = wallFrame(clock())
        return GoalongProtection.kept(GoalongGuardFiles.files(for: store.directory).readMarker(now: wall), now: wall,
                                      severe: severe.map(wallFrame)).map(trusted)
    }
    /// The strongest stop rule of the protected red-screen range in progress, nil when none runs.
    var redScreenLock: BlockLock? {
        if case .unknown = redScreen { return keptRedScreenMarker(severe: severeUntil) == nil ? nil : .locked }
        guard case .until(let end?, let lock) = redScreen, lock != .free, trusted(end) > clock() else { return nil }
        return lock
    }
    /// « Quitter » during a protection: same rule for a block and a protected red-screen range.
    var quitRule: GoalongProtection.Quit {
        GoalongProtection.quit(blocksLocked: activeBlocks.contains { $0.lock == .locked && $0.end > clock() }
                                   || lists.contains { $0.program.isLocked(at: clock()) } || (freeze?.end ?? .distantPast) > clock(),
                               blocksPassword: activeBlocks.contains { $0.lock == .password }, redScreenLock: redScreenLock)
    }
    /// Confirmations that can arm the guard first add `GuardConsent.text`.
    var guardNeedsConsent: Bool { guardClient?.needsConsent ?? false }
    /// The member accepted a confirmation that showed `GuardConsent.text` (or a protected range with it).
    func recordGuardConsent() {
        guard let guardClient, !guardClient.hasConsent else { return }
        guardClient.recordConsent()
        refresh(enforceLast: false)
    }
    /// « Retirer le service de protection »: disabled (T-059 lot 5; hidden before) while any lock is running or planned, a weekly locked or
    /// password range included. A planned locked block was confirmed with the service in place: at its start
    /// the service would come back, with its macOS notification, and no new consent sentence (R5-garde-02).
    var canRemoveGuard: Bool {
        // `protectedUntil`, the predicate « Quitter » reads (T-059 lot 5): a protected red-screen range counts even
        // without the block consent, now that continuity can register the service without it.
        guardClient?.canRemove == true && lockedUntil == nil && protectedUntil == nil
            && !lists.contains { $0.program.ranges.contains { effectiveLock($0).protectsLists } }
    }
    /// T-059 lot 5: the button shows whenever the service is installed, disabled with this sentence while
    /// `canRemoveGuard` (the only rule) refuses it.
    static let guardRemovalBlocked = "Retrait impossible pendant un verrou ou une règle protégée."
    var showsRemoveGuard: Bool { guardClient?.canRemove == true }
    var guardRemovalRefusal: String? { showsRemoveGuard && !canRemoveGuard ? Self.guardRemovalBlocked : nil }
    /// « Réessayer » under a failed protection level (R-89).
    func retryGuardService() {
        guardClient?.retry()
        refresh(enforceLast: false)
    }
    func removeGuardService() {
        refresh(enforceLast: false)
        guard canRemoveGuard else { return }
        guardClient?.removeService()
    }

    /// True when `guard-until` must be written: memo out of date, or the file differs from `wanted`
    /// (read back while a severe block runs; a cheap stat otherwise).
    static func guardMarkerNeedsWrite(memo: Date??, wanted: Date?, files: GuardFiles, now: Date) -> Bool {
        guard memo == .some(wanted) else { return true }
        guard let wanted else { return files.markerExists() }
        return files.readMarker(now: now) != .date(wanted)
    }

    /// A password cannot override an overlapping hard lock or a freeze.
    /// « Quitter » refused until the end: a locked block, program or freeze, or a locked red-screen range.
    /// A « Difficile » range also refuses here: its text is typed on the red-screen page first.
    var quitIsLocked: Bool {
        switch quitRule { case .locked, .redScreenPage: return true; case .allowed, .password: return false }
    }
    var requiresLaunchAtLogin: Bool {
        hasLocks || document.sessions.contains { $0.end > clock() && ($0.start > clock() || $0.lock != .free) }
            || lists.contains { !$0.program.ranges.isEmpty }
    }
    /// A « Mot de passe » rule without a valid credential holds as « Verrouillé ». `key`: its password profile
    /// (T-060 L2; nil = the global password). An unknown or unreadable profile is the same as a missing password.
    func effectiveLock(_ lock: BlockLock, key: UUID? = nil) -> BlockLock {
        lock == .password && !passwordAvailable(key) ? .locked : lock
    }
    private func effectiveLock(_ range: BlockProgramRange) -> BlockLock { effectiveLock(range.effectiveLock, key: range.passwordProfileID) }
    private func effectiveLock(_ session: BlockSession) -> BlockLock { effectiveLock(session.lock, key: session.passwordProfileID) }
    /// The credential of one password (nil key = the global one).
    private func credential(_ key: UUID?) -> BlockPasswordLock? {
        guard let key else { return document.passwordLock }
        return document.passwordProfiles?.first { $0.id == key }?.lock
    }
    private func setCredential(_ key: UUID?, _ value: BlockPasswordLock?) {
        guard let key else { document.passwordLock = value; return }
        guard let index = document.passwordProfiles?.firstIndex(where: { $0.id == key }) else { return }
        document.passwordProfiles?[index].lock = value
    }
    /// True when this password exists and is readable.
    func passwordAvailable(_ key: UUID?) -> Bool { credential(key)?.isValid == true }
    func passwordProfileName(_ id: UUID) -> String? { document.passwordProfiles?.first { $0.id == id }?.name }
    /// The passwords of the « Mot de passe » ranges of a list (nil = the global password).
    private func passwordKeys(_ list: BlockList?) -> Set<UUID?> {
        rangePasswordKeys(list).union(list.map { untilLocks($0.id).filter { $0.lock == .password }.map(\.key) } ?? [])
    }
    private func rangePasswordKeys(_ list: BlockList?) -> Set<UUID?> {
        Set((list?.program.ranges ?? []).filter { effectiveLock($0) == .password }.map(\.passwordProfileID))
    }
    /// A changed range set may not name a password that is not defined (T-060 L2). Nil = fine.
    private func passwordReferenceRefusal(_ next: BlockList, existing: BlockList?) -> String? {
        guard next.program.ranges != existing?.program.ranges else { return nil }
        for range in next.program.ranges {
            if let key = range.passwordProfileID, document.passwordProfiles?.contains(where: { $0.id == key }) != true,
               existing?.program.ranges.first(where: { $0.id == range.id })?.passwordProfileID != key {
                return tu("Ce mot de passe n’existe plus : choisissez-en un autre pour la plage.")
            }
            guard range.effectiveLock == .password, !passwordAvailable(range.passwordProfileID) else { continue }
            if let old = existing?.program.ranges.first(where: { $0.id == range.id }), old.effectiveLock == .password,
               old.passwordProfileID == range.passwordProfileID { continue }
            return range.passwordProfileID == nil ? tu("Définissez d’abord le mot de passe de blocage.")
                : tu("Ce mot de passe est illisible : choisissez-en un autre pour la plage.")
        }
        return nil
    }

    var suggestions: [BlockSuggestion] { BlockSuggestion.catalog }

    func list(_ id: UUID) -> BlockList? { lists.first { $0.id == id } }

    // MARK: Lists

    /// `assuming`: a dry run only (`checkPlan`), as if these passwords were passed. Nothing is written with it.
    func editCheck(_ next: BlockList, assuming: Set<UUID?>? = nil) -> BlockingEditCheck {
        if storeFailed { return .refused(tu("Le fichier de blocage est illisible. Relancez Goalong avant toute modification.")) }
        if let reason = next.reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           BlockingRules.normalizeReason(reason) == nil { return .refused("La raison doit contenir de 1 à 140 caractères.") }
        if next.triggers?.focus == true { return .refused("Les filtres Focus ne sont pas disponibles dans cette version.") }
        if let triggers = next.triggers, !BlockingRules.validTriggers(triggers, list: next) {
            return .refused(tu("Choisissez des apps déclencheuses autorisées, sans doublon et que cette liste ne bloque pas."))
        }
        if let earn = next.earn, !earn.valid || next.quotaMinutesPerDay == nil {
            return .refused("Le temps gagné exige un quota et des durées dans les limites indiquées.")
        }
        if let soft = next.softLimit, !soft.valid || next.quotaMinutesPerDay == nil {
            return .refused("L’alerte et le sursis exigent un quota, de 1 à 30 min, et des sites valides.")
        }
        let existing = list(next.id)
        if next.program.ranges.contains(where: { $0.effectiveLock == .password }), !hasPassword,
           next.program.ranges.contains(where: { $0.effectiveLock == .password && $0.passwordProfileID == nil }),
           next.program.ranges != existing?.program.ranges {
            return .refused(tu("Définissez d’abord le mot de passe de blocage."))
        }
        if let refusal = passwordReferenceRefusal(next, existing: existing) { return .refused(refusal) }
        guard let current = existing else { return .allowed }
        if changesRunningPasses(current, next) { return .refused(Self.untilReadOnly) }
        // P3 (T-059): a protected rule not running is weakened only through its stop (`RuleStopGrant`).
        guard isStricterOnly(current.id) else {
            if let need = ownWeakeningStop(next),
               !stopGrant.covers(need, keys: passwordKeys(current)),
               !(need == .password && assuming.map { keys in
                   let own = passwordKeys(current)
                   return (own.isEmpty ? [nil] : own).isSubset(of: keys)
               } == true) {
                return .refused(RuleStopGrant.needText(need))
            }
            return .allowed
        }
        let holding = Set(activeBlocks.filter { $0.listIDs.contains(current.id) }.map(\.lock))
        // « Strict » is not a lock without a way out: its refusal does not speak of one.
        let strictOnly = holding.contains(.typing) && !holding.contains(.locked) && !current.program.isLocked(at: clock())
        let prefix = holding.contains(.password) ? "Pendant un blocage par mot de passe, "
            : strictOnly ? "Tant que cette règle protégée est en cours, " : "Pendant un verrou, "
        if let reason = Self.contentWeakening(current, next, prefix: prefix) { return .refused(reason) }
        if current.program.isLocked(at: clock()), (next.program.lockedUntil ?? .distantPast) < (current.program.lockedUntil ?? .distantPast) {
            return .refused("Le verrou du programme ne peut pas être raccourci.")
        }
        if let weakening = Self.programWeakening(current.program, next.program, rangeLock: { self.effectiveLock($0) }) {
            return .refused(prefix + weakening)
        }
        return .allowed
    }

    /// The list's own settings (« stricter only », shared by a running block and a protected rule): nil = the change
    /// only adds or hardens. `prefix` starts most refusals.
    nonisolated static func contentWeakening(_ current: BlockList, _ next: BlockList, prefix: String) -> String? {
        // T-060 L1: slowDown < cover < block. Only a stronger action is accepted.
        if next.effectiveAction.strength < current.effectiveAction.strength {
            return (prefix + "l’action peut seulement devenir plus forte (ralentir, puis recouvrir, puis bloquer).")
        }
        if next.delaySeconds < current.delaySeconds || next.allowanceMinutes > current.allowanceMinutes {
            return (prefix + "Ralentir peut seulement devenir plus strict.")
        }
        if next.mode != current.mode { return ("Le mode ne change pas pendant un verrou.") }
        let oldSites = Set(current.sites.map(\.pattern)), newSites = Set(next.sites.map(\.pattern))
        let sitesSafe = current.mode == .block ? oldSites.isSubset(of: newSites) : newSites.isSubset(of: oldSites)
        // T-060 L4: a block list keeps each rule or widens it (a title condition added = weaker); allowOnly keeps,
        // narrows or removes each rule (a condition added or tightened = stricter, widened or removed = weaker).
        let appsSafe = current.mode == .block ? BlockingRules.appRules(next.apps, cover: current.apps)
            : BlockingRules.appRules(current.apps, cover: next.apps)
        if !sitesSafe || !appsSafe { return (prefix + "la liste peut seulement devenir plus stricte.") }
        let oldKeywords = Set((current.keywords ?? []).map(BlockingRules.foldKeyword))
        let newKeywords = Set((next.keywords ?? []).map(BlockingRules.foldKeyword))
        if !oldKeywords.isSubset(of: newKeywords) { return (prefix + "les mots-clés peuvent seulement être ajoutés.") }
        let oldExceptions = Set(current.exceptions ?? []), newExceptions = Set(next.exceptions ?? [])
        if !newExceptions.isSubset(of: oldExceptions) { return (prefix + "les exceptions peuvent seulement être retirées.") }
        let oldTriggers = Set((current.triggers?.apps ?? []).map(\.bundleIdentifier))
        let newTriggers = Set((next.triggers?.apps ?? []).map(\.bundleIdentifier))
        if !oldTriggers.isSubset(of: newTriggers) { return (prefix + "les déclencheurs peuvent seulement être ajoutés.") }
        if let earn = next.earn {
            guard let old = current.earn, earn.workMinutes >= old.workMinutes,
                  earn.rewardMinutes <= old.rewardMinutes, earn.capMinutes <= old.capMinutes else {
                return (prefix + "le temps gagné peut seulement diminuer ou être désactivé.")
            }
        }
        if (next.quotaMinutesPerDay ?? 0) > (current.quotaMinutesPerDay ?? 0) {
            return (prefix + "le temps permis peut seulement baisser.")
        }
        // T-060 L3: the warning is free; the grace only shrinks or goes.
        if let weakening = BlockSoftLimit.weakening(current.softLimit, next.softLimit) { return prefix + weakening }
        if let breaks = next.breaks {
            let old = current.breaks ?? BlockBreaks(count: 0, minutes: 0)
            if breaks.count > old.count || breaks.minutes > old.minutes {
                return (prefix + "les pauses peuvent seulement diminuer.")
            }
            if old.timerStops, !breaks.timerStops { return prefix + PauseEngine.timerRefusal }
        }
        return nil
    }

    /// P3 (T-059): the stop a change of a list needs, whether its ranges run or not. A list in a protected range
    /// (« Difficile » or stronger) keeps its contents unless that range's stop is passed; each covered minute keeps its
    /// stop; each range keeps or lowers its pauses. Nil = the change only adds or hardens, or nothing is protected.
    nonisolated static func protectedWeakening(_ current: BlockList, _ next: BlockList,
                                               effectiveLock: (BlockLock) -> BlockLock) -> BlockLock? {
        protectedWeakening(current, next, rangeLock: { effectiveLock($0.effectiveLock) })
    }
    /// Same, each range read with its own password (T-060 L2): a password's minutes are kept only by the same
    /// password or « Verrouillé ».
    nonisolated static func protectedWeakening(_ current: BlockList, _ next: BlockList,
                                               rangeLock: (BlockProgramRange) -> BlockLock) -> BlockLock? {
        var need = BlockLock.free
        func raise(_ lock: BlockLock) { if lock.strength > need.strength { need = lock } }
        let strongest = current.program.ranges.map(rangeLock).max { $0.strength < $1.strength } ?? .free
        guard strongest != .free else { return nil }
        if contentWeakening(current, next, prefix: "") != nil { raise(strongest) }
        for lock in BlockLock.allCases where lock != .free {
            let old = programCoverage(BlockProgram(ranges: current.program.ranges.filter { rangeLock($0).strength >= lock.strength }))
            let new = programCoverage(BlockProgram(ranges: next.program.ranges.filter { rangeLock($0).strength >= lock.strength }))
            if !old.isSubset(of: new) { raise(lock) }
        }
        if !passwordKeysLost(current.program.ranges, next.program.ranges, rangeLock: rangeLock).isEmpty { raise(.password) }
        for range in next.program.ranges {
            guard let old = current.program.ranges.first(where: { $0.id == range.id }), old.pause != range.pause,
                  PauseEngine.weakening(old.pause, range.pause) != nil else { continue }
            raise(rangeLock(old))
        }
        // D1b: more passes ask the stop of the rule, at any time.
        for change in BlockPassEngine.weaker(current.program.ranges, next.program.ranges) { raise(change.old.map(rangeLock) ?? strongest) }
        return need == .free ? nil : need
    }

    /// T-060 L2: the passwords whose minutes `next` no longer holds with the same password or « Verrouillé ».
    nonisolated static func passwordKeysLost(_ current: [BlockProgramRange], _ next: [BlockProgramRange],
                                             rangeLock: (BlockProgramRange) -> BlockLock) -> Set<UUID?> {
        let keys = Set(current.filter { rangeLock($0) == .password }.map(\.passwordProfileID))
        let locked = next.filter { rangeLock($0).strength > BlockLock.password.strength }
        return keys.filter { key in
            let old = programCoverage(BlockProgram(ranges: current.filter { rangeLock($0) == .password && $0.passwordProfileID == key }))
            let new = programCoverage(BlockProgram(ranges: locked + next.filter { rangeLock($0) == .password && $0.passwordProfileID == key }))
            return !old.isSubset(of: new)
        }
    }

    /// The stop saving `next` needs now (P3). Nil = free, or the list runs (then « stricter only » refuses).
    /// With the other lists of its rule that the same change writes (`BlockListGroup`).
    func weakeningStop(_ next: BlockList) -> BlockLock? {
        ([next] + BlockListGroup.carried(next, lists: document.lists)).compactMap(ownWeakeningStop).max { $0.strength < $1.strength }
    }
    func ownWeakeningStop(_ next: BlockList) -> BlockLock? {
        guard let current = list(next.id), !isStricterOnly(current.id) else { return nil }
        let own = Self.protectedWeakening(current, next, rangeLock: { self.effectiveLock($0) })
        // D1b: a protected rule « tant que » keeps the content of its lists, as a protected range does.
        guard let until = untilLock(current.id), until.strength > (own?.strength ?? 0), Self.contentWeakening(current, next, prefix: "") != nil else { return own }
        return until
    }
    /// The passwords that stop names (T-060 L2): every password of the list's « Mot de passe » ranges.
    func weakeningKeys(_ next: BlockList) -> Set<UUID?> {
        BlockListGroup.carried(next, lists: document.lists).filter { ownWeakeningStop($0) != nil }
            .reduce(into: passwordKeys(list(next.id))) { $0.formUnion(passwordKeys(list($1.id))) }
    }
    func deletionKeys(_ id: UUID) -> Set<UUID?> { passwordKeys(list(id)) }

    /// The stop deleting a list needs: the strongest of its ranges (P3). Nil = free.
    func deletionStop(_ id: UUID) -> BlockLock? {
        let ranges = list(id)?.program.ranges.map { effectiveLock($0) } ?? []
        let strongest = (ranges + [untilLock(id)].compactMap { $0 }).max { $0.strength < $1.strength } ?? .free
        return strongest == .free ? nil : strongest
    }

    /// Asks the member through `askStop` when `need` is not granted yet. True = this call granted it (revoke after).
    func askIfNeeded(_ need: BlockLock?, keys: Set<UUID?> = [nil]) -> Bool {
        let keys = keys.isEmpty ? [nil] : keys
        guard let need, need != .locked, !stopGrant.covers(need, keys: keys) else { return false }
        if need == .password, keys != [nil] {
            guard let askProfileStop else { return false }
            return askProfileStop(need, keys) && stopGrant.covers(need, keys: keys)
        }
        guard let askStop else { return false }
        return askStop(need) && stopGrant.covers(need, keys: keys)
    }

    /// The program part of « stricter only », shared with the red screen's ranges (T-048 B2): no covered
    /// minute is lost, and no minute loses its lock strength. Nil = the change only adds or hardens.
    nonisolated static func programWeakening(_ current: BlockProgram, _ next: BlockProgram,
                                             effectiveLock: (BlockLock) -> BlockLock) -> String? {
        programWeakening(current, next, rangeLock: { effectiveLock($0.effectiveLock) })
    }
    nonisolated static func programWeakening(_ current: BlockProgram, _ next: BlockProgram,
                                             rangeLock: (BlockProgramRange) -> BlockLock) -> String? {
        if !programCoverage(current).isSubset(of: programCoverage(next)) { return "on peut ajouter des heures, pas en retirer." }
        for lock in BlockLock.allCases where lock != .free {
            let old = programCoverage(BlockProgram(ranges: current.ranges.filter { rangeLock($0).strength >= lock.strength }))
            let new = programCoverage(BlockProgram(ranges: next.ranges.filter { rangeLock($0).strength >= lock.strength }))
            if !old.isSubset(of: new) { return "l’arrêt peut devenir plus dur, pas plus facile." }
        }
        // T-060 L2: a password's minutes keep the same password (or « Verrouillé »).
        if !passwordKeysLost(current.ranges, next.ranges, rangeLock: rangeLock).isEmpty {
            return "le mot de passe d’une plage reste le même."
        }
        // T-050 D1: a range keeps or lowers its pauses.
        for range in next.ranges {
            guard let old = current.ranges.first(where: { $0.id == range.id }) else { continue }
            if old.pause != range.pause, let refusal = PauseEngine.weakening(old.pause, range.pause) { return refusal }
        }
        if !BlockPassEngine.weaker(current.ranges, next.ranges).isEmpty { return "les passages peuvent seulement baisser." }
        return nil
    }

    /// Returns this save's own refusal, never an unrelated banner such as the login-item notice.
    @discardableResult func save(_ value: BlockList) -> String? {
        // The lists of one rule block the same things: they are written together, or not at all.
        guard BlockListGroup.carried(value, lists: document.lists).isEmpty else { return saveAll([value]) }
        guard admitEdit() else { return error ?? "Le fichier de blocage est indisponible." }
        let asked = askIfNeeded(weakeningStop(value), keys: weakeningKeys(value))
        defer { if asked { stopGrant.revoke() } }
        let next: BlockList
        switch normalized(value) {
        case .failure(let refusal): error = refusal.reason; return refusal.reason
        case .success(let value): next = value
        }
        var candidate = document
        candidate.lists.removeAll { $0.id == next.id }; candidate.lists.append(next)
        guard BlockingRules.validate(candidate) else { error = tu("Vérifiez la liste, les horaires, le quota et les pauses."); return error }
        apply(next)
        commit()
        return storeFailed ? (error ?? "Le fichier de blocage est indisponible.") : nil
    }

    /// Renames a list. An empty name is refused here, with its own reason, before the generic validation.
    @discardableResult func rename(_ listID: UUID, to name: String) -> String? {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !trimmed.isEmpty else { return "Le nom ne peut pas être vide." }
        guard var next = list(listID) else { return "Liste introuvable." }
        guard next.name != trimmed else { return nil }
        next.name = trimmed
        return save(next)
    }

    private struct EditRefusal: Error { var reason: String }

    /// One list checked and cleaned up (reason, sites, exceptions, keywords), without writing anything.
    private func normalized(_ value: BlockList, assuming: Set<UUID?>? = nil) -> Result<BlockList, EditRefusal> {
        func refuse(_ reason: String) -> Result<BlockList, EditRefusal> { .failure(EditRefusal(reason: reason)) }
        var next = Self.followListBreaks(value, current: document.lists.first { $0.id == value.id })
        // T-060 L2: a password profile only means something on a « Mot de passe » range.
        for index in next.program.ranges.indices where next.program.ranges[index].effectiveLock != .password {
            next.program.ranges[index].passwordProfileID = nil
        }
        // T-063 point 2: open buttons are trimmed and checked here (never in `validate`: a bad button must not set the file aside).
        if let actions = next.openActions {
            let cleaned = actions.map { action -> BlockOpenAction in
                var action = action
                action.title = action.title.trimmingCharacters(in: .whitespacesAndNewlines)
                action.bundleIdentifier = action.bundleIdentifier.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
                action.url = action.url.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
                return action
            }
            guard cleaned.count <= BlockOpenAction.maxCount else { return refuse("Au plus \(BlockOpenAction.maxCount) boutons d’ouverture par liste.") }
            if let reason = cleaned.lazy.compactMap(\.validationError).first { return refuse(reason) }
            next.openActions = cleaned.isEmpty ? nil : cleaned
        }
        if let reason = next.reason {
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.isEmpty || BlockingRules.normalizeReason(trimmed) != nil else {
                return refuse("La raison doit contenir de 1 à 140 caractères.")
            }
            next.reason = trimmed.isEmpty ? nil : trimmed
        }
        if var soft = next.softLimit {
            // T-060 L3: grace sites in their stored form before any « stricter only » comparison.
            guard soft.graceSites.allSatisfy({ BlockingRules.normalize($0.pattern) != nil }) else { return refuse("Adresse de sursis invalide.") }
            soft.graceSites = Array(Set(soft.graceSites.compactMap { BlockingRules.normalize($0.pattern).map { BlockSiteRule(pattern: $0) } })).sorted { $0.pattern < $1.pattern }
            next.softLimit = soft.warnMinutes == nil && soft.graceMinutes == nil && soft.graceSites.isEmpty ? nil : soft
        }
        if case .refused(let reason) = editCheck(next, assuming: assuming) { return refuse(reason) }
        guard !next.program.ranges.contains(where: { $0.effectiveLock == .password && $0.passwordProfileID == nil }) || hasPassword
            || document.lists.first(where: { $0.id == next.id })?.program.ranges == next.program.ranges else {
            return refuse(tu("Définissez d’abord le mot de passe de blocage."))
        }
        if let refusal = passwordReferenceRefusal(next, existing: document.lists.first { $0.id == next.id }) { return refuse(refusal) }
        guard next.sites.allSatisfy({ BlockingRules.normalize($0.pattern) != nil }) else { return refuse("Adresse de site invalide.") }
        next.sites = Array(Set(next.sites.compactMap { BlockingRules.normalize($0.pattern).map { BlockSiteRule(pattern: $0) } })).sorted { $0.pattern < $1.pattern }
        if let exceptions = next.exceptions {
            guard exceptions.allSatisfy({ BlockingRules.normalize($0.pattern) != nil }) else { return refuse("Adresse d’exception invalide.") }
            next.exceptions = Array(Set(exceptions.compactMap { BlockingRules.normalize($0.pattern).map { BlockSiteRule(pattern: $0) } })).sorted { $0.pattern < $1.pattern }
        }
        if let keywords = next.keywords {
            guard keywords.allSatisfy({ BlockingRules.normalizeKeyword($0) != nil }) else { return refuse("Chaque mot-clé doit contenir de 2 à 40 caractères.") }
            var seen = Set<String>()
            next.keywords = keywords.compactMap(BlockingRules.normalizeKeyword).filter { seen.insert(BlockingRules.foldKeyword($0)).inserted }.sorted()
        }
        // Sites and keywords are cleaned up: the cleaned list must still pass the stricter-only rules.
        if case .refused(let reason) = editCheck(next, assuming: assuming) { return refuse(reason) }
        return .success(next)
    }

    /// Puts a checked list in the document, without writing. A new action or delay resets its friction.
    private func apply(_ next: BlockList) {
        if let index = document.lists.firstIndex(where: { $0.id == next.id }) {
            let old = document.lists[index]
            if old.effectiveAction != next.effectiveAction || old.delaySeconds != next.delaySeconds || old.allowanceMinutes != next.allowanceMinutes {
                frictionAllowances = frictionAllowances.filter { !$0.key.hasPrefix(next.id.uuidString + "|") }
                if friction?.listID == next.id { clearFriction() }
            }
            document.lists[index] = next
        } else {
            document.lists.append(next)
        }
    }

    /// Saves several lists all or none: every list, then the whole document, is checked, then one write
    /// holds every list. A failed write leaves the document as it was. A refusal names its list.
    @discardableResult func saveAll(_ values: [BlockList]) -> String? {
        let values = BlockListGroup.completed(values, lists: document.lists)
        guard values.count > 1 else { return values.first.flatMap { save($0) } }
        guard admitEdit() else { return error ?? "Le fichier de blocage est indisponible." }
        let need = values.compactMap(weakeningStop).max { $0.strength < $1.strength }
        let asked = askIfNeeded(need, keys: values.filter { weakeningStop($0) != nil }.reduce(into: Set<UUID?>()) { $0.formUnion(weakeningKeys($1)) })
        defer { if asked { stopGrant.revoke() } }
        func named(_ value: BlockList, _ reason: String) -> String { "« \(value.name) » : \(reason)" }
        var candidate = document
        var prepared: [BlockList] = []
        for value in values {
            switch normalized(value) {
            case .failure(let refusal): error = named(value, refusal.reason); return error
            case .success(let next):
                prepared.append(next)
                candidate.lists.removeAll { $0.id == next.id }; candidate.lists.append(next)
            }
        }
        guard BlockingRules.validate(candidate) else { error = tu("Vérifiez les listes, les horaires, le quota et les pauses."); return error }
        for next in prepared { apply(next) }
        commit()
        return storeFailed ? (error ?? "Le fichier de blocage est indisponible.") : nil
    }

    // MARK: Several lists at once, deletions included (T-portage G1: `goalong block-list apply`)

    enum PlanRefusal: Error { case list(UUID, reason: String), document, password(BlockingPasswordResult), storage }

    /// What `applyPlan` would write, checked without a password tried nor anything written. `keys`: the passwords its
    /// caller found the plan needs (nil = none). The caller checked each change by itself (`BlockListPlan.review`).
    /// `passed`: the stops the member passed in the app (`deleteRule`), in place of a password alone.
    func checkPlan(puts: [BlockList], deletes: [UUID], keys: Set<UUID?>?, passed: RuleStopGrant? = nil) throws -> [BlockList] {
        guard !storeFailed else { throw PlanRefusal.storage }
        let puts = passed == nil ? keepingPasses(puts) : puts
        // The password stands for a list's stop only when « Mot de passe » is its one protection (T-c1 R).
        func passwordAlone(_ list: BlockList) -> Bool {
            !list.program.ranges.contains { $0.effectiveLock == .typing } && !untilLocks(list.id).contains { $0.lock == .typing }
        }
        for value in puts where ownWeakeningStop(value) != nil {
            guard ownWeakeningStop(value) == .password, list(value.id).map(passwordAlone) == true else {
                throw PlanRefusal.list(value.id, reason: RuleStopGrant.keptText)
            }
        }
        for id in deletes {
            guard let need = deletionStop(id), passed?.covers(need, keys: deletionKeys(id)) != true else { continue }
            guard need == .password, list(id).map(passwordAlone) == true else { throw PlanRefusal.list(id, reason: RuleStopGrant.keptText) }
        }
        var candidate = document
        let prepared = try puts.map { value -> BlockList in
            switch normalized(value, assuming: keys) {
            case .failure(let refusal): throw PlanRefusal.list(value.id, reason: refusal.reason)
            case .success(let next): return next
            }
        }
        for next in prepared {
            if let index = candidate.lists.firstIndex(where: { $0.id == next.id }) { candidate.lists[index] = next } else { candidate.lists.append(next) }
        }
        for id in deletes { Self.drop(id, from: &candidate) }
        guard BlockingRules.validate(candidate) else { throw PlanRefusal.document }
        return prepared
    }

    /// Several lists changed and deleted in one write, all or none. Everything is checked first, then the password once
    /// (a wrong one is one counted try, and nothing else), then every list again under that password's own grant.
    /// A right password writes nothing by itself: `blocking.json` is written once, with the whole plan. After any
    /// failure the document is the one from before. No dialog is ever opened from here.
    func applyPlan(puts: [BlockList], deletes: [UUID], keys: Set<UUID?>?, password: String?, passed: RuleStopGrant? = nil) throws {
        guard admitEdit() else { throw PlanRefusal.storage }
        let puts = passed == nil ? keepingPasses(puts) : puts
        let prepared = try checkPlan(puts: puts, deletes: deletes, keys: keys, passed: passed)
        let before = document, allowances = frictionAllowances
        var answer = BlockingPasswordResult.ok
        let grant = passed ?? RuleStopGrant(verifyPassword: { answer = self.verifyPassword($0, commitsMatch: false); return answer },
                                            verifyProfile: { answer = self.verifyPassword($0, profile: $1, commitsMatch: false); return answer })
        defer { if passed == nil { grant.revoke() } }
        if let keys {
            guard keys.count == 1, let key = keys.first, let password else { throw PlanRefusal.password(.refused(reason: RuleStopGrant.needText(.password))) }
            guard grant.pass(.password, proof: .password(password), key: key) == nil else { throw PlanRefusal.password(answer) }
        }
        let previous = stopGrant
        stopGrant = grant
        defer { stopGrant = previous }
        func undo(_ refusal: PlanRefusal) -> PlanRefusal { document = before; frictionAllowances = allowances; return refusal }
        for (value, expected) in zip(puts, prepared) {
            guard case .success(let next) = normalized(value), next == expected else { throw undo(.list(value.id, reason: RuleStopGrant.keptText)) }
        }
        let now = clock()
        for id in deletes {
            guard let list = list(id) else { throw undo(.list(id, reason: "Liste introuvable.")) }
            let need = deletionStop(id), names = deletionKeys(id)
            guard need.map({ grant.covers($0, keys: names) }) ?? true, !focusSessionUsesList(id), !list.program.isLocked(at: now),
                  !document.sessions.contains(where: { $0.start > now && $0.lock != .free && $0.listIDs.contains(id) }) else {
                throw undo(.list(id, reason: RuleStopGrant.keptText))
            }
            // The list's own running « Mot de passe » windows end first, as `endBlock` does with this password. A stop
            // passed in the app never ends one: `delete` refuses a list that blocks now.
            let ranges = Set(list.program.ranges.map(\.id))
            for block in activeBlocks where block.lock != .free && block.listIDs.contains(id) {
                guard passed == nil, block.lock == .password, block.listIDs == [id], case .program(let range) = block.origin, ranges.contains(range),
                      grant.covers(.password, keys: [block.passwordProfileID]) else { throw undo(.list(id, reason: RuleStopGrant.keptText)) }
                document.programSkips = document.programSkips ?? [:]
                document.programSkips?[block.id] = block.end
            }
        }
        let left = blocks(at: now, usage: todayUsage())
        if let id = deletes.first(where: { id in left.contains { $0.lock != .free && $0.listIDs.contains(id) } }) {
            throw undo(.list(id, reason: RuleStopGrant.keptText))
        }
        for next in prepared { apply(next) }
        for id in deletes { Self.drop(id, from: &document) }
        guard BlockingRules.validate(document) else { throw undo(.document) }
        guard commit() else {
            let refusal = undo(.storage)
            refresh(enforceLast: false)
            throw refusal
        }
    }

    @discardableResult func addException(_ input: String, to listID: UUID) -> BlockingEditCheck {
        guard let pattern = BlockingRules.normalize(input) else { return .refused("Adresse d’exception invalide.") }
        return editRules(listID) { list in
            if !(list.exceptions ?? []).contains(.init(pattern: pattern)) { list.exceptions = (list.exceptions ?? []) + [.init(pattern: pattern)] }
        }
    }
    @discardableResult func removeException(_ rule: BlockSiteRule, from listID: UUID) -> BlockingEditCheck {
        editRules(listID) { $0.exceptions?.removeAll { $0.pattern == rule.pattern } }
    }
    @discardableResult func addKeyword(_ input: String, to listID: UUID) -> BlockingEditCheck {
        guard let keyword = BlockingRules.normalizeKeyword(input) else { return .refused("Chaque mot-clé doit contenir de 2 à 40 caractères.") }
        return editRules(listID) { list in
            if !(list.keywords ?? []).contains(where: { BlockingRules.foldKeyword($0) == BlockingRules.foldKeyword(keyword) }) {
                list.keywords = (list.keywords ?? []) + [keyword]
            }
        }
    }
    @discardableResult func removeKeyword(_ keyword: String, from listID: UUID) -> BlockingEditCheck {
        editRules(listID) { $0.keywords?.removeAll { BlockingRules.foldKeyword($0) == BlockingRules.foldKeyword(keyword.trimmingCharacters(in: .whitespacesAndNewlines)) } }
    }
    @discardableResult func setReason(_ reason: String?, for listID: UUID) -> BlockingEditCheck {
        editRules(listID) { $0.reason = reason }
    }
    @discardableResult func setTriggers(_ triggers: BlockTriggers?, for listID: UUID) -> BlockingEditCheck {
        editRules(listID) { $0.triggers = triggers }
    }
    @discardableResult func addAppTrigger(_ app: BlockAppRule, to listID: UUID) -> BlockingEditCheck {
        editRules(listID) { list in
            var triggers = list.triggers ?? BlockTriggers()
            if !triggers.apps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) { triggers.apps.append(app) }
            list.triggers = triggers
        }
    }
    @discardableResult func removeAppTrigger(_ app: BlockAppRule, from listID: UUID) -> BlockingEditCheck {
        editRules(listID) { $0.triggers?.apps.removeAll { $0.bundleIdentifier == app.bundleIdentifier } }
    }
    @discardableResult func setEarn(_ earn: BlockEarn?, for listID: UUID) -> BlockingEditCheck {
        editRules(listID) { $0.earn = earn }
    }
    func feedback(for listID: UUID) -> BlockingListFeedback {
        let usage = todayUsage()
        return .init(listID: listID, reason: list(listID)?.reason, attemptsToday: usage.blocked?[listID] ?? 0,
                     earnedMinutesToday: (usage.earnedSeconds?[listID] ?? 0) / 60)
    }

    /// Called after Concentration persisted a normally completed session. Receipt and quota are atomic.
    @discardableResult func creditEarnedTime(for session: FocusSession) throws -> [UUID: Double] {
        refresh(enforceLast: false)
        guard !storeFailed else { throw FocusFailure.storageFailed }
        guard session.valid, let stop = session.events.last, stop.kind == .stop, stop.reason == .completed,
              trusted(stop.at) <= clock() else { return [:] }
        let eligible = lists.filter { $0.earn != nil && $0.quotaMinutesPerDay != nil }
        guard !eligible.isEmpty else { return [:] }
        let day = usageDay(at: trusted(stop.at)), today = usageDay(at: clock()) // one frame (T-044 C6-04)
        var usage = day == today ? todayUsage() : document.usageHistory?[day] ?? BlockDayUsage(day: day)
        guard !(usage.earnedSessionIDs ?? []).contains(session.id) else { return [:] }
        guard (usage.earnedSessionIDs ?? []).count < 4096 else { throw FocusFailure.invalidArgument }
        let focused = BlockingRules.earnedWorkSeconds(session)
        var grants: [UUID: Double] = [:]
        for list in eligible {
            guard let earn = list.earn, earn.valid else { continue }
            let old = usage.earnedSeconds?[list.id] ?? 0
            let seconds = min(earn.rewardSeconds(focusedSeconds: focused), max(0, Double(earn.capMinutes * 60) - old))
            if seconds > 0 {
                usage.earnedSeconds = usage.earnedSeconds ?? [:]
                usage.earnedSeconds?[list.id] = old + seconds; grants[list.id] = seconds
            }
        }
        usage.earnedSessionIDs = (usage.earnedSessionIDs ?? []) + [session.id]
        if day == today { document.usage = usage }
        else {
            document.usageHistory = document.usageHistory ?? [:]; document.usageHistory?[day] = usage
            for key in (document.usageHistory?.keys.sorted().dropLast(366)) ?? [] { document.usageHistory?[key] = nil }
        }
        commit()
        guard !storeFailed else { throw FocusFailure.storageFailed }
        return grants
    }
    private func editRules(_ listID: UUID, edit: (inout BlockList) -> Void) -> BlockingEditCheck {
        guard admitEdit() else { return .refused(error ?? "Le fichier de blocage est indisponible.") }
        guard var next = list(listID) else { return .refused("Cette liste n’existe plus.") }
        edit(&next)
        let asked = askIfNeeded(weakeningStop(next), keys: weakeningKeys(next))
        defer { if asked { stopGrant.revoke() } }
        let check = editCheck(next)
        guard check == .allowed else { return check }
        return save(next).map(BlockingEditCheck.refused) ?? .allowed
    }
    nonisolated static func explain(url: String?, title: String? = nil, list: BlockList) -> BlockingMatchExplanation {
        BlockingRules.explain(url: url, title: title, list: list)
    }

    /// Explicit member acceptance only. Reuse save/editCheck; never grant access in allowOnly mode.
    func addDistraction(_ target: JevDistractionTarget, to listID: UUID) throws {
        guard admitEdit() else { throw BlockingListAdditionFailure.storageFailed }
        guard target.isValid else { throw BlockingListAdditionFailure.invalidTarget }
        guard var next = list(listID) else { throw BlockingListAdditionFailure.notFound }
        guard next.mode == .block else { throw BlockingListAdditionFailure.notBlockList }
        switch target.kind {
        case .site:
            if !next.sites.contains(where: { $0.pattern == target.value }) { next.sites.append(.init(pattern: target.value)) }
        case .app:
            guard !BlockingRules.isNeverBlocked(target.value) else { throw BlockingListAdditionFailure.invalidTarget }
            if !next.apps.contains(where: { $0.bundleIdentifier == target.value }) {
                next.apps.append(.init(bundleIdentifier: target.value, name: target.name))
            }
        }
        if case .refused(let reason) = editCheck(next) { throw BlockingListAdditionFailure.refused(reason) }
        let refusal = save(next)
        guard !storeFailed else { throw BlockingListAdditionFailure.storageFailed }
        if let refusal { throw BlockingListAdditionFailure.refused(refusal) }
    }

    func delete(_ id: UUID) {
        guard admitEdit() else { return }
        if let refusal = deletionRefusal(id) { error = refusal; return }
        // P3 (T-059): deleting a protected list goes through the strongest stop of its ranges.
        if let need = deletionStop(id) {
            let keys = deletionKeys(id)
            let asked = askIfNeeded(need, keys: keys)
            defer { if asked { stopGrant.revoke() } }
            guard stopGrant.covers(need, keys: keys.isEmpty ? [nil] : keys) else { error = RuleStopGrant.needText(need); return }
            removeList(id)
            return
        }
        removeList(id)
    }

    /// What keeps a list whatever stop is passed. Nil: only its own stop is left (`deletionStop`).
    private func deletionRefusal(_ id: UUID) -> String? {
        if isStricterOnly(id) { return "Une liste verrouillée ne peut pas être supprimée." }
        if focusSessionUsesList(id) { return tu("La séance de concentration en cours bloque cette liste. Arrêtez la séance pour la supprimer.") }
        if document.sessions.contains(where: { $0.start > clock() && $0.lock != .free && $0.listIDs.contains(id) }) {
            return tu("Annulez d’abord le blocage programmé avec son défi ou son mot de passe.")
        }
        return nil
    }

    // MARK: A rule with several limits (T-portage K1)

    /// The lists of one rule, `id` first. Alone when nothing joins it.
    func ruleLists(_ id: UUID) -> [BlockList] {
        guard let own = list(id) else { return [] }
        return [own] + (own.group == nil ? [] : lists.filter { $0.id != id && $0.group == own.group })
    }

    /// Deletes every list of the rule, or none. Each list is kept by what keeps it alone: the same refusals, said before
    /// anything is asked, and its own stop. The weakest stop comes first, so that a password never stands for a text to retype.
    @discardableResult func deleteRule(of id: UUID) -> Bool {
        guard admitEdit() else { return false }
        func refusal() -> String? {
            ruleLists(id).lazy.compactMap { list in
                (self.deletionRefusal(list.id) ?? (self.deletionStop(list.id) == .locked ? RuleStopGrant.needText(.locked) : nil))
                    .map { "« \(list.name) » : \($0)" }
            }.first
        }
        if let refusal = refusal() { error = refusal; return false }
        var asked = false
        defer { if asked { stopGrant.revoke() } }
        let stops = ruleLists(id).compactMap { list in deletionStop(list.id).map { (need: $0, keys: deletionKeys(list.id)) } }
        for stop in stops.sorted(by: { $0.need.strength < $1.need.strength }) {
            let keys = stop.keys.isEmpty ? [nil] : stop.keys
            guard !stopGrant.covers(stop.need, keys: keys) else { continue }
            asked = true
            guard askIfNeeded(stop.need, keys: keys) else { error = RuleStopGrant.needText(stop.need); return false }
        }
        // Time went by while it was asked: a block may have started.
        if let refusal = refusal() { error = refusal; return false }
        do { try applyPlan(puts: [], deletes: ruleLists(id).map(\.id), keys: nil, password: nil, passed: stopGrant) }
        catch PlanRefusal.list(let kept, let reason) { error = "« \(list(kept)?.name ?? "") » : \(reason)"; return false }
        catch { if self.error == nil { self.error = "Le fichier de blocage est indisponible." }; return false }
        return true
    }

    private func removeList(_ id: UUID) {
        Self.drop(id, from: &document)
        commit()
    }
    /// A list and its place in the sessions, out of `document`, without writing.
    private static func drop(_ id: UUID, from document: inout BlockingDocument) {
        document.lists.removeAll { $0.id == id }
        document.sessions = document.sessions.compactMap { session in
            var session = session
            session.listIDs.removeAll { $0 == id }
            return session.listIDs.isEmpty ? nil : session
        }
    }

    // MARK: Undo of a harmless deletion (T-052 lot 2b)

    /// How long « Annuler » stays offered after a deletion that removed no protection.
    var undoWindow: TimeInterval = 5

    /// True when deleting the list removes no protection at all: a block list with nothing in it, no program, and in
    /// no scheduled or running block. Anything else keeps the confirmation (the program or the block stops with it).
    func deletionRemovesNoProtection(_ id: UUID) -> Bool {
        guard let value = list(id), value.mode == .block, value.sites.isEmpty, value.apps.isEmpty,
              value.keywords?.isEmpty ?? true, value.program.ranges.isEmpty, value.program.lockedUntil == nil else { return false }
        if document.sessions.contains(where: { $0.listIDs.contains(id) }) { return false }
        if activeBlocks.contains(where: { $0.listIDs.contains(id) }) { return false }
        return !focusSessionUsesList(id) && !isStricterOnly(id)
    }

    /// Deletes a harmless list at once and offers `undoDeletion()` for `undoWindow` seconds.
    /// False (nothing deleted) when the deletion would remove protection: the caller asks for confirmation.
    @discardableResult func deleteWithUndo(_ id: UUID) -> Bool {
        guard deletionRemovesNoProtection(id), let value = list(id) else { return false }
        delete(id)
        guard list(id) == nil else { return false }
        undoableDeletion = value
        undoTask?.cancel()
        let window = undoWindow
        undoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(window * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.undoableDeletion = nil
        }
        return true
    }

    func undoDeletion() {
        undoTask?.cancel()
        guard let value = undoableDeletion else { return }
        undoableDeletion = nil
        save(value)
    }

    func lockProgram(listID: UUID, until date: Date) {
        let date = trusted(date)
        guard admitEdit(), date > clock() else { return }
        guard let index = document.lists.firstIndex(where: { $0.id == listID }) else { return }
        let current = document.lists[index].program.lockedUntil ?? .distantPast
        document.lists[index].program.lockedUntil = max(current, date)
        // A lock set later wins over an earlier « Arrêter »: the windows block again until their end.
        let ranges = Set(document.lists[index].program.ranges.map(\.id))
        document.programSkips = document.programSkips?.filter { !ranges.contains($0.key) }
        commit()
    }

    // MARK: Sessions

    /// True when the block started; a refusal is in `error`.
    @discardableResult
    func start(listIDs: [UUID], until end: Date, lock: BlockLock) -> Bool {
        startSession(listIDs: listIDs, until: end, lock: lock) != nil
    }

    /// The same start, with the session's identifier: « Surveillance » follows this session (T-050 B1).
    @discardableResult
    func startSession(listIDs: [UUID], until end: Date, lock: BlockLock, pause: PausePolicy? = nil,
                      passwordProfileID: UUID? = nil, id: UUID = UUID()) -> UUID? {
        createSession(listIDs: listIDs, start: nil, end: end, lock: lock, pause: pause, profile: passwordProfileID, id: id)
    }

    @discardableResult
    func schedule(listIDs: [UUID], start: Date, end: Date, lock: BlockLock, pause: PausePolicy? = nil,
                  passwordProfileID: UUID? = nil) -> UUID? {
        createSession(listIDs: listIDs, start: start, end: end, lock: lock, pause: pause, profile: passwordProfileID)
    }
    /// T-060 L2b: a profile counts only with « Mot de passe »; one missing or unreadable refuses the session.
    private func createSession(listIDs: [UUID], start: Date?, end: Date, lock: BlockLock, pause: PausePolicy? = nil,
                               profile: UUID? = nil, id: UUID = UUID()) -> UUID? {
        guard admitEdit() else { return nil }
        let now = clock(), end = trusted(end)
        let start = start.map(trusted) ?? now
        guard !listIDs.isEmpty, Set(listIDs).count == listIDs.count, listIDs.count <= 200,
              Set(listIDs).isSubset(of: Set(lists.map(\.id))), start >= now, end > start else {
            error = tu("Choisissez une liste, un début présent ou futur et une fin après le début."); return nil
        }
        let profile = lock == .password ? profile : nil
        guard lock != .password || passwordAvailable(profile) else {
            error = profile == nil ? tu("Définissez d’abord le mot de passe de blocage.") : "Ce mot de passe n’existe plus ou n’est pas défini."
            return nil
        }
        var session = BlockSession(id: id, listIDs: listIDs, start: start, end: end, lock: lock, pause: pause)
        session.passwordProfileID = profile
        document.sessions.append(session)
        commit()
        return storeFailed ? nil : session.id
    }

    func startFocusBlock(id: UUID, listIDs: [UUID], until end: Date, lock: BlockLock, pause: PausePolicy? = nil) throws {
        refresh(enforceLast: false)
        let end = trusted(end)
        guard !storeFailed else { throw FocusFailure.storageFailed }
        guard lock != .password || hasPassword else { throw FocusFailure.locked }
        guard !listIDs.isEmpty, end > clock(), Set(listIDs).isSubset(of: Set(lists.map(\.id))) else { throw FocusFailure.notFound }
        if let existing = document.sessions.first(where: { $0.id == id }) {
            guard existing.origin == .manual else { throw FocusFailure.locked }; return
        }
        document.sessions.append(BlockSession(id: id, listIDs: listIDs, start: clock(), end: end, lock: lock, pause: pause))
        commit()
        guard !storeFailed else { throw FocusFailure.storageFailed }
    }

    /// `id` is the commitment ID; persistent ownership makes relaunch/replay idempotent.
    func startCommitmentBlock(id: UUID, listIDs: [UUID], until end: Date) throws {
        refresh(enforceLast: false)
        let end = trusted(end)
        guard !storeFailed else { throw FocusFailure.storageFailed }
        if let existing = document.sessions.first(where: { $0.id == id }) {
            guard existing.origin == .commitment(id), existing.lock == .locked else { throw FocusFailure.locked }
            return
        }
        guard end > clock(), !listIDs.isEmpty, listIDs.count <= 200, Set(listIDs).count == listIDs.count,
              Set(listIDs).isSubset(of: Set(lists.map(\.id))) else { throw FocusFailure.invalidArgument }
        document.sessions.append(BlockSession(id: id, listIDs: listIDs, start: clock(), end: end, lock: .locked, origin: .commitment(id)))
        commit()
        guard !storeFailed else { throw FocusFailure.storageFailed }
    }
    /// Only the Concentration joker/declaration writer calls this early-release path.
    func endCommitmentBlock(id: UUID) throws {
        refresh(enforceLast: false)
        guard !storeFailed else { throw FocusFailure.storageFailed }
        guard let existing = document.sessions.first(where: { $0.id == id }) else { return }
        guard existing.origin == .commitment(id) else { throw FocusFailure.locked }
        document.sessions.removeAll { $0.id == id }; commit()
        guard !storeFailed else { throw FocusFailure.storageFailed }
    }

    /// The same admission protects manual blocks, future sessions and program skips.
    func stop(_ id: UUID, typed: String? = nil, password: String? = nil) {
        _ = endBlock(id, typed: typed, password: password)
    }

    @discardableResult
    func cancelScheduled(id: UUID, typed: String? = nil, password: String? = nil) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        guard document.sessions.contains(where: { $0.id == id && $0.start > clock() }) else {
            return refusePassword(tu("Ce blocage n’est plus programmé : actualisez la page."))
        }
        return endBlock(id, typed: typed, password: password)
    }

    private func endBlock(_ id: UUID, typed: String?, password: String?) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        let block = activeBlocks.first { $0.id == id }
        let session = document.sessions.first { $0.id == id }
        guard let lock = block?.lock ?? session.map({ effectiveLock($0) }) else {
            return refusePassword("Ce blocage est terminé ou introuvable.")
        }
        let key = block?.passwordProfileID ?? session?.passwordProfileID
        if let session, case .commitment = session.origin {
            return refusePassword(GoalongNewInterface.current ? "L’enjeu est verrouillé : utilise un raté permis, ou dis que tu as tenu, dans Blocage."
                                  : tu("L’enjeu est verrouillé : utilisez un joker ou une déclaration dans Concentration."))
        }
        switch lock {
        case .locked: return refusePassword("Ce blocage est verrouillé jusqu’à la fin.")
        case .typing:
            guard typed == typingChallenge(for: id) else { return refusePassword("Le texte ne correspond pas.") }
        case .password:
            guard let password else { return refusePassword("Le mot de passe de blocage est exigé.") }
            let result = verifyPassword(password, profile: key)
            guard result == .ok else { return result }
        case .free: break
        }
        markEnded(id, block: block)
        commit()
        return storeFailed ? refusePassword("L’arrêt n’a pas pu être enregistré." + Self.unsavedAdvice) : .ok
    }

    /// Ends the block this time, in the document only. The caller checked its lock and writes.
    private func markEnded(_ id: UUID, block: BlockingActiveBlock?) {
        // T-063: only a stop that passed its lock keeps the trigger from starting the block again.
        if let session = document.sessions.first(where: { $0.id == id }), case .trigger(let listID) = session.origin { suppressedTriggers.insert(listID) }
        if let block, case .program = block.origin {
            document.programSkips = document.programSkips ?? [:]
            // A held window stays held under its skip: a later `lockProgram` clears the skip and the
            // window blocks again until its own end (C10-31).
            document.programSkips?[id] = block.end
        } else if let block, case .routine = block.origin {
            document.programSkips = document.programSkips ?? [:]
            document.programSkips?[id] = routineStopEnd(block)
        } else if let block, case .until = block.origin {
            // Read first: it reads the document, and reading it inside its own write stops the app (exclusive access).
            let end = untilDayEnd(block)
            document.programSkips = document.programSkips ?? [:]
            document.programSkips?[id] = end
        } else {
            document.sessions.removeAll { $0.id == id }
        }
        challenges[id] = nil
    }

    private var challenges: [UUID: String] = [:]

    // MARK: Global blocking password

    private var hasPasswordBlocks: Bool { hasPasswordBlocks(key: nil) }
    /// A block or range that needs this password (nil = the global password), now or later.
    private func hasPasswordBlocks(key: UUID?) -> Bool {
        (document.sessions + (document.heldPrograms ?? [])).contains { $0.lock == .password && $0.passwordProfileID == key && $0.end > clock() }
            || document.lists.contains { $0.program.ranges.contains { $0.effectiveLock == .password && $0.passwordProfileID == key } }
            || untilRules.contains { $0.lock == .password && $0.passwordProfileID == key }
            || (key.map { Self.redScreenProfileUses($0, clock()).passwordUses > 0 } ?? false)
    }

    @discardableResult
    func setPassword(_ password: String) -> Bool {
        guard admitEdit() else { return false }
        guard document.passwordLock == nil, !hasPasswordBlocks else {
            error = document.passwordLock != nil ? "Un mot de passe existe déjà." : tu("Terminez d’abord le blocage par mot de passe en cours."); return false
        }
        guard let credential = newCredential(password) else {
            error = tu("Choisissez un mot de passe non vide (environ 1 000 caractères maximum)."); return false
        }
        document.passwordLock = credential; commit(); return !storeFailed
    }

    @discardableResult
    func changePassword(old: String, new: String) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        guard !hasPasswordBlocks else { return refusePassword("Le mot de passe ne change pas tant qu’un blocage par mot de passe est actif ou à venir.") }
        let result = verifyPassword(old)
        guard result == .ok else { return result }
        guard let credential = newCredential(new) else { return refusePassword(tu("Choisissez un mot de passe non vide (environ 1 000 caractères maximum).")) }
        document.passwordLock = credential; commit()
        return storeFailed ? refusePassword("Le mot de passe n’a pas pu être enregistré." + Self.unsavedAdvice) : .ok
    }

    @discardableResult
    func removePassword(old: String) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        guard !hasPasswordBlocks else { return refusePassword("Le mot de passe reste nécessaire pour un blocage actif ou à venir.") }
        let result = verifyPassword(old)
        guard result == .ok else { return result }
        document.passwordLock = nil; quitAuthorization = nil; commit()
        return storeFailed ? refusePassword("Le retrait du mot de passe n’a pas pu être enregistré." + Self.unsavedAdvice) : .ok
    }

    // MARK: Password profiles (T-060 L2)

    /// A new named password. Returns its id, nil on a refusal (`error` says why).
    @discardableResult
    func createPasswordProfile(name: String, password: String) -> UUID? {
        guard admitEdit() else { return nil }
        guard let name = BlockPasswordProfile.normalizedName(name) else { error = "Le nom doit contenir de 1 à 40 caractères."; return nil }
        let profiles = document.passwordProfiles ?? []
        guard profiles.count < BlockPasswordProfile.maximumCount else { error = "Seize mots de passe au plus."; return nil }
        guard !profiles.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            error = "Un mot de passe porte déjà ce nom."; return nil
        }
        guard let credential = newCredential(password) else {
            error = tu("Choisissez un mot de passe non vide (environ 1 000 caractères maximum)."); return nil
        }
        let profile = BlockPasswordProfile(name: name, lock: credential)
        document.passwordProfiles = profiles + [profile]; commit()
        return storeFailed ? nil : profile.id
    }

    /// Renames a profile: free, the password stays the same.
    @discardableResult
    func renamePasswordProfile(_ id: UUID, to name: String) -> String? {
        guard admitEdit() else { return error ?? "Le fichier de blocage est indisponible." }
        guard let index = document.passwordProfiles?.firstIndex(where: { $0.id == id }) else { return "Ce mot de passe n’existe plus." }
        guard let name = BlockPasswordProfile.normalizedName(name) else { return "Le nom doit contenir de 1 à 40 caractères." }
        guard document.passwordProfiles?.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) != true else {
            return "Un mot de passe porte déjà ce nom."
        }
        document.passwordProfiles?[index].name = name; commit()
        return storeFailed ? (error ?? "Le fichier de blocage est indisponible.") : nil
    }

    /// Same rule as the global password: no change while a block or range needs it.
    @discardableResult
    func changePasswordProfile(_ id: UUID, old: String, new: String) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        guard document.passwordProfiles?.contains(where: { $0.id == id }) == true else { return refusePassword("Ce mot de passe n’existe plus.") }
        guard !hasPasswordBlocks(key: id) else { return refusePassword("Le mot de passe ne change pas tant qu’un blocage par mot de passe est actif ou à venir.") }
        let result = verifyPassword(old, profile: id)
        guard result == .ok else { return result }
        guard let credential = newCredential(new) else { return refusePassword(tu("Choisissez un mot de passe non vide (environ 1 000 caractères maximum).")) }
        setCredential(id, credential); commit()
        return storeFailed ? refusePassword("Le mot de passe n’a pas pu être enregistré." + Self.unsavedAdvice) : .ok
    }

    /// Deletes a profile no rule names any more; its password is asked first.
    @discardableResult
    func deletePasswordProfile(_ id: UUID, password: String) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        guard document.passwordProfiles?.contains(where: { $0.id == id }) == true else { return refusePassword("Ce mot de passe n’existe plus.") }
        let named = document.lists.contains { $0.program.ranges.contains { $0.passwordProfileID == id } }
            || untilRules.contains { $0.passwordProfileID == id }
            || (document.sessions + (document.heldPrograms ?? [])).contains { $0.passwordProfileID == id && $0.end > clock() }
            || Self.redScreenProfileUses(id, clock()).named
        guard !named else { return refusePassword(tu("Une règle utilise encore ce mot de passe : changez-la d’abord.")) }
        let result = verifyPassword(password, profile: id)
        guard result == .ok else { return result }
        document.passwordProfiles?.removeAll { $0.id == id }
        if document.passwordProfiles?.isEmpty == true { document.passwordProfiles = nil }
        commit()
        return storeFailed ? refusePassword("Le retrait du mot de passe n’a pas pu être enregistré." + Self.unsavedAdvice) : .ok
    }

    /// T-c1 MP: the verifiers this Mac keeps (the general password, then each named one), for a linked phone that
    /// checks the same password locally. Never the attempts or waits. A password missing or unreadable is nil.
    func passwordVerifiers() -> (general: BlockPasswordLock?, profiles: [(id: UUID, name: String, lock: BlockPasswordLock?)]) {
        let general = document.passwordLock.flatMap { $0.isValid ? $0 : nil }
        let profiles = (document.passwordProfiles ?? []).map { profile in
            (id: profile.id, name: profile.name, lock: profile.lock.flatMap { $0.isValid ? $0 : nil })
        }
        return (general, profiles)
    }

    /// `goalong passwords`: names and uses only. Never a password, hash or salt.
    func passwordProfilesPayload() -> [String: Any] {
        let now = clock()
        let rows: [[String: Any]] = (document.passwordProfiles ?? []).map { profile in
            let ranges = document.lists.reduce(0) { $0 + $1.program.ranges.filter { $0.lock == .password && $0.passwordProfileID == profile.id }.count }
            let sessions = document.sessions.filter { $0.end > now && $0.lock == .password && $0.passwordProfileID == profile.id }.count
            let blocks = activeBlocks.filter { $0.lock == .password && $0.passwordProfileID == profile.id }.count
            let red = Self.redScreenProfileUses(profile.id, now)
            return ["id": profile.id.uuidString, "name": profile.name, "defined": profile.lock?.isValid == true,
                    "ranges": ranges, "sessions": sessions, "activeBlocks": blocks,
                    "braiseRanges": red.ranges, "braiseHolds": red.holds]
        }
        return ["schema": 1, "global": ["defined": document.passwordLock?.isValid == true], "profiles": rows]
    }

    @discardableResult
    func unlockWithPassword(_ password: String, blockID: UUID) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        let lock = activeBlocks.first(where: { $0.id == blockID })?.lock
            ?? document.sessions.first(where: { $0.id == blockID }).map { effectiveLock($0) }
        guard lock == .password else { return refusePassword("Ce blocage ne peut pas être arrêté par mot de passe.") }
        return endBlock(blockID, typed: nil, password: password)
    }

    // MARK: Code on the block screen (T-063 point 3)
    /// What the member asks for with the block's password, on the cover or the site veil.
    enum CodeRelease: Equatable, Sendable { case minutes(Int), stop }
    nonisolated static let codeReleaseMinutes = [5, 15]

    /// The blocks the code can lift over `listID`: every running block over the list is « Mot de passe » with the same
    /// password, or « Libre » beside it (nothing holds that one), outside a freeze and outside a commitment. Else nil:
    /// « Verrouillé », « Texte » or two passwords never show the field (another rule would keep the screen anyway).
    private func codeBlocks(listID: UUID) -> [BlockingActiveBlock]? {
        guard freeze == nil else { return nil }
        let over = activeBlocks.filter { $0.listIDs.contains(listID) }
        guard let first = over.first(where: { $0.lock == .password }),
              over.allSatisfy({ $0.lock == .free || ($0.lock == .password && $0.passwordProfileID == first.passwordProfileID) }),
              !over.contains(where: { if case .commitment = $0.origin { return true } else { return false } }),
              passwordAvailable(first.passwordProfileID) else { return nil }
        return [first] + over.filter { $0.id != first.id }
    }
    /// The blocks over `listID` when none of them has a lock (D74): the screen of a « Libre » rule had no way out at all.
    private func freeBlocks(listID: UUID) -> [BlockingActiveBlock]? {
        guard freeze == nil else { return nil }
        let over = activeBlocks.filter { $0.listIDs.contains(listID) }
        guard !over.isEmpty, over.allSatisfy({ $0.lock == .free }),
              !over.contains(where: { if case .commitment = $0.origin { return true } else { return false } }) else { return nil }
        return over
    }
    func offersFreeStop(listID: UUID) -> Bool { freeBlocks(listID: listID) != nil }
    /// « Désactiver cette fois » on the screen of a « Libre » rule: these blocks end this time, and the other « Libre » rules
    /// that close the same app or page with them. Nil = done; else the words of the refusal.
    func stopFree(listID: UUID, over target: BlockingObservation? = nil) -> String? {
        guard admitEdit() else { return tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.") }
        guard var blocks = freeBlocks(listID: listID) else { return "Cette règle ne s’arrête plus d’un clic : ouvre Blocage dans Goalong." }
        for id in target.map(listsClosing) ?? [] where id != listID {
            for block in freeBlocks(listID: id) ?? [] where !blocks.contains(where: { $0.id == block.id }) { blocks.append(block) }
        }
        for block in blocks { markEnded(block.id, block: block) }
        commit()
        return storeFailed ? "L’arrêt n’a pas pu être enregistré." + Self.unsavedAdvice : nil
    }
    func offersCodeRelease(listID: UUID) -> Bool { codeBlocks(listID: listID) != nil }

    /// The lists that close `target` now, a limit with time left aside.
    func listsClosing(_ target: BlockingObservation) -> [UUID] {
        let now = clock(), usage = todayUsage()
        return lists.filter { list in
            list.effectiveAction != .slowDown && rulingBlock(for: list.id) != nil && pauseEnd(of: list.id, at: now) == nil
                && BlockingRules.wouldBlock(target, list: list)
                && (list.quotaMinutesPerDay == nil || !BlockingRules.quotaAllows(target, list: list, usage: usage, at: now, blocks: activeBlocks))
        }.map(\.id)
    }

    /// Same control as « Arrêter avec le mot de passe… » (same tries and waits). `.stop` ends these blocks this time;
    /// `.minutes` opens a pass over them until `min(block end, now + minutes)`.
    @discardableResult
    func releaseWithPassword(_ password: String, listID: UUID, _ release: CodeRelease, over target: BlockingObservation? = nil) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        guard var blocks = codeBlocks(listID: listID) else { return refusePassword("Ce blocage ne peut pas être levé par mot de passe.") }
        // One password for one screen (D69): the other rules that close the same app or page with this password open with it.
        // Before, a second screen came at once and asked it again.
        for id in target.map(listsClosing) ?? [] where id != listID {
            let others = codeBlocks(listID: id).flatMap { $0[0].passwordProfileID == blocks[0].passwordProfileID ? $0 : nil } ?? freeBlocks(listID: id) ?? []
            for block in others where !blocks.contains(where: { $0.id == block.id }) { blocks.append(block) }
        }
        if case .minutes(let minutes) = release, !Self.codeReleaseMinutes.contains(minutes) { return refusePassword("Durée inconnue.") }
        // One check and one write for all of them: a write per rule put the screen of the next rule up in between (D71).
        let result = verifyPassword(password, profile: blocks[0].passwordProfileID, commitsMatch: false)
        guard result == .ok else { return result }
        switch release {
        case .stop:
            for block in blocks { markEnded(block.id, block: block) }
            commit()
            return storeFailed ? refusePassword("L’arrêt n’a pas pu être enregistré." + Self.unsavedAdvice) : .ok
        case .minutes(let minutes):
            let now = clock()
            var passes = (document.passwordPasses ?? [:]).filter { $0.value > now }
            for block in blocks { passes[block.id] = min(block.end, now.addingTimeInterval(TimeInterval(minutes * 60))) }
            document.passwordPasses = passes
            commit()
            return storeFailed ? refusePassword("La pause n’a pas pu être enregistrée." + Self.unsavedAdvice) : .ok
        }
    }

    /// The block screen's entry: the key derivation runs off the main actor, then the unchanged check (T-057 C4).
    func releaseWithPasswordPrepared(_ password: String, listID: UUID, _ release: CodeRelease, over target: BlockingObservation? = nil) async -> BlockingPasswordResult {
        let key = codeBlocks(listID: listID)?.first?.passwordProfileID
        return await withPreparedPassword(password, profile: key) { releaseWithPassword(password, listID: listID, release, over: target) }
    }

    /// A pass written by `releaseWithPassword` counts as a running pause of the block, only while it is still
    /// a « Mot de passe » block (a program that turned « Verrouillé » ignores it).
    private func applyPasswordPasses(_ blocks: [BlockingActiveBlock], now: Date) -> [BlockingActiveBlock] {
        guard let passes = document.passwordPasses, !passes.isEmpty else { return blocks }
        return blocks.map { block in
            guard block.lock == .password || block.lock == .free, let end = passes[block.id], end > now else { return block }
            var block = block
            for id in block.listIDs { block.breakEnds[id] = max(block.breakEnds[id] ?? end, end) }
            return block
        }
    }

    /// T-060 L2: the passwords « Quitter » needs now, the global password first. Empty = none.
    var quitPasswordKeys: [UUID?] {
        guard quitRequiresPassword else { return [] }
        var keys = Set(activeBlocks.filter { $0.lock == .password }.map(\.passwordProfileID))
        // T-060 L2b: a red-screen « Mot de passe » needs the passwords of its windows (the global one when unknown).
        if redScreenLock == .password { let red = Self.redScreenPasswordKeys(); keys.formUnion(red.isEmpty ? [nil] : red) }
        if keys.isEmpty { keys.insert(nil) }
        return keys.sorted { ($0?.uuidString ?? "") < ($1?.uuidString ?? "") }
    }
    /// The passwords still missing from the current authorization.
    var quitPasswordKeysMissing: [UUID?] {
        let passed = quitAuthorization.flatMap { $0.expires > clock() && $0.blocks == Set(activeBlocks.filter { $0.lock == .password }) ? $0.keys : nil } ?? []
        return quitPasswordKeys.filter { !passed.contains($0) }
    }

    @discardableResult
    func authorizeQuit(password: String, profile key: UUID? = nil) -> BlockingPasswordResult {
        refresh(enforceLast: false)
        let blocks = Set(activeBlocks.filter { $0.lock == .password })
        let kept = quitAuthorization.flatMap { $0.expires > clock() && $0.blocks == blocks ? $0 : nil }
        quitAuthorization = nil
        guard !quitIsLocked else { return refusePassword("Un verrou sans arrêt possible ou un blocage de tout le Mac reste actif.") }
        guard quitRequiresPassword else { return .ok }
        let result = verifyPassword(password, profile: key)
        if result == .ok {
            quitAuthorization = (blocks, (kept?.keys ?? []).union([key]), kept?.expires ?? clock().addingTimeInterval(30))
        }
        return result
    }

    /// The app consumes a single authorization at the final termination hook.
    func consumeQuitAuthorization() -> Bool {
        refresh(enforceLast: false)
        defer { quitAuthorization = nil }
        guard !quitIsLocked else { return false }
        guard quitRequiresPassword else { return true }
        guard let authorization = quitAuthorization, authorization.expires > clock() else { return false }
        return authorization.blocks == Set(activeBlocks.filter { $0.lock == .password })
            && Set(quitPasswordKeys).isSubset(of: authorization.keys)
    }

    func revokeQuitAuthorization() { quitAuthorization = nil }

    nonisolated static var emptyPasswordText: String { tu("Entrez le mot de passe de blocage.") }

    // MARK: Key derivation off the main actor (T-057, bugs-concurrence-06)
    // PBKDF2 (200 000 rounds) takes ~41 ms on an M4 Pro, over the 16 ms budget. The sheet derives it in the
    // background through `prepareDerivations`; the result is only a memo of a pure function (password + salt +
    // hash + rounds). Every gate, counter, delay and the secret itself are still read and applied on the main
    // actor by the unchanged synchronous methods, so a changed secret, rule or operation never uses a stale answer.
    private var preparedMatch: (salt: Data, hash: Data, iterations: Int, password: String, matches: Bool)?
    private var preparedNew: (password: String, credential: BlockPasswordLock)?

    func prepareDerivations(old: String?, new: String?, profile key: UUID? = nil) async {
        let snapshot = credential(key)
        let createdAt = clock()
        let (match, fresh) = await Task.detached(priority: .userInitiated) { () -> (Bool?, BlockPasswordLock?) in
            let match: Bool? = (old.flatMap { $0.isEmpty ? nil : $0 }).flatMap { word in snapshot.map { $0.matches(word) } }
            let fresh = new.flatMap { BlockPasswordLock.make($0, at: createdAt) }
            return (match, fresh)
        }.value
        if let old, let snapshot, let match, snapshot.isValid {
            preparedMatch = (snapshot.salt, snapshot.hash, snapshot.iterations, old, match)
        }
        if let new, let fresh { preparedNew = (new, fresh) }
    }

    func discardPreparedDerivations() { preparedMatch = nil; preparedNew = nil }

    /// Derives `password` off the main actor, then runs `apply` (the unchanged synchronous check) right after on the
    /// main actor. The memo never outlives the call. Same pattern as the password sheet (T-057 C4).
    func withPreparedPassword<T>(_ password: String, profile key: UUID? = nil, _ apply: () -> T) async -> T {
        await prepareDerivations(old: password, new: nil, profile: key)
        defer { discardPreparedDerivations() }
        return apply()
    }

    private func takePreparedMatch(_ password: String, for credential: BlockPasswordLock) -> Bool? {
        defer { preparedMatch = nil }
        guard let m = preparedMatch, m.password == password, m.salt == credential.salt, m.hash == credential.hash,
              m.iterations == credential.iterations, credential.isValid else { return nil }
        return m.matches
    }

    private func newCredential(_ password: String) -> BlockPasswordLock? {
        defer { preparedNew = nil }
        if let p = preparedNew, p.password == password {
            var credential = p.credential; credential.createdAt = clock(); return credential
        }
        return BlockPasswordLock.make(password, at: clock())
    }

    /// Tries left before a wait after the last wrong password (nil after a right one): for a caller that only learns
    /// « wrong » through an error (`block-list --ask`).
    private(set) var lastWrongPasswordRemaining: Int?

    /// After « … n’a pas pu être enregistré. »: nothing else works until then, so it says what to do.
    nonisolated static let unsavedAdvice = " Vérifie l’espace libre de ton Mac, puis relance Goalong."
    private func refusePassword(_ reason: String) -> BlockingPasswordResult {
        error = reason; return .refused(reason: reason)
    }

    /// One password's check (nil key = the global password): its own attempts and waits (T-060 L2).
    /// `commitsMatch` false (`applyPlan` only): a right password resets the counter in memory; the plan's one write
    /// holds it. A wrong one is always written at once.
    private func verifyPassword(_ password: String, profile key: UUID? = nil, commitsMatch: Bool = true) -> BlockingPasswordResult {
        guard !storeFailed else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong avant un essai.")) }
        guard var credential = credential(key), credential.isValid else {
            return refusePassword("Le mot de passe est illisible : les blocages restent verrouillés jusqu’à leur fin.")
        }
        if let until = credential.retryAfter, until > clock() { return .wait(until: until) }
        // T-063: an empty field (Enter, a click on the button) is not a try: no count, no wait. It never matches.
        guard !password.isEmpty else { return refusePassword(Self.emptyPasswordText) }
        let matches = takePreparedMatch(password, for: credential) ?? credential.matches(password)
        if matches { credential.failedAttempts = 0; credential.retryAfter = nil; lastWrongPasswordRemaining = nil }
        else {
            credential.failedAttempts = min(credential.failedAttempts, 16) + 1
            lastWrongPasswordRemaining = max(0, 5 - credential.failedAttempts)
            if credential.failedAttempts >= 5 {
                let delay = min(3_600.0, 60 * pow(2, Double(min(credential.failedAttempts - 5, 6))))
                credential.retryAfter = clock().addingTimeInterval(delay)
            }
        }
        setCredential(key, credential)
        if matches, !commitsMatch { return .ok }
        commit()
        guard !storeFailed else { return refusePassword("L’essai de mot de passe n’a pas pu être enregistré." + Self.unsavedAdvice) }
        if matches { return .ok }
        if let until = credential.retryAfter { error = tu("Trop d’essais. Réessayez dans \(max(1, Int((until.timeIntervalSince(clock()) / 60).rounded(.up)))) min."); return .wait(until: until) }
        error = "Le mot de passe ne correspond pas."
        return .wrong(remaining: max(0, 5 - credential.failedAttempts))
    }

    func typingChallenge(for id: UUID) -> String {
        if let value = challenges[id] { return value }
        let value = Self.newTypingChallenge()
        challenges[id] = value
        return value
    }

    /// 120 letters and digits without look-alikes. Also the red screen's « Difficile » text.
    nonisolated static func newTypingChallenge() -> String {
        let alphabet = Array("abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789")
        return String((0..<120).map { _ in alphabet.randomElement()! })
    }

    /// T-060 L2b: the passwords of the red screen's « Mot de passe » protections in progress (tests replace it).
    static var redScreenPasswordKeys: @MainActor () -> Set<UUID?> = { BraiseRuntime.shared.controller?.passwordKeys ?? [] }
    /// T-060 revue F1: how the red screen uses a named password (tests replace it). A Braise document apart from
    /// blocking.json: without this, deleting the profile would turn its ranges into « Verrouillé ».
    static var redScreenProfileUses: @MainActor (UUID, Date) -> RedScreenProfileUses = { key, now in
        BraiseRuntime.shared.controller.map { RedScreenProfileUses($0.ranges, key: key, now: now) } ?? RedScreenProfileUses()
    }
    /// The red screen's « Mot de passe » ranges use the blocking password, its attempts and its waits.
    func verifyRedScreenPassword(_ password: String) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        return verifyPassword(password)
    }
    /// A password profile's check, for a rule's stop (T-060 L2). `profile` nil = the global password.
    func verifyProfilePassword(_ password: String, profile key: UUID?) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        return verifyPassword(password, profile: key)
    }
    /// T-060 CLI `--password-stdin`: ends a running window with its password, the same check as « Arrêter avec le
    /// mot de passe… » (`endBlock`: same lock, key, tries and waits).
    func stopWithPassword(_ id: UUID, password: String) -> BlockingPasswordResult {
        endBlock(id, typed: nil, password: password)
    }
    /// The password a block or session needs (T-060 L2; nil = the global password).
    func passwordProfileID(forBlock id: UUID) -> UUID? {
        activeBlocks.first { $0.id == id }?.passwordProfileID ?? document.sessions.first { $0.id == id }?.passwordProfileID
    }

    // MARK: Pauses (T-050 D1)

    /// The pauses one block allows for one list: a program window carries its range's, a session its own or else
    /// the list's former pauses (`BlockList.breaks`, pool = the list's id, counted in the day usage as before).
    func pausePolicy(origin: BlockSession.Origin, session: BlockSession?, listID: UUID, lock: BlockLock) -> PausePolicy? {
        if case .program(let rangeID) = origin {
            return list(listID)?.program.ranges.first { $0.id == rangeID }?.pause
        }
        if let pause = session?.pause { return pause }
        return list(listID)?.breaks.map { PausePolicy.migrated($0, listID: listID, lock: lock) }
    }

    /// The list's former pauses: same pool, same counter, same rules as before T-050 D1.
    private func isLegacy(_ policy: PausePolicy, listID: UUID) -> Bool { policy.id == listID }

    /// Pause state written on a block: what is left and the running pause's end.
    func applyPause(_ policy: PausePolicy?, to block: inout BlockingActiveBlock, listID: UUID, usage: BlockDayUsage, now: Date) {
        guard let policy else {
            // No pause of its own: a former list pause still running keeps this session open (as before).
            if case .program = block.origin { return }
            if let end = usage.breakEnds[listID], end > now { block.breakEnds[listID] = end }
            return
        }
        block.pauses[listID] = policy
        if isLegacy(policy, listID: listID) {
            block.breaksLeft[listID] = max(0, (policy.maxPauses ?? 0) - (usage.breaksTaken[listID] ?? 0))
            if let end = usage.breakEnds[listID], end > now { block.breakEnds[listID] = end }
        } else {
            let pool = PauseEngine.current(document.pauses?[policy.id], policy: policy, now: now, calendar: calendar)
            block.breaksLeft[listID] = PauseEngine.pausesLeft(policy, usage: pool, now: now)
            if let end = PauseEngine.runningEnd(pool, now: now) { block.breakEnds[listID] = end }
        }
    }

    /// A list is on a pause only when every active block over it is (point 5): another rule that blocks the same
    /// thing keeps it blocked. The earliest end wins.
    nonisolated static func pauseEnd(of listID: UUID, blocks: [BlockingActiveBlock], at date: Date) -> Date? {
        let over = blocks.filter { $0.listIDs.contains(listID) }
        guard !over.isEmpty else { return nil }
        var end: Date?
        for block in over {
            guard let blockEnd = block.breakEnds[listID], blockEnd > date else { return nil }
            end = min(end ?? blockEnd, blockEnd)
        }
        return end
    }
    func pauseEnd(of listID: UUID, at date: Date) -> Date? { Self.pauseEnd(of: listID, blocks: activeBlocks, at: date) }

    /// The paused pools, for « Surveillance » ranges that carry the same rule's pauses.
    var runningPausePools: Set<UUID> {
        let now = clock()
        return Set((document.pauses ?? [:]).filter { $0.value.end.map { $0 > now } == true }.keys)
    }

    /// Sessions whose own pause runs now (T-050 D1b): their « Surveillance » mark rests too. A list's former pause
    /// (no pause of the session's own) does not stop « Surveillance ».
    var pausedSessionIDs: Set<UUID> {
        let pools = runningPausePools
        return Set(document.sessions.filter { $0.pause.map { pools.contains($0.id) } == true }.map(\.id))
    }

    /// The pool a pause asked from list `listID` takes: the ruling block's. Nil = no pause here.
    private func pausePool(for listID: UUID) -> (policy: PausePolicy, lock: BlockLock)? {
        pauseRuling(for: listID).map { ($0.policy, $0.lock) }
    }
    /// The password a pause of list `listID` asks (T-060 L2): the ruling block's; a former list pause asks the one
    /// password of the « Mot de passe » blocks over the list (several = no password pause). Nil inside = global.
    private func pausePasswordKey(for listID: UUID) -> UUID?? {
        guard let ruling = pauseRuling(for: listID) else { return .some(nil) }
        guard isLegacy(ruling.policy, listID: listID) else { return .some(ruling.key) }
        let keys = Set(activeBlocks.filter { $0.listIDs.contains(listID) && $0.lock == .password }.map(\.passwordProfileID))
        return keys.count > 1 ? nil : .some(keys.first ?? nil)
    }
    private func pauseRuling(for listID: UUID) -> (policy: PausePolicy, lock: BlockLock, key: UUID?)? {
        // A rule's pause stays usable when a stronger rule without pause covers the same list: that rule keeps blocking.
        guard let ruling = activeBlocks.filter({ $0.listIDs.contains(listID) && $0.pauses[listID] != nil })
                .max(by: { ($0.lock.strength, $0.end) < ($1.lock.strength, $1.end) }),
              var policy = ruling.pauses[listID] else { return nil }
        // The strongest lock among the blocks that share this pool decides « Pause en plus ».
        let locks = activeBlocks.filter { $0.listIDs.contains(listID) && $0.pauses[listID]?.id == policy.id }.map(\.lock)
        let lock = locks.max { $0.strength < $1.strength } ?? ruling.lock
        if isLegacy(policy, listID: listID) {
            policy = PausePolicy.migrated(BlockBreaks(count: policy.maxPauses ?? 0, minutes: policy.maxPauseMinutes ?? 0, stopsTimer: policy.stopsTimer), listID: listID,
                                          lock: activeBlocks.contains { $0.listIDs.contains(listID) && $0.lock == .password } ? .password : lock)
        }
        return (policy, lock, ruling.passwordProfileID)
    }
    /// The pause's password exists and is readable.
    private func pausePasswordAvailable(_ listID: UUID) -> Bool {
        guard let key = pausePasswordKey(for: listID) else { return false }
        return passwordAvailable(key)
    }

    /// What a pause asked now would need. Read by the veil and the page: never changes anything.
    private func pauseDecision(listID: UUID, proof: PauseProof) -> PauseDecision? {
        guard freeze == nil, let (policy, lock) = pausePool(for: listID) else { return nil }
        if isLegacy(policy, listID: listID) {
            let usage = todayUsage()
            if usage.breakEnds[listID].map({ $0 > clock() }) == true { return .refused("Une pause est déjà en cours.") }
            if (usage.breaksTaken[listID] ?? 0) < (policy.maxPauses ?? 0) { return .granted(end: clock(), extra: false) }
            let locks = activeBlocks.filter { $0.listIDs.contains(listID) }.map(\.lock)
            guard locks.contains(.password), !locks.contains(.locked) else {
                return .refused("Toutes les pauses du jour sont utilisées. Un mot de passe est exigé pour une pause supplémentaire.")
            }
            return proof == .passed ? .granted(end: clock(), extra: true) : .needsExtraPassword
        }
        return PauseEngine.request(policy, usage: document.pauses?[policy.id], lock: lock, hasPassword: pausePasswordAvailable(listID),
                                   proof: proof, now: clock(), calendar: calendar).0
    }

    /// The password lets one break more pass once the period's pauses are used: never under « Verrouillé » or a freeze.
    func offersExtraBreak(listID: UUID) -> Bool {
        guard pausePasswordAvailable(listID), pauseEnd(of: listID, at: clock()) == nil else { return false }
        return pauseDecision(listID: listID, proof: .none) == .needsExtraPassword
    }

    /// Minutes of the next pause from list `listID`, for the buttons. Nil = none.
    func pauseMinutes(listID: UUID) -> Int? {
        guard let (policy, _) = pausePool(for: listID) else { return nil }
        if isLegacy(policy, listID: listID) { return policy.maxPauseMinutes }
        let pool = PauseEngine.current(document.pauses?[policy.id], policy: policy, now: clock(), calendar: calendar)
        let left = Int(PauseEngine.secondsLeft(policy, usage: pool, now: clock()) / 60)
        return policy.maxPauseMinutes.map { min($0, left) } ?? left
    }

    /// D1b (point 5): what is left of the pauses of list `listID` now, in words. Nil = no pause here.
    func pauseBudget(listID: UUID) -> String? {
        guard let (policy, _) = pausePool(for: listID) else { return nil }
        return pauseBudgetText(policy, listID: listID)
    }

    /// The budget of one pause pool, also for a rule row that is not running (the pool is counted all the same).
    /// `listID` nil = a pool of no list (« Surveillance » alone).
    func pauseBudgetText(_ policy: PausePolicy, listID: UUID?) -> String {
        if let listID, isLegacy(policy, listID: listID) {
            let left = max(0, (policy.maxPauses ?? 0) - (todayUsage().breaksTaken[listID] ?? 0))
            return left == 0 ? "Pauses du jour prises"
                : "Pauses : \(left) × \(policy.maxPauseMinutes ?? 0) min \(FrenchCount.word(left, "restante", "restantes")) aujourd’hui"
        }
        return PauseEngine.budgetText(policy, usage: document.pauses?[policy.id], now: clock(), calendar: calendar)
    }
    /// The same budget in numbers, for the phone. `count` nil = no cap on their number; `next` = the longest next pause.
    /// A pause in progress counts whole, so the figures do not move with the clock.
    func pauseBudgetLeft(_ policy: PausePolicy, listID: UUID?) -> (count: Int?, minutes: Int, next: Int) {
        if let listID, isLegacy(policy, listID: listID) {
            let count = max(0, (policy.maxPauses ?? 0) - (todayUsage().breaksTaken[listID] ?? 0)), one = policy.maxPauseMinutes ?? 0
            return (count, count * one, count == 0 ? 0 : one)
        }
        let now = clock(), usage = PauseEngine.current(document.pauses?[policy.id], policy: policy, now: now, calendar: calendar)
        let minutes = Int(PauseEngine.secondsLeft(policy, usage: usage, now: PauseEngine.runningEnd(usage, now: now) ?? now) / 60)
        let count = policy.maxPauses.map { max(0, $0 - usage.count) }
        return (count, minutes, count == 0 ? 0 : min(minutes, policy.maxPauseMinutes ?? minutes))
    }

    /// D1 point 5: a pause is running over list `listID` but another block without a pause keeps it blocked.
    /// Says which one, for the block screen and the page. Nil = nothing holds it.
    func pauseHolder(listID: UUID) -> String? {
        let now = clock()
        let over = activeBlocks.filter { $0.listIDs.contains(listID) }
        guard over.contains(where: { ($0.breakEnds[listID] ?? .distantPast) > now }),
              let holder = over.filter({ ($0.breakEnds[listID] ?? .distantPast) <= now })
                .max(by: { ($0.lock.strength, $0.end) < ($1.lock.strength, $1.end) }) else { return nil }
        return tu(holderName(holder, listID: listID)) { "Votre pause est en cours, mais \($0) bloque encore." }
    }

    private func holderName(_ block: BlockingActiveBlock, listID: UUID) -> String {
        let until = BlockingFormat.isOpenEnded(block.end) ? "" : " jusqu’à \(BlockingFormat.endTime(wallFrame(block.end)))"
        switch block.origin {
        case .program(let rangeID):
            guard let range = list(listID)?.program.ranges.first(where: { $0.id == rangeID }) else { return "une autre règle" }
            let when = range.startMinute == 0 && range.endMinute == 1_440 && range.weekdays.count == 7 ? "Toujours"
                : "\(BlockingFormat.weekdays(range.weekdays)), \(BlockingFormat.range(range))"
            return "la règle « \(when) »"
        case .commitment: return "un engagement\(until)"
        case .trigger: return "une app déclencheuse"
        case .focus: return "la séance de concentration\(until)"
        case .routine(let id): return "ta routine « \(routineTitle(id)) »\(until)"
        case .until(let id): return "« \(untilTitle(id)) » à faire d’abord\(until)"
        case .manual: return isFocusBlock(block.id) ? "la séance de concentration\(until)" : "une séance\(until)"
        }
    }

    /// D1b « + 15 min »: a running session of the Blocage page lasts longer. Stricter, so allowed at once (P3).
    /// Not a focus phase (its own timer owns it), a commitment, a trigger or a program window.
    func canExtend(_ id: UUID) -> Bool {
        let now = clock()
        guard freeze == nil, let session = document.sessions.first(where: { $0.id == id }) else { return false }
        return session.origin == .manual && !isFocusBlock(id) && session.start <= now && session.end > now
            && !BlockingFormat.isOpenEnded(session.end)
    }

    @discardableResult func extendSession(_ id: UUID, minutes: Int = 15) -> Bool {
        guard admitEdit(), canExtend(id), let index = document.sessions.firstIndex(where: { $0.id == id }) else { return false }
        document.sessions[index].end = document.sessions[index].end.addingTimeInterval(TimeInterval(minutes * 60))
        commit()
        return !storeFailed
    }

    /// « + 15 min » of a focus session (T-portage D2): its timer owns this block and asks more time for it, never less.
    func extendFocusBlock(_ id: UUID, minutes: Int) -> Bool {
        guard minutes > 0, admitEdit(), let index = document.sessions.firstIndex(where: { $0.id == id }),
              document.sessions[index].origin == .manual, document.sessions[index].end > clock() else { return false }
        document.sessions[index].end = document.sessions[index].end.addingTimeInterval(TimeInterval(minutes * 60))
        commit()
        return !storeFailed
    }

    /// The text of the password sheet for a pause.
    func pausePasswordText(listID: UUID) -> String {
        let name = list(listID)?.name ?? "cette liste"
        if offersExtraBreak(listID: listID), let (policy, _) = pausePool(for: listID) {
            return "Toutes les pauses de « \(name) » sont prises pour ce \(policy.period.title). Le mot de passe en accorde une de \(policy.extraMinutes) min de plus."
        }
        return "Une pause de « \(name) » demande \(RuleStopGrant.passwordWords(pausePasswordKey(for: listID) ?? nil))."
    }

    /// The list whose pause waits for the password sheet of the Blocking page (gate or « Pause en plus »).
    @Published var extraBreakRequest: UUID?
    /// The list whose pause waits for the text to retype.
    @Published var pauseTypingRequest: UUID?
    /// Brings the Blocking page to the front (set by the app).
    var onOpen: (() -> Void)?

    /// The veil's and the page's button: a pause without a condition is taken at once; one behind a text or a
    /// password opens its sheet in Goalong; a wait starts (or tells when it ends).
    func breakFromVeil(listID: UUID) {
        switch pauseDecision(listID: listID, proof: .none) {
        case .needsExtraPassword?, .needsGate(.password)?: extraBreakRequest = listID; onOpen?()
        case .needsGate(.typing)?: pauseTypingRequest = listID; onOpen?()
        default: takeBreak(listID: listID)
        }
    }

    /// The text to retype before a pause of list `listID`: one per pool, kept until the pause is taken.
    func pauseTypingChallenge(listID: UUID) -> String {
        typingChallenge(for: pausePool(for: listID)?.policy.id ?? listID)
    }

    @discardableResult func takeBreak(listID: UUID, password: String? = nil, typed: String? = nil) -> BlockingPasswordResult {
        guard admitEdit() else { return refusePassword(tu("Le fichier de blocage est illisible. Relancez Goalong pour le recharger.")) }
        guard freeze == nil else { return refusePassword("Aucune pause pendant le blocage de tout le Mac.") }
        guard activeBlocks.contains(where: { $0.listIDs.contains(listID) }), let (policy, lock) = pausePool(for: listID) else {
            return refusePassword("Cette liste n’a pas de pause disponible.")
        }
        if isLegacy(policy, listID: listID) { return takeLegacyBreak(policy, listID: listID, minutes: policy.maxPauseMinutes ?? 0, count: policy.maxPauses ?? 0, password: password) }
        let now = clock()
        // The gate is checked before the budget is touched; a wrong password is counted as for a stop.
        var proof = PauseProof.none
        let hasPassword = pausePasswordAvailable(listID)
        let ask = PauseEngine.request(policy, usage: document.pauses?[policy.id], lock: lock, hasPassword: hasPassword,
                                      proof: .none, now: now, calendar: calendar).0
        switch ask {
        case .needsGate(.typing):
            guard let typed, typed == typingChallenge(for: policy.id) else { return refusePassword("Le texte ne correspond pas.") }
            proof = .passed
        case .needsGate(.password), .needsExtraPassword:
            guard let password else { return refusePassword("Le mot de passe de blocage est exigé pour cette pause.") }
            guard let key = pausePasswordKey(for: listID) else { return refusePassword("Plusieurs mots de passe tiennent cette liste : aucune pause par mot de passe.") }
            let result = verifyPassword(password, profile: key)
            guard result == .ok else { return result }
            proof = .passed
        default: break
        }
        let (decision, usage) = PauseEngine.request(policy, usage: document.pauses?[policy.id], lock: lock, hasPassword: hasPassword,
                                                     proof: proof, now: now, calendar: calendar)
        document.pauses = document.pauses ?? [:]
        document.pauses?[policy.id] = usage
        challenges[policy.id] = nil
        var stopped = false
        if case .granted(let end, _) = decision { stopped = stopTimer(policy: policy, listID: listID, from: now, to: end) }
        commit()
        if stopped { onFocusTimerPause?() }
        switch decision {
        case .granted: return storeFailed ? .refused(reason: error ?? "La pause n’a pas pu être enregistrée.") : .ok
        case .waiting(let until): return refusePassword("Pause possible \(BlockingFormat.moment(wallFrame(until))), pendant 5 min.")
        case .refused(let reason): return refusePassword(reason)
        case .needsGate, .needsExtraPassword: return refusePassword("Le mot de passe de blocage est exigé pour cette pause.")
        }
    }

    /// The former list pauses, unchanged (count × minutes a day, one more with the password under « Mot de passe »).
    private func takeLegacyBreak(_ policy: PausePolicy, listID: UUID, minutes: Int, count: Int, password: String?) -> BlockingPasswordResult {
        var usage = todayUsage()
        guard usage.breakEnds[listID].map({ $0 > clock() }) != true else { return refusePassword("Une pause est déjà en cours.") }
        let taken = usage.breaksTaken[listID] ?? 0
        if taken >= count {
            let locks = activeBlocks.filter { $0.listIDs.contains(listID) }.map(\.lock)
            guard locks.contains(.password), !locks.contains(.locked), let password else {
                return refusePassword("Toutes les pauses du jour sont utilisées. Un mot de passe est exigé pour une pause supplémentaire.")
            }
            guard let key = pausePasswordKey(for: listID) else { return refusePassword("Plusieurs mots de passe tiennent cette liste : aucune pause par mot de passe.") }
            let result = verifyPassword(password, profile: key)
            guard result == .ok else { return result }
        }
        usage.breaksTaken[listID] = taken + 1
        usage.breakEnds[listID] = min(usageDayBounds(at: clock()).end, clock().addingTimeInterval(TimeInterval(minutes * 60)))
        document.usage = usage
        let stopped = stopTimer(policy: policy, listID: listID, from: clock(), to: usage.breakEnds[listID])
        commit()
        if stopped { onFocusTimerPause?() }
        return storeFailed ? .refused(reason: error ?? "La pause n’a pas pu être enregistrée.") : .ok
    }

    /// « Reprendre »: ends the pauses that open this list now, only the time used counts.
    func endBreak(listID: UUID) {
        guard admitEdit() else { return }
        let now = clock()
        var usage = todayUsage()
        usage.breakEnds[listID] = nil
        document.usage = usage
        var ended: Set<UUID> = [listID]
        for block in activeBlocks where block.listIDs.contains(listID) {
            guard let policy = block.pauses[listID], !isLegacy(policy, listID: listID), let pool = document.pauses?[policy.id] else { continue }
            document.pauses?[policy.id] = PauseEngine.ended(pool, now: now)
            ended.insert(policy.id)
        }
        let givenBack = document.endTimerPauses(pools: ended, at: now)
        commit()
        if givenBack { onFocusTimerPause?() }
    }

    /// `pause.end` of the phone (T-mobile D7): « Reprendre », and also what has no such click on the Mac: the minutes given by
    /// the password, « Arrêter cette fois » and a pass, of a range, a rule « tant que » or a routine. It only closes: no pass is
    /// given back, and a session stopped by hand no longer exists. Nil: nothing opened this list. False: nothing was written.
    func closeAgain(listID: UUID) -> Bool? {
        guard admitEdit() else { return false }
        guard let list = list(listID) else { return nil }
        let now = clock()
        func over() -> [BlockingActiveBlock] { activeBlocks.filter { $0.listIDs.contains(listID) } }
        func runs(_ end: Date?) -> Bool { end.map { $0 > now } == true }
        var ids = Set(list.program.ranges.map(\.id)).union(over().map(\.id))
        for held in document.heldPrograms ?? [] where held.listIDs.contains(listID) { ids.insert(held.id) }
        for rule in untilRules where rule.listIDs.contains(listID) { ids.insert(rule.id) }
        for rule in routineRules() where rule.listIDs.contains(listID) { ids.insert(rule.id) }
        // A block stopped during the minutes of its password carries both.
        let stops = ids.filter { runs(document.programSkips?[$0]) }, passes = ids.filter { runs(document.passwordPasses?[$0]) }
        let opened = !stops.isEmpty || !passes.isEmpty
        if opened {
            guard writeDocument({ document in
                for id in stops { document.programSkips?[id] = nil }
                for id in passes { document.passwordPasses?[id] = nil }
            }) else { return false }
        }
        // Read after that write: a block that just came back may carry a pause that still runs.
        guard runs(todayUsage().breakEnds[listID]) || over().contains(where: { runs($0.breakEnds[listID]) }) else { return opened ? true : nil }
        endBreak(listID: listID)
        return !runs(todayUsage().breakEnds[listID]) && !over().contains { runs($0.breakEnds[listID]) }
    }

    /// « Reprendre » on a rule the member stopped: these ranges (or rules « tant que ») block again now. It only closes, so it
    /// asks no proof. Narrower than `closeAgain`: what else opened the same lists stays as it is. Nil = done.
    func resumeStopped(_ ids: Set<UUID>) -> String? {
        let failed = "Le fichier de blocage est indisponible."
        guard admitEdit() else { return error ?? failed }
        let stopped = ids.intersection(stoppedProgramRanges)
        guard !stopped.isEmpty else { return nil }
        // A block stopped during the minutes of its password carries both.
        let written = writeDocument { document in
            for id in stopped { document.programSkips?[id] = nil; document.passwordPasses?[id] = nil }
        }
        return written ? nil : error ?? failed
    }

    /// Point 10, once: a list's `BlockBreaks` become the pauses of each of its ranges, same limits, same counter.
    /// Returns whether the document changed.
    private func migratePauses() -> Bool {
        guard document.pauseMigration == nil else { return false }
        for index in document.lists.indices {
            guard let breaks = document.lists[index].breaks else { continue }
            let listID = document.lists[index].id
            for r in document.lists[index].program.ranges.indices where document.lists[index].program.ranges[r].pause == nil {
                let lock = document.lists[index].program.ranges[r].effectiveLock
                document.lists[index].program.ranges[r].pause = PausePolicy.migrated(breaks, listID: listID, lock: lock)
            }
        }
        document.pauseMigration = 1
        // An empty document keeps no file: the mark is written with the first saved list.
        return !document.lists.isEmpty
    }

    /// The list row « Autoriser des pauses » keeps driving its own ranges: a new range gets the list's pauses, and a
    /// range still on the former pauses follows their new count and length.
    nonisolated static func followListBreaks(_ next: BlockList, current: BlockList?) -> BlockList {
        guard next.breaks != current?.breaks else { return next }
        var next = next
        let switchedOn = current?.breaks == nil
        for index in next.program.ranges.indices {
            let range = next.program.ranges[index]
            guard range.pause?.id == next.id || (switchedOn && range.pause == nil) else { continue }
            var pause = next.breaks.map { PausePolicy.migrated($0, listID: next.id, lock: range.effectiveLock) }
            // The « Pause en plus » of the former pauses follows the lock at the time of the pause, not this copy.
            if let kept = range.pause {
                pause?.extraPerPeriod = kept.extraPerPeriod
                // A range keeps its own choice for the timer, unless the list's is the one that changed.
                if next.breaks?.timerStops == (current?.breaks?.timerStops ?? false) { pause?.stopsTimer = kept.stopsTimer }
            }
            next.program.ranges[index].pause = pause
        }
        return next
    }

    // MARK: Freeze

    func startFreeze(until end: Date, mode: BlockFreeze.Mode, allowedApps: [BlockAppRule]) {
        guard admitEdit() else { return }
        guard freeze == nil else { error = "Le blocage de tout le Mac en cours ne peut pas être remplacé."; return }
        if mode == .lockScreen, backend?.canLockScreen == false { error = tu("Le verrouillage de session nécessite l’accessibilité. Choisissez l’Écran Goalong."); return }
        let now = clock()
        let bounded = BlockingWallClock.freezeEnd(trusted(end), now: now)
        document.freeze = BlockFreeze(start: now, end: bounded, mode: mode, allowedApps: allowedApps)
        commit()
    }

    // MARK: Apps

    nonisolated static func installedApps() async -> [BlockAppRule] {
        let manager = FileManager.default
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                     NSHomeDirectory() + "/Applications"].map { URL(fileURLWithPath: $0) }
        var seen = Set<String>(), apps: [BlockAppRule] = []
        for root in roots {
            let children = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for url in children where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                      !BlockingRules.isNeverBlocked(id), seen.insert(id).inserted else { continue }
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                apps.append(BlockAppRule(bundleIdentifier: id, name: name))
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: State

    func refresh(enforceLast: Bool = true) {
        if let store, !storeFailed {
            do { try store.verify() } catch { restoreStore(store) }
        }
        let locksBefore = (document.sessions, document.heldPrograms, document.freeze, document.lists)
        let carryBefore = document.usageDayCarry, untilBefore = document.untilHeld, marksBefore = document.untilMarks
        syncClock()
        let now = clock()
        lastRefresh = now
        followTimeZone(at: now)
        let triggersChanged = synchronizeAppTriggers(at: now)
        // D2: a goal reached stays reached, even if the measure goes down or the app is killed.
        let marks = untilMarks(at: now)
        if document.untilMarks != marks { document.untilMarks = marks }
        // A lock moved by a clock jump or held by a zone change is written at once: a kill within the
        // minute must not lose it (C8-03).
        let locksChanged = locksBefore != (document.sessions, document.heldPrograms, document.freeze, document.lists)
            || carryBefore != document.usageDayCarry || untilBefore != document.untilHeld || marksBefore != document.untilMarks
        if !storeFailed, let store, (triggersChanged || locksChanged || now.throttleElapsed(since: lastSavedAt) >= 60), hasPersistedWork {
            do { try store.save(document, now: now); lastGood = document; lastSavedAt = now }
            catch BlockingStore.Failure.floorUnavailable { error = ProtectedFloor.unsavedText } // retried at the next save
            catch { failStore() }
        }
        document.sessions.removeAll { $0.end <= now }
        document.heldPrograms = document.heldPrograms?.filter { $0.end > now }
        document.programSkips = document.programSkips?.filter { $0.value > now }
        if let held = document.untilHeld?.filter({ $0.value.end > now }) { document.untilHeld = held.isEmpty ? nil : held }
        if let freeze = document.freeze, freeze.end <= now { document.freeze = nil }
        // Publish only real changes: the page must not redraw on every sample.
        if lists != document.lists { lists = document.lists }
        if freeze != document.freeze { freeze = document.freeze }
        var usage = todayUsage()
        mergeOtherDevices(into: &usage)
        if frictionUsage != usage { frictionUsage = usage }
        if attemptsToday != usage.blocked ?? [:] { attemptsToday = usage.blocked ?? [:] }
        let earned = (usage.earnedSeconds ?? [:]).mapValues { $0 / 60 }
        if earnedMinutesToday != earned { earnedMinutesToday = earned }
        document.usage = document.usage == nil && usage.quotaSecondsUsed.isEmpty && usage.breaksTaken.isEmpty && usage.slowDownShown == nil
            && usage.blocked == nil && usage.earnedSeconds == nil && usage.earnedSessionIDs == nil
            && usage.graceStarts == nil && usage.softWarned == nil && usage.otherDevicesSeconds == nil ? nil : usage
        let blocks = blocks(at: now, usage: usage)
        if activeBlocks != blocks { activeBlocks = blocks }
        let scheduled = document.sessions.filter { $0.start > now && $0.end > now }.sorted { $0.start < $1.start }
        if scheduledBlocks != scheduled { scheduledBlocks = scheduled }
        let passwordAvailable = document.passwordLock?.isValid == true
        if hasPassword != passwordAvailable { hasPassword = passwordAvailable }
        let profiles = (document.passwordProfiles ?? []).map { profile in
            BlockPasswordProfileSummary(id: profile.id, name: profile.name, defined: profile.lock?.isValid == true,
                                        inUse: hasPasswordBlocks(key: profile.id))
        }
        if passwordProfiles != profiles { passwordProfiles = profiles }
        let needsPassword = blocks.contains { $0.lock == .password } || redScreenLock == .password
        if quitRequiresPassword != needsPassword { quitRequiresPassword = needsPassword }
        // The markers are read against the wall clock (uninstall.sh, --unregister-guard, the guard): their
        // ends are written in the wall frame, again whenever the skew moves them (whole seconds, T-044 r7).
        let markerSkew = (now.timeIntervalSince(wallFrame(now))).rounded()
        let wall = now.addingTimeInterval(-markerSkew)
        func wallMarker(_ end: Date) -> Date { Date(timeIntervalSince1970: end.addingTimeInterval(-markerSkew).timeIntervalSince1970.rounded(.up)) }
        let lockWanted = lockedUntil.map(wallMarker)
        if let store, !storeFailed, lockMarker != .some(lockWanted) {
            // Memoize only a durable write: a failure retries on the next refresh, or uninstall.sh would miss the lock.
            if store.writeLockMarker(until: lockWanted) { lockMarker = .some(lockWanted) }
        }
        var severe = guardUntil
        if let store, !storeFailed {
            let files = GoalongGuardFiles.files(for: store.directory)
            var wanted = severe.map { GuardFiles.markerEnd(wallMarker($0), now: wall) }
            // Launch, before the red screen reports: a later marker its protected range left is kept.
            if case .unknown = redScreen, case .date(let kept) = files.readMarker(now: wall), kept > wall, kept > wanted ?? .distantPast {
                wanted = kept; severe = trusted(kept)
            }
            // The memo alone is not enough: a deleted, modified or planted marker is put right on every
            // refresh. The guard accepts any end from the healthy app, so a forged value must not stay.
            if Self.guardMarkerNeedsWrite(memo: guardMarker, wanted: wanted, files: files, now: wall) {
                if files.writeMarker(until: wanted) { guardMarker = .some(wanted) }
            }
        }
        let next = nextStart(after: now)
        if nextProgramStart?.listID != next?.listID || nextProgramStart?.date != next?.date { nextProgramStart = next }
        let available = backend?.accessibilityAvailable ?? true
        if siteBlockingAvailable != available { siteBlockingAvailable = available }
        let support = backend?.browsers ?? []
        if browsers != support { browsers = support }
        var state = backend?.updateProtection(locked: requiresLaunchAtLogin) ?? protection
        if let guardClient {
            // After the marker: the guard reads it when pinged. Never an error message for the guard.
            state.guardian = storeFailed ? .notInstalled : guardClient.update(severeUntil: severe)
        }
        state.level = state.guardian == .running ? .strict : .standard
        if protection != state { protection = state }
        if let backend {
            if !storeFailed {
                let message: String?
                switch protection.component {
                case .awaitingApproval: message = tu("Autorisez \(PermissionSetupCopy.macOSListName()) dans \(LoginItemsPanel.path) pour reprendre les verrous à l’ouverture de session.")
                case .failed(let reason): message = reason
                default: message = nil
                }
                // A new notice replaces the banner; the same notice does not hide a later refusal.
                if let message, error != message, message != protectionNotice || error == nil { error = message }
                // The notice goes with its cause; any other message stays.
                if message == nil, let shown = protectionNotice, error == shown { error = nil }
                protectionNotice = message
            }
            backend.updateFreeze(freeze.map { var value = $0; value.start = wallFrame(value.start); value.end = wallFrame(value.end); return value })
        }
        let need = needsObservation
        if observing != need {
            observing = need
            // Nothing left to watch, for example the last rule just turned off: no later sample would take its screen away (D71).
            if !need { lastObservation = nil; presentedAttempt = nil; backend?.clearSiteNow(); backend?.clearCover() }
            onObservationRequirementChanged?(need)
        }
        scheduleTimer(at: now)
        // An activation carries no address read; replaying it must not count as an unreadable read.
        if enforceLast, var target = lastObservation { target.at = now; target.isActivation = target.isActivation && target.url == nil; enforce(target) }
        onTimerInputChanged?()
    }

    /// In-memory state only; upcoming starts are computed only while a foreground target is known.
    var timerInput: BlockingTimerInput {
        let now = clock()
        var starts: [BlockingTimerInput.Start] = []
        if lastObservation != nil {
            starts = document.sessions.filter { $0.start > now }.flatMap { session in session.listIDs.map { .init(listID: $0, date: session.start) } }
            starts += lists.compactMap { list in
                BlockingSchedule.nextStart(of: list.program, after: now, calendar: calendar).map { .init(listID: list.id, date: $0) }
            }
            starts += routineStarts(after: now).flatMap { start in start.listIDs.map { .init(listID: $0, date: start.date) } }
        }
        let pauseEnds = Dictionary(uniqueKeysWithValues: lists.compactMap { list in pauseEnd(of: list.id, at: now).map { (list.id, $0) } })
        return BlockingTimerInput(lists: lists, activeBlocks: activeBlocks, usage: todayUsage(), pauseEnds: pauseEnds,
                                  allowances: frictionAllowances.filter { $0.value > now }, upcomingStarts: starts, target: lastObservation)
    }

    private var hasPersistedWork: Bool { !document.lists.isEmpty || !document.sessions.isEmpty || document.freeze != nil || document.passwordLock != nil || !(document.passwordProfiles ?? []).isEmpty }
    /// The running apps, as the triggers read them (the page names the open ones from the same source).
    func runningAppIDs() -> Set<String> { runningApps() }
    private var hasAppTriggers: Bool { document.lists.contains { !($0.triggers?.apps ?? []).isEmpty } }
    /// Reuses NSWorkspace's running-app inventory; no observer, AX read or history subscription.
    private func synchronizeAppTriggers(at now: Date) -> Bool {
        let running = hasAppTriggers ? runningApps() : []
        let activeIDs = Set(document.lists.filter { list in
            guard let triggers = list.triggers, BlockingRules.validTriggers(triggers, list: list) else { return false }
            return triggers.apps.contains { running.contains($0.bundleIdentifier) }
        }.map(\.id))
        suppressedTriggers.formIntersection(activeIDs)
        let desired = activeIDs.subtracting(suppressedTriggers)
        let before = document.sessions
        var retained = Set<UUID>()
        document.sessions.removeAll { session in
            guard case .trigger(let id) = session.origin else { return false }
            return !desired.contains(id) || !retained.insert(id).inserted
        }
        for id in desired.sorted(by: { $0.uuidString < $1.uuidString }) where !retained.contains(id) {
            document.sessions.append(BlockSession(listIDs: [id], start: now, end: .distantFuture, lock: .free, origin: .trigger(id)))
        }
        return document.sessions != before
    }
    private func failStore() {
        storeFailed = true
        error = tu("Goalong ne peut pas enregistrer le blocage : les modifications sont refusées. Relancez Goalong pour réessayer.")
    }
    /// A file changed under a running Goalong: the running state is the reference and is written back.
    private func restoreStore(_ store: BlockingStore) {
        do {
            let now = clock()
            try store.replaceDamaged(with: document, now: now); lastGood = document; lastSavedAt = now
            error = "Le fichier de blocage a été modifié hors de Goalong : Goalong l’a remis dans son état en cours."
        } catch { failStore() }
    }
    func cancelSiteActions() { backend?.invalidateSiteActions() }
    func admitEdit() -> Bool { refresh(); return !storeFailed }
    /// One change, one write. False: nothing was written, and the document is the last written one.
    func writeDocument(_ change: (inout BlockingDocument) -> Void) -> Bool { change(&document); return commit() }
    /// False: nothing was written, and the document is the last written one.
    @discardableResult private func commit(reenforce: Bool = true) -> Bool {
        backend?.invalidateSiteActions()
        document.startPassCounters(now: clock(), calendar: calendar)
        var written = true
        if let store {
            let now = clock()
            do { error = try store.save(document, now: now) ? nil : ProtectedFloor.staleText; lastGood = document; lastSavedAt = now }
            catch BlockingStore.Failure.floorUnavailable { if let lastGood { document = lastGood }; error = ProtectedFloor.unsavedText; written = false }
            catch { if let lastGood { document = lastGood }; failStore(); written = false }
        } else { error = nil }
        refresh(enforceLast: reenforce)
        return written
    }
    private func scheduleTimer(at now: Date) {
        timer?.invalidate(); timer = nil
        guard runsTimers else { return }
        var boundaries = activeBlocks.map(\.end) + document.sessions.map(\.start)
        boundaries += document.sessions.map { $0.start.addingTimeInterval(-60) }
        if let until = document.passwordLock?.retryAfter { boundaries.append(until) }
        boundaries += (document.passwordProfiles ?? []).compactMap { $0.lock?.retryAfter }
        boundaries += lists.compactMap { $0.program.lockedUntil }
        boundaries += (document.usage?.breakEnds.values).map(Array.init) ?? []
        boundaries += activeBlocks.flatMap { $0.breakEnds.values }
        boundaries += (document.pauses ?? [:]).values.compactMap { $0.waitStartedAt }
        if let end = freeze?.end { boundaries.append(end) }
        if let end = untilWaitEnd { boundaries.append(end) }
        if let start = nextProgramStart?.date { boundaries += [start, start.addingTimeInterval(-60)] }
        let exactBoundaries = boundaries
        let pollDeadline = now.addingTimeInterval(15)
        if !activeBlocks.isEmpty || freeze != nil || needsObservation || hasLocks { boundaries.append(pollDeadline) }
        if hasAppTriggers { boundaries.append(now.addingTimeInterval(appTriggerPollSeconds)) }
        guard let next = boundaries.filter({ $0 > now }).min() else { return }
        let value = Timer(timeInterval: max(0.05, next.timeIntervalSince(now)), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // The 15 s poll may slip by ~10 %; block ends and session starts stay exact.
        if next == pollDeadline, !exactBoundaries.contains(next) { value.tolerance = 1.5 }
        RunLoop.main.add(value, forMode: .common); timer = value
    }
    // MARK: Trusted clock (T-044 r5)

    /// The one « now » of every decision here (`BlockingClock.trusted`): sessions, breaks, freeze, programs,
    /// quotas and their day all live in its frame. A clock set back leaves it running at real speed.
    private func clock() -> Date {
        BlockingClock.trusted(wall: wallClock(), continuous: continuous(), boot: boot(), last: lastClock) // wall: the one raw read
    }
    /// The trusted now, for callers comparing with `activeBlocks` or `freeze` (Concentration).
    var now: Date { clock() }
    /// Trusted minus wall time: 0, or minus the amount the clock was set in this boot (positive after a set-back).
    private var skew: TimeInterval { let wall = wallClock(); return BlockingClock.trusted(wall: wall, continuous: continuous(), boot: boot(), last: lastClock).timeIntervalSince(wall) } // wall: the one conversion
    /// A wall date (page, Concentration, observation) moved into the trusted frame.
    func trusted(_ wall: Date) -> Date { wall.addingTimeInterval(skew) }
    /// A trusted date moved back to the wall frame, for the shields and Concentration's own clock.
    func wallFrame(_ date: Date) -> Date { date.addingTimeInterval(-skew) }
    /// Stores the sample, so `clock()` measures from it. After a reboot to an earlier wall clock, protected
    /// ends move back with it (L-05), and forward again up to the proven floor at a later reboot (C7-01);
    /// in one boot a clock change never enters T, so nothing moves (T-044 r6).
    private func syncClock() {
        let current = BlockingClockState(wall: wallClock(), continuous: continuous(), boot: boot()) // wall: the sample
        var jump: TimeInterval = 0
        if let previous = lastClock {
            jump = BlockingClock.adjustment(previous: previous, now: current)
            if jump != 0 { extendLocks(by: jump, at: previous.trusted) }
        }
        let before = BlockingClock.trusted(wall: current.wall, continuous: current.continuous, boot: current.boot, last: lastClock)
        // Only a step in the same boot toward a floor lifts T. A first sample of a boot sets T to the wall
        // clock: there, wall − continuous rounding alone (≈ 1e-7 s) must not move any end (T-044 r8).
        let floorStep = jump == 0 && lastClock.map { $0.floor != nil && $0.boot == current.boot && current.continuous >= $0.continuous } == true
        lastClock = BlockingClock.advanced(previous: lastClock, now: current, adjusted: jump)
        document.clock = lastClock
        // A forward step lifted T toward the floor: blocks made while the clock was behind keep their length.
        if floorStep, let raised = lastClock?.trusted.timeIntervalSince(before), raised > 0 { extendLocks(by: raised, at: before) }
    }
    private func extendLocks(by jump: Double, at oldWall: Date) {
        for index in document.sessions.indices where effectiveLock(document.sessions[index]).protectsLists {
            if jump < 0 || document.sessions[index].start > oldWall { document.sessions[index].start = document.sessions[index].start.addingTimeInterval(jump) }
            document.sessions[index].end = document.sessions[index].end.addingTimeInterval(jump)
        }
        document.heldPrograms = (document.heldPrograms ?? []).filter { $0.end > oldWall }.map { value in
            var value = value; if jump < 0 { value.start = value.start.addingTimeInterval(jump) }; value.end = value.end.addingTimeInterval(jump); return value
        }
        // The skip of a stopped held window covers it to its moved end; it never shrinks (the window must not come back).
        for value in document.heldPrograms ?? [] { if let skip = document.programSkips?[value.id], skip > oldWall { document.programSkips?[value.id] = max(skip, value.end) } }
        holdProgramWindows(at: oldWall, jump: jump)
        moveUntil(by: jump, at: oldWall)
        for index in document.lists.indices where document.lists[index].program.isLocked(at: oldWall) {
            document.lists[index].program.lockedUntil = document.lists[index].program.lockedUntil?.addingTimeInterval(jump)
        }
        if let until = document.passwordLock?.retryAfter, until > oldWall {
            document.passwordLock?.retryAfter = until.addingTimeInterval(jump)
        }
        for index in (document.passwordProfiles ?? []).indices {
            if let until = document.passwordProfiles?[index].lock?.retryAfter, until > oldWall {
                document.passwordProfiles?[index].lock?.retryAfter = until.addingTimeInterval(jump)
            }
        }
        if var freeze = document.freeze { if jump < 0 { freeze.start = freeze.start.addingTimeInterval(jump) }; freeze.end = freeze.end.addingTimeInterval(jump); document.freeze = freeze }
        // A break keeps its real length too: one in progress must not outlive a reboot behind (C7-02), and a
        // finished one, moved back with the clock, must not run again (r2).
        for (id, end) in document.usage?.breakEnds ?? [:] where jump < 0 || end > oldWall { document.usage?.breakEnds[id] = end.addingTimeInterval(jump) }
        for (id, end) in document.passwordPasses ?? [:] where jump < 0 || end > oldWall { document.passwordPasses?[id] = end.addingTimeInterval(jump) }
        for index in (document.timerPauses ?? []).indices {
            if let pause = document.timerPauses?[index], jump < 0 || pause.end > oldWall { document.timerPauses?[index].start = pause.start.addingTimeInterval(jump) }
        }
        for (id, pool) in document.pauses ?? [:] {
            var moved = pool
            if let end = pool.end, jump < 0 || end > oldWall { moved.end = end.addingTimeInterval(jump); moved.start = pool.start?.addingTimeInterval(jump) }
            if let wait = pool.waitStartedAt { moved.waitStartedAt = wait.addingTimeInterval(jump) }
            document.pauses?[id] = moved
        }
    }
    /// T-deblocage D1b: the same for the rules « tant que ». A window in progress keeps its real length, a stop covers the
    /// moved day, and a change made before a step back does not lie ahead (it would free the next window too).
    private func moveUntil(by jump: Double, at oldWall: Date) {
        let holds = untilHolds(movedBy: jump, at: oldWall)
        document.untilHeld = holds
        // A window that keeps its real length keeps what was done in it.
        if jump > 0 { document.untilMarks = document.untilMarks?.map { var mark = $0; mark.until.addTimeInterval(jump); return mark } }
        for (id, hold) in holds ?? [:] { if let skip = document.programSkips?[id], skip > oldWall { document.programSkips?[id] = max(skip, hold.dayEnd) } }
        guard jump < 0 else { return }
        document.untilRules = document.untilRules?.map { entry in
            guard case .rule(var rule) = entry else { return entry }
            rule.since = rule.since?.addingTimeInterval(jump); rule.kept?.end.addTimeInterval(jump)
            return .rule(rule)
        }
    }
    /// Turns each protected program window in progress at `wall` into a held session, so a later
    /// recomputation (clock jump, zone change) cannot end it early. A zone change also holds a
    /// « Difficile » window (any lock except « Libre », C8-02); a clock jump only the protecting locks.
    private func holdProgramWindows(at wall: Date, jump: Double, zoneChange: Bool = false) {
        for list in document.lists {
            for window in BlockingSchedule.windows(of: list.program, at: wall, calendar: calendar)
                where window.start <= wall && window.end > wall {
                let range = list.program.ranges.first { $0.id == window.rangeID }
                let lock = list.program.isLocked(at: wall) ? BlockLock.locked : range.map { effectiveLock($0) } ?? .free
                guard zoneChange ? lock != .free : lock.protectsLists, document.programSkips?[window.rangeID].map({ $0 > wall }) != true,
                      document.heldPrograms?.contains(where: { $0.id == window.rangeID }) != true else { continue }
                var held = BlockSession(id: window.rangeID, listIDs: [list.id], start: window.start.addingTimeInterval(min(0, jump)),
                    end: window.end.addingTimeInterval(jump), lock: lock, origin: .program(window.rangeID))
                if lock == .password { held.passwordProfileID = range?.passwordProfileID }
                document.heldPrograms = (document.heldPrograms ?? []) + [held]
            }
        }
    }
    /// After a zone change: hold the locked windows and the usage day in progress, then use the new zone
    /// for everything else (future programs, the next day, timers).
    private func followTimeZone(at now: Date) {
        if let carry = usageDayCarry, carry.end <= now { usageDayCarry = nil }
        let next = Self.frozen(calendarProvider())
        guard next.timeZone.identifier != calendar.timeZone.identifier else { return }
        holdProgramWindows(at: now, jump: 0, zoneChange: true)
        document.untilHeld = untilHolds(at: now)
        let bounds = usageDayBounds(at: now)
        usageDayCarry = (usageDay(at: now), bounds.start, bounds.end)
        calendar = next
    }
    private func usageDay(at date: Date) -> String {
        if let carry = usageDayCarry, carry.start <= date, date < carry.end { return carry.day }
        return civilDay.key(date, calendar: calendar)
    }
    private var civilDay = CivilDayMemo()
    private func usageDayBounds(at date: Date) -> (start: Date, end: Date) {
        if let carry = usageDayCarry, carry.start <= date, date < carry.end { return (carry.start, carry.end) }
        let start = calendar.startOfDay(for: date)
        return (start, calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400))
    }
    /// A plain copy: `Calendar.autoupdatingCurrent` would change under the controller without notice.
    nonisolated static func frozen(_ value: Calendar) -> Calendar {
        var copy = Calendar(identifier: value.identifier)
        copy.timeZone = TimeZone(identifier: value.timeZone.identifier) ?? value.timeZone
        copy.locale = value.locale; copy.firstWeekday = value.firstWeekday
        copy.minimumDaysInFirstWeek = value.minimumDaysInFirstWeek
        return copy
    }

    func observe(_ target: BlockingObservation) {
        var target = target; target.at = trusted(target.at)
        if target.isActivation, hasAppTriggers { refresh(enforceLast: false) }
        if target.isActivation { frictionActivation(target) }
        backend?.observeBrowser(target)
        // Samples arrive about every second; boundaries have their own timer, so a full refresh
        // (store check, protection, published state) runs at most every 5 s from here.
        if clock().throttleElapsed(since: lastRefresh) >= 5 { refresh(enforceLast: false) }
        if !target.isForeground { enforce(target); return }
        if let previous = lastObservation, previous.pid == target.pid, previous.url == target.url,
           previous.titleKeywordMatches == target.titleKeywordMatches, previous.windowTitleMatches == target.windowTitleMatches,
           previous.windowIdentity == target.windowIdentity, previous.sessionAvailable, target.sessionAvailable,
           previous.idleSeconds <= 120, target.idleSeconds <= 120 {
            let from = max(previous.at, usageDayBounds(at: target.at).start)
            let seconds = min(15, max(0, target.at.timeIntervalSince(from)))
            var usage = todayUsage()
            for list in lists where list.quotaMinutesPerDay != nil && BlockingRules.wouldBlock(previous, list: list) {
                // Closed by a rule « tant que »: its quota is not spent.
                guard activeBlocks.contains(where: { $0.listIDs.contains(list.id) && $0.start <= previous.at }),
                      !BlockingRules.untilCloses(list.id, in: activeBlocks, at: target.at),
                      pauseEnd(of: list.id, at: previous.at) == nil else { continue }
                usage.quotaSecondsUsed[list.id] = min(BlockingRules.effectiveQuotaSeconds(list, usage: usage)!, (usage.quotaSecondsUsed[list.id] ?? 0) + seconds)
            }
            if document.usage != usage && !usage.quotaSecondsUsed.isEmpty {
                document.usage = usage
                // Persist quota use every 15 s at most; enforcement reads the in-memory value.
                if store == nil || clock().throttleElapsed(since: lastSavedAt) >= 15 { commit(reenforce: false) } else { publishQuota(usage) }
            }
        }
        lastObservation = target
        warnSoftLimit(target)
        warnUpcomingBlock(target)
        enforce(target)
        onTimerInputChanged?()
    }

    /// T-060 L3: once a day per list, a quiet banner when the quota left reaches the list's warning (and is above 0),
    /// while the app in front spends it. Never activates Goalong, never takes the keyboard.
    private func warnSoftLimit(_ target: BlockingObservation) {
        guard target.isForeground, target.sessionAvailable, !BlockingRules.exempt(target) else { return }
        var usage = todayUsage()
        for list in lists {
            guard let warn = list.softLimit?.warnMinutes, !(usage.softWarned ?? []).contains(list.id),
                  let quota = BlockingRules.effectiveQuotaSeconds(list, usage: usage) else { continue }
            let left = quota - BlockingRules.quotaSecondsUsedTotal(list.id, usage: usage)
            guard left > 0, left <= Double(warn * 60), BlockingRules.wouldBlock(target, list: list),
                  !BlockingRules.untilCloses(list.id, in: activeBlocks, at: target.at),
                  activeBlocks.contains(where: { $0.listIDs.contains(list.id) && $0.start <= target.at }),
                  pauseEnd(of: list.id, at: target.at) == nil else { continue }
            usage.softWarned = (usage.softWarned ?? []) + [list.id]
            document.usage = usage; commit(reenforce: false)
            guard !storeFailed else { return }
            backend?.softLimitWarning(target, listName: list.name, minutesLeft: Int((left / 60).rounded(.up)))
            return
        }
    }

    /// T-060 B: a quiet banner about 5 min before a block starts (any lock), only when the app or site in front
    /// would be blocked by it. Says what, when and which list. Reads only; never changes a block.
    static let upcomingWarningLead: TimeInterval = 5 * 60
    private func warnUpcomingBlock(_ target: BlockingObservation) {
        guard target.isForeground, target.sessionAvailable, !BlockingRules.exempt(target) else { return }
        guard target.isActivation || clock().throttleElapsed(since: lastUpcomingCheck) >= 10 else { return }
        lastUpcomingCheck = clock()
        let now = target.at, ahead = now.addingTimeInterval(Self.upcomingWarningLead)
        upcomingWarned = upcomingWarned.filter { key in key.split(separator: "@").last.flatMap { Double($0) }.map { $0 > now.timeIntervalSince1970 } ?? false }
        let usage = todayUsage()
        for block in blocks(at: ahead, usage: usage) where block.start > now {
            for id in block.listIDs {
                guard let list = list(id), BlockingRules.wouldBlock(target, list: list),
                      (block.quotaSecondsLeft[id] ?? 0) <= 0,
                      !activeBlocks.contains(where: { $0.listIDs.contains(id) && $0.start <= now }) else { continue }
                let key = "\(block.id.uuidString)|\(id.uuidString)@\(block.start.timeIntervalSince1970)"
                guard !upcomingWarned.contains(key) else { continue }
                upcomingWarned.insert(key)
                backend?.upcomingBlockWarning(target, listName: list.name, start: wallFrame(block.start),
                                               minutes: max(1, Int((block.start.timeIntervalSince(now) / 60).rounded(.up))))
                return
            }
        }
    }

    /// T-060 L3: the minutes of the grace list `listID` offers now (quota used, grace not taken today). Nil = none.
    func graceOffer(listID: UUID) -> Int? {
        guard let list = list(listID), freeze == nil, rulingBlock(for: listID) != nil,
              !BlockingRules.untilCloses(listID, in: activeBlocks, at: clock()),
              BlockingRules.graceAvailable(list, usage: todayUsage()) else { return nil }
        return list.softLimit?.graceMinutes
    }
    /// The end of list `listID`'s grace while it runs, in the wall frame for display. Nil = no grace running.
    func graceRunningEnd(listID: UUID) -> Date? {
        guard let list = list(listID), BlockingRules.graceRunning(list, usage: todayUsage(), at: clock()),
              !BlockingRules.untilCloses(listID, in: activeBlocks, at: clock()),
              let end = BlockingRules.graceEnd(list, usage: todayUsage()) else { return nil }
        return wallFrame(end)
    }
    /// True when list `listID` took its grace today (running or over).
    func graceUsedToday(listID: UUID) -> Bool { todayUsage().graceStarts?[listID] != nil }

    /// « Finir en cours (+N min) »: the one grace of the day, saved before it opens anything.
    @discardableResult func startGrace(listID: UUID) -> Bool {
        guard admitEdit(), graceOffer(listID: listID) != nil else { return false }
        var usage = todayUsage(); usage.graceStarts = usage.graceStarts ?? [:]
        usage.graceStarts?[listID] = clock()
        document.usage = usage; commit()
        return !storeFailed
    }

    /// T-060 L5: what `enforce` decides for one observation, without acting. `enforce` and `goalong blocking evaluate`
    /// read the same function: the CLI verdict is the app's own decision, never a copy of its rules.
    struct Decision {
        enum Outcome { case exempt, shield, none, act(BlockList, BlockingActiveBlock, special: BlockingVeilPresentation.Reason?) }
        var outcome: Outcome = .none
        /// Slow-down lists that would show their friction when nothing stronger acts.
        var slowCandidates: [(BlockList, BlockingActiveBlock)] = []
        /// A title condition still waiting for its 3 s window: not « allowed » yet.
        var titlePending = false
        /// The unreadable-address and unreadable-title clocks of `target.pid` after this decision.
        var unreadableSince: Date?
        var titleUnreadableSince: Date?
    }

    /// Pure for the controller's state: reads `lists`, `blocks`, `freeze` and the given clocks, writes nothing.
    func decide(_ target: BlockingObservation, blocks: [BlockingActiveBlock], usage: BlockDayUsage, freeze: BlockFreeze?,
                unreadableSince previousUnreadable: Date?, titleUnreadableSince previousTitle: Date?) -> Decision {
        var decision = Decision()
        guard target.sessionAvailable, !BlockingRules.exempt(target) else { decision.outcome = .exempt; return decision }
        if target.isForeground, let freeze, freeze.mode == .shield, !freeze.allowedApps.contains(where: { $0.bundleIdentifier == target.bundleIdentifier }) {
            decision.outcome = .shield; return decision
        }
        // One unreadable-address clock per observation, outside the lists: a list without site rules
        // never restarts it (blocage-01). A read address, a proven internal page or an activation
        // (no address read, by design: a fresh 3 s window) resets it.
        let addressUnreadable = target.isBrowser && !target.isActivation && !target.isInternalPage && target.url == nil
        var unreadable = addressUnreadable ? previousUnreadable : nil
        var titleSince = previousTitle
        var siteRulesSeen = false, titleUnreadableSeen = false
        // The strongest list acts: block, then cover, then slow down (T-060 L1).
        for list in lists.sorted(by: { $0.effectiveAction.strength > $1.effectiveAction.strength }) {
            guard let block = Self.ruling(for: list.id, in: blocks) else { continue }
            if Self.pauseEnd(of: list.id, blocks: blocks, at: target.at) != nil { continue }
            if target.isBrowser, !target.isForeground,
               !list.apps.contains(where: { $0.bundleIdentifier == target.bundleIdentifier }) { continue }
            let siteRules = target.isBrowser && BlockingRules.hasSites(list)
            var special: BlockingVeilPresentation.Reason?
            if siteRules { siteRulesSeen = true }
            if siteRules && addressUnreadable {
                let first = unreadable ?? target.at; unreadable = first
                if !siteBlockingAvailable || target.at.throttleElapsed(since: first) >= 3 { special = .unsupportedBrowser(NSRunningApplication(processIdentifier: target.pid)?.localizedName ?? target.bundleIdentifier) }
            }
            if special == nil, !target.isBrowser, BlockingRules.appRuleMatch(target, list: list) == .unreadable, list.mode == .allowOnly {
                // T-060 L4: an unreadable title fails closed after 3 s, like an unreadable address. An activation reads
                // no title by design: it opens a fresh window.
                guard !target.isActivation else { titleSince = nil; decision.titlePending = true; continue }
                titleUnreadableSeen = true
                let first = titleSince ?? target.at; titleSince = first
                if target.at.throttleElapsed(since: first) < 3 { decision.titlePending = true; continue }
            }
            guard special != nil || BlockingRules.wouldBlock(target, list: list) else { continue }
            // Unreadable addresses cannot establish eligible quota use: fail closed. A running grace (T-060 L3) counts
            // as quota left, for its sites only when it has some.
            let quotaLeft = BlockingRules.quotaAllows(target, list: list, usage: usage, at: target.at, blocks: blocks)
            if special == nil, list.effectiveAction == .slowDown, quotaLeft, !storeFailed {
                if target.isForeground || target.isActivation { decision.slowCandidates.append((list, block)) }
                continue
            }
            if special == nil, list.effectiveAction != .slowDown, list.quotaMinutesPerDay != nil, quotaLeft { continue }
            // A cover acts on the app in front only; a background sample leaves it alone.
            if list.effectiveAction == .cover, !target.isForeground { continue }
            decision.outcome = .act(list, block, special: special)
            decision.unreadableSince = unreadable; decision.titleUnreadableSince = titleSince
            return decision
        }
        // No site list ruled this observation: a later one starts its own 3 s window.
        decision.unreadableSince = siteRulesSeen ? unreadable : nil
        decision.titleUnreadableSince = titleUnreadableSeen ? titleSince : nil
        return decision
    }

    /// What each list's block screen covered last: its password opens that app or page, not one rule of it (D69).
    private var screenTargets: [UUID: BlockingObservation] = [:]

    /// T-063: what the block screen offers for `list` (code field, open buttons).
    private func screenOffer(_ list: BlockList, block: BlockingActiveBlock, target: BlockingObservation) -> BlockScreenOffer {
        screenTargets[list.id] = target
        var offer = BlockScreenOffer(listID: list.id, codeRelease: offersCodeRelease(listID: list.id), openActions: list.openActions ?? [],
                                     routine: routineOffer(listID: list.id))
        offer.until = untilOffer(listID: list.id, target: target)
        // A routine to finish or a thing to do has its own ways on the screen.
        offer.freeStop = offer.routine == nil && offer.until == nil && offersFreeStop(listID: list.id)
        if case .program = block.origin { offer.pass = passOffer(blockID: block.id, target: target) }
        return offer
    }

    private func enforce(_ target: BlockingObservation) {
        guard let backend else { return }
        let decision = decide(target, blocks: activeBlocks, usage: todayUsage(), freeze: freeze,
                              unreadableSince: unreadableSince[target.pid], titleUnreadableSince: titleUnreadableSince[target.pid])
        switch decision.outcome {
        case .exempt:
            presentedAttempt = nil; settleSite(target); if frictionTarget?.isBrowser == true { clearFriction() }
            // Goalong or any other app in front leaves the cover on the windows of the covered app, behind (D72).
            settleCover(target)
            return
        case .shield:
            presentedAttempt = nil; clearFriction(); backend.clearCover(); backend.returnToShield(); return
        case .none, .act: break
        }
        unreadableSince[target.pid] = decision.unreadableSince
        titleUnreadableSince[target.pid] = decision.titleUnreadableSince
        let blockedSite = false
        if case .act(let list, let block, let special) = decision.outcome {
            clearFriction()
            if !target.isBrowser || (list.mode == .block && list.apps.contains(where: { $0.bundleIdentifier == target.bundleIdentifier })) {
                settleSite(target)
                let app = list.apps.first { $0.bundleIdentifier == target.bundleIdentifier }
                    ?? BlockAppRule(bundleIdentifier: target.bundleIdentifier, name: target.bundleIdentifier)
                var presentationBlock = block; presentationBlock.feedback = feedback(for: list.id)
                presentationBlock.screen = screenOffer(list, block: block, target: target)
                presentationBlock.start = wallFrame(block.start); presentationBlock.end = wallFrame(block.end)
                if list.effectiveAction == .cover {
                    backend.coverApp(target, app: app, block: presentationBlock, listName: list.name, returnTo: lastAllowedApp)
                    return
                }
                // T-061: a block list covers or hides the app, never quits it; the backend keeps a cover already shown.
                if list.effectiveAction == .slowDown {
                    backend.clearCover()
                    backend.blockSlowDownApp(target, app: app, block: presentationBlock, listName: list.name)
                } else { backend.blockApp(target, app: app, block: presentationBlock, listName: list.name, returnTo: lastAllowedApp) }
            } else {
                if target.isForeground { settleCover(target) }
                // Closed by a rule « tant que »: its quota is not what holds it.
                let quotaMinutes = BlockingRules.untilCloses(list.id, in: activeBlocks, at: target.at) ? nil : list.quotaMinutesPerDay
                let reason = special ?? quotaMinutes.map { BlockingVeilPresentation.Reason.quotaUsed(target.url ?? "", minutes: $0) } ?? .site(target.url ?? "")
                var presentation = BlockingVeilPresentation(reason: reason, listName: list.name, start: wallFrame(block.start), end: wallFrame(block.end),
                    lock: block.lock, breakMinutes: pauseMinutes(listID: list.id), breaksLeft: block.breaksLeft[list.id] ?? 0,
                    feedback: feedback(for: list.id), extraBreak: offersExtraBreak(listID: list.id),
                    pauseBudget: pauseBudget(listID: list.id), heldBy: pauseHolder(listID: list.id))
                presentation.keepsTab = list.effectiveAction == .cover
                presentation.screen = screenOffer(list, block: block, target: target)
                if special == nil, list.quotaMinutesPerDay != nil {
                    presentation.graceMinutes = graceOffer(listID: list.id)
                    presentation.graceSitesOnly = graceRunningEnd(listID: list.id) != nil
                }
                backend.blockSite(target, presentation: presentation, onBreak: { [weak self] in self?.breakFromVeil(listID: list.id) },
                                  onGrace: { [weak self] in _ = self?.startGrace(listID: list.id) })
            }
            return
        }
        if target.isForeground { presentedAttempt = nil } else { presentedAppAttempts[target.pid] = nil }
        // A title still unread is not « allowed » yet: it neither lifts a cover nor becomes « Revenir à ».
        if target.isForeground, !decision.titlePending {
            // The covered app itself, allowed again, loses its cover; another app only goes in front of it. An allowed app
            // becomes the cover's « Revenir à » target.
            settleCover(target)
            if target.regular, !target.isBrowser || target.url != nil || target.isInternalPage {
                lastAllowedApp = BlockingCoverReturn(bundleIdentifier: target.bundleIdentifier, pid: target.pid)
            }
        }
        if !blockedSite { settleSite(target) }
        if let (list, _) = decision.slowCandidates.first(where: { !isFrictionAllowed(target, list: $0.0) }) {
            showFriction(target, list: list)
        } else if frictionTarget?.isBrowser == true { clearFriction() }
        else if let current = friction, !activeBlocks.contains(where: { $0.listIDs.contains(current.listID) }) { clearFriction() }
    }

    /// The cover sits on the windows of its app (D72): it leaves when no rule covers that app any more, not when another app
    /// comes in front. The other app is over it.
    private func settleCover(_ target: BlockingObservation) {
        guard let backend, let covered = backend.coveredTarget else { return }
        if (covered.pid == target.pid && target.isForeground && !BlockingRules.exempt(target)) || !coverStillRequired(covered) { backend.clearCover() }
    }
    /// The veil belongs to its page: it leaves when that browser shows another page, or when no rule closes the page any more.
    /// An address not read says nothing: the veil stays, it does not blink (D72).
    private func settleSite(_ target: BlockingObservation) {
        guard let backend else { return }
        guard let veiled = backend.veiledTarget else { backend.clearSite(); return }
        if target.isForeground, target.pid == veiled.pid, target.url != nil || target.isInternalPage { backend.clearSiteNow() }
        else if !siteStillRequired(veiled) { backend.clearSiteNow() }
    }
    private func siteStillRequired(_ veiled: BlockingObservation) -> Bool {
        var page = veiled; page.at = clock(); page.isActivation = false; page.isForeground = true
        if case .act(let list, _, _) = decide(page, blocks: activeBlocks, usage: todayUsage(), freeze: freeze, unreadableSince: .distantPast, titleUnreadableSince: .distantPast).outcome {
            return list.effectiveAction != .slowDown
        }
        return false
    }

    /// T-060 L1: true while the strongest list that would act on `target` now is a cover or block list. The cover stays
    /// while Goalong is in front; it falls when its range ends, a pause starts or a stronger rule takes over.
    func coverStillRequired(_ target: BlockingObservation) -> Bool {
        guard target.sessionAvailable, !BlockingRules.exempt(target), freeze == nil else { return false }
        let usage = todayUsage()
        for list in lists.sorted(by: { $0.effectiveAction.strength > $1.effectiveAction.strength }) {
            guard rulingBlock(for: list.id) != nil, pauseEnd(of: list.id, at: clock()) == nil,
                  BlockingRules.wouldBlock(target, list: list) else { continue }
            let quotaLeft = BlockingRules.quotaAllows(target, list: list, usage: usage, at: clock(), blocks: activeBlocks)
            if quotaLeft, list.quotaMinutesPerDay != nil || list.effectiveAction == .slowDown { continue }
            // T-061: a block list covers its app too (it never quits it).
            return list.effectiveAction != .slowDown
        }
        return false
    }

    /// The block a veil speaks for when several cover one list (a free session inside a locked range):
    /// the strongest lock, then the latest end, as on the page and in `siteActionDeadline` (R5-blocage-01).
    func rulingBlock(for listID: UUID) -> BlockingActiveBlock? { Self.ruling(for: listID, in: activeBlocks) }
    nonisolated static func ruling(for listID: UUID, in blocks: [BlockingActiveBlock]) -> BlockingActiveBlock? {
        blocks.filter { $0.listIDs.contains(listID) }
            .max { ($0.lock.strength, $0.end) < ($1.lock.strength, $1.end) }
    }

    /// Final action admission reads current main-owned rules without a disk read,
    /// AX RPC or history dependency. Expiry is checked even before the next timer.
    func siteActionStillRequired(_ target: BlockingObservation) -> Bool {
        siteActionDeadline(target) != nil
    }

    func siteActionDeadline(_ target: BlockingObservation) -> Date? {
        syncClock() // the sample of this decision is stored before a tab is closed
        guard target.isBrowser, target.isForeground, target.sessionAvailable, !BlockingRules.exempt(target) else { return nil }
        if let freeze, freeze.mode == .shield, !freeze.allowedApps.contains(where: { $0.bundleIdentifier == target.bundleIdentifier }) { return nil }
        let now = clock(), usage = todayUsage()
        var deadline: Date?
        for list in lists {
            guard let end = activeBlocks.filter({ $0.listIDs.contains(list.id) && $0.start <= now && $0.end > now }).map(\.end).max(),
                  pauseEnd(of: list.id, at: now) == nil else { continue }
            let special = BlockingRules.hasSites(list) && !target.isInternalPage && target.url == nil && (!siteBlockingAvailable
                || unreadableSince[target.pid].map({ now.throttleElapsed(since: $0) >= 3 }) == true)
            // A cover list keeps the tab (T-060 L1): it never asks for a tab close, even for an unreadable address.
            if list.effectiveAction == .cover { continue }
            let required = special || (BlockingRules.wouldBlock(target, list: list)
                && (list.effectiveAction == .slowDown
                    || (list.quotaMinutesPerDay == nil || !BlockingRules.quotaAllows(target, list: list, usage: usage, at: now, blocks: activeBlocks))))
            if required { deadline = max(deadline ?? end, end) }
        }
        return deadline
    }


    func frictionCounts(day: String) -> BlockDayUsage {
        let current = todayUsage()
        return current.day == day ? current : document.usageHistory?[day] ?? BlockDayUsage(day: day)
    }
    /// Confirmed by the backend, never by a speculative match or a slow-down presentation.
    private func recordBlockedPresentation(_ target: BlockingObservation, listID: UUID) -> BlockingListFeedback? {
        guard let list = list(listID) else { return nil }
        let appRule = list.mode == .block && list.apps.contains { $0.bundleIdentifier == target.bundleIdentifier }
        let destination = target.isBrowser && !appRule
            ? "host:" + (BlockingRules.normalize(target.url ?? "")?.split(separator: "/").first.map(String.init) ?? target.bundleIdentifier)
            : "app:" + target.bundleIdentifier
        let key = listID.uuidString + "|" + destination
        let previous = target.isForeground ? presentedAttempt : presentedAppAttempts[target.pid]
        if target.isForeground { presentedAttempt = key } else { presentedAppAttempts[target.pid] = key }
        guard previous != key || target.isActivation else { return feedback(for: listID) }
        let now = clock()
        lastAttemptAt = lastAttemptAt.filter { now.throttleElapsed(since: $0.value) < 10 }
        guard lastAttemptAt[key].map({ now.throttleElapsed(since: $0) < 10 }) != true else { return feedback(for: listID) }
        lastAttemptAt[key] = now
        var usage = todayUsage(); usage.blocked = usage.blocked ?? [:]
        let count = usage.blocked?[listID] ?? 0
        usage.blocked?[listID] = count == Int.max ? count : count + 1
        document.usage = usage; commit(reenforce: false)
        return feedback(for: listID)
    }
    private func isFrictionAllowed(_ target: BlockingObservation, list: BlockList) -> Bool {
        frictionAllowances[BlockingFrictionPresentation.key(target, listID: list.id)].map { $0 > clock() } == true
    }
    private func clearFriction() {
        friction = nil; frictionTarget = nil; backend?.clearSlowDown()
    }
    private func showFriction(_ target: BlockingObservation, list: BlockList) {
        let key = BlockingFrictionPresentation.key(target, listID: list.id)
        if !target.isBrowser, suppressedAppFriction.contains(key) { return }
        if friction?.key != key {
            var usage = todayUsage(); usage.slowDownShown = usage.slowDownShown ?? [:]
            usage.slowDownShown?[list.id, default: 0] += 1
            document.usage = usage
            commit(reenforce: false)
            if storeFailed { enforce(target); return }
            friction = BlockingFrictionPresentation(listID: list.id, key: key, name: target.isBrowser ? (target.url?.split(separator: "/").first.map(String.init) ?? list.name) : (list.apps.first { $0.bundleIdentifier == target.bundleIdentifier }?.name ?? target.bundleIdentifier),
                shownAt: clock(), readyAt: clock().addingTimeInterval(Double(list.delaySeconds)), occurrence: usage.slowDownShown?[list.id] ?? 1)
        }
        frictionTarget = target
        guard let friction else { return }
        var shown = friction; shown.shownAt = wallFrame(friction.shownAt); shown.readyAt = wallFrame(friction.readyAt)
        backend?.slowDown(target, presentation: shown, onRenounce: { [weak self] in self?.renounceFriction() }, onContinue: { [weak self] in self?.continueFriction() })
    }
    func renounceFriction() {
        guard let value = friction, let target = frictionTarget else { return }
        var usage = todayUsage(); usage.renounced = usage.renounced ?? [:]; usage.renounced?[value.listID, default: 0] += 1
        document.usage = usage; commit(reenforce: false)
        guard !storeFailed else { return }
        if !target.isBrowser { suppressedAppFriction.insert(value.key) }
        backend?.renounceSlowDown(target); clearFriction()
    }
    func continueFriction() {
        guard let value = friction, let target = frictionTarget, clock() >= value.readyAt, let list = list(value.listID) else { return }
        refresh(enforceLast: false)
        guard freeze == nil, activeBlocks.contains(where: { $0.listIDs.contains(list.id) }),
            !lists.contains(where: { candidate in candidate.effectiveAction != .slowDown && activeBlocks.contains { $0.listIDs.contains(candidate.id) }
                && pauseEnd(of: candidate.id, at: clock()) == nil
                && (candidate.quotaMinutesPerDay == nil || !BlockingRules.quotaAllows(target, list: candidate, usage: todayUsage(), at: clock(), blocks: activeBlocks))
                && BlockingRules.wouldBlock(target, list: candidate) }) else { clearFriction(); return }
        var usage = todayUsage(); usage.continued = usage.continued ?? [:]; usage.continued?[list.id, default: 0] += 1
        document.usage = usage; commit(reenforce: false)
        guard !storeFailed else { return }
        frictionAllowances[value.key] = clock().addingTimeInterval(Double(list.allowanceMinutes * 60))
        backend?.continueSlowDown(target); clearFriction()
        onTimerInputChanged?()
    }
    /// Only an explicit launch/activation releases a renounced hidden app, never an old sample.
    func frictionActivation(_ target: BlockingObservation) {
        suppressedAppFriction = suppressedAppFriction.filter { !$0.hasSuffix("|app:" + target.bundleIdentifier) }
    }

    private func publishQuota(_ usage: BlockDayUsage) {
        var blocks = activeBlocks
        for index in blocks.indices {
            if case .until = blocks[index].origin { continue }
            for id in blocks[index].listIDs {
                guard let list = list(id), let quota = BlockingRules.effectiveQuotaSeconds(list, usage: usage) else { continue }
                blocks[index].quotaSecondsLeft[id] = max(0, quota - BlockingRules.quotaSecondsUsedTotal(id, usage: usage))
            }
        }
        if blocks != activeBlocks { activeBlocks = blocks }
    }

    /// Before R1-231 day keys followed the system calendar (Buddhist « 2569-10-15 », Japanese « 0008-10-15 »).
    /// Re-keys them to the Gregorian key of the same day, once: Gregorian keys are left alone, so a second pass changes nothing.
    /// Returns whether the document changed.
    private func migrateLegacyDayKeys() -> Bool {
        guard calendar.identifier != .gregorian else { return false }
        let now = clock()
        func gregorian(_ key: String) -> String? { GoalongFocusCalendar.gregorianKey(fromLegacy: key, calendar: calendar, now: now) }
        var changed = false
        if var usage = document.usage, let key = gregorian(usage.day) {
            usage.day = key; document.usage = usage; changed = true
        }
        if let history = document.usageHistory {
            var next: [String: BlockDayUsage] = [:]
            for (key, value) in history where gregorian(key) == nil { next[key] = value }
            for (key, value) in history.sorted(by: { $0.key < $1.key }) {
                guard let new = gregorian(key) else { continue }
                changed = true
                var usage = value; usage.day = new
                if next[new] == nil { next[new] = usage }
            }
            if changed { document.usageHistory = next }
        }
        return changed
    }

    /// Every write path reads today's usage here, so a previous day is archived before it can be replaced.
    /// The blocks in force at `now` (sessions, held windows, programs), as `refresh` publishes them. T-060 L5:
    /// `goalong blocking evaluate --at` reads the same list for another instant of the day.
    func blocks(at now: Date, usage: BlockDayUsage) -> [BlockingActiveBlock] {
        let held = (document.heldPrograms ?? []).filter { document.programSkips?[$0.id].map { $0 > now } != true }
        let sessionBlocks = (document.sessions + held).filter { $0.start <= now && $0.end > now }.map { session in
            // A held window keeps the strictest of its own lock and its program's current lock (C10-01).
            var lock = effectiveLock(session)
            if case .program = session.origin, session.listIDs.contains(where: { list($0)?.program.isLocked(at: now) == true }) { lock = .locked }
            var block = BlockingActiveBlock(id: session.id, listIDs: session.listIDs, start: session.start,
                                            end: session.end, lock: lock, origin: session.origin)
            if lock == .password { block.passwordProfileID = session.passwordProfileID }
            for id in session.listIDs {
                guard let list = list(id) else { continue }
                applyPause(pausePolicy(origin: session.origin, session: session, listID: id, lock: lock), to: &block, listID: id, usage: usage, now: now)
                if let quota = BlockingRules.effectiveQuotaSeconds(list, usage: usage) {
                    block.quotaSecondsLeft[id] = max(0, quota - BlockingRules.quotaSecondsUsedTotal(id, usage: usage))
                }
            }
            return block
        }
        return applyPasswordPasses(sessionBlocks + programBlocks(at: now, usage: usage) + routineBlocks(at: now, usage: usage) + untilBlocks(at: now), now: now)
    }

    /// T-060 L5: the frozen civil calendar of the controller, and the usage of the day holding `date` (empty for another day).
    var civilCalendar: Calendar { calendar }
    func usage(at date: Date) -> BlockDayUsage {
        let today = todayUsage()
        return usageDay(at: date) == today.day ? today : BlockDayUsage(day: usageDay(at: date))
    }
    /// The unreadable-address and unreadable-title clocks `enforce` keeps for `pid`.
    func pendingClocks(pid: Int32) -> (address: Date?, title: Date?) { (unreadableSince[pid], titleUnreadableSince[pid]) }

    // MARK: r59 — quota shared with other devices

    /// One device's part of a list's quota today, for the page.
    struct QuotaDeviceShare: Equatable { var deviceID: String; var name: String; var seconds: Double }
    /// Reads the imported days of the other devices for a local day (`goalong device-usage import` writes them).
    /// Nil (tests, default): this Mac only.
    var deviceUsageReader: ((String) -> [GoalongDeviceUsageDay])? { didSet { lastDeviceRead = .distantPast } }
    private var lastDeviceRead = Date.distantPast
    private var deviceDays: (day: String, days: [GoalongDeviceUsageDay]) = ("", [])
    /// Per quota list, the other devices' seconds today, as last read.
    @Published private(set) var otherDeviceShares: [UUID: [QuotaDeviceShare]] = [:]

    /// The imported days of `day`, read again at most every 15 s (or at once with `force`).
    func deviceUsageDays(_ day: String, force: Bool = false) -> [GoalongDeviceUsageDay] {
        guard let reader = deviceUsageReader else { return [] }
        let now = clock()
        if force || deviceDays.day != day || now.throttleElapsed(since: lastDeviceRead) >= 15 {
            deviceDays = (day, reader(day)); lastDeviceRead = now
        }
        return deviceDays.days
    }

    /// Adds the other devices' use of each quota list to the day. Only raises: a smaller or missing import keeps the
    /// highest value seen today, so the shared quota can only get stricter (never hands time back during a block).
    /// A phone imported under two ids counts once (`onePerDevice`): what is added here stays until midnight.
    private func mergeOtherDevices(into usage: inout BlockDayUsage, force: Bool = false) {
        guard deviceUsageReader != nil else { return }
        var shares: [UUID: [QuotaDeviceShare]] = [:], totals: [UUID: Double] = [:]
        for day in GoalongDeviceUsageStore.onePerDevice(deviceUsageDays(usage.day, force: force)) {
            for item in day.listUsage where list(item.listId)?.quotaMinutesPerDay != nil {
                totals[item.listId, default: 0] += item.seconds
                shares[item.listId, default: []].append(.init(deviceID: day.device.id, name: day.device.name, seconds: item.seconds))
            }
        }
        var merged = usage.otherDevicesSeconds ?? [:]
        for (id, seconds) in totals { merged[id] = max(merged[id] ?? 0, min(BlockingRules.otherDevicesSecondsCap, seconds)) }
        if !merged.isEmpty, merged != (usage.otherDevicesSeconds ?? [:]) { usage.otherDevicesSeconds = merged }
        if otherDeviceShares != shares { otherDeviceShares = shares }
    }

    /// Reads the other devices now (not in 15 s), then refreshes as usual.
    func refreshOtherDevices() { lastDeviceRead = .distantPast; refresh(enforceLast: false) }

    /// The saved usage of a local day: today's live one, else the history (empty when unknown).
    func usage(forDay day: String) -> BlockDayUsage {
        let today = todayUsage()
        return day == today.day ? today : (document.usageHistory?[day] ?? BlockDayUsage(day: day))
    }

    /// « Ce Mac 20 min · Pixel 11 15 min » under a quota line; nil while no other device counted this list today.
    func quotaSplitLine(listID: UUID) -> String? {
        guard let shares = otherDeviceShares[listID], !shares.isEmpty else { return nil }
        let mac = todayUsage().quotaSecondsUsed[listID] ?? 0
        let parts = [("Ce Mac", mac)] + shares.map { ($0.name, $0.seconds) }
        return parts.map { "\($0.0) \(BlockingFormat.duration(minutes: Int(($0.1 / 60).rounded(.down))))" }.joined(separator: " · ")
    }

    func todayUsage() -> BlockDayUsage {
        let day = usageDay(at: clock())
        if let usage = document.usage, usage.day == day { return usage }
        if let previous = document.usage {
            document.usageHistory = document.usageHistory ?? [:]
            document.usageHistory?[previous.day] = previous
            for key in (document.usageHistory?.keys.sorted().dropLast(366)) ?? [] { document.usageHistory?[key] = nil }
            document.usage = nil
        }
        return document.usageHistory?[day] ?? BlockDayUsage(day: day)
    }

    /// Any active block that is not « Libre » freezes its lists: otherwise « Difficile » could be skipped
    /// by removing the site instead of retyping the text.
    func isStricterOnly(_ listID: UUID) -> Bool {
        let now = clock()
        if list(listID)?.program.isLocked(at: now) == true { return true }
        return activeBlocks.contains { $0.lock != .free && $0.listIDs.contains(listID) }
    }

    private func programBlocks(at now: Date, usage: BlockDayUsage) -> [BlockingActiveBlock] {
        document.lists.flatMap { list -> [BlockingActiveBlock] in
            BlockingSchedule.windows(of: list.program, at: now, calendar: calendar).compactMap { window in
            guard window.start <= now, window.end > now else { return nil }
            guard document.programSkips?[window.rangeID].map({ $0 > now }) != true,
                  document.heldPrograms?.contains(where: { $0.id == window.rangeID && $0.end > now }) != true else { return nil }
            let range = list.program.ranges.first { $0.id == window.rangeID }
            let rangeLock = range.map { effectiveLock($0) } ?? .free
            var block = BlockingActiveBlock(id: window.rangeID, listIDs: [list.id], start: window.start, end: window.end,
                                            lock: list.program.isLocked(at: now) ? .locked : rangeLock,
                                            origin: .program(window.rangeID))
            if block.lock == .password { block.passwordProfileID = range?.passwordProfileID }
            applyPause(list.program.ranges.first { $0.id == window.rangeID }?.pause, to: &block, listID: list.id, usage: usage, now: now)
            if let quota = BlockingRules.effectiveQuotaSeconds(list, usage: usage) {
                block.quotaSecondsLeft[list.id] = max(0, quota - BlockingRules.quotaSecondsUsedTotal(list.id, usage: usage))
            }
            return block
            }
        }
    }

    private func nextStart(after now: Date) -> (listID: UUID, date: Date)? {
        let program = document.lists.compactMap { list in
            BlockingSchedule.nextStart(of: list.program, after: now, calendar: calendar).map { (list.id, $0) }
        }
        let sessions = document.sessions.filter { $0.start > now }.compactMap { session in session.listIDs.first.map { ($0, session.start) } }
        let routines = computedStarts(after: now).compactMap { start in start.listIDs.first.map { ($0, start.date) } }
        return (program + sessions + routines).min { $0.1 < $1.1 }
    }

    /// Every (weekday, minute-of-week) the program covers, at minute resolution.
    nonisolated static func programCoverage(_ program: BlockProgram) -> Set<Int> {
        var minutes = Set<Int>()
        for range in program.ranges {
            for day in range.weekdays {
                let base = (day - 1) * 1_440 + range.startMinute
                for offset in 0..<range.durationMinutes { minutes.insert((base + offset) % (7 * 1_440)) }
            }
        }
        return minutes
    }

    /// Gregorian `yyyy-MM-dd` in the calendar's time zone, the same key as commitments and limits,
    /// whatever calendar the member chose in System Settings.
    nonisolated static func dayKey(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        GoalongFocusCalendar.dayKey(date, calendar: calendar)
    }
}
/// Holds the controller only while the module is on.
@MainActor final class BlockingRuntime: ObservableObject {
    static let shared = BlockingRuntime()
    @Published private(set) var controller: BlockingController?

    init(controller: BlockingController? = nil, redScreenKeeper: @escaping @MainActor () -> RedScreenGuardKeeper? = RedScreenGuardKeeper.standard,
         handOver: @escaping @MainActor (GoalongGuardClienting) -> RedScreenGuardKeeper? = RedScreenGuardKeeper.standard(client:)) {
        self.controller = controller; self.makeKeeper = redScreenKeeper; self.handOver = handOver
    }

    /// The protected red-screen range (T-048 B4): it arms the guard like a severe block, module Blocage on or off.
    private(set) var redScreen: RedScreenGuardDemand = .unknown
    /// Writes the marker while the module is off; its client goes to the controller when the module is switched on.
    private(set) var redScreenKeeper: RedScreenGuardKeeper?
    private let makeKeeper: @MainActor () -> RedScreenGuardKeeper?
    private let handOver: @MainActor (GoalongGuardClienting) -> RedScreenGuardKeeper?
    func setRedScreenGuard(until end: Date?, lock: BlockLock = .locked) {
        guard redScreen != .until(end, lock: lock) else { return }
        let first = redScreen == .unknown
        redScreen = .until(end, lock: lock)
        syncRedScreenGuard(first: first)
    }
    private func syncRedScreenGuard(first: Bool = false) {
        if let controller { controller.redScreen = redScreen; controller.refresh(enforceLast: false); return }
        guard case .until(let end, _) = redScreen else { return }
        // First report, module off: a `guard-until` an earlier process left is removed and the client disarmed,
        // as a controller does (T-048 B6). Otherwise nothing protected means no keeper and no BTM call.
        guard end != nil || redScreenKeeper != nil || (first && guardFiles?.markerExists() == true) else { return }
        if redScreenKeeper == nil { redScreenKeeper = makeKeeper() }
        redScreenKeeper?.update(until: end)
    }
    /// T-059 lot 5: the member accepted the reopening after a forced quit (installed Goalong only).
    var continuityWanted: () -> Bool = { GoalongGuardGate.continuityAllowed && GuardContinuityConsent.isGiven(GuardConsent.standardDefaults) }
    /// Module off, nothing protected: a keeper still holds the guard client so continuity runs. Module on: the
    /// controller's refresh carries it.
    func syncContinuity() {
        if let controller { controller.refresh(enforceLast: false); return }
        guard continuityWanted() || redScreenKeeper != nil else { return }
        if redScreenKeeper == nil { redScreenKeeper = makeKeeper() }
        redScreenKeeper?.refreshContinuity()
    }
    /// The guard's gate and files, module off (`GoalongGuardGate`): a test runner or the gallery never reads the app's.
    var guardAllowed: () -> Bool = { GoalongGuardGate.isAllowed }
    var testGuardFiles: GuardFiles?
    private var guardFiles: GuardFiles? { guardAllowed() ? testGuardFiles ?? GoalongGuardFiles.standard : nil }
    /// Module off, launch, before the red screen reports: the marker its protected range left (`GoalongProtection.kept`).
    private func keptMarker(now: Date) -> Date? {
        guard case .unknown = redScreen, let files = guardFiles else { return nil }
        return GoalongProtection.kept(files.readMarker(now: now), now: now, severe: nil)
    }

    /// The one « protégé » predicate (`GoalongProtection`), module Blocage on or off: SIGTERM reads it.
    func protectedUntil(now: Date = Date()) -> Date? { // wall: module off, the red screen's ends are wall dates
        if let controller { controller.refresh(enforceLast: false); return controller.protectedUntil }
        guard case .until(let end, _) = redScreen else { return keptMarker(now: now) }
        return GoalongProtection.until(severe: nil, redScreen: end, now: now)
    }
    /// T-059 lot 2: the strongest stop of every protected rule, running or not, that quitting would stop until the
    /// next launch: lists and sessions (module on) and red-screen ranges. Nil = none. SIGTERM and « Quitter » read it.
    func protectedRuleStop() -> BlockLock? {
        let red = Self.stoppedByQuit(BraiseRuntime.shared.controller?.ranges).map(\.effectiveLock)
        return Self.strongestRuleStop([controller?.moduleOffRuleStop].compactMap { $0 } + red)
    }
    /// T-060 L2: the passwords that stop names: the lists' and sessions' (module on), the global one for a red-screen range.
    func protectedRuleKeys() -> Set<UUID?> {
        let red = Self.stoppedByQuit(BraiseRuntime.shared.controller?.ranges).filter { $0.effectiveLock == .password }.map(\.passwordProfileID)
        return (controller?.moduleOffRuleKeys ?? []).union(red)
    }
    /// The red-screen ranges quitting would stop. « Désactiver la règle » took its stop already and nothing brings the range
    /// back by itself: nothing to stop (R9a). « Cette fois » is a skip, not a switch: that range stays here. A hold or a
    /// locked program keeps everything as before.
    nonisolated static func stoppedByQuit(_ value: RedScreenProgram?) -> [BlockProgramRange] {
        guard let value else { return [] }
        guard value.program.lockedUntil == nil else { return value.program.ranges }
        return value.program.ranges.filter { range in
            if !value.disabled.contains(range.id) { return true }
            return (value.holds[range.id]?.lock ?? .free) != .free
        }
    }
    /// The rules that stop names, for the quit window. Empty: a session or a rule without a name here.
    func protectedRuleNames(now: Date = Date()) -> [String] { // wall: words only, nothing is decided here
        let rules = BlockRules.current(blocking: controller, braise: BraiseRuntime.shared.controller, now: now)
        return Self.ruleNames(rules, lists: controller?.lists ?? [], stop: protectedRuleStop())
    }
    nonisolated static func ruleNames(_ rules: [BlockRule], lists: [BlockList], stop: BlockLock?) -> [String] {
        guard let stop else { return [] }
        return rules.filter { rule in
            (rule.lock == stop || rule.key.lock == stop) && (!rule.lists.isEmpty || rule.red?.enabled == true)
        }.map { rule in
            rule.lists.isEmpty ? ScreenWords.phrase(rule, lists: lists) : "\(rule.lists.map(\.name).joined(separator: ", ")) (\(rule.title))"
        }
    }
    nonisolated static func strongestRuleStop(_ locks: [BlockLock]) -> BlockLock? {
        locks.filter { $0 != .free }.max { $0.strength < $1.strength }
    }
    /// « Quitter », module Blocage on or off: without the module, a protected range is stopped on its page first.
    func quitRule(now: Date = Date()) -> GoalongProtection.Quit { // wall: module off, the red screen's ends are wall dates
        if let controller { controller.refresh(enforceLast: false); return controller.quitRule }
        if keptMarker(now: now) != nil { return .locked(redScreen: true) } // same as the controller (T-048 B6)
        guard case .until(let end?, let lock) = redScreen, lock != .free, end > now else { return .allowed }
        // No blocking password without the module: a « Mot de passe » range holds as « Verrouillé », like its
        // window (`RedScreenRules.effectiveLock`) and its page.
        return GoalongProtection.quit(blocksLocked: false, blocksPassword: false, redScreenLock: lock == .password ? .locked : lock)
    }
    /// The consent sentence for a protected red-screen range (module on or off).
    var guardNeedsConsent: Bool {
        if let controller { return controller.guardNeedsConsent }
        return redScreenKeeper?.client?.needsConsent ?? (guardAllowed() && !GuardConsent.isGiven(consentStore))
    }
    /// A confirmation that showed `GuardConsent.text` was accepted: a protected range in progress may arm the guard now.
    /// Its message reads `guardNeedsConsent` here: the consent is recorded only where the text was shown (T-048 B6).
    func recordGuardConsent() {
        if let controller { controller.recordGuardConsent(); return }
        guard guardNeedsConsent else { return }
        if let client = redScreenKeeper?.client { client.recordConsent() } else { GuardConsent.record(consentStore) }
        if case .until(let end, _) = redScreen, end != nil {
            if redScreenKeeper == nil { redScreenKeeper = makeKeeper() }
            redScreenKeeper?.update(until: end)
        }
    }
    /// Read only behind `GoalongGuardGate.isAllowed`: the gallery and tests never touch the app suite.
    var consentDefaults: UserDefaults?
    private var consentStore: UserDefaults { consentDefaults ?? GuardConsent.standardDefaults }

    private var modules: GoalongModuleStore?
    private weak var monitor: ContextMonitor?
    private var timerHUD: BlockingTimerHUD?
    /// Shows the Blocking page (set by the app): the veil's extra break asks for the password there.
    var onOpen: (() -> Void)?
    /// Opens a routine where it stopped (set by the app): the main button of a screen that a routine holds.
    var onRoutine: ((UUID) -> Void)?
    func start(modules: GoalongModuleStore = .shared, monitor: ContextMonitor? = nil) {
        self.modules = modules; self.monitor = monitor
        apply(enabled: modules.isEnabled(.blocking))
        modules.blockingDisableCheck = { [weak self] in
            guard let controller = self?.controller else { return true }
            controller.refresh(enforceLast: false)
            if let refusal = controller.moduleOffRefusal ?? controller.moduleOffRuleRefusal {
                controller.error = refusal
                return false
            }
            return true
        }
        modules.onBlockingEnabledChange = { [weak self] enabled in self?.apply(enabled: enabled) }
        syncContinuity()
    }
    func apply(enabled: Bool) {
        if enabled, controller == nil {
            // The red screen's guard client carries on: one client, one armed state.
            let adopted = redScreenKeeper?.adopt(); redScreenKeeper = nil
            let guardClient: GoalongGuardClienting? = adopted ?? GoalongGuardClient.standard()
            let value = BlockingController(store: .standard, backend: StandardBlockingBackend(), runsTimers: true,
                                           guardClient: guardClient ?? GoalongGuardMissing.make(), redScreen: redScreen)
            // From now on this process may lower or remove `guard-until` (an installed copy only).
            if guardClient != nil { GoalongGuardFiles.reportHealth() }
            controller = value
            value.deviceUsageReader = { GoalongDeviceUsageStore.days(on: $0, root: AppPaths.applicationSupportDirectory) }
            value.askStop = { RuleStopGrant.confirm($0) }
            value.askProfileStop = { RuleStopGrant.confirm($0, keys: $1) }
            value.onOpen = { [weak self] in self?.onOpen?() }
            value.onObservationRequirementChanged = { [weak self] needed in self?.monitor?.setBlockingObservationEnabled(needed) }
            let hud = BlockingTimerHUD(clock: { [weak value] in value?.now ?? .distantPast }) { [weak value] in value?.timerInput }
            timerHUD = hud
            value.onTimerInputChanged = { [weak hud] in hud?.update() }
            hud.update()
            monitor?.blockingSink = { [weak value] target in value?.observe(target) }
            monitor?.blockingKeywords = { [weak value] in value?.activeKeywords ?? [] }
            monitor?.blockingWindowTitleFilters = { [weak value] in value?.activeWindowTitleFilters ?? [:] }
            value.focusSessionUsesList = { id in ConcentrationRuntime.shared.controller?.currentSession?.blockListIds.contains(id) == true }
            value.isFocusBlock = { id in ConcentrationRuntime.shared.controller?.ownedPhaseBlockID == id }
            value.focusWork = { ConcentrationRuntime.shared.controller?.runningWork }
            value.onFocusTimerPause = { ConcentrationRuntime.shared.controller?.refresh() }
            value.routineRules = { RoutinesCenter.blockRules }
            RoutinesCenter.onBlockChange = { [weak value] in value?.routinesChanged() }
            value.untilFacts = { UntilLinks.fact($0) }
            value.untilFactsWhenOff = { UntilLinks.known($0) }
            value.markUntil = { UntilLinks.mark($0, on: $1, done: $2) }
            UntilLinks.onChange = { [weak value] in value?.untilFactsChanged() }
            UntilLinks.holdRefusal = { [weak value] in value?.untilHoldRefusal($0, id: $1) }
            UntilLinks.interfaceRefusal = { [weak value] in value?.untilInterfaceRefusal() }
            UntilLinks.rules = { [weak value] kind, id in value?.untilLinks(kind, id: id) ?? [] }
            UntilLinks.openRule = { UntilRuleRequest.shared.ask($0) }
            UntilLinks.reclassifyRefusal = { [weak value] in value?.untilReclassifyRefusal() }
            let measures = UntilMeasures.shared
            measures.wants = { [weak value] in value?.untilWants() ?? .init() }
            measures.onChange = { [weak value] in value?.objectWillChange.send(); value?.untilFactsChanged() }
            value.untilCheck = { measures.checkNow() }
            value.untilRulesChanged = { measures.sync() }
            value.untilWorkPlaces = { measures.places }
            value.untilPrepare = { measures.prepare($0) }
            value.untilResume = {
                // A damaged pause file reads as a pause: it is set aside, as « Réparer et reprendre » does.
                let resumed = try? GoalongGlobalPause.load().invalid ? GoalongGlobalPause.repairAndResume() : GoalongGlobalPause.setPaused(false)
                guard resumed != nil else { return false }
                measures.sync()
                return true
            }
            measures.sync()
            if !RoutinesCenter.blockRules.isEmpty || !value.untilRules.isEmpty { value.refresh(enforceLast: false) }
            monitor?.setBlockingObservationEnabled(value.needsObservation)
        } else if !enabled, let controller {
            controller.refresh(enforceLast: false)
            if let refusal = controller.moduleOffRefusal ?? controller.moduleOffRuleRefusal {
                controller.error = refusal
                modules?.setEnabled(.blocking, true)
                return
            }
            // One client, one armed state: during a protected range its client goes on to the keeper (T-048 B6).
            // T-059 lot 5: the same when the member wants the reopening after a forced quit.
            let protectedRange: Bool = { if case .until(_?, _) = redScreen { return true }; return false }()
            if protectedRange || continuityWanted(), redScreenKeeper == nil, let client = controller.guardClient,
               !(client is GoalongGuardMissing) {
                client.onChange = nil
                redScreenKeeper = handOver(client)
            }
            controller.shutdown()
            timerHUD?.hide(); timerHUD = nil
            monitor?.blockingSink = nil
            monitor?.blockingKeywords = nil
            monitor?.blockingWindowTitleFilters = nil
            monitor?.setBlockingObservationEnabled(false)
            self.controller = nil
            syncRedScreenGuard()
            syncContinuity()
        }
    }
}
#endif
