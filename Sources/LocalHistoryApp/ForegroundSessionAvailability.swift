#if os(macOS)
import AppKit
import Carbon
import CoreGraphics

/// Read-only state. No screen pixels, camera, microphone or extra permission.
/// Notifications provide immediate cutoffs; a fresh query also covers launch
/// while locked and missed notifications. An unavailable session fails closed.
enum ForegroundSessionAvailability {
    static func permitsCapture(session: [String: Any]?, hasAwakeDisplay: Bool) -> Bool {
        guard let session, hasAwakeDisplay,
              (session[kCGSessionOnConsoleKey as String] as? Bool) == true,
              (session[kCGSessionLoginDoneKey as String] as? Bool) == true else { return false }
        // Supplemental WindowServer lock state; the notification gate remains
        // independent because this dictionary key is not an API guarantee.
        return (session["CGSSessionScreenIsLocked"] as? Bool) != true
    }

    /// On the main thread: the last answer while it was « open », checked again in the background (R6). Anywhere
    /// else, and whenever the last answer is not « open »: read live.
    static func isAvailable() -> Bool { cache.isAvailable() }

    static let cache: ForegroundSessionCache = {
        let value = ForegroundSessionCache(read: readNow)
        value.followSystem()
        return value
    }()

    /// Asks the window server: 102 to 514 ms on a loaded Mac.
    static func readNow() -> Bool {
        var displays = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return false }
        let awake = displays.prefix(Int(count)).contains { CGDisplayIsActive($0) != 0 && CGDisplayIsAsleep($0) == 0 }
        return permitsCapture(session: CGSessionCopyCurrentDictionary() as? [String: Any], hasAwakeDisplay: awake)
    }
}

extension Notification.Name {
    /// Posted on the main thread when a background check finds the session closed and no notification had said it.
    static let goalongSessionFoundClosed = Notification.Name("goalong.session.found-closed")
}

/// R6: each poll (0.75 s) asked the window server on the main thread. Only « open » is remembered, and never longer
/// than its doubts:
/// - a lock, a display sleep or a change of user forgets it at once, and for `settle` seconds every answer is live;
/// - a closed session is never remembered: the return is seen as soon as before;
/// - the main thread's answer starts a background check when it is older than `maximumAge`;
/// - off the main thread every answer is live: the capture worker asks before and after each read, so a lock without
///   a notification never lets a capture through.
final class ForegroundSessionCache {
    static let maximumAge: TimeInterval = 1, settle: TimeInterval = 5
    private let read: () -> Bool
    private let uptime: () -> TimeInterval
    private let isMain: () -> Bool
    private let worker: (@escaping () -> Void) -> Void
    private let onFoundClosed: () -> Void
    private let lock = NSLock()
    /// Uptime of the last live answer « open »; nil = closed or unknown.
    private var openAt: TimeInterval?
    private var liveUntil: TimeInterval = 0
    private var changes = 0
    private var checking = false
    private var observer: SessionChangeObserver?

    init(read: @escaping () -> Bool,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         isMain: @escaping () -> Bool = { Thread.isMainThread },
         worker: @escaping (@escaping () -> Void) -> Void = ForegroundSessionCache.background(),
         onFoundClosed: @escaping () -> Void = ForegroundSessionCache.postFoundClosed) {
        self.read = read; self.uptime = uptime; self.isMain = isMain
        self.worker = worker; self.onFoundClosed = onFoundClosed
    }

    static func background() -> (@escaping () -> Void) -> Void {
        let queue = DispatchQueue(label: "Goalong.SessionState", qos: .userInitiated)
        return { queue.async(execute: $0) }
    }
    static func postFoundClosed() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: .goalongSessionFoundClosed, object: nil) }
    }

    func isAvailable() -> Bool {
        guard isMain() else { return readLive() }
        let now = uptime()
        lock.lock()
        guard let openAt, now >= openAt, now >= liveUntil else { lock.unlock(); return readLive() }
        let due = now - openAt >= Self.maximumAge && !checking
        if due { checking = true }
        lock.unlock()
        if due {
            worker { [weak self] in
                guard let self else { return }
                _ = self.readLive()
                self.lock.lock(); self.checking = false; self.lock.unlock()
            }
        }
        return true
    }

    /// The system says that something changed: nothing remembered holds.
    func forget() {
        let now = uptime()
        lock.lock(); defer { lock.unlock() }
        changes += 1; openAt = nil; liveUntil = now + Self.settle
    }

    private func readLive() -> Bool {
        lock.lock(); let before = changes; lock.unlock()
        let open = read()
        let now = uptime()
        lock.lock()
        let wasOpen = openAt != nil
        // A change during the read: this answer may be older than it, so it is not remembered.
        if !open { openAt = nil } else if changes == before { openAt = now }
        lock.unlock()
        if wasOpen, !open { onFoundClosed() }
        return open
    }

    func followSystem() {
        guard observer == nil else { return }
        observer = SessionChangeObserver { [weak self] in self?.forget() }
    }
}

/// Every notification that can close or open the session. Delivered at once, even while Goalong is not active.
private final class SessionChangeObserver: NSObject {
    private let onChange: () -> Void
    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        super.init()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(changed), name: Notification.Name(name),
                                                                object: nil, suspensionBehavior: .deliverImmediately)
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
    }
    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    @objc private func changed() { onChange() }
}

/// Host state that can close capture: screen lock, display sleep and Secure Input.
/// Production uses `.live`; tests inject fixed values.
struct HostCaptureGate {
    var sessionAvailable: () -> Bool
    var secureInput: () -> Bool
    /// Sets the poll cadence. Tests pin it: a CI runner gets no input and looks idle for hours.
    var secondsSinceLastInput: () -> TimeInterval = { UserInputActivityClock.secondsSinceLastInput() }
    static let live = HostCaptureGate(
        sessionAvailable: { ForegroundSessionAvailability.isAvailable() },
        secureInput: { IsSecureEventInputEnabled() })
}
#endif
