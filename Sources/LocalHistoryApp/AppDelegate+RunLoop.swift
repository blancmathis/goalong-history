#if os(macOS)
    import AppKit
    import Foundation

    extension AppDelegate {
        /// AppKit waits for a `.terminateLater` reply in a nested run loop. When termination
        /// starts in a main-queue block, that loop cannot drain the main queue. Schedule
        /// both the quit and its reply on the run loop so they can complete.
        nonisolated static func onMainRunLoop(_ block: @escaping () -> Void) {
            let modes = [CFRunLoopMode.commonModes.rawValue, RunLoop.Mode.modalPanel.rawValue as CFString] as CFArray
            CFRunLoopPerformBlock(CFRunLoopGetMain(), modes, block)
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }

        nonisolated static func terminateFromRunLoop() {
            onMainRunLoop { MainActor.assumeIsolated { NSApplication.shared.terminate(nil) } }
        }
    }
#endif
