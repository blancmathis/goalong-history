import Foundation
import AppleScreenTime

/// Availability preferences never grant a recording or sharing capability.
struct BackgroundContinuityPreferences {
    static let keepRunningKey = "goalong.keepRunningInBackground.v1"
    static let manualPauseKey = "goalong.recordingManuallyPaused.v1"
    /// Both absent = a pause without an end (every pause made before they existed): it never ends by itself.
    static let manualPauseStartKey = "goalong.recordingPauseStart.v1", manualPauseEndKey = "goalong.recordingPauseEnd.v1"
    /// Set when Blocage registered the login item itself, or kept it against an opt-out during a lock.
    static let blockingForcedLoginKey = "blockingForcedLoginItem"
    let defaults: UserDefaults

    init(defaults: UserDefaults = GoalongDefaults.standard) { self.defaults = defaults }

    var keepRunning: Bool {
        get { defaults.object(forKey: Self.keepRunningKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.keepRunningKey) }
    }

    var manuallyPaused: Bool {
        get { defaults.bool(forKey: Self.manualPauseKey) }
        nonmutating set {
            defaults.set(newValue, forKey: Self.manualPauseKey)
            if !newValue { manualPause = RecordingPauseWindow() }
        }
    }

    var manualPause: RecordingPauseWindow {
        get { RecordingPauseWindow(start: date(Self.manualPauseStartKey), end: date(Self.manualPauseEndKey)) }
        nonmutating set {
            for (key, value) in [(Self.manualPauseStartKey, newValue.start), (Self.manualPauseEndKey, newValue.end)] {
                if let value { defaults.set(value.timeIntervalSince1970, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
    }
    private func date(_ key: String) -> Date? {
        (defaults.object(forKey: key) as? Double).map(Date.init(timeIntervalSince1970:))
    }

    var blockingForcedLogin: Bool {
        get { defaults.bool(forKey: Self.blockingForcedLoginKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.blockingForcedLoginKey) }
    }

    enum BlockingLoginAction: Equatable { case none, register, release }

    /// What Blocage does with the login item. While blocking needs it, it registers a missing item once.
    /// Afterwards it removes only an item it forced, and only when the member's choice is off.
    static func blockingLoginAction(locked: Bool, registered: Bool, requested: Bool,
                                    forced: Bool, consentEnabled: Bool) -> BlockingLoginAction {
        if locked { return registered || requested ? .none : .register }
        return forced && registered && !consentEnabled ? .release : .none
    }

    /// A locked block needs Goalong at the next login: an opt-out waits for the end of the lock.
    static func keepsLoginItem(enabled: Bool, registered: Bool, lockActive: Bool) -> Bool {
        !enabled && registered && lockActive
    }

    static func suggestedLoginPreference(
        storedPreference: Bool?, consentEnabled: Bool, consentWasRecorded: Bool,
        systemEnabled: Bool
    ) -> Bool {
        if consentWasRecorded { return consentEnabled }
        if let storedPreference { return storedPreference }
        if consentEnabled || systemEnabled { return true }
        // A visible, preselected onboarding choice, not a registration side effect.
        return true
    }

    static func shouldConfirmQuit(keepRunning: Bool, hasEnabledSources: Bool) -> Bool {
        keepRunning && hasEnabledSources
    }
}

/// One bounded, local technical record. It contains no captured activity and cannot
/// distinguish a crash from a power loss or forced termination.
struct BackgroundSessionJournal {
    static let runningKey = "goalong.runtime.sessionOpen.v1"
    static let heartbeatKey = "goalong.runtime.lastHeartbeat.v1"
    static let exitReasonKey = "goalong.runtime.lastExitReason.v1"
    let defaults: UserDefaults

    init(defaults: UserDefaults = GoalongDefaults.standard) { self.defaults = defaults }

    @discardableResult
    func begin(now: Date = Date()) -> Bool {
        let interrupted = defaults.bool(forKey: Self.runningKey)
        defaults.set(true, forKey: Self.runningKey)
        heartbeat(now: now)
        return interrupted
    }

    func heartbeat(now: Date = Date()) {
        defaults.set(now.timeIntervalSince1970, forKey: Self.heartbeatKey)
    }

    func finish(reason: String, now: Date = Date()) {
        heartbeat(now: now)
        defaults.set(false, forKey: Self.runningKey)
        defaults.set(reason, forKey: Self.exitReasonKey)
    }
}
