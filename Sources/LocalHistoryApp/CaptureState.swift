#if os(macOS)
    import Foundation
    import LocalHistoryCore

    final class CaptureState {
        private let lock = NSLock()
        private var manualPaused = false
        private var pauseWindow = RecordingPauseWindow()
        private var userSessionActive = true
        private var systemAwake = true
        private var displaysAwake = true
        private var screenUnlocked = true
        private let isGloballyPaused: () -> Bool

        init(isGloballyPaused: @escaping () -> Bool = { GoalongGlobalPause.live().blocksActivity }) {
            self.isGloballyPaused = isGloballyPaused
        }

        var isCapturing: Bool {
            !isGloballyPaused() && lock.withLock { !manualPaused && userSessionActive && systemAwake && displaysAwake && screenUnlocked }
        }

        var isManuallyPaused: Bool {
            lock.withLock { manualPaused }
        }

        /// When the pause made by hand began and ends, as far as it is known.
        var manualPause: RecordingPauseWindow { lock.withLock { pauseWindow } }

        @discardableResult
        func setManualPaused(_ paused: Bool, window: RecordingPauseWindow = RecordingPauseWindow()) -> Bool {
            lock.withLock {
                let changed = manualPaused != paused
                manualPaused = paused
                pauseWindow = paused ? window : RecordingPauseWindow()
                return changed
            }
        }

        @discardableResult
        func setUserSessionActive(_ active: Bool) -> Bool {
            lock.withLock {
                let changed = userSessionActive != active
                userSessionActive = active
                return changed
            }
        }

        @discardableResult
        func setDisplaysAwake(_ awake: Bool) -> Bool {
            lock.withLock {
                let changed = displaysAwake != awake
                displaysAwake = awake
                return changed
            }
        }

        @discardableResult
        func setScreenUnlocked(_ unlocked: Bool) -> Bool {
            lock.withLock {
                let changed = screenUnlocked != unlocked
                screenUnlocked = unlocked
                return changed
            }
        }

        @discardableResult
        func setSystemAwake(_ awake: Bool) -> Bool {
            lock.withLock {
                let changed = systemAwake != awake
                systemAwake = awake
                return changed
            }
        }
    }

    extension NSLock {
        fileprivate func withLock<T>(_ body: () -> T) -> T {
            lock()
            defer { unlock() }
            return body()
        }
    }
#endif
