import AppleScreenTime
#if os(macOS)
    import AppKit
    import Combine
    import Foundation
    import GoalongGuardCore
    import Sparkle

    enum SoftwareUpdatePresentationAction: Equatable {
        case present
        case wait
        case check
    }

    enum SoftwareUpdateUserRequest: Equatable {
        case presentAvailableUpdate
        case checkForUpdates
    }

    struct SoftwareUpdatePresentationState: Equatable {
        private(set) var detectedVersion: String?
        private(set) var availableVersion: String?
        private(set) var isReady = false
        private(set) var pendingRequest: SoftwareUpdateUserRequest?

        var hasPendingRequest: Bool {
            pendingRequest != nil
        }

        /// A quiet probe found `version`. The badge shows it at once; a later probe that finds a
        /// newer release replaces it. A click never installs this item: it starts a fresh user check.
        mutating func recordDetected(version: String) {
            detectedVersion = version
            availableVersion = version
        }

        @discardableResult
        mutating func recordReady(version: String) -> Bool {
            detectedVersion = version
            availableVersion = version
            isReady = true

            return pendingRequest != nil
        }

        mutating func requestAvailableUpdate(hasActiveSession: Bool) -> SoftwareUpdatePresentationAction {
            pendingRequest = .presentAvailableUpdate
            if isReady, hasActiveSession {
                return .present
            }

            // No Sparkle alert is open: read the feed again so the click reaches the newest
            // release, not the one a quiet probe saw earlier (T-053).
            isReady = false
            return hasActiveSession ? .wait : .check
        }

        mutating func requestUpdateCheck(hasActiveSession: Bool) -> SoftwareUpdatePresentationAction {
            pendingRequest = .checkForUpdates
            if isReady, hasActiveSession {
                return .present
            }

            return hasActiveSession ? .wait : .check
        }

        mutating func recordSessionFinished() {
            isReady = false
        }

        mutating func recordNoUpdate() {
            detectedVersion = nil
            availableVersion = nil
            isReady = false
            if pendingRequest == .presentAvailableUpdate {
                pendingRequest = nil
            }
        }

        mutating func recordUserAttention() {
            pendingRequest = nil
        }

        mutating func cancelPendingRequest() {
            pendingRequest = nil
        }

        mutating func clear() {
            self = SoftwareUpdatePresentationState()
        }
    }

    /// What the app asks Sparkle next (T-053). The app never retries on the next run loop: a race
    /// with Sparkle's own asynchronous steps lost the probe and the queued click. It keeps intents
    /// and serves each one once, when Sparkle is free and no cycle is still closing.
    ///
    /// Sparkle 2.9.6 order this relies on (`.build/checkouts/Sparkle/Sparkle/SPUUpdater.m`):
    /// - every cycle asks `mayPerform` first (`:846-853`) and ends with `didFinishUpdateCycle`
    ///   (`:810-811`), even when refused (`abortUpdateDriver`, `:817-835`);
    /// - at the end of a cycle, `sessionInProgress = NO` / `canCheckForUpdates = YES` are set
    ///   (`:824-825`, `:877-878`) BEFORE `didFinishUpdateCycle`; Sparkle then lets the delegate start
    ///   a new session from that callback and skips its own scheduling (`:829-830`, `:887-888`);
    /// - the rescheduling sets the session busy (`:542-543`) until an XPC reply that always comes
    ///   back later on the main queue (`SPUProbeInstallStatus.m:104,126`), then sets
    ///   `canCheckForUpdates = YES` before `sessionInProgress = NO` (`:546-547`): no cycle, no
    ///   `didFinishUpdateCycle`, so the app learns it only by observing both properties;
    /// - at launch, `start` queues the first cycle on the main queue (`:172-187`).
    struct SoftwareUpdateCheckQueue: Equatable {
        enum Action: Equatable {
            case none
            case startProbe
            case resumeClick
        }

        private(set) var wantsProbe = false
        /// Sparkle asked `mayPerform` for a cycle whose `didFinishUpdateCycle` has not come yet.
        private(set) var cycleOpen = false

        mutating func requestProbe() {
            wantsProbe = true
        }

        mutating func cycleWillStart() {
            cycleOpen = true
        }

        /// A refused scheduled session is replaced by a probe. Any other cycle has just read the
        /// feed (or failed to), so an older probe request is already answered.
        mutating func cycleDidFinish(refused: Bool) {
            cycleOpen = false
            wantsProbe = refused
        }

        /// `sparkleIsFree` = `canCheckForUpdates && !sessionInProgress`. A queued click wins over a
        /// probe: its user check reads the feed too.
        mutating func next(sparkleIsFree: Bool, clickPending: Bool) -> Action {
            guard sparkleIsFree, !cycleOpen else { return .none }
            if clickPending {
                wantsProbe = false
                return .resumeClick
            }
            guard wantsProbe else { return .none }
            wantsProbe = false
            return .startProbe
        }
    }

    /// Owns the Sparkle lifecycle and exposes a quiet update surface in the dashboard.
    /// Release builds check the rolling main-channel feed immediately at launch. Development/source
    /// builds fail closed because they do not contain the release EdDSA key and must never offer an
    /// older public artifact that could reintroduce retired transcript-vault behavior.
    @MainActor
    final class SoftwareUpdateManager: NSObject, ObservableObject {
        static let shared = SoftwareUpdateManager()

        @Published private(set) var isConfigured = false
        @Published private(set) var isChecking = false
        @Published private(set) var presentationState = SoftwareUpdatePresentationState()
        @Published private(set) var automaticallyChecksForUpdates = false
        @Published private(set) var requiresSignedBuild = false
        @Published private(set) var statusMessage = "Version de test : pas de mises à jour."
        @Published private(set) var lastCheckResult: SupportState = .unknown
        @Published private(set) var lastCheckedAt: Date? = GoalongDefaults.standard.object(forKey: SoftwareUpdateManager.lastCheckedKey) as? Date
        /// Set on the first launch after an update so the app can confirm it worked.
        @Published private(set) var updatedFromVersion: String?
        /// `make perso` build: branch and commit, shown in Settings; nil in every release.
        let persoBuild = PersoBuildInfo.current
        /// Why the newest release was not offered to this perso build ("Release X ignorée : …"); nil otherwise.
        @Published private(set) var persoNotice: String?
        private lazy var persoChecker: PersoReleaseChecker? = persoBuild.map { build in
            let checker = PersoReleaseChecker(build: build, fetch: PersoGitHubTransport.fetch)
            checker.onVerdict = { [weak self] _, verdict in self?.persoVerdictArrived(verdict) }
            return checker
        }
        static let lastCheckedKey = "goalong.updates.lastCheckedAt.v1"
        static let lastSeenVersionKey = "goalong.updates.lastSeenVersion.v1"

        private let updateWindows = SoftwareUpdateWindowCoordinator()

        func registerDashboardWindow(_ window: NSWindow) { updateWindows.registerDashboard(window) }
        func dashboardWasShown() { updateWindows.dashboardWasShown() }

        private var updaterController: SPUStandardUpdaterController?
        private var hasStarted = false
        /// Sparkle or a perso swap; Sparkle's abort ends only its own (sparkle-didAbort, audit 2026-11-26).
        private var relaunchOwnership = UpdateRelaunchOwnership()
        var isRelaunchingForUpdate: Bool { relaunchOwnership.isRelaunching }
        /// `make perso` self-update, just before the swap: quit like a Sparkle relaunch (no password).
        /// False while Sparkle relaunches for its own update (L1L2-08), or while a Sparkle cycle is open: one that
        /// passed `mayPerform` could still install after the swap (bugs-mise-a-jour-05). `sessionInProgress` stays
        /// true until the cycle ends (`SPUUpdater.m:824,877`); « Plus tard » on an extracted update ends it while the
        /// installer waits for the quit, so the ownership remembers that one.
        func acquirePersoRelaunch() -> Bool {
            let sparkleBusy = checkQueue.cycleOpen || updaterController?.updater.sessionInProgress == true
            return relaunchOwnership.markPerso(sparkleCycleOpen: sparkleBusy)
        }
        /// The swap did not happen after all.
        func abandonPersoRelaunch() { relaunchOwnership.persoAbandoned() }
        /// Sparkle may not start an install while a perso swap owns the relaunch.
        var persoOwnsRelaunch: Bool { relaunchOwnership.owner == .perso }

        /// Sparkle's `willRelaunch`: its `update` lease only when Sparkle really owns the relaunch; a perso
        /// swap's lease (reason, request) stays as it is (L1L2-08).
        nonisolated static func sparkleWillRelaunch(_ ownership: inout UpdateRelaunchOwnership, files: GuardFiles) {
            guard ownership.mark(.sparkle) else { return }
            GoalongGuardFiles.writeLease(GuardLease.update, seconds: GuardLease.maximumDuration, files: files)
        }

        /// Sparkle's abort (« no update » too) ends only its own state and lease.
        nonisolated static func sparkleDidAbort(_ ownership: inout UpdateRelaunchOwnership, files: GuardFiles) {
            if ownership.sparkleAborted() { files.removeLease(reason: GuardLease.update) }
        }
        private var lastBackgroundCheck: Date?
        private var checkQueue = SoftwareUpdateCheckQueue()
        private var sparkleObservations: [NSKeyValueObservation] = []
        private var userAttendedCurrentUpdate = false

        var availableVersion: String? {
            presentationState.availableVersion
        }

        var isPreparingAvailableUpdate: Bool {
            presentationState.hasPendingRequest
        }

        var currentVersion: String {
            // Through ProductIdentity: the test gallery shows a fixed version, not xctest's.
            ProductIdentity.shortVersion ?? "development"
        }

        var canCheckForUpdates: Bool {
            // A click during a background session must be queued, never discarded.
            // Unconfigured source builds show an explanation instead of an inert menu.
            true
        }

        private override init() {
            super.init()
        }

        #if DEBUG
        /// Test gallery only: shows one state of the update row without Sparkle or the network. Returns the way back.
        func galleryShow(isConfigured: Bool, isChecking: Bool = false, availableVersion: String? = nil,
                         result: SupportState = .unknown, message: String, checkedAt: Date?,
                         automatic: Bool) -> () -> Void {
            let before = (self.isConfigured, self.isChecking, presentationState, lastCheckResult, statusMessage,
                          lastCheckedAt, automaticallyChecksForUpdates, requiresSignedBuild)
            self.isConfigured = isConfigured
            self.isChecking = isChecking
            presentationState = SoftwareUpdatePresentationState()
            if let availableVersion { presentationState.recordReady(version: availableVersion) }
            lastCheckResult = result
            statusMessage = message
            lastCheckedAt = checkedAt
            automaticallyChecksForUpdates = automatic
            requiresSignedBuild = false
            return { [self] in
                (self.isConfigured, self.isChecking, presentationState, lastCheckResult, statusMessage,
                 lastCheckedAt, automaticallyChecksForUpdates, requiresSignedBuild) = before
            }
        }
        #endif

        func start() {
            guard !hasStarted else { return }
            hasStarted = true
            // Do not initialize Sparkle or write release-version preferences in a dev bundle.
            guard Bundle.main.object(forInfoDictionaryKey: "GoalongDevelopmentBuild") as? Bool != true else {
                statusMessage = "Mises à jour désactivées pour cette copie de développement local."
                return
            }
            noteLaunchedVersion()

            guard Self.hasValidSparkleConfiguration(in: .main) else {
                requiresSignedBuild = true
                statusMessage = tu("Cette version ne peut pas se mettre à jour toute seule. Installez la version Community une fois : les mises à jour suivantes seront automatiques.")
                return
            }

            let controller = SPUStandardUpdaterController(
                startingUpdater: false,
                updaterDelegate: self,
                userDriverDelegate: self
            )
            updaterController = controller
            // Do not send Sparkle's optional system profile. The feed contains no activity data.
            controller.updater.sendsSystemProfile = false
            controller.updater.automaticallyDownloadsUpdates = false
            do {
                try controller.updater.start()
            } catch {
                SupportDiagnostics.shared.failure(error, component: .updates)
                updaterController = nil
                statusMessage = tu("Le module de mise à jour n’a pas pu démarrer (\(Self.errorSummary(error))). Téléchargez la dernière version depuis la page des versions.")
                return
            }

            isConfigured = true
            requiresSignedBuild = false
            automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
            statusMessage = automaticallyChecksForUpdates
                ? "Vérification automatique activée."
                : "Vérification automatique désactivée."

            observeSparkleAvailability(controller.updater)
            // Sparkle's scheduled interval may not be due yet, especially on a freshly installed
            // build. Ask for one quiet probe so the dashboard button reflects the current Git
            // release. Record it only: Sparkle is free right now (`SPUUpdater.m:168`) but has queued
            // its launch cycle (`:172-187`), which it skips if a session is open (`:185`). That
            // cycle reschedules (`:464` → `:542-547`); the probe is served when it ends.
            // A click always runs a fresh user-initiated check.
            if automaticallyChecksForUpdates { checkQueue.requestProbe() }
        }

        /// Sparkle sets both properties on the main thread through their setters (automatic KVO).
        private func observeSparkleAvailability(_ updater: SPUUpdater) {
            let changed: @Sendable (SPUUpdater, NSKeyValueObservedChange<Bool>) -> Void = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.serveQueuedChecks() }
            }
            sparkleObservations = [
                updater.observe(\.canCheckForUpdates, changeHandler: changed),
                updater.observe(\.sessionInProgress, changeHandler: changed),
            ]
        }

        /// Serves a queued click or probe once Sparkle is free (see `SoftwareUpdateCheckQueue`).
        private func serveQueuedChecks() {
            guard let updater = updaterController?.updater else { return }
            let isFree = updater.canCheckForUpdates && !updater.sessionInProgress
            switch checkQueue.next(sparkleIsFree: isFree, clickPending: presentationState.hasPendingRequest) {
            case .none:
                return
            case .startProbe:
                beginBackgroundCheck(updater)
            case .resumeClick:
                resumePendingRequest()
            }
        }

        func stop() {
            guard hasStarted else { return }
            // Sparkle still owns installer/XPC state during applicationWillTerminate.
            // Keep its controller alive until process exit when it is handing off a
            // user-approved update. Do not add a competing relauncher or unregister
            // the native login item during replacement.
            guard !isRelaunchingForUpdate else { return }
            updateWindows.finish()
            sparkleObservations = []
            checkQueue = SoftwareUpdateCheckQueue()
            updaterController = nil
            hasStarted = false
            lastBackgroundCheck = nil
            isConfigured = false
            isChecking = false
            automaticallyChecksForUpdates = false
            presentationState = SoftwareUpdatePresentationState()
            statusMessage = "Vérification automatique désactivée."
        }

        /// Compares the running version with the one seen at the previous launch. A change
        /// after an in-app update is confirmed once in the interface.
        private func noteLaunchedVersion() {
            let defaults = GoalongDefaults.standard
            let previous = defaults.string(forKey: Self.lastSeenVersionKey)
            defaults.set(currentVersion, forKey: Self.lastSeenVersionKey)
            if let previous, previous != currentVersion, previous.compare(currentVersion, options: .numeric) == .orderedAscending {
                updatedFromVersion = previous
            }
        }

        func acknowledgeUpdateConfirmation() {
            updatedFromVersion = nil
        }

        func refreshAvailableUpdate() {
            guard automaticallyChecksForUpdates else { return }
            guard Self.shouldCheckInBackground(lastCheck: lastBackgroundCheck, now: Date()) else { return }
            checkQueue.requestProbe()
            serveQueuedChecks()
        }

        static func shouldCheckInBackground(lastCheck: Date?, now: Date) -> Bool {
            guard let lastCheck else { return true }
            return now.throttleElapsed(since: lastCheck) >= 3600
        }

        /// Only called by `serveQueuedChecks`, when Sparkle is free.
        private func beginBackgroundCheck(_ updater: SPUUpdater) {
            lastBackgroundCheck = Date()
            isChecking = true
            statusMessage = "Recherche de mises à jour…"
            SupportDiagnostics.shared.record(.updateCheckStarted, component: .updates, values: [.userChoice: .flag(false)])
            // A probe ends its session at once. A background *update* session would stay open with
            // the item it found, block every later check, and make the next click install that
            // older item even after newer releases were published (T-053).
            updater.checkForUpdateInformation()
        }

        /// Error used to refuse Sparkle's scheduled background update sessions; a probe replaces them.
        nonisolated static let heldSessionRefusalDomain = "ai.goalong.updates.probe-instead"

        /// Sparkle may run user-initiated checks and probes. Its scheduled background update check
        /// would hold a quiet session open (gentle reminders) and freeze the found version: refused.
        nonisolated static func sparkleMayRun(_ check: SPUUpdateCheck, persoOwnsRelaunch: Bool = false) -> Bool {
            check != .updatesInBackground && !persoOwnsRelaunch
        }

        nonisolated static func isHeldSessionRefusal(_ error: (any Error)?) -> Bool {
            (error as NSError?)?.domain == heldSessionRefusalDomain
        }

        /// A refused scheduled session read nothing: it must not delay the next probe (T-053 B1).
        nonisolated static func cycleCountsAsBackgroundCheck(error: (any Error)?) -> Bool {
            !isHeldSessionRefusal(error)
        }

        func checkForUpdates() {
            if !hasStarted { start() }
            guard let updater = updaterController?.updater, isConfigured else {
                let alert = NSAlert()
                alert.messageText = "Mises à jour indisponibles dans cette version"
                alert.informativeText = statusMessage
                alert.addButton(withTitle: "Voir les versions")
                alert.addButton(withTitle: "Annuler")
                NSApplication.shared.activate(ignoringOtherApps: true)
                if alert.runInSight() == .alertFirstButtonReturn { openRollingReleasePage() }
                return
            }

            updateWindows.beginExplicitPresentation()
            switch presentationState.requestUpdateCheck(hasActiveSession: updater.sessionInProgress) {
            case .present:
                presentReadyUpdate()
            case .wait:
                isChecking = true
                statusMessage = "Fin de la vérification en cours…"
            case .check:
                startUserInitiatedCheck()
            }
        }

        func showAvailableUpdate() {
            guard let availableVersion = presentationState.availableVersion else {
                checkForUpdates()
                return
            }
            guard let updater = updaterController?.updater else { return }

            updateWindows.beginExplicitPresentation()
            switch presentationState.requestAvailableUpdate(hasActiveSession: updater.sessionInProgress) {
            case .present:
                presentReadyUpdate()
            case .wait:
                statusMessage = "Préparation de \(ProductIdentity.displayName) \(availableVersion)…"
            case .check:
                // Fresh user-initiated check: Sparkle reads the feed now and offers its newest item.
                statusMessage = "Préparation de \(ProductIdentity.displayName) \(availableVersion)…"
                startUserInitiatedCheck()
            }
        }

        func openRollingReleasePage() {
            GoalongWorkspaceOpenPolicy.open(
                ProductIdentity.rollingReleasePageURL,
                purpose: .updatePage
            )
        }

        func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
            guard let updater = updaterController?.updater else { return }
            updater.automaticallyChecksForUpdates = enabled
            lastBackgroundCheck = nil
            automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
            statusMessage = automaticallyChecksForUpdates
                ? "Vérification automatique activée."
                : "Vérification automatique désactivée."
            SupportDiagnostics.shared.record(.updateChanged, component: .updates,
                values: [.automaticChecks: .flag(automaticallyChecksForUpdates)])
            if automaticallyChecksForUpdates { refreshAvailableUpdate() }
        }

        private func markDetected(_ item: SUAppcastItem) {
            presentationState.recordDetected(version: item.displayVersionString)
            // A probe has no user driver, so `markReady` never runs for it (T-053 C2).
            statusMessage = "\(ProductIdentity.displayName) \(item.displayVersionString) est disponible."
        }

        /// Sparkle's user driver calls this; scheduled sessions are refused and probes have no user
        /// driver, so in practice it is a user-initiated check that Sparkle shows (T-053). A click still
        /// queued is served when the cycle ends (`serveQueuedChecks`), never on the next run loop.
        private func markReady(_ item: SUAppcastItem) {
            presentationState.recordReady(version: item.displayVersionString)
            isChecking = false
            userAttendedCurrentUpdate = false
            statusMessage = "\(ProductIdentity.displayName) \(item.displayVersionString) est disponible."
        }

        private func startUserInitiatedCheck() {
            guard let updater = updaterController?.updater else {
                presentationState.cancelPendingRequest()
                return
            }
            guard !updater.sessionInProgress, updater.canCheckForUpdates else {
                // Sparkle is still busy (for example rescheduling): keep the click; it is served
                // once Sparkle is free (`serveQueuedChecks`), never dropped (T-053 C1, C3).
                isChecking = true
                statusMessage = "Fin de la vérification en cours…"
                return
            }

            updateWindows.beginExplicitPresentation()
            NSApplication.shared.activate(ignoringOtherApps: true)
            isChecking = true
            statusMessage = "Recherche de mises à jour…"
            SupportDiagnostics.shared.record(.updateCheckStarted, component: .updates, values: [.userChoice: .flag(true)])
            updater.checkForUpdates()
        }

        private func resumePendingRequest() {
            guard let pendingRequest = presentationState.pendingRequest else { return }

            switch pendingRequest {
            case .presentAvailableUpdate, .checkForUpdates:
                // Both clicks read the feed again, so they reach the newest published release.
                startUserInitiatedCheck()
            }
        }

        private func presentReadyUpdate() {
            guard let updater = updaterController?.updater else {
                presentationState.cancelPendingRequest()
                return
            }

            guard presentationState.isReady, updater.sessionInProgress else {
                presentationState.recordSessionFinished()
                serveQueuedChecks()
                return
            }

            updateWindows.beginExplicitPresentation()
            NSApplication.shared.activate(ignoringOtherApps: true)
            updater.checkForUpdates()
        }

        private func markUpToDate() {
            presentationState.recordNoUpdate()
            isChecking = false
            statusMessage = persoNotice ?? "\(ProductIdentity.displayName) est à jour."
            recordCheckResult(.upToDate)
        }

        /// `foundVersion` is the version Sparkle just found; it wins over a stale ready version.
        nonisolated static func checkResultValues(result: SupportState, foundVersion: String?, availableVersion: String?,
                                      error: (any Error)? = nil) -> [SupportKey: SupportValue] {
            var values: [SupportKey: SupportValue] = [.updateResult: .state(result)]
            if let version = foundVersion ?? availableVersion, SupportSymbol.isSafe(version, for: .availableVersion) {
                values[.availableVersion] = .symbol(version)
            }
            if let error { values.merge(SupportDiagnostics.errorValues(error)) { _, new in new } }
            return values
        }

        private func recordCheckResult(_ result: SupportState, foundVersion: String? = nil, error: (any Error)? = nil) {
            lastCheckResult = result
            let now = Date()
            lastCheckedAt = now
            GoalongDefaults.standard.set(now, forKey: Self.lastCheckedKey)
            let values = Self.checkResultValues(result: result, foundVersion: foundVersion,
                                                availableVersion: presentationState.availableVersion, error: error)
            SupportDiagnostics.shared.record(.updateCheckFinished, component: .updates,
                                             level: result == .failed ? .warning : .info, values: values)
        }

        /// Plain-language cause for the most common update failures; codes stay in the journal.
        /// The numeric code stays in the support log (`recordCheckResult`), never in the sentence.
        nonisolated static var unknownErrorSummary: String { tu("erreur inconnue ; réessayez plus tard") }

        nonisolated static var diskFullSummary: String { tu("le disque est plein ; libérez de l’espace puis réessayez") }
        nonisolated static var cannotWriteSummary: String { tu("la mise à jour n’a pas pu être écrite sur le disque ; vérifiez l’espace libre puis réessayez") }

        /// Below this much free space an install or unpack failure is reported as a full disk: Sparkle's
        /// installer runs in another process and often reports a bare installation error without ENOSPC.
        static let lowDiskBytes: Int64 = 500_000_000

        static func errorSummary(_ error: any Error, freeBytes: () -> Int64? = { StorageHealth.availableBytes() }) -> String {
            let error = error as NSError
            // Sparkle wraps a full disk (download, unpacking, temporary folder) in its own codes.
            if StorageHealth.failureKind(for: error) == .diskFull { return diskFullSummary }
            if error.domain == NSURLErrorDomain {
                switch error.code {
                case NSURLErrorCannotWriteToFile, NSURLErrorCannotCreateFile: return cannotWriteSummary
                case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                    return "pas de connexion Internet"
                case NSURLErrorTimedOut: return "le serveur n’a pas répondu à temps"
                case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorCannotConnectToHost:
                    return "le serveur des mises à jour est injoignable"
                default: return tu("problème de réseau ; réessayez plus tard")
                }
            }
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSURLErrorDomain {
                return errorSummary(underlying, freeBytes: freeBytes)
            }
            if error.domain == SUSparkleErrorDomain {
                switch Int32(error.code) {
                case SUError.appcastError.rawValue, SUError.appcastParseError.rawValue:
                    return "la liste des versions est illisible"
                case SUError.signatureError.rawValue, SUError.validationError.rawValue:
                    return "la signature de la mise à jour n’a pas pu être vérifiée ; rien n’a été installé"
                case SUError.downloadError.rawValue, SUError.unarchivingError.rawValue, SUError.installationError.rawValue:
                    if let free = freeBytes(), free < lowDiskBytes { return diskFullSummary }
                    if Int32(error.code) == SUError.installationError.rawValue {
                        return "l’installation n’a pas abouti ; la version actuelle est conservée"
                    }
                    return Int32(error.code) == SUError.downloadError.rawValue ? "le téléchargement a échoué" : "la mise à jour n’a pas pu être décompressée"
                case SUError.installationCanceledError.rawValue:
                    return "l’installation n’a pas abouti ; la version actuelle est conservée"
                case SUError.runningFromDiskImageError.rawValue:
                    return tu("Goalong est ouvert depuis l’image disque ; glissez-le d’abord dans Applications")
                case SUError.installationWriteNoPermissionError.rawValue:
                    return "macOS n’autorise pas Goalong à remplacer l’app dans Applications"
                default: return Self.unknownErrorSummary
                }
            }
            return Self.unknownErrorSummary
        }

        static func isNoUpdateResult(_ error: any Error) -> Bool {
            let error = error as NSError
            return error.domain == SUSparkleErrorDomain && error.code == Int(SUError.noUpdateError.rawValue)
        }

        static let releasePublicEDKey = "unzWUzbW9prJnXXU9IU3WiXeutTek3kRah73Y8dh/LA="
        static let releaseFeedURL = "https://github.com/blancmathis/goalong-history/releases/download/latest-main/community-appcast.xml"

        private static func hasValidSparkleConfiguration(in bundle: Bundle) -> Bool {
            hasValidSparkleConfiguration(info: bundle.infoDictionary ?? [:], isApp: bundle.bundleURL.pathExtension == "app")
        }

        static func hasValidSparkleConfiguration(info: [String: Any], isApp: Bool) -> Bool {
            guard isApp, info["GoalongDevelopmentBuild"] as? Bool != true,
                  info["SUFeedURL"] as? String == releaseFeedURL,
                  let key = info["SUPublicEDKey"] as? String,
                  key == releasePublicEDKey,
                  info["SUSignedFeedFailureExpirationInterval"] as? Int == 0,
                  info["SURequireSignedFeed"] as? Bool == true,
                  info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
                  info["SUAllowsAutomaticUpdates"] as? Bool == false,
                  info["SUEnableSystemProfiling"] as? Bool == false else { return false }
            return true
        }

    }

    extension SoftwareUpdateManager: SPUUpdaterDelegate {
        func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
            var values: [SupportKey: SupportValue] = [.state: .state(.relaunchPrepared), .version: .symbol(currentVersion)]
            if let version = presentationState.availableVersion, SupportSymbol.isSafe(version, for: .availableVersion) {
                values[.availableVersion] = .symbol(version)
            }
            SupportDiagnostics.shared.record(.updateChanged, component: .updates, values: values)
            Self.sparkleWillRelaunch(&relaunchOwnership, files: GoalongGuardFiles.standard)
        }

        func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
            // Every cycle, refused or not, ends with `didFinishUpdateCycle` (`SPUUpdater.m:817-853`).
            checkQueue.cycleWillStart()
            guard Self.sparkleMayRun(updateCheck, persoOwnsRelaunch: persoOwnsRelaunch) else {
                throw NSError(domain: Self.heldSessionRefusalDomain, code: 1)
            }
        }

        func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
            // « No update » also lands here: never end a perso swap's state or lease.
            Self.sparkleDidAbort(&relaunchOwnership, files: GoalongGuardFiles.standard)
            if !Self.isNoUpdateResult(error), !Self.isHeldSessionRefusal(error) {
                SupportDiagnostics.shared.failure(error, component: .updates)
            }
        }

        /// Releases: nil, Sparkle picks as always. A `make perso` build installs a newer release only when it
        /// contains the perso commit (`PersoReleaseGate`); otherwise, or while unsure, it reports no update.
        /// Sparkle never offers an older build, so the perso build is never downgraded either.
        func bestValidUpdate(in appcast: SUAppcast, for updater: SPUUpdater) -> SUAppcastItem? {
            guard let checker = persoChecker else { return nil }
            let comparator = SUStandardVersionComparator.default
            let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            let newest = appcast.items
                .filter { comparator.compareVersion(installed, toVersion: $0.versionString) == .orderedAscending }
                .max { comparator.compareVersion($0.versionString, toVersion: $1.versionString) == .orderedAscending }
            guard let newest else {
                persoNotice = nil
                return nil
            }
            switch checker.decide(tag: PersoReleaseGate.releaseTag(enclosure: newest.fileURL),
                                  version: newest.displayVersionString) {
            case .install:
                persoNotice = nil
                return nil
            case .skip(let notice):
                persoNotice = notice
                return SUAppcastItem.empty()
            }
        }

        /// A finished GitHub check: probe again at once, so a release that contains the commit is offered
        /// now and a final "ignorée" reason replaces "en cours". No loop: the checker caches final answers
        /// and retries an unknown one at most every `PersoReleaseChecker.retryInterval`.
        private func persoVerdictArrived(_ verdict: PersoReleaseVerdict) {
            if verdict == .contains { persoNotice = nil }
            guard automaticallyChecksForUpdates, presentationState.availableVersion == nil else { return }
            lastBackgroundCheck = nil
            checkQueue.requestProbe()
            serveQueuedChecks()
        }

        func feedURLString(for updater: SPUUpdater) -> String? {
            // Ignore any obsolete user-default feed override from pre-Community builds.
            Self.releaseFeedURL
        }

        func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
            // Sparkle finds the appcast item before its standard user driver has prepared the
            // install alert. Remember the version here, but do not expose a clickable badge yet.
            markDetected(item)
            recordCheckResult(.updateAvailable, foundVersion: item.displayVersionString)
        }

        func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
            markUpToDate()
        }

        func updater(
            _ updater: SPUUpdater,
            userDidMake choice: SPUUserUpdateChoice,
            forUpdate updateItem: SUAppcastItem,
            state: SPUUserUpdateState
        ) {
            let recorded: SupportState
            switch choice {
            case .install: recorded = .install
            case .skip: recorded = .skip
            case .dismiss: recorded = .later
            @unknown default: recorded = .unknown
            }
            SupportDiagnostics.shared.record(.updateChoice, component: .updates, values: [.userChoice: .state(recorded)])
            // Its installer keeps running and installs on quit, after the session ended (bugs-mise-a-jour-05).
            if choice == .dismiss, state.stage == .installing { relaunchOwnership.sparkleDeferredInstall() }
            if choice == .skip {
                // Sparkle will intentionally stop offering this build. Remove the dashboard badge
                // at the same time so it never advertises a version the updater will now ignore.
                presentationState.clear()
                statusMessage = "\(ProductIdentity.displayName) \(updateItem.displayVersionString) a été ignorée."
            }
        }

        func updater(
            _ updater: SPUUpdater,
            didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
            error: (any Error)?
        ) {
            isChecking = false
            let refused = Self.isHeldSessionRefusal(error)
            if Self.cycleCountsAsBackgroundCheck(error: error) { lastBackgroundCheck = Date() }
            // Sparkle is already free here (`SPUUpdater.m:824-825`, `:877-878`) and lets a new session
            // start from this callback (`:829-830`, `:887-888`). A refused hourly session becomes a
            // probe; a click queued behind a probe resumes now, once.
            defer {
                checkQueue.cycleDidFinish(refused: refused)
                serveQueuedChecks()
            }
            if refused { return }
            if let error, !Self.isNoUpdateResult(error) {
                let hadPendingRequest = presentationState.hasPendingRequest
                presentationState.cancelPendingRequest()
                statusMessage = tu("La vérification n’a pas abouti : \(Self.errorSummary(error)). Votre version actuelle continue de fonctionner.")
                recordCheckResult(.failed, error: error)
                if hadPendingRequest && updateCheck != .updates {
                    // A click that was queued behind a background check must still get a visible
                    // result on a network/signature failure, without interrupting passive checks.
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        let alert = NSAlert()
                        alert.messageText = "Impossible de vérifier les mises à jour"
                        alert.informativeText = self.statusMessage
                        alert.addButton(withTitle: "Réessayer")
                        alert.addButton(withTitle: "Annuler")
                        NSApplication.shared.activate(ignoringOtherApps: true)
                        if alert.runInSight() == .alertFirstButtonReturn { self.checkForUpdates() }
                    }
                }
                return
            }

            guard presentationState.hasPendingRequest else { return }

            if updateCheck == .updates {
                // A directly initiated check has now produced its native Sparkle result. No queued
                // action remains even when the result was "up to date" rather than an update alert.
                presentationState.cancelPendingRequest()
            }
            // Otherwise the click queued behind a probe is resumed by the deferred serve above.
        }
    }

    extension SoftwareUpdateManager: @preconcurrency SPUStandardUserDriverDelegate {
        var supportsGentleScheduledUpdateReminders: Bool { true }

        func standardUserDriverShouldHandleShowingScheduledUpdate(
            _ update: SUAppcastItem,
            andInImmediateFocus immediateFocus: Bool
        ) -> Bool {
            // Background checks stay quiet; the dashboard indicator is the reminder. Explicit user
            // checks still use Sparkle's complete standard release-notes and installation flow.
            false
        }

        func standardUserDriverWillHandleShowingUpdate(
            _ handleShowingUpdate: Bool,
            forUpdate update: SUAppcastItem,
            state: SPUUserUpdateState
        ) {
            if handleShowingUpdate {
                // User-initiated checks are already being presented by Sparkle. Record the same
                // availability without trying to focus the alert a second time.
                updateWindows.beginExplicitPresentation()
            }
            markReady(update)
        }

        func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
            userAttendedCurrentUpdate = true
            presentationState.recordUserAttention()
            isChecking = false
        }

        func standardUserDriverAllowsMinimizableStatusWindow() -> Bool { false }

        func standardUserDriverWillFinishUpdateSession() {
            updateWindows.finish()
            isChecking = false
            presentationState.recordSessionFinished()
            guard userAttendedCurrentUpdate else { return }
            userAttendedCurrentUpdate = false
            if let availableVersion = presentationState.availableVersion {
                statusMessage = "\(ProductIdentity.displayName) \(availableVersion) reste disponible."
            }
        }
    }
#endif
