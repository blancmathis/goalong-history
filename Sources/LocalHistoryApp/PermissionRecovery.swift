import AppleScreenTime
#if os(macOS)
    import AppKit
    import Foundation
    import GoalongGuardCore
    import SwiftUI

    /// Recovery never changes TCC, code signatures, saved consent, or recording choices.
    /// LaunchServices relaunches only this exact bundle; the new process waits for
    /// the old one to flush and exit before opening any history stores.
    enum PermissionRecovery {
        static let parentArgument = "--permission-recovery-parent"
        static let parentLaunchArgument = "--permission-recovery-parent-launched"

        enum ParentState: Equatable { case notRequested, ready, waiting, invalid }

        static func parentState(arguments: [String], currentPID: Int32, bundleURL: URL,
                                lookup: (Int32) -> (URL, Date?)?) -> ParentState {
            guard let index = arguments.firstIndex(of: parentArgument) else { return .notRequested }
            guard arguments.indices.contains(index + 1),
                  let pid = Int32(arguments[index + 1]), pid > 1, pid != currentPID,
                  let launchIndex = arguments.firstIndex(of: parentLaunchArgument),
                  arguments.indices.contains(launchIndex + 1),
                  let launched = TimeInterval(arguments[launchIndex + 1]), launched.isFinite else { return .invalid }
            guard let (parentURL, launchDate) = lookup(pid) else { return .ready }
            guard parentURL.standardizedFileURL == bundleURL.standardizedFileURL,
                  let launchDate,
                  abs(launchDate.timeIntervalSince1970 - launched) < 0.01 else { return .invalid }
            return .waiting
        }

        @MainActor static func launchWhenParentHasExited(_ start: @escaping @MainActor () -> Void) {
            let deadline = Date().addingTimeInterval(20)
            func check() {
                let state = parentState(arguments: CommandLine.arguments,
                                        currentPID: ProcessInfo.processInfo.processIdentifier,
                                        bundleURL: Bundle.main.bundleURL) { pid in
                    guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
                          let url = app.bundleURL else { return nil }
                    return (url, app.launchDate)
                }
                switch state {
                case .notRequested, .ready: start()
                case .waiting where Date() < deadline:
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { check() }
                case .waiting, .invalid:
                    // Never kill a process or open the same stores concurrently.
                    NSApplication.shared.terminate(nil)
                }
            }
            check()
        }

        static let completedArgument = "--permission-recovery-complete"
        private static let returnKey = "goalong.permissions.returnToSetup.v2"
        @MainActor static var resumedCapability: GoalongCapability?
        @MainActor private static var relaunch: PermissionRelaunchHandshake?
        @MainActor static var isRestarting: Bool { relaunch != nil }

        static func rememberSetup(_ capability: GoalongCapability, defaults: UserDefaults = GoalongDefaults.standard, now: Date = Date()) {
            guard [.localComputerHistory, .appleScreenTime, .aiConversations].contains(capability) else { return }
            defaults.set(["capability": capability.rawValue, "expires": now.addingTimeInterval(600).timeIntervalSince1970], forKey: returnKey)
        }

        static func pendingSetup(defaults: UserDefaults = GoalongDefaults.standard, now: Date = Date()) -> GoalongCapability? {
            guard let value = defaults.dictionary(forKey: returnKey),
                  let raw = value["capability"] as? String, let capability = GoalongCapability(rawValue: raw),
                  [.localComputerHistory, .appleScreenTime, .aiConversations].contains(capability),
                  let expiry = value["expires"] as? Double, expiry.isFinite,
                  expiry > now.timeIntervalSince1970, expiry <= now.addingTimeInterval(600).timeIntervalSince1970 else { return nil }
            return capability
        }

        static func clearSetup(defaults: UserDefaults = GoalongDefaults.standard) { defaults.removeObject(forKey: returnKey) }

        @MainActor static func consumeSetupReturn() -> Bool {
            resumedCapability = pendingSetup()
            clearSetup()
            return resumedCapability != nil
        }

        /// Where a resumed setup reopens: the Recording pane hosts the activation toggle of all three resumable sources.
        static func resumeDestination(for capability: GoalongCapability) -> (section: DashboardSection, pane: SettingsPane)? {
            switch capability {
            case .localComputerHistory, .appleScreenTime, .aiConversations: return (.settings, .recording)
            default: return nil
            }
        }

        /// A resumed capability that no toggle claimed in time must not open its sheet out of context later.
        @MainActor static func expireResumedCapability(after delay: TimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { resumedCapability = nil }
        }

        @MainActor static func takeSetupReturn(for capability: GoalongCapability) -> Bool {
            guard resumedCapability == capability else { return false }
            resumedCapability = nil
            return true
        }

        static func shouldAssistSettingsQuit(senderBundleID: String?, pendingSetup: Bool, alreadyRestarting: Bool) -> Bool {
            pendingSetup && !alreadyRestarting && senderBundleID == "com.apple.systempreferences"
        }

        @MainActor static func prepareRelaunch(permission: SourceAccessStatus? = nil, completion: @escaping (String?) -> Void) {
            guard relaunch == nil else { completion("Goalong prépare déjà sa relance."); return }
            let handshake = PermissionRelaunchHandshake()
            relaunch = handshake
            handshake.start { error in
                if error != nil { relaunch = nil }
                else if let permission {
                    PermissionRecoveryLedger.record(.relaunchPrepared, for: permission)
                } else {
                    PermissionRecoveryLedger.recordRelaunchForOpenedPermissions()
                }
                completion(error)
            }
        }

        @MainActor static func restart(permission: SourceAccessStatus? = nil, completion: @escaping (String?) -> Void) {
            prepareRelaunch(permission: permission) { error in
                completion(error)
                guard error == nil else { return }
                AppDelegate.terminateFromRunLoop() // its completion may run in a main-queue block (2026-11-22)
            }
        }
    }

    /// The parent stays alive until its bundled, fixed-purpose helper is listening for its exit.
    /// Failure cancels only that owned helper, not Goalong or another application.
    @MainActor private final class PermissionRelaunchHandshake {
        private var process: Process?
        private var pipe: Pipe?
        private var timeout: DispatchWorkItem?
        private var finished = false
        private var received = Data()

        func start(completion: @escaping (String?) -> Void) {
            let bundle = Bundle.main
            let helper = bundle.bundleURL.resolvingSymlinksInPath().appendingPathComponent("Contents/MacOS/goalong-relauncher")
            guard bundle.bundleURL.pathExtension == "app", bundle.bundleIdentifier == ProductIdentity.bundleIdentifier,
                  helper.resolvingSymlinksInPath() == helper.standardizedFileURL,
                  FileManager.default.isExecutableFile(atPath: helper.path),
                  let launched = NSRunningApplication.current.launchDate else {
                completion(tu("Le composant de relance est indisponible. Goalong est resté ouvert ; installez la dernière mise à jour puis réessayez."))
                return
            }
            // The relauncher reopens Goalong: the guard waits for it while it lives (spec K §8).
            GoalongGuardFiles.writeLease(GuardLease.permissionRestart, seconds: 60)
            let child = Process()
            child.executableURL = helper
            child.arguments = ["--parent", String(ProcessInfo.processInfo.processIdentifier),
                               "--launched", String(launched.timeIntervalSince1970)]
            let inherited = ProcessInfo.processInfo.environment
            child.environment = inherited.filter { ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE"].contains($0.key) }
            child.standardInput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            let output = Pipe()
            child.standardOutput = output
            pipe = output; process = child
            output.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let bytes = handle.availableData
                DispatchQueue.main.async {
                    guard let self, !self.finished else { return }
                    self.received.append(bytes)
                    if self.received == Data("READY\n".utf8) {
                        self.finish(error: nil, completion: completion)
                    } else if bytes.isEmpty || self.received.count > 32 {
                        self.finish(error: tu("La relance n’a pas pu être préparée. Goalong est resté ouvert. Réessayez."), completion: completion)
                    }
                }
            }
            let deadline = DispatchWorkItem { [weak self] in
                self?.finish(error: tu("Le composant de relance n’a pas répondu. Goalong est resté ouvert. Réessayez."), completion: completion)
            }
            timeout = deadline
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: deadline)
            do { try child.run() }
            catch {
                // The cause goes to the support log; the alert stays French and free of file names.
                SupportDiagnostics.shared.failure(error, component: .permissions)
                finish(error: tu("La relance n’a pas pu être préparée. Goalong est resté ouvert. Réessayez."), completion: completion)
            }
        }

        private func finish(error: String?, completion: (String?) -> Void) {
            guard !finished else { return }
            finished = true
            timeout?.cancel(); timeout = nil
            pipe?.fileHandleForReading.readabilityHandler = nil
            if error != nil, let process, process.isRunning { process.terminate() }
            if error != nil { GoalongGuardFiles.standard.removeLease() }
            completion(error)
        }
    }
#endif
