#if os(macOS)
import AppKit
import Carbon
import ApplicationServices
import Darwin
import Foundation
import LocalHistoryCore

/// An atomic view taken by the main-owned workspace bridge. Readers receive no
/// NSRunningApplication and never need to synchronize with the main queue.
struct ForegroundAXApplication: Equatable {
    let processIdentifier: pid_t
    let localizedName: String?
    let bundleIdentifier: String?
    let instanceStartedAt: Date?
    let isTerminated: Bool
    let regular: Bool

    init(_ application: NSRunningApplication) {
        processIdentifier = application.processIdentifier
        let facts = LaunchFacts.of(application, pid: processIdentifier)
        localizedName = facts.name
        bundleIdentifier = facts.bundleIdentifier
        instanceStartedAt = facts.launchDate
        isTerminated = application.isTerminated
        regular = application.activationPolicy == .regular
    }

    init(pid: pid_t, name: String, bundleIdentifier: String?, instanceStartedAt: Date? = nil,
         isTerminated: Bool = false, regular: Bool = true) {
        self.processIdentifier = pid
        self.localizedName = name
        self.bundleIdentifier = bundleIdentifier
        self.instanceStartedAt = instanceStartedAt
        self.isTerminated = isTerminated
        self.regular = regular
    }

    /// Name, bundle and launch date never change once an app has launched, but each new NSRunningApplication asks
    /// LaunchServices again (up to 158 ms on the main thread). Kept per process instance: the kernel's start time and
    /// executable name tell a reused pid or an exec. State that changes (terminated, policy) is always read live.
    private struct LaunchFacts {
        let name: String?, bundleIdentifier: String?, launchDate: Date?
        private struct Instance: Hashable { let pid: pid_t; let seconds, microseconds: UInt64; let executable: Data }
        private static let lock = NSLock()
        private static var known: [Instance: LaunchFacts] = [:]

        static func of(_ application: NSRunningApplication, pid: pid_t) -> LaunchFacts {
            let instance = kernelInstance(pid)
            if let instance {
                lock.lock(); defer { lock.unlock() }
                if let facts = known[instance] { return facts }
            }
            let facts = LaunchFacts(name: application.localizedName, bundleIdentifier: application.bundleIdentifier,
                                    launchDate: application.launchDate)
            if let instance, application.isFinishedLaunching, facts.name != nil, facts.bundleIdentifier != nil, facts.launchDate != nil {
                lock.lock(); defer { lock.unlock() }
                if known.count >= 64 { known.removeAll() }
                known[instance] = facts
            }
            return facts
        }

        private static func kernelInstance(_ pid: pid_t) -> Instance? {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            return Instance(pid: pid, seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec,
                            executable: withUnsafeBytes(of: info.pbi_comm) { Data($0) })
        }
    }
}

struct ContextReadParameters {
    let foregroundApplication: ForegroundAXApplication?
    let applications: [pid_t: ForegroundAXApplication]
    let config: RecorderConfig
    let accessibilityAvailable: Bool
    let blockingAXTrusted: Bool
    let sessionAvailable: Bool
    let idleSeconds: TimeInterval
    let privacy: GoalongPrivacyPolicy
    let pauseRevision: String?
    var secureInputEnabled: Bool = false
    var permissionRevision: UInt64 = 0
    /// Explicit blocking rules only. The history reader never uses this field.
    var blockingKeywords: [String] = []
    /// T-060 L4: window-title conditions of active lists, by bundle id. Only these apps get their title read.
    var blockingWindowTitleFilters: [String: [BlockWindowTitleFilter]] = [:]

    func hasSameAuthority(as other: Self) -> Bool {
        foregroundApplication == other.foregroundApplication && config == other.config
            && accessibilityAvailable == other.accessibilityAvailable
            && blockingAXTrusted == other.blockingAXTrusted
            && sessionAvailable == other.sessionAvailable
            && secureInputEnabled == other.secureInputEnabled
            && privacy == other.privacy && pauseRevision == other.pauseRevision
            && permissionRevision == other.permissionRevision
    }
}

extension ContextReadParameters {
    /// A private window seen by the blocking lane becomes a suppressed history entry, with no history read,
    /// unless the member opted in to private windows: then history reads it through its own path.
    func blockingPrivateApp(for observation: BlockingObservation?) -> AppSnapshot? {
        guard let observation, observation.privateWindow,
              privacy.applying(to: config).suppressesPrivateWindow(detected: true) else { return nil }
        let known = applications[observation.pid]
            ?? (foregroundApplication?.processIdentifier == observation.pid ? foregroundApplication : nil)
        let name = known?.localizedName.flatMap { StringSanitizer.clean($0, maxLength: 256) } ?? observation.bundleIdentifier
        return AppSnapshot(name: name, bundleIdentifier: observation.bundleIdentifier, processIdentifier: observation.pid)
    }
}

/// All effects of a context read are values applied by the facade continuation.
struct ContextReadResult {
    let snapshot: ContextSnapshot?
    let privateWindowUpdate: Bool?
    let provedExternalAX: Bool
    let discoveredBrowser: AppSnapshot?
    var boundary: AXReadBoundary? = nil
}

/// Internal evidence, never encoded into history. Retains equality identities;
/// a title, PID or CFHash is not used as the identity of a window.
final class AXReadBoundary: Equatable {
    private let window: AXUIElement
    private let pid: pid_t
    init(window: AXUIElement, pid: pid_t) { self.window = window; self.pid = pid }
    static func == (lhs: AXReadBoundary, rhs: AXReadBoundary) -> Bool {
        lhs.pid == rhs.pid && CFEqual(lhs.window, rhs.window)
    }
    func matchesFocusedWindow(allowMainWindow: Bool = false) -> Bool {
        let app = AXAccess.application(pid)
        guard let current = AXReader.focusedWindow(for: app)
            ?? (allowMainWindow ? AXReader.element(app, attribute: kAXMainWindowAttribute as CFString) : nil) else { return false }
        return CFEqual(window, current)
    }
}

struct AXContextEvidence {
    let snapshot: ContextSnapshot
    let boundary: AXReadBoundary?
}

struct AXInputRead {
    let suppression: SuppressionReason?
    let element: ElementSnapshot?
}
#endif
