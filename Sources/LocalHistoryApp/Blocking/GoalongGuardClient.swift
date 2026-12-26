#if os(macOS)
import AppleScreenTime
import Darwin
import Foundation
import GoalongGuardCore
@preconcurrency import ServiceManagement
@preconcurrency import XPC

/// The app's side of the blocking guard (spec K): a launchd user agent embedded in this bundle that
/// reopens Goalong when it is killed during a severe block. Injected into `BlockingController`.
@MainActor protocol GoalongGuardClienting: AnyObject {
    /// Called by a refresh once the guard state may be stale (a ping answered, a status read).
    var onChange: (() -> Void)? { get set }
    /// True until the member accepted the current `GuardConsent.text` and the guard is registered: confirmations
    /// that can arm it show the text.
    var needsConsent: Bool { get }
    /// The member accepted the current `GuardConsent.version`. A protected red-screen range arms the guard only then.
    var hasConsent: Bool { get }
    /// A confirmation that showed `GuardConsent.text` was accepted.
    func recordConsent()
    /// The service is registered and could be removed (only outside a severe block; the caller checks).
    var canRemove: Bool { get }
    /// `severeUntil` from the controller, after the marker was written. Never raises an alert. The client adds the
    /// member's continuity (T-059 lot 5) on its own; the component it returns speaks for the severe block only.
    func update(severeUntil: Date?) -> BlockingProtectionState.Component
    /// Removes the service (button outside a severe block). Next arming registers it again.
    func removeService()
    /// « Réessayer » after a failed registration: the next update tries to register once more (R-89).
    func retry()
}

extension GoalongGuardClienting {
    func retry() {}
    var hasConsent: Bool { !needsConsent }
    func recordConsent() {}
}

/// Why the guard is unavailable, said where it shows (R-89: « Réessayer » + cause).
enum GuardFailure {
    static let registrationRefused = "Service de protection indisponible : macOS n’a pas accepté de l’enregistrer."
    static let unknownStatus = "Service de protection indisponible : macOS renvoie un état inconnu."
}

/// The one sentence a member reads before the guard is registered (spec K §6).
enum GuardConsent {
    /// Adds the sentence only while consent is needed.
    static func message(_ base: String, needed: Bool) -> String { needed ? base + "\n\n" + text : base }

    static let text = "Pour que les blocages et les plages d’écran rouge protégées tiennent même si Goalong est forcé à quitter, Goalong ajoute un petit service d’arrière-plan. macOS l’annonce, et peut l’annoncer de nouveau après une mise à jour. Aucun mot de passe n’est demandé. Il garde les blocages verrouillés ou protégés par mot de passe, et les plages d’écran rouge protégées."

    /// Raised whenever `text` covers more (2: protected red-screen ranges, T-048 B5): the text is shown once more.
    static let version = 2
    static let versionKey = "goalong.guard.consentVersion"
    /// The app suite, for callers outside this file that do not import `AppleScreenTime`.
    static var standardDefaults: UserDefaults { GoalongDefaults.standard }
    static func isGiven(_ defaults: UserDefaults) -> Bool { defaults.integer(forKey: versionKey) >= version }
    static func record(_ defaults: UserDefaults) { if !isGiven(defaults) { defaults.set(version, forKey: versionKey) } }
    static func clear(_ defaults: UserDefaults) { defaults.removeObject(forKey: versionKey) }
}

/// T-059 lot 5: the separate consent to reopen Goalong after a forced quit, outside any block. Asked once at launch
/// (installed Goalong only, `GoalongGuardGate.continuityAllowed`). Only « OK » registers the service for it; a refusal
/// is remembered and nothing then reopens Goalong. Independent of `GuardConsent` (v2), which keeps its blocks.
enum GuardContinuityConsent {
    static let title = "Goalong se relance s’il est forcé à quitter"
    nonisolated static var text: String { tu("Si Goalong est forcé à quitter, il se rouvre seul. Pour cela, Goalong ajoute un petit service d’arrière-plan. macOS l’annonce, et peut l’annoncer de nouveau après une mise à jour. « Quitter » dans Goalong l’arrête sans relance. Vous pouvez retirer ce service dans \(GoalongPageName.blocking) › Protection.") }
    static let accept = "OK"
    static let decline = "Non merci"

    static let version = 1
    static let versionKey = "goalong.guard.continuityConsentVersion"
    static let refusedKey = "goalong.guard.continuityConsentRefused"
    static func isGiven(_ defaults: UserDefaults) -> Bool { defaults.integer(forKey: versionKey) >= version }
    /// Given or refused: the question is never asked again.
    static func isAnswered(_ defaults: UserDefaults) -> Bool { isGiven(defaults) || defaults.bool(forKey: refusedKey) }
    static func record(_ defaults: UserDefaults, accepted: Bool) {
        if accepted {
            defaults.set(version, forKey: versionKey); defaults.removeObject(forKey: refusedKey)
        } else {
            defaults.removeObject(forKey: versionKey); defaults.set(true, forKey: refusedKey)
        }
    }
    /// Asked at launch only where continuity may run and the member has not answered yet.
    static func shouldAsk(allowed: Bool, defaults: UserDefaults) -> Bool { allowed && !isAnswered(defaults) }
}

/// Only an installed copy of Goalong or Goalong Dev may register its guard: never a translocated
/// copy, a build folder or a test runner. Independent of `GoalongLoginItemGate`.
enum GoalongGuardGate {
    static var isAllowed: Bool {
        isAllowed(bundleURL: Bundle.main.bundleURL, info: Bundle.main.infoDictionary ?? [:], home: realHome)
    }

    static func isAllowed(bundleURL: URL, info: [String: Any], home: URL) -> Bool {
        guard GuardIdentity(bundleIdentifier: info["CFBundleIdentifier"] as? String,
                            channel: info[GuardIdentity.channelKey] as? String) != nil else { return false }
        let path = bundleURL.standardizedFileURL.path
        guard bundleURL.pathExtension == "app", !path.contains("/AppTranslocation/") else { return false }
        let roots = ["/Applications/", home.standardizedFileURL.path + "/Applications/"]
        return roots.contains { path.hasPrefix($0) }
    }

    /// The account's real home, not `CFFIXED_USER_HOME`.
    /// Under XCTest the account's real home is never read: the throwaway home stands in for it.
    static var realHome: URL {
        if GoalongTestEnvironment.isXCTest { return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true) }
        guard let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else { return URL(fileURLWithPath: NSHomeDirectory()) }
        return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
    }

    static var identity: GuardIdentity? {
        GuardIdentity(bundleIdentifier: Bundle.main.bundleIdentifier,
                      channel: Bundle.main.object(forInfoDictionaryKey: GuardIdentity.channelKey) as? String)
    }

    /// T-059 lot 5: reopening after a forced quit is for the installed Goalong only: never Goalong Dev, a copy outside
    /// Applications or a test runner.
    static var continuityAllowed: Bool {
        continuityAllowed(bundleURL: Bundle.main.bundleURL, info: Bundle.main.infoDictionary ?? [:], home: realHome,
                          isTest: GoalongTestEnvironment.isXCTest)
    }

    static func continuityAllowed(bundleURL: URL, info: [String: Any], home: URL, isTest: Bool) -> Bool {
        guard !isTest, isAllowed(bundleURL: bundleURL, info: info, home: home) else { return false }
        return GuardIdentity(bundleIdentifier: info["CFBundleIdentifier"] as? String,
                             channel: info[GuardIdentity.channelKey] as? String)?.bundleIdentifier == GuardIdentity.releaseBundleIdentifier
    }
}

/// Exchange files of this copy (`<data root>/Blocking`), with the parent's symlinks resolved once.
enum GoalongGuardFiles {
    static func files(for directory: URL) -> GuardFiles {
        GuardFiles(directory: GuardSystem.realPath(directory.deletingLastPathComponent())
            .appendingPathComponent(directory.lastPathComponent, isDirectory: true))
    }
    static var standard: GuardFiles { files(for: BlockingStore.standard.directory) }

    /// The app was reopened by its guard: no window, no "previous session" banner.
    static var isGuardRelaunch: Bool { CommandLine.arguments.contains(GuardIdentity.relaunchArgument) }

    /// Sparkle or the relauncher will reopen this copy: the guard waits instead of racing them.
    /// Written only while the guard is armed, so nothing changes for a member without a severe block.
    /// False only when the guard is armed and the lease could not be written durably (bugs-mise-a-jour-06).
    @discardableResult
    static func writeLease(_ reason: String, seconds: TimeInterval, request: String? = nil, files: GuardFiles = standard) -> Bool {
        guard files.markerExists() || files.continuityExists() else { return true }
        return files.writeLease(GuardLease(pid: getpid(), reason: reason, until: Date().timeIntervalSince1970 + seconds, // wall: guard protocol (spec K §4, wall)
                                           request: request))
    }

    /// An installer runs with the documented override (`--unregister-guard` wrote `guard-override`):
    /// the app neither re-registers the guard nor ignores SIGTERM until the token is stale.
    /// A token written for continuity only (T-059 lot 5) never counts here: a severe block keeps its guard and SIGTERM refusal.
    static func overrideActive(_ files: GuardFiles = standard, now: Date = Date()) -> Bool { // wall: guard protocol (spec K §4, wall)
        guard let token = files.readOverride(), token.isFresh(now: now.timeIntervalSince1970) else { return false }
        return token.coversSevereBlock
    }

    /// Any fresh token, severe or continuity only: `--unregister-guard` ran, Goalong must not write `guard-continuity` again.
    static func continuityOverrideActive(_ files: GuardFiles = standard, now: Date = Date()) -> Bool { // wall: guard protocol (spec K §4, wall)
        files.readOverride()?.isFresh(now: now.timeIntervalSince1970) == true
    }

    /// A guard may still hold an armed window: the marker exists, or a guard killed by a signal left its
    /// memory in `guard-state.json` (it would restore it). A block ended early by password removes the
    /// marker, yet such a guard, restarted later in this boot, must still find this quit's token.
    /// `guard-continuity` counts too (T-059 lot 5): an allowed « Quitter » must leave its `user_quit` token.
    static func guardMayBeArmed(_ files: GuardFiles) -> Bool {
        files.markerExists() || files.continuityExists() || files.readState()?.endContinuous != nil
    }

    /// Writes `guard-continuity` for this process: the guard reopens Goalong if it dies before the horizon ends.
    @discardableResult
    static func writeContinuity(_ files: GuardFiles = standard, now: Date = Date()) -> Bool { // wall: guard protocol (spec K §4, wall)
        files.writeContinuity(GuardContinuity(pid: getpid(), until: now.timeIntervalSince1970 + GuardContinuity.horizon,
                                              bootTime: GuardSystem.bootTime(), bootSession: GuardSystem.bootSession()))
    }

    /// Written once the blocking runtime runs: from now on this process may lower or remove the marker.
    static func reportHealth(_ files: GuardFiles = standard) {
        files.writeHealth(GuardHealth(pid: getpid(), at: Date().timeIntervalSince1970)) // wall: guard protocol (spec K §4, wall)
    }
}

/// `Goalong --unregister-guard`, called by uninstall.sh and the installers before they replace or remove
/// the bundle. Refused (exit 3) while `guard-until` is in the future, unless the override variable is set.
enum GuardUnregisterCommand {
    static let argument = "--unregister-guard"
    static let refusedExitCode: Int32 = 3
    static let overrides = ["GOALONG_UNINSTALL_DURING_LOCK", "GOALONG_INSTALL_DURING_LOCK"]
    /// Removal not confirmed: the service may still be registered, or this bundle has no guard identity.
    static let failedExitCode: Int32 = 4

    /// 0 only when the service is gone afterwards: an installer must not believe a guard left in place is gone.
    static func unregister(_ service: any GuardServiceControlling) -> Int32 {
        if service.status != .notRegistered { try? service.unregister() }
        switch service.status {
        case .notRegistered, .notFound: return 0
        default: return failedExitCode
        }
    }

    static func isRefused(marker: GuardMarker, now: Date, environment: [String: String]) -> Bool {
        guard case .date(let end) = marker, end > now else { return false }
        return !overrides.contains { environment[$0] == "1" }
    }

    /// Not refused and a severe block runs (the override was used), or Goalong may reopen after a forced quit
    /// (`guard-continuity`, T-059 lot 5): the running app must not register the guard again before the bootout.
    static func writesOverride(marker: GuardMarker, now: Date, continuity: Bool = false) -> Bool {
        if case .date(let end) = marker, end > now { return true }
        return continuity
    }

    /// Runs the command and exits. Never touches another copy's guard: the plist name is this bundle's own.
    static func run() -> Never {
        guard let identity = GoalongGuardGate.identity else {
            FileHandle.standardError.write(Data("Cette copie n’a pas de service de protection connu.\n".utf8))
            exit(failedExitCode)
        }
        let files = GoalongGuardFiles.standard
        let marker = files.readMarker(now: Date()) // wall: guard protocol (spec K §4, wall)
        if isRefused(marker: marker, now: Date(), environment: ProcessInfo.processInfo.environment) { // wall: guard protocol (spec K §4, wall)
            FileHandle.standardError.write(Data("Un blocage sévère est actif : le service de protection reste en place.\n".utf8))
            exit(refusedExitCode)
        }
        // Override during a severe block: tell the running app first, so it does not register the guard
        // again when its XPC connection drops, and honours the installer's SIGTERM.
        // Without a severe block the token is for continuity only: a block that starts in its 10 min keeps its guard.
        if writesOverride(marker: marker, now: Date(), continuity: files.continuityExists()) { // wall: guard protocol (spec K §4, wall)
            files.writeOverride(GuardOverride(pid: getpid(), writtenAt: Date().timeIntervalSince1970, // wall: guard protocol (spec K §4, wall)
                                              severe: writesOverride(marker: marker, now: Date()))) // wall: guard protocol (spec K §4, wall)
        }
        // Continuity never refuses an installer: its file goes, so the guard does not reopen the app being replaced.
        files.removeContinuity()
        let code = unregister(SMAppService.agent(plistName: identity.plistName))
        if code != 0 { FileHandle.standardError.write(Data("Le service de protection n’a pas pu être retiré.\n".utf8)) }
        exit(code)
    }
}

/// Records the pid that sent the last SIGTERM (SA_SIGINFO). The handler only stores an integer; the
/// DispatchSource on the main queue makes the decision. pid 1 is launchd: system shutdown or reboot.
enum TerminationSignalSender {
    private nonisolated(unsafe) static let storage: UnsafeMutablePointer<Int32> = {
        let pointer = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
        pointer.initialize(to: 0)
        return pointer
    }()

    /// Replaces SIG_IGN with a recording handler. The kqueue signal source still fires.
    static func install() {
        _ = storage  // initialised before any signal can arrive
        var action = sigaction()
        action.__sigaction_u.__sa_sigaction = { _, info, _ in
            TerminationSignalSender.storage.pointee = info?.pointee.si_pid ?? 0
        }
        action.sa_flags = SA_SIGINFO
        sigemptyset(&action.sa_mask)
        sigaction(SIGTERM, &action, nil)
    }

    /// The last sender, then forgotten. nil when unknown.
    static func take() -> Int32? {
        let pid = storage.pointee
        storage.pointee = 0
        return pid > 0 ? pid : nil
    }
}

/// The SMAppService calls the client makes. `SMAppService` in the app; a fake in tests (no BTM call).
protocol GuardServiceControlling: AnyObject, Sendable {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: GuardServiceControlling {}

enum GuardPingOutcome { case running, unreachable, notArmed }

/// The launchd side of an escalation round: XPC ping, SIGCONT scan, `launchctl kickstart`. nil in the
/// app (the real calls); fakes in tests, which then drive the client's own wiring through update().
struct GuardLaunchProbes: Sendable {
    var ping: @Sendable () -> GuardPingOutcome
    var resumeStoppedGuards: @Sendable () -> Bool
    var kickstart: @Sendable () -> Int32?
}

/// One escalation round of a guard that does not answer, every side effect injected (tests drive it
/// with fakes). Status first: an intentional unregister or a switch-off in Login Items is never undone.
/// Then ping → resume a stopped guard → kickstart once per arming → re-register once per build →
/// failed. A bootout seen in this arming (kickstart 113) is final until the next arming. Never an alert.
struct GuardEscalation {
    static let stoppedUntilLogin = "Service de protection arrêté jusqu’à la prochaine ouverture de session."
    nonisolated static var unreachable: String { tu("Service de protection injoignable. Réessayez dans \(LoginItemsPanel.path).") }

    var status: () -> SMAppService.Status
    var ping: () -> GuardPingOutcome
    var resumeStoppedGuards: () -> Bool
    var overrideActive: () -> Bool
    var noteNotArmed: () -> Void
    /// True once per arming.
    var claimKickstart: () -> Bool
    var kickstart: () -> Int32?
    /// A kickstart of this arming already found the job missing from launchd.
    var bootedOut: () -> Bool
    var noteBootedOut: () -> Void
    /// True once per build.
    var claimReregister: () -> Bool
    /// unregister, short wait, register; the status after it.
    var reregister: () -> SMAppService.Status

    func run() -> (SMAppService.Status, BlockingProtectionState.Component) {
        let current = status()
        switch current {
        case .enabled: break
        case .requiresApproval: return (current, .awaitingApproval)
        default: return (current, .notInstalled)
        }
        switch ping() {
        case .running: return (.enabled, .running)
        case .notArmed:
            noteNotArmed()
            return (.enabled, .failed("Le service de protection ne voit pas le blocage."))
        case .unreachable: break
        }
        // A SIGSTOPped guard looks alive to launchd, so nothing else would ever restart it.
        if resumeStoppedGuards(), ping() == .running { return (.enabled, .running) }
        guard !overrideActive() else { return (.enabled, .notInstalled) }
        if bootedOut() { return (.enabled, .failed(Self.stoppedUntilLogin)) }
        var kickstartStatus: Int32?
        if claimKickstart() {
            kickstartStatus = kickstart()
            if ping() == .running { return (.enabled, .running) }
        }
        guard GoalongGuardClient.mayReregister(kickstartStatus: kickstartStatus) else {
            if kickstartStatus == GoalongGuardClient.launchctlServiceNotFound {
                noteBootedOut()
                return (.enabled, .failed(Self.stoppedUntilLogin))
            }
            return (status(), .failed(Self.unreachable))
        }
        if !overrideActive(), claimReregister() {
            let next = reregister()
            if next == .requiresApproval { return (next, .awaitingApproval) }
            if next == .enabled, ping() == .running { return (next, .running) }
        }
        return (status(), .failed(Self.unreachable))
    }
}

/// A copy of Goalong outside /Applications and ~/Applications (disk image, Downloads, translocated, external
/// volume) may not register its guard. A severe block still starts; « Niveau » says why it would not hold
/// through a forced quit. Never an alert, never a refusal.
@MainActor final class GoalongGuardMissing: GoalongGuardClienting {
    nonisolated static var reason: String { tu("Installez Goalong dans Applications pour que le verrou tienne si l’app est forcée à quitter.") }

    /// Goalong or Goalong Dev only: a test runner or a foreign bundle has no guard at all.
    static func make(identity: GuardIdentity? = GoalongGuardGate.identity) -> GoalongGuardMissing? {
        identity == nil ? nil : GoalongGuardMissing()
    }

    var onChange: (() -> Void)?
    var needsConsent: Bool { false }
    var canRemove: Bool { false }
    func update(severeUntil: Date?) -> BlockingProtectionState.Component {
        severeUntil == nil ? .notInstalled : .failed(Self.reason)
    }
    func removeService() {}
}

/// SMAppService agent client. Every SMAppService and XPC call runs on its own serial queue.
@MainActor final class GoalongGuardClient: GoalongGuardClienting {
    static let registeredBuildKey = "goalong.guard.registeredBuild"
    static let reregisteredBuildKey = "goalong.guard.reregisteredBuild"
    nonisolated static let pingTimeout: TimeInterval = 2
    static let pingInterval: TimeInterval = 30
    /// SIGSTOP check of the known guard pid while armed, on its own timer (cheap: one proc_pidinfo).
    nonisolated static let stopCheckInterval: TimeInterval = 2
    /// `launchctl kickstart` exit status when the label is not loaded: someone ran `launchctl bootout`.
    nonisolated static let launchctlServiceNotFound: Int32 = 113
    static let removalFailed = "Le service de protection n’a pas pu être retiré."
    /// A launch must live this long before continuity is written: an app that dies at once is not reopened forever,
    /// the guard stops at the end of the last healthy horizon (`GuardContinuity.horizon`).
    static let continuityArmDelay: TimeInterval = 30

    var onChange: (() -> Void)?
    private let identity: GuardIdentity
    private let service: any GuardServiceControlling
    private let defaults: UserDefaults
    private let build: String
    private let overrideActive: @Sendable () -> Bool
    private let probes: GuardLaunchProbes?
    private let pingInterval: TimeInterval
    fileprivate nonisolated let guardExecutable: String
    fileprivate nonisolated let queue = DispatchQueue(label: "ai.goalong.guard-client", qos: .utility)
    private var status: SMAppService.Status?
    private var statusRead = Date.distantPast
    private(set) var isWorking = false
    /// Armed for a severe block or for continuity: the guard must run (registration, ping, escalation).
    private var armed = false
    /// Armed for a severe block (`severeUntil`): the SIGSTOP watch, the badge and « Retirer » follow this one only.
    private var severeArmed = false
    /// `guard-continuity` is written and renewed by this process (T-059 lot 5).
    private(set) var continuityArmed = false
    private let continuityFiles: GuardFiles
    private let continuityWanted: () -> Bool
    /// `--unregister-guard` ran (any fresh `guard-override`): the file is not written again before the bootout.
    private let continuityOverride: @Sendable () -> Bool
    /// « Retirer » clicked while a BTM call ran: removed as soon as it ends.
    private var removalPending = false
    private let continuityArmDelay: TimeInterval
    private let startedAt = Date() // wall: delay before the first continuity write
    private var continuityWrittenAt = Date.distantPast
    private var continuityTimer: Timer?
    private var lastSevereUntil: Date?
    private var lastPing = Date.distantPast
    /// The badge state of the last update or finished round.
    private(set) var component: BlockingProtectionState.Component = .notInstalled
    /// The last removal left the service registered: said under « Niveau » until a removal works or a block arms.
    private var removalFailedNotice = false
    /// register() failed in this launch: no retry until the next launch (an unsigned copy would loop).
    private var registerFailed = false
    /// `launchctl kickstart` already ran for this arming.
    private var kickstartUsed = false
    /// That kickstart found the job missing (bootout): the badge keeps saying so for this arming.
    private var bootedOut = false
    /// A ping answered "not armed" once in this arming: one early retry, after the marker check.
    private var notArmedRetried = false
    /// Every 2 s while armed, independent of refresh (15 s apart when the Mac is idle).
    private var stopWatch: GuardPeriodicCheck!
    /// Guard pid from its last reply. Touched on `queue` only.
    fileprivate nonisolated(unsafe) var guardPID: Int32?
    /// Kept open while armed: its interruption (the guard died) asks for a new ping. Touched on `queue` only.
    private nonisolated(unsafe) var connection: xpc_connection_t?

    /// nil outside an installed copy (`GoalongGuardGate`): the controller then has no guard at all.
    static func standard(defaults: UserDefaults = GoalongDefaults.standard) -> GoalongGuardClient? {
        guard GoalongGuardGate.isAllowed, let identity = GoalongGuardGate.identity else { return nil }
        return GoalongGuardClient(identity: identity, defaults: defaults)
    }

    init(identity: GuardIdentity, defaults: UserDefaults,
         overrideActive: @escaping @Sendable () -> Bool = { GoalongGuardFiles.overrideActive() },
         service: (any GuardServiceControlling)? = nil, probes: GuardLaunchProbes? = nil,
         pingInterval: TimeInterval = GoalongGuardClient.pingInterval,
         continuityFiles: GuardFiles? = nil, continuityWanted: (() -> Bool)? = nil,
         continuityOverride: (@Sendable () -> Bool)? = nil,
         // A launch by the guard arms at once: the relaunch budget is its anti-loop (T-059 lot 5).
         continuityArmDelay: TimeInterval = GoalongGuardFiles.isGuardRelaunch ? 0 : GoalongGuardClient.continuityArmDelay) {
        self.identity = identity
        let files = continuityFiles ?? GoalongGuardFiles.standard
        self.continuityFiles = files
        self.continuityOverride = continuityOverride ?? { GoalongGuardFiles.continuityOverrideActive(files) }
        // Installed Goalong only, and only after « OK » on `GuardContinuityConsent.text`.
        self.continuityWanted = continuityWanted ?? { GoalongGuardGate.continuityAllowed && GuardContinuityConsent.isGiven(defaults) }
        self.continuityArmDelay = continuityArmDelay
        self.probes = probes
        self.pingInterval = pingInterval
        self.service = service ?? SMAppService.agent(plistName: identity.plistName)
        self.defaults = defaults
        self.overrideActive = overrideActive
        build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        guardExecutable = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(GuardIdentity.executableName).path
        stopWatch = GuardPeriodicCheck(queue: queue, interval: Self.stopCheckInterval) { [weak self] in
            self?.resumeKnownGuardOnQueue()
        }
        readStatus()
    }

    /// The 2 s SIGSTOP check runs exactly while armed and no installer override is active.
    var isWatchingForStop: Bool { stopWatch.isActive }

    var needsConsent: Bool {
        guard GuardConsent.isGiven(defaults) else { return true }
        if let status { return status == .notRegistered || status == .notFound }
        return defaults.string(forKey: Self.registeredBuildKey) == nil
    }
    var hasConsent: Bool { GuardConsent.isGiven(defaults) }
    func recordConsent() { GuardConsent.record(defaults) }
    var canRemove: Bool { status == .enabled || status == .requiresApproval }

    func update(severeUntil: Date?) -> BlockingProtectionState.Component {
        lastSevereUntil = severeUntil
        let wasArmed = armed, wasSevere = severeArmed
        severeArmed = severeUntil != nil
        let override = overrideActive()
        refreshContinuity(override: override)
        armed = severeArmed || continuityArmed
        guard armed else {
            stopWatch.setActive(false)
            // Spec §3.4 "nil : rien": no BTM call while idle. One status read when a block ends, so the
            // "remove the service" button sees the current state; otherwise only the read at launch.
            if wasArmed { closeConnection(); readStatus() }
            component = idleComponent
            return component
        }
        if !wasArmed || (severeArmed && !wasSevere) {
            lastPing = .distantPast; kickstartUsed = false; bootedOut = false; notArmedRetried = false; removalFailedNotice = false
        }
        if override {
            // An installer is replacing or removing this copy with the override: never bring the guard back.
            stopWatch.setActive(false)
            component = .notInstalled
            return component
        }
        stopWatch.setActive(severeArmed)
        guard !isWorking else { return visibleComponent }
        switch status {
        case nil:
            readStatus()
        case .notRegistered?, .notFound?:
            // The only system notification: the first registration of this build's guard. Tried once per
            // launch when it fails (unsigned or unnotarised copy), never on every refresh.
            guard !registerFailed else { component = .failed(GuardFailure.registrationRefused); break }
            component = .notInstalled
            work { client in client.registerThenPing() }
        case .requiresApproval?:
            component = .awaitingApproval
            if Date().throttleElapsed(since: statusRead) > pingInterval { readStatus() } // wall: status poll throttle
        case .enabled?:
            if Date().throttleElapsed(since: lastPing) >= pingInterval { // wall: ping throttle
                lastPing = Date() // wall: ping throttle
                work { client in client.pingEscalating() }
            }
        @unknown default:
            component = .failed(GuardFailure.unknownStatus)
        }
        return visibleComponent
    }

    /// Continuity alone never shows under « Niveau »: the badge stays what it was outside a block.
    private var visibleComponent: BlockingProtectionState.Component { severeArmed ? component : idleComponent }

    /// Writes or renews `guard-continuity` while the member wants it, after `continuityArmDelay` of this launch;
    /// removes the file this process wrote once it is no longer wanted (or an installer's override runs).
    private func refreshContinuity(override: Bool) {
        guard continuityWanted(), !override, !continuityOverride() else {
            continuityTimer?.invalidate(); continuityTimer = nil
            if continuityArmed { continuityFiles.removeContinuity(); continuityArmed = false; continuityWrittenAt = .distantPast }
            return
        }
        let now = Date() // wall: guard protocol (spec K §4, wall)
        let age = now.throttleElapsed(since: startedAt)
        guard age >= continuityArmDelay else { scheduleContinuity(after: continuityArmDelay - age); return }
        if now.throttleElapsed(since: continuityWrittenAt) >= GuardContinuity.renewInterval || !continuityFiles.continuityExists() {
            if GoalongGuardFiles.writeContinuity(continuityFiles, now: now) { continuityWrittenAt = now }
        }
        continuityArmed = now.throttleElapsed(since: continuityWrittenAt) < GuardContinuity.horizon
        if continuityTimer == nil { scheduleContinuity(after: GuardContinuity.renewInterval) }
    }

    private func scheduleContinuity(after delay: TimeInterval) {
        guard continuityTimer == nil else { return }
        let timer = Timer(timeInterval: max(0.05, delay), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.continuityTimer = nil
                _ = self.update(severeUntil: self.lastSevereUntil)
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common); continuityTimer = timer
    }

    func removeService() {
        // A BTM call in flight could register the service again right after this removal.
        guard !severeArmed else { return }
        // A BTM call in flight (a refresh just pinged): remove once it ends, never drop the click.
        guard !isWorking else { removalPending = true; return }
        removalPending = false
        // T-059 lot 5: removing the service also ends the reopening after a forced quit, until a new consent.
        GuardContinuityConsent.record(defaults, accepted: false)
        continuityTimer?.invalidate(); continuityTimer = nil
        continuityFiles.removeContinuity()
        continuityArmed = false; armed = false; continuityWrittenAt = .distantPast
        stopWatch.setActive(false)
        closeConnection()
        defaults.removeObject(forKey: Self.registeredBuildKey)
        // The member removed the service: no protected red-screen range brings it back before a new consent.
        GuardConsent.clear(defaults)
        let service = service
        isWorking = true
        queue.async { [weak self] in
            try? service.unregister()
            let next = service.status
            DispatchQueue.main.async {
                guard let self else { return }
                self.removalFailedNotice = next != .notRegistered && next != .notFound
                self.finish(status: next, component: self.idleComponent)
            }
        }
    }

    private var idleComponent: BlockingProtectionState.Component {
        removalFailedNotice ? .failed(Self.removalFailed) : .notInstalled
    }

    /// Re-register only when `launchctl kickstart` ran in this round and found the job loaded. A job
    /// missing from launchd while BTM says `.enabled` was removed by `launchctl bootout`: an exit the
    /// spec offers (§7), never undone here.
    nonisolated static func mayReregister(kickstartStatus: Int32?) -> Bool {
        guard let kickstartStatus else { return false }
        return kickstartStatus != launchctlServiceNotFound
    }

    /// SIGCONT to every stopped pid of the list. True when one was resumed.
    nonisolated static func resumeStopped(_ pids: [Int32], isStopped: (Int32) -> Bool = GuardProcesses.isStopped,
                                          resume: (Int32) -> Void = { _ = kill($0, SIGCONT) }) -> Bool {
        var resumed = false
        for pid in pids where pid > 0 && isStopped(pid) { resume(pid); resumed = true }
        return resumed
    }

    /// Only an interrupted connection is still valid once dropped; an invalid one is already torn down.
    nonisolated static func cancelsDroppedConnection(after event: xpc_object_t) -> Bool {
        event === XPC_ERROR_CONNECTION_INTERRUPTED
    }

    /// A remembered pid may have been reused: signal it only while it still runs this guard executable.
    nonisolated static func isGuardProcess(_ pid: Int32, executable: String,
                                           path: (Int32) -> String? = GuardProcesses.path(of:)) -> Bool {
        guard let actual = path(pid) else { return false }
        return actual == executable || actual == URL(fileURLWithPath: executable).resolvingSymlinksInPath().path
    }

    // MARK: Work off the main thread

    /// Cheap check of the known guard pid. Runs on `queue` only (the 2 s timer while armed).
    private nonisolated func resumeKnownGuardOnQueue() {
        guard let pid = guardPID, Self.isGuardProcess(pid, executable: guardExecutable) else { return }
        if Self.resumeStopped([pid]) { NSLog("Goalong: blocking guard was stopped, resumed") }
    }

    private func readStatus() {
        guard !isWorking else { return }
        isWorking = true
        let service = service
        queue.async { [weak self] in
            let next = service.status
            DispatchQueue.main.async {
                guard let self else { return }
                self.finish(status: next, component: self.component)
            }
        }
    }

    private func work(_ job: @escaping @Sendable (Worker) -> (SMAppService.Status, BlockingProtectionState.Component)) {
        isWorking = true
        let worker = Worker(service: service, label: identity.label, client: self, overrideActive: overrideActive, probes: probes)
        queue.async { [weak self] in
            let (next, component) = job(worker)
            DispatchQueue.main.async { self?.finish(status: next, component: component) }
        }
    }

    private func finish(status next: SMAppService.Status, component next2: BlockingProtectionState.Component) {
        isWorking = false
        let changed = status != next || component != next2
        status = next; statusRead = Date(); component = armed ? next2 : idleComponent // wall: status poll throttle
        if next == .enabled, defaults.string(forKey: Self.registeredBuildKey) == nil { defaults.set(build, forKey: Self.registeredBuildKey) }
        if removalPending {
            removalPending = false
            if !severeArmed { removeService(); return }
        }
        guard changed else { return }
        // Module off, the keeper's client has no `onChange`: an armed client goes on itself (status read → ping).
        if let onChange { onChange() } else if armed { _ = update(severeUntil: lastSevereUntil) }
    }

    private func closeConnection() {
        queue.async { [weak self] in
            if let connection = self?.connection { xpc_connection_cancel(connection) }
            self?.connection = nil
        }
    }

    /// Re-register at most once per build: an unregister/register pair may show the notification again.
    fileprivate func claimReregister() -> Bool {
        guard armed, defaults.string(forKey: Self.reregisteredBuildKey) != build else { return false }
        defaults.set(build, forKey: Self.reregisteredBuildKey)
        return true
    }

    /// `launchctl kickstart` at most once per arming (spec §3.4): later rounds only ping.
    fileprivate func claimKickstart() -> Bool {
        guard armed, !kickstartUsed else { return false }
        kickstartUsed = true
        return true
    }

    fileprivate var isArmed: Bool { armed }
    fileprivate func noteRegisterFailed() { registerFailed = true }
    func retry() {
        registerFailed = false
        status = nil
    }
    fileprivate func noteBootedOut() { if armed { bootedOut = true } }
    fileprivate var isBootedOut: Bool { bootedOut }

    /// The guard answered but does not see the block (marker forged or not yet written): the controller
    /// has rewritten the marker before this update, so ping once more soon instead of in 30 s.
    fileprivate func noteNotArmed() {
        guard armed, !notArmedRetried else { return }
        notArmedRetried = true
        lastPing = Date().addingTimeInterval(-pingInterval + 3) // wall: ping throttle
    }

    fileprivate func connectionLost() {
        guard armed else { return }
        lastPing = .distantPast
        onChange?()
    }

    /// Runs on `queue` only.
    fileprivate struct Worker: @unchecked Sendable {
        let service: any GuardServiceControlling
        let label: String
        weak var client: GoalongGuardClient?
        let overrideActive: @Sendable () -> Bool
        let probes: GuardLaunchProbes?

        func registerThenPing() -> (SMAppService.Status, BlockingProtectionState.Component) {
            // The block may have ended while this job waited: never register for nothing.
            let client = client
            guard DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { client?.isArmed == true } }) else {
                return (service.status, .notInstalled)
            }
            try? service.register()
            let status = service.status
            switch status {
            case .enabled: return pingEscalating()
            case .requiresApproval: return (status, .awaitingApproval)
            default:
                DispatchQueue.main.async { MainActor.assumeIsolated { client?.noteRegisterFailed() } }
                return (status, .failed(GuardFailure.registrationRefused))
            }
        }

        func pingEscalating() -> (SMAppService.Status, BlockingProtectionState.Component) {
            let service = service, client = client, probes = probes
            func onMain<T>(_ fallback: T, _ body: @escaping @MainActor (GoalongGuardClient) -> T) -> T {
                DispatchQueue.main.sync { MainActor.assumeIsolated { client.map(body) ?? fallback } }
            }
            return GuardEscalation(
                status: { service.status },
                ping: { probes?.ping() ?? ping() },
                resumeStoppedGuards: { probes?.resumeStoppedGuards() ?? resumeStoppedGuards() },
                overrideActive: overrideActive,
                noteNotArmed: { DispatchQueue.main.async { MainActor.assumeIsolated { client?.noteNotArmed() } } },
                claimKickstart: { onMain(false) { $0.claimKickstart() } },
                kickstart: { if let probes { return probes.kickstart() }; return kickstart() },
                bootedOut: { onMain(false) { $0.isBootedOut } },
                noteBootedOut: { onMain(()) { $0.noteBootedOut() } },
                claimReregister: { onMain(false) { $0.claimReregister() } },
                reregister: {
                    try? service.unregister()
                    Thread.sleep(forTimeInterval: 1)
                    try? service.register()
                    return service.status
                }).run()
        }

        func ping() -> GuardPingOutcome {
            guard let client else { return .unreachable }
            let connection: xpc_connection_t = client.connection ?? {
                let value = xpc_connection_create_mach_service(label, DispatchQueue.global(qos: .utility), 0)
                let queue = client.queue
                xpc_connection_set_event_handler(value) { [weak client] event in
                    guard xpc_get_type(event) == XPC_TYPE_ERROR else { return }
                    queue.async {
                        guard let client, client.connection === value else { return }
                        client.connection = nil
                        // Interrupted stays alive and this handler keeps it: cancel once, here, like every drop.
                        if GoalongGuardClient.cancelsDroppedConnection(after: event) { xpc_connection_cancel(value) }
                        DispatchQueue.main.async { MainActor.assumeIsolated { client.connectionLost() } }
                    }
                }
                xpc_connection_resume(value)
                client.connection = value
                return value
            }()
            if let pid = client.guardPID, GoalongGuardClient.isGuardProcess(pid, executable: client.guardExecutable) {
                _ = GoalongGuardClient.resumeStopped([pid])
            }
            let message = xpc_dictionary_create(nil, nil, 0)
            xpc_dictionary_set_string(message, "ping", "goalong")
            let done = DispatchSemaphore(value: 0)
            let result = Box()
            xpc_connection_send_message_with_reply(connection, message, DispatchQueue.global(qos: .utility)) { reply in
                if xpc_get_type(reply) == XPC_TYPE_DICTIONARY {
                    result.value = xpc_dictionary_get_bool(reply, "armed") ? .running : .notArmed
                    let pid = xpc_dictionary_get_int64(reply, "pid")
                    result.pid = pid > 0 && pid <= Int64(Int32.max) ? Int32(pid) : nil
                }
                done.signal()
            }
            guard done.wait(timeout: .now() + GoalongGuardClient.pingTimeout) == .success, let value = result.value else {
                xpc_connection_cancel(connection)
                if client.connection === connection { client.connection = nil }
                return .unreachable
            }
            if let pid = result.pid { client.guardPID = pid }
            return value
        }

        /// After a ping timeout: every process of this bundle's guard executable, by exact path.
        func resumeStoppedGuards() -> Bool {
            guard let client else { return false }
            return GoalongGuardClient.resumeStopped(GuardProcesses.pids(executable: client.guardExecutable))
        }

        /// `launchctl kickstart` without `-k`: starts the agent if launchd holds it stopped, never kills it.
        /// Returns launchctl's exit status (113: the label is not loaded), nil when it could not run.
        func kickstart() -> Int32? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["kickstart", "gui/\(getuid())/\(label)"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            process.waitUntilExit()
            Thread.sleep(forTimeInterval: 0.5)
            return process.terminationStatus
        }

        final class Box: @unchecked Sendable { var value: GuardPingOutcome?; var pid: Int32? }
    }
}
#endif
