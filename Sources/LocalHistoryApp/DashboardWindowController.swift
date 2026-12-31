#if os(macOS)
    import AppKit
    import Darwin
    import SwiftUI

    struct DashboardVisibilityState: Equatable {
        var windowIsVisible: Bool
        var windowIsMiniaturized: Bool
        var applicationIsHidden: Bool
        var windowIsOccluded: Bool
        var windowIsKey: Bool
        /// False while the screen is locked or asleep or the session is inactive.
        var sessionIsAvailable = true

        /// Dashboard readers can touch large or protected local stores. They run only
        /// while Goalong owns the keyboard, never merely because a background window
        /// remains visible beside the application the user is actually using.
        var permitsRefresh: Bool {
            windowIsVisible && !windowIsMiniaturized && !applicationIsHidden
                && windowIsKey && sessionIsAvailable
        }

        /// The recording and storage status is cheap (in-memory health, a throttled free-space
        /// read). It stays live while the window can be seen beside another app.
        var permitsStatusRefresh: Bool {
            permitsRefresh
                || (windowIsVisible && !windowIsMiniaturized && !applicationIsHidden
                    && !windowIsOccluded && sessionIsAvailable)
        }

        /// No part of the window can be seen: its pages are not redrawn (`DashboardWindowContent.isOutOfSight`).
        /// A key window always counts as seen, even before AppKit reports it uncovered.
        var isOutOfSight: Bool {
            !windowIsKey && (!windowIsVisible || windowIsMiniaturized || applicationIsHidden || windowIsOccluded)
        }

        static let hidden = DashboardVisibilityState(
            windowIsVisible: false,
            windowIsMiniaturized: false,
            applicationIsHidden: false,
            windowIsOccluded: true,
            windowIsKey: false
        )
    }

    final class DashboardVisibilityCoordinator {
        private let visibilityDidChange: (Bool) -> Void
        private let statusVisibilityDidChange: (Bool) -> Void
        private(set) var permitsRefresh = false
        private(set) var permitsStatusRefresh = false

        init(
            visibilityDidChange: @escaping (Bool) -> Void,
            statusVisibilityDidChange: @escaping (Bool) -> Void = { _ in }
        ) {
            self.visibilityDidChange = visibilityDidChange
            self.statusVisibilityDidChange = statusVisibilityDidChange
        }

        func update(_ state: DashboardVisibilityState) {
            let next = state.permitsRefresh
            if next != permitsRefresh {
                permitsRefresh = next
                visibilityDidChange(next)
            }
            let nextStatus = state.permitsStatusRefresh
            if nextStatus != permitsStatusRefresh {
                permitsStatusRefresh = nextStatus
                statusVisibilityDidChange(nextStatus)
            }
        }
    }

    final class DashboardWindowController: NSWindowController, NSWindowDelegate {
        let viewModel: DashboardViewModel

        static let frameAutosaveName = "GoalongHistory.MainWindow.v4"
        private(set) var keyRouter: DashboardKeyRouter?
        private static let legacyFrameAutosaveName = "LocalHistory.MainWindow.v3"
        private var applicationVisibilityObservers: [NSObjectProtocol] = []
        /// This window has been on screen once: only then can it go out of sight (a first opening always draws).
        private var windowWasSeen = false
        private var sessionObservers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
        /// Injected by tests; production reads the same session signal as capture.
        var sessionAvailable: () -> Bool = { ForegroundSessionAvailability.isAvailable() }
        private lazy var visibilityCoordinator = DashboardVisibilityCoordinator(
            visibilityDidChange: { [weak self] isVisible in
                guard let self else { return }
                if isVisible {
                    self.viewModel.dashboardDidBecomeVisible()
                } else {
                    self.viewModel.dashboardDidBecomeHidden(discardContents: false)
                }
            },
            statusVisibilityDidChange: { [weak self] isVisible in
                guard let self else { return }
                if isVisible {
                    self.viewModel.dashboardStatusDidBecomeVisible()
                } else {
                    self.viewModel.dashboardStatusDidBecomeHidden()
                }
            }
        )

        init(viewModel: DashboardViewModel) {
            self.viewModel = viewModel
            super.init(window: nil)

            for name in [
                NSApplication.didHideNotification,
                NSApplication.didUnhideNotification,
                NSApplication.didResignActiveNotification,
            ] {
                applicationVisibilityObservers.append(
                    NotificationCenter.default.addObserver(
                        forName: name,
                        object: NSApplication.shared,
                        queue: .main
                    ) { [weak self] _ in
                        self?.updateDashboardVisibility()
                    }
                )
            }

            // Lock/unlock, display sleep/wake and session switches re-evaluate now and
            // once more ~1 s later, so a missed return notification never leaves it frozen.
            let screenEvents: [(NotificationCenter, Notification.Name)] = [
                (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
                (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked")),
                (NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidSleepNotification),
                (NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidWakeNotification),
                (NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidResignActiveNotification),
                (NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidBecomeActiveNotification),
            ]
            for (center, name) in screenEvents {
                sessionObservers.append((center, center.addObserver(
                    forName: name, object: nil, queue: .main
                ) { [weak self] _ in
                    self?.updateDashboardVisibility()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                        self?.updateDashboardVisibility()
                    }
                }))
            }

            // A direct Finder/Spotlight/Launchpad launch makes the app active. A login-item
            // launch stays in accessory mode, so it can keep recording without opening UI.
            DispatchQueue.main.async { [weak self] in
                guard let self, NSApplication.shared.isActive, !self.isWindowLoaded else { return }
                self.show(section: self.viewModel.navigationStore.selectedSection)
            }
        }

        required init?(coder: NSCoder) { nil }

        deinit {
            for observer in applicationVisibilityObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            for (center, token) in sessionObservers { center.removeObserver(token) }
        }

        /// Real size of the dashboard window, and its smallest size.
        static let defaultContentSize = NSSize(width: 1240, height: 790)
        static let minimumContentSize = NSSize(width: 900, height: 620)
        /// R13c: no window size from SwiftUI. With the default (min, ideal and max size), the hosting view measures the
        /// whole page again at every animation frame (about 40 ms on Activité) and a page's data wait behind those frames.
        /// The window alone keeps the root's smallest size (`.frame(minWidth:minHeight:)`): `configure` sets
        /// `minimumContentSize` as the content minimum.
        static let hostingSizing: NSHostingSizingOptions = []

        /// The look of the dashboard window (title, title bar, background, sizes). Shared with the
        /// test gallery, which renders the same window without ever showing it.
        static func configure(_ window: NSWindow) {
            window.title = ProductIdentity.mainWindowTitle
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.titleVisibility = .visible
            window.titlebarAppearsTransparent = true
            window.backgroundColor = NSColor(LHTheme.pageBackground)
            window.isMovableByWindowBackground = false
            // A content minimum, not a frame minimum: `minSize` counts the title bar, so 620 there left 592 pt for a
            // page that needs 620 once SwiftUI no longer sizes the window (R13c).
            window.contentMinSize = minimumContentSize
            window.setContentSize(defaultContentSize)
            window.isReleasedWhenClosed = false
        }

        override func loadWindow() {
            let rootView = LocalHistoryDashboardView(model: viewModel)
            // R14a: the kept pages sit beside the dashboard's hosting view, not in it (DashboardKeptPages).
            let content = NSViewController()
            content.view = DashboardWindowContent(rootView: rootView.environment(\.locale, GoalongUIFormat.locale))
            let window = NSWindow(contentViewController: content)
            Self.configure(window)
            window.level = .normal
            window.collectionBehavior = [.managed, .fullScreenPrimary, .participatesInCycle]
            window.animationBehavior = GoalongMotionPreference.reduced() ? .none : .documentWindow
            window.tabbingMode = .disallowed
            window.hidesOnDeactivate = false
            // R14a: the page has its own hosting view beside the sidebar's; Tab goes from one to the other in reading order.
            window.autorecalculatesKeyViewLoop = true

            let restoredCurrentFrame = window.setFrameUsingName(Self.frameAutosaveName)
            let restoredLegacyFrame =
                restoredCurrentFrame
                ? false
                : window.setFrameUsingName(Self.legacyFrameAutosaveName)
            if !restoredCurrentFrame && !restoredLegacyFrame {
                window.center()
            }
            window.setFrameAutosaveName(Self.frameAutosaveName)

            self.window = window
            windowWasSeen = false
            window.delegate = self
            keyRouter?.remove()
            keyRouter = DashboardKeyRouter(window: window, model: viewModel)
            SoftwareUpdateManager.shared.registerDashboardWindow(window)
        }

        /// Lot 2a (11): the page a plain « open Goalong » shows. A window already on a page keeps it; a window that was
        /// closed reopens on the last main page (Activité when none, or when Ambiance is off).
        func resumeSection() -> DashboardSection {
            if window != nil { return viewModel.navigationStore.selectedSection }
            return viewModel.lastMainSection(ambianceAvailable: GoalongModuleStore.shared.isEnabled(.ambiance))
        }

        /// Lot 2a (4): ⌘F. Only while the dashboard window is the key one and no sheet is open.
        var canFocusSearch: Bool {
            guard isWindowLoaded, let window, window.isKeyWindow, window.attachedSheet == nil else { return false }
            return opensOwnSearch || !DashboardKeyboard.searchFields(in: window).isEmpty
        }

        func focusSearch() {
            guard isWindowLoaded, let window, window.isKeyWindow else { return }
            if DashboardKeyboard.focusSearchField(in: window) { return }
            if opensOwnSearch { viewModel.navigationStore.searchRequests.send(viewModel.navigationStore.selectedSection) }
        }

        /// Journal draws its search field when the loupe or ⌘F asks for it.
        private var opensOwnSearch: Bool { GoalongNewInterface.current && viewModel.navigationStore.selectedSection == .history }

        func show(section requested: DashboardSection? = nil) {
            let section = requested ?? resumeSection()
            // Re-showing the current page (Dock click, ⌘, or a relaunch restore) keeps its
            // navigation, e.g. the Settings pane that was open.
            if viewModel.navigationStore.selectedSection != section { viewModel.selectSection(section) }

            let application = NSApplication.shared
            application.setActivationPolicy(.regular)
            if window == nil {
                loadWindow()
            }

            guard let window else { return }
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            showWindow(nil)
            application.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            SoftwareUpdateManager.shared.registerDashboardWindow(window)
            SoftwareUpdateManager.shared.dashboardWasShown()
            updateDashboardVisibility()
            DispatchQueue.main.async { [weak self] in
                self?.updateDashboardVisibility()
            }
            SoftwareUpdateManager.shared.refreshAvailableUpdate()
        }

        /// An explicit website link must reveal the real app window before asking
        /// for consent, including when the recorder was only in the menu bar.
        func showForWebsitePairing() {
            show(section: .settings)
            guard let window else { return }
            let application = NSApplication.shared
            application.unhide(nil)
            window.collectionBehavior.insert(.moveToActiveSpace)
            if !window.styleMask.contains(.fullScreen), let screen = window.screen ?? NSScreen.main {
                window.setFrame(screen.visibleFrame.insetBy(dx: 16, dy: 16), display: true)
            }
            application.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.attachedSheet?.makeKeyAndOrderFront(nil)
        }

        func windowDidBecomeKey(_ notification: Notification) {
            updateDashboardVisibility()
            viewModel.refreshEverything()
            SoftwareUpdateManager.shared.refreshAvailableUpdate()
        }

        func windowDidResignKey(_ notification: Notification) {
            updateDashboardVisibility()
        }

        func windowDidMiniaturize(_ notification: Notification) {
            updateDashboardVisibility()
        }

        func windowDidDeminiaturize(_ notification: Notification) {
            updateDashboardVisibility()
        }

        func windowDidChangeOcclusionState(_ notification: Notification) {
            updateDashboardVisibility()
        }

        func windowWillClose(_ notification: Notification) {
            keyRouter?.remove()
            keyRouter = nil
            visibilityCoordinator.update(.hidden)
            viewModel.dashboardWillClose()
            let closingWindow = notification.object as? NSWindow
            closingWindow?.contentViewController = nil
            DispatchQueue.main.async { [weak self, weak closingWindow] in
                if let self, self.isWindowLoaded, let closingWindow, self.window === closingWindow {
                    self.window = nil
                }
                let application = NSApplication.shared
                let hasVisibleApplicationWindow = application.windows.contains {
                    $0.isVisible && $0.canBecomeKey
                }
                if !hasVisibleApplicationWindow {
                    application.setActivationPolicy(.accessory)
                }
                // SwiftUI and the day readers release their large transient graphs on
                // close. Ask malloc to return the now-free pages once those references
                // have drained so the menu-bar recorder does not retain dashboard RSS.
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
                    _ = malloc_zone_pressure_relief(nil, 0)
                }
            }
        }

        private func updateDashboardVisibility() {
            // NSWindowController.window lazily calls loadWindow(). Visibility
            // notifications after closing must never recreate the dashboard.
            guard isWindowLoaded, let window else {
                visibilityCoordinator.update(.hidden)
                return
            }
            if !window.isVisible || window.isMiniaturized || NSApplication.shared.isHidden {
                viewModel.dashboardDidBecomeHidden()
            }
            let state = DashboardVisibilityState(
                windowIsVisible: window.isVisible,
                windowIsMiniaturized: window.isMiniaturized,
                applicationIsHidden: NSApplication.shared.isHidden,
                windowIsOccluded: !window.occlusionState.contains(.visible),
                windowIsKey: window.isKeyWindow,
                sessionIsAvailable: sessionAvailable()
            )
            // Before the coordinator: what it publishes on a return is drawn at once.
            if !state.isOutOfSight { windowWasSeen = true }
            (window.contentView as? DashboardWindowContent)?.isOutOfSight = windowWasSeen && state.isOutOfSight
            visibilityCoordinator.update(state)
        }
    }
#endif
