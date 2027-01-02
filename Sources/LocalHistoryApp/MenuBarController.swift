#if os(macOS)
    import AppKit
    import Foundation
    import GoalongMenuBarRelay
    import LocalHistoryCore
    import os
    import SwiftUI

    final class MenuBarController: NSObject, NSMenuDelegate, NSPopoverDelegate {
        private let statusItem: NSStatusItem
        private let menu = NSMenu()
        private let panelPresenter = MenuBarPanelPresenter()
        private var popover: NSPopover { panelPresenter.popover }
        private var panelModel: MenuBarPanelModel?
        private var panelTimer: Timer?
        private var redScreenMenu: AnyObject?
        /// T-048 C4: an empty window under the helper's icon, so the panel opens below it.
        private var relayAnchor: NSPanel?
        /// When the panel last closed. A click on the helper's icon closes a transient popover at mouse down
        /// (a click in another process), and the relayed click then arrives: it must not reopen the panel.
        private var panelClosedAt: TimeInterval?
        static let reopenGuard: TimeInterval = 0.3
        /// True when the panel was on screen, on the Space in front, as it started to close. A panel left behind on
        /// another Space (Mathis swipes between full-screen Spaces) closes unseen: the click after it is a real click.
        private var closingWasSeen = false
        private var spaceObserver: NSObjectProtocol?
        private static let panelLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ai.goalong.localhistory",
                                                category: "menubar-panel")
        /// T-048 D1: outside click and Esc close the panel even though Goalong was not active.
        @MainActor private lazy var panelDismissal: MenuBarPanelDismissal = {
            var hooks = MenuBarPanelDismissal.Hooks.live
            hooks.isInsidePanel = { [weak self] event in
                MenuBarPanelDismissal.isInside(event.window, panel: self?.popover.contentViewController?.view.window)
            }
            hooks.consumeEscape = { [weak self] in self?.panelModel?.stepBack() ?? false }
            return MenuBarPanelDismissal(hooks: hooks) { [weak self] in self?.closePanel() }
        }()
        /// T-051: AppKit must not close the panel on its own; `MenuBarPanelDismissal` does it.
        static let panelBehavior: NSPopover.Behavior = .applicationDefined
        private let privacyItem = NSMenuItem(title: "Confidentialité", action: nil, keyEquivalent: "")

        private let state: CaptureState
        private let permissions: PermissionManager
        private let store: JSONLStore
        private let recorder: EventRecorder
        private let configManager: ConfigManager
        private let eventTapStatus: () -> Bool
        private let currentSuppression: () -> SuppressionReason?
        private let secureInputStuck: () -> Bool
        /// The icon shows the slashed mark: nothing is recorded now.
        private var marksRecordingOff = false
        private let captureHealth: () -> CaptureHealthAssessment
        private let onDeleteDetails: (Date?, @escaping (Result<Int, Error>) -> Void) -> Void
        private let onOpenDashboard: () -> Void
        private let onOpenMonitoring: () -> Void
        private let onOpenShare: () -> Void
        private let onTogglePause: () -> Void
        private let onPause: (RecordingPauseLength) -> Void
        private let onRequestPermissions: () -> Void
        private let onReloadConfig: () -> Bool
        private let onRetryKeychain: () -> Void
        private let onQuit: () -> Void

        private let statusMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        private let permissionMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        private let globalPauseItem = NSMenuItem(title: "Confidentialité, tout suspendre…", action: #selector(toggleGlobalPause), keyEquivalent: "")
        private let pauseMenuItem = NSMenuItem(title: "", action: #selector(togglePause), keyEquivalent: "p")
        private let sealingSuspendedItem = NSMenuItem(title: "", action: #selector(retryKeychain), keyEquivalent: "")
        private let technicalStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        private let updateMenuItem = NSMenuItem(title: "Rechercher les mises à jour…", action: #selector(checkForUpdates), keyEquivalent: "")

        init(
            state: CaptureState,
            permissions: PermissionManager,
            store: JSONLStore,
            recorder: EventRecorder,
            configManager: ConfigManager,
            eventTapStatus: @escaping () -> Bool,
            currentSuppression: @escaping () -> SuppressionReason?,
            secureInputStuck: @escaping () -> Bool = { false },
            captureHealth: @escaping () -> CaptureHealthAssessment,
            onDeleteDetails: @escaping (Date?, @escaping (Result<Int, Error>) -> Void) -> Void,
            onOpenDashboard: @escaping () -> Void,
            onOpenMonitoring: @escaping () -> Void,
            onOpenShare: @escaping () -> Void,
            onTogglePause: @escaping () -> Void,
            onPause: @escaping (RecordingPauseLength) -> Void,
            onRequestPermissions: @escaping () -> Void,
            onReloadConfig: @escaping () -> Bool,
            onRetryKeychain: @escaping () -> Void,
            onQuit: @escaping () -> Void
        ) {
            self.state = state
            self.permissions = permissions
            self.store = store
            self.recorder = recorder
            self.configManager = configManager
            self.eventTapStatus = eventTapStatus
            self.currentSuppression = currentSuppression
            self.secureInputStuck = secureInputStuck
            self.captureHealth = captureHealth
            self.onDeleteDetails = onDeleteDetails
            self.onOpenDashboard = onOpenDashboard
            self.onOpenMonitoring = onOpenMonitoring
            self.onOpenShare = onOpenShare
            self.onTogglePause = onTogglePause
            self.onPause = onPause
            self.onRequestPermissions = onRequestPermissions
            self.onReloadConfig = onReloadConfig
            self.onRetryKeychain = onRetryKeychain
            self.onQuit = onQuit

            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            // Control Centre keys the item by bundle id + autosave name and keeps "blocked" records the
            // Menu Bar setting no longer reaches: Item-0 (2026-10-15), then goalong-menu (0.6.176, T-048 C1).
            // AppKit offers no way to name the item before it exists, so the name goes on right after.
            // Fixed name: never renamed at run time, so a member who turned Goalong off stays off.
            statusItem.autosaveName = GoalongDevChannelMarks.menuBarItemName
            super.init()

            configureStatusItem()
            buildMenu()
            updateStatus()
            NotificationCenter.default.addObserver(
                forName: DeviceTrustState.didChange, object: nil, queue: .main
            ) { [weak self] _ in self?.updateStatus() }
            spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.activeSpaceChanged() } }
        }

        /// The panel never stays open on a Space the member left: `.applicationDefined` keeps it open on its own
        /// Space, a swipe sends no mouse down to close it, and the next click on the icon only closed it there.
        @MainActor private func activeSpaceChanged() {
            guard popover.isShown, let window = panelWindow, !window.isOnActiveSpace else { return }
            Self.panelLogger.info("close: left on another space")
            closePanel(animated: false)
        }

        @MainActor private var panelWindow: NSWindow? { popover.contentViewController?.view.window }

        /// On screen, on the Space in front.
        @MainActor private var panelIsSeen: Bool {
            guard popover.isShown, let window = panelWindow else { return false }
            return window.isVisible && window.isOnActiveSpace
        }

        func menuWillOpen(_ menu: NSMenu) {
            updateStatus()
        }

        /// The status item's window frame in screen coordinates; `.zero` when it has no window.
        @MainActor func statusItemFrame() -> CGRect { statusItem.button?.window?.frame ?? .zero }

        /// The item's autosave name, the key Control Centre shows or hides it by.
        @MainActor func statusItemName() -> String { statusItem.autosaveName ?? "" }

        /// The « Écran rouge » block, right after Confidentialité. Same control as the panel line.
        @MainActor func configureRedScreen(control: any RedScreenControlling, onOpenSettings: @escaping () -> Void) {
            if let old = redScreenMenu as? RedScreenMenu { for item in old.items + [old.separator] { menu.removeItem(item) } }
            let block = RedScreenMenu(control: control, onOpenSettings: onOpenSettings)
            var index = menu.index(of: privacyItem) + 1
            for item in [block.separator] + block.items { menu.insertItem(item, at: index); index += 1 }
            redScreenMenu = block
        }

        @MainActor func configurePanel(model: MenuBarPanelModel) {
            closePanel()
            panelModel = model
            popover.behavior = Self.panelBehavior
            popover.delegate = self
            popover.animates = !GoalongMotionPreference.reduced()
            panelPresenter.install(model: model)
        }

        @MainActor func closePanel() { closePanel(animated: !GoalongMotionPreference.reduced()) }

        @MainActor private func closePanel(animated: Bool) {
            panelTimer?.invalidate(); panelTimer = nil
            panelModel?.stopRefreshing()
            panelPresenter.cancelTween()
            guard popover.isShown else { return }
            closingWasSeen = panelIsSeen
            let animates = popover.animates
            popover.animates = animated
            popover.performClose(nil)
            popover.animates = animates
        }

        func popoverDidClose(_ notification: Notification) {
            MainActor.assumeIsolated {
                panelTimer?.invalidate(); panelTimer = nil
                panelModel?.stopRefreshing()
                panelPresenter.cancelTween()
                panelModel?.resetRooms()
                relayAnchor?.orderOut(nil)
                panelDismissal.end()
                // Only a close the member saw can be the mouse down of a click on the icon.
                panelClosedAt = closingWasSeen ? ProcessInfo.processInfo.systemUptime : nil
                Self.panelLogger.info("closed seen=\(self.closingWasSeen, privacy: .public)")
                closingWasSeen = false
            }
        }

        /// `helperFrame`: the click came from the helper's icon at that frame; the menu opens under it, even
        /// before the helper's first `placed` report.
        @MainActor func showClassicMenu(helperFrame: CGRect? = nil) {
            closePanel()
            if let frame = helperFrame, !frame.isEmpty {
                // Our own item is parked off screen: open the menu under the helper's icon.
                menu.popUp(positioning: nil, at: NSPoint(x: frame.minX, y: frame.minY), in: nil)
                return
            }
            // Attach only during native menu tracking, leaving left clicks to the popover.
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        }

        @MainActor func togglePauseFromPanel() {
            closePanel()
            // « Reprendre… » under « Tout est suspendu »: the pause of the recording is another one, it would be added to it.
            if GoalongGlobalPause.isPaused() { toggleGlobalPause() } else { togglePause() }
        }

        @objc private func statusItemClicked() {
            MainActor.assumeIsolated {
                let event = NSApplication.shared.currentEvent
                if event?.type == .rightMouseUp || event?.modifierFlags.contains(.option) == true {
                    showClassicMenu()
                    return
                }
                guard let button = statusItem.button else {
                    showClassicMenu()
                    return
                }
                togglePanel(relativeTo: button)
            }
        }

        /// T-048 C4: a click on the helper's icon, at its screen frame. Same menu and panel as our own.
        @MainActor func showFromHelper(menu: Bool, frame: CGRect) {
            Self.panelLogger.info("helper click menu=\(menu, privacy: .public) frame=\(Int(frame.minX), privacy: .public),\(Int(frame.minY), privacy: .public)")
            guard !frame.isEmpty else { return }
            if menu || panelModel == nil { showClassicMenu(helperFrame: frame); return }
            togglePanel(relativeTo: relayAnchorView(at: frame))
        }

        /// A relayed click right after the panel closed is the same click that closed it.
        /// Times are `systemUptime` values (monotonic: a clock change cannot open or shut the window).
        static func isReopenBounce(closedAt: TimeInterval?, now: TimeInterval) -> Bool {
            guard let closedAt else { return false }
            return now - closedAt < reopenGuard
        }

        enum PanelClick: Equatable {
            /// The panel is in front of the member: the click closes it.
            case close
            /// The click whose mouse down just closed the panel.
            case ignoreBounce
            /// Open the panel (and close at once a panel left open where nobody sees it).
            case open
        }

        /// What a click on the icon does. `shown`: AppKit says the popover is open. `seen`: it is on screen, on the
        /// Space in front. Before this, a popover left open on another Space (or never drawn) took every click as
        /// « close », and the click after as a bounce: the icon did nothing until the main window was opened.
        static func panelClick(shown: Bool, seen: Bool, closedAt: TimeInterval?, now: TimeInterval) -> PanelClick {
            if shown { return seen ? .close : .open }
            return isReopenBounce(closedAt: closedAt, now: now) ? .ignoreBounce : .open
        }

        @MainActor private func relayAnchorView(at frame: CGRect) -> NSView {
            let panel = relayAnchor ?? {
                let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.ignoresMouseEvents = true
                panel.isReleasedWhenClosed = false
                panel.level = .statusBar
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
                relayAnchor = panel
                return panel
            }()
            panel.setFrame(frame, display: false)
            panel.orderFrontRegardless()
            return panel.contentView ?? NSView()
        }

        /// What the helper shows: the same template image, focus text, tooltip and help as our item.
        @MainActor func helperState() -> MenuBarRelay.State {
            let button = statusItem.button
            return MenuBarRelay.State(
                image: marksRecordingOff ? GoalongBrandAssets.menuBarOffImageData : GoalongBrandAssets.menuBarImageData,
                title: (button?.title ?? "").trimmingCharacters(in: .whitespaces),
                toolTip: button?.toolTip ?? ProductIdentity.displayName,
                help: button?.accessibilityHelp() ?? "",
                development: GoalongDevChannelMarks.channel.isDevelopment)
        }

        @MainActor private func togglePanel(relativeTo button: NSView) {
            guard let model = panelModel else {
                showClassicMenu()
                return
            }
            let shown = popover.isShown
            let action = Self.panelClick(shown: shown, seen: panelIsSeen, closedAt: panelClosedAt,
                                         now: ProcessInfo.processInfo.systemUptime)
            Self.panelLogger.info("click shown=\(shown, privacy: .public) action=\(String(describing: action), privacy: .public)")
            switch action {
            case .close: closePanel(); return
            case .ignoreBounce: return
            case .open:
                if shown {
                    closePanel(animated: false)
                    // A popover that does not close at once (no window to animate) is forgotten here.
                    if popover.isShown { popover.close() }
                }
            }
            model.resetRooms()
            model.refresh()
            panelPresenter.prepareToShow(screen: button.window?.screen)
            panelDismissal.begin()
            popover.animates = !GoalongMotionPreference.reduced()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if let window = panelWindow {
                // Also over a full-screen app's Space, and on the Space in front (the anchor joins all Spaces).
                window.collectionBehavior.insert(.fullScreenAuxiliary)
                if !window.collectionBehavior.contains(.canJoinAllSpaces) { window.collectionBehavior.insert(.moveToActiveSpace) }
                if !window.isOnActiveSpace { window.orderFrontRegardless() }
                window.makeKey()
                Self.panelLogger.info("""
                    shown visible=\(window.isVisible, privacy: .public) onSpace=\(window.isOnActiveSpace, privacy: .public) \
                    level=\(window.level.rawValue, privacy: .public) front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?", privacy: .public)
                    """)
            }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.popover.isShown else { return }
                    self.panelModel?.refresh()
                }
            }
            panelTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        static func statusDisplay(
            health: CaptureHealthState, localEnabled: Bool, globalPaused: Bool, recording: Bool, suppression: SuppressionReason?,
            configUnreadable: Bool = false, pauseEnd: Date? = nil, secureInputStuck: Bool = false
        ) -> (title: String, symbol: String, description: String) {
            let display: (title: String, symbol: String, description: String)
            if globalPaused {
                display = ("Tout l’enregistrement suspendu", "pause.circle.fill", "Sources et envois suspendus")
            } else if configUnreadable {
                display = ("Réglages illisibles", "exclamationmark.triangle.fill", ConfigManager.failClosedNotice)
            } else if !localEnabled {
                display = ("Enregistrement désactivé", "circle.dashed", "Activez l’enregistrement dans Réglages pour remplir votre historique")
            } else if health == .storageUnavailable {
                display = ("Enregistrement interrompu", "internaldrive",
                           "L’historique ne peut pas être écrit (disque plein ?). Libérez de l’espace sur le Mac : la reprise est automatique.")
            } else if health == .permissionRequired
                || health == .permissionAppearsEnabledButStaleForBuild
                || health == .accessibilityContextUnavailable
            {
                display = ("Autorisation macOS à vérifier", "exclamationmark.triangle.fill",
                           "Ouvrez Goalong pour rétablir l’accès. Rien n’est enregistré en attendant.")
            } else if !recording {
                display = (RecordingPauseWindow.title("Enregistrement suspendu", end: pauseEnd, now: GoalongToday.now), "pause.circle.fill", "\(ProductIdentity.displayName) est suspendu")
            } else if let suppression, suppression == .accessibilityUnavailable {
                display = ("Navigateur non accessible", "exclamationmark.shield.fill",
                           "Cette fenêtre ne peut pas être lue en toute sécurité : aucun détail enregistré")
            } else if let suppression, suppression == .sessionUnavailable {
                display = ("Session Mac inactive", "lock.fill", "Le Mac est verrouillé, en veille ou indisponible")
            } else if secureInputStuck {
                display = (SecureInputNotice.title, "lock.fill", SecureInputNotice.detail)
            } else if health == .inputTapUnavailable {
                // A failed tap never recovers by waiting: say what to check, like the panel.
                display = (health.frenchTitle, "exclamationmark.triangle.fill", health.frenchDetail)
            } else if health == .awaitingInputEvidence {
                display = ("Interactions en attente", "waveform.path.ecg",
                           "Les clics et la frappe seront comptés dès le premier événement reçu.")
            } else {
                display = ("Enregistrement local actif", "record.circle.fill",
                           "Votre activité reste sur ce Mac")
            }
            return display
        }

        /// True when nothing reaches the history although the person wants it: the icon alone must say it.
        /// Recording turned off in Réglages is a choice: the icon stays plain.
        static func showsRecordingOff(health: CaptureHealthState, localEnabled: Bool, globalPaused: Bool, manuallyPaused: Bool,
                                      configUnreadable: Bool = false, secureInputStuck: Bool = false) -> Bool {
            if globalPaused { return true }
            guard localEnabled else { return false }
            if manuallyPaused || configUnreadable || secureInputStuck { return true }
            switch health {
            case .storageUnavailable, .permissionRequired, .permissionAppearsEnabledButStaleForBuild,
                 .accessibilityContextUnavailable, .inputTapUnavailable: return true
            default: return false
            }
        }

        func updateStatus() {
            let permissionStatus = permissions.snapshot
            let recording = state.isCapturing
            let suppression = recording ? currentSuppression() : nil
            let health = captureHealth()

            let localEnabled = GoalongCapabilityConsentStore.shared.isEnabled(.localComputerHistory)
            let globalPaused = GoalongGlobalPause.isPaused(), stuck = secureInputStuck()
            let display = Self.statusDisplay(
                health: health.state, localEnabled: localEnabled,
                globalPaused: globalPaused, recording: recording, suppression: suppression,
                configUnreadable: configManager.isFailClosed, pauseEnd: state.manualPause.end, secureInputStuck: stuck)
            marksRecordingOff = Self.showsRecordingOff(
                health: health.state, localEnabled: localEnabled, globalPaused: globalPaused,
                manuallyPaused: state.isManuallyPaused, configUnreadable: configManager.isFailClosed, secureInputStuck: stuck)

            statusMenuItem.title = display.title
            statusMenuItem.image = NSImage(
                systemSymbolName: display.symbol,
                accessibilityDescription: display.description
            )
            statusMenuItem.toolTip = display.description
            permissionMenuItem.title = display.description
            technicalStatusItem.title =
                "Accessibilité : \(permissionStatus.accessibility ? "oui" : "non"), Surveillance de l’entrée : \(permissionStatus.inputMonitoringStatusLabel), Interactions : \(eventTapStatus() ? "actives" : "inactives"), Preuve : \(health.captureProven ? "oui" : "non")"
            if let notice = DeviceTrustState.shared.sealingSuspendedNotice {
                sealingSuspendedItem.title = "\(notice), Réessayer…"
                sealingSuspendedItem.toolTip = DeviceTrustState.shared.retryFeedback
                sealingSuspendedItem.isEnabled = !DeviceTrustState.shared.isRetryInFlight
                sealingSuspendedItem.isHidden = false
            } else {
                sealingSuspendedItem.isHidden = true
            }
            if let rotation = DeviceIdentityRotation.load() {
                technicalStatusItem.title += ", Identité changée le \(GoalongUIFormat.dayAbbreviated(rotation.at))"
            }
            globalPauseItem.title = GoalongGlobalPause.load().invalid ? GoalongGlobalPauseText.repair + "…" : GoalongGlobalPause.isPaused() ? GoalongGlobalPauseText.resume : "Confidentialité, tout suspendre…"
            pauseMenuItem.title = !localEnabled
                ? "Configurer l’enregistrement…"
                : (state.isManuallyPaused ? "Reprendre l’enregistrement" : "Suspendre l’enregistrement…")
            Task { @MainActor in
                let updates = SoftwareUpdateManager.shared
                self.updateMenuItem.title = updates.availableVersion.map { "Installer la version \($0)…" }
                    ?? "Rechercher les mises à jour…"
            }

            if let button = statusItem.button {
                button.image = marksRecordingOff ? GoalongBrandAssets.menuBarOffImage : GoalongBrandAssets.menuBarImage
                button.toolTip = "\(ProductIdentity.displayName) — \(display.title)"
                button.setAccessibilityLabel(ProductIdentity.displayName)
                button.setAccessibilityHelp(display.description)
            }
            Task { @MainActor in MenuBarHelperHost.shared.pushState() }
        }

        /// A running Concentration session shows its phase and minutes next to the mark.
        func setFocusTitle(_ text: String?) {
            guard let button = statusItem.button else { return }
            if let text {
                statusItem.length = NSStatusItem.variableLength
                button.imagePosition = .imageLeading
                button.attributedTitle = NSAttributedString(string: " " + text, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
                button.setAccessibilityValue("Concentration : \(text)")
            } else {
                statusItem.length = NSStatusItem.squareLength
                button.imagePosition = .imageOnly
                button.title = ""
                button.setAccessibilityValue(nil)
            }
            Task { @MainActor in MenuBarHelperHost.shared.pushState() }
        }

        private func configureStatusItem() {
            if let button = statusItem.button {
                button.image = GoalongBrandAssets.menuBarImage
                button.imagePosition = .imageOnly
                button.imageScaling = .scaleProportionallyDown
                button.toolTip = ProductIdentity.displayName
                button.setAccessibilityLabel(ProductIdentity.displayName)
                button.target = self
                button.action = #selector(statusItemClicked)
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            MainActor.assumeIsolated { GoalongDevChannelMarks.badge(statusItem.button) }
            menu.delegate = self
        }

        private func buildMenu() {
            let openItem = makeItem("Ouvrir \(ProductIdentity.displayName)", action: #selector(openDashboard), keyEquivalent: "o")
            openItem.image = GoalongBrandAssets.menuBarImage
            menu.addItem(openItem)
            menu.addItem(.separator())

            statusMenuItem.isEnabled = false
            permissionMenuItem.isEnabled = false
            menu.addItem(statusMenuItem)
            menu.addItem(permissionMenuItem)
            sealingSuspendedItem.target = self
            sealingSuspendedItem.isHidden = true
            menu.addItem(sealingSuspendedItem)
            menu.addItem(.separator())

            globalPauseItem.target = self
            pauseMenuItem.target = self
            let privacyMenu = NSMenu(title: "Confidentialité")
            privacyMenu.addItem(globalPauseItem)
            privacyMenu.addItem(pauseMenuItem)
            privacyItem.submenu = privacyMenu
            menu.addItem(privacyItem)
            Task { @MainActor in JevMenuController.shared.install(in: self.menu, onOpenMonitoring: self.onOpenMonitoring) }
            menu.addItem(.separator())
            updateMenuItem.target = self
            menu.addItem(updateMenuItem)
            menu.addItem(makeItem("Signaler un problème…", action: #selector(openDiagnostics)))

            // Tools for inspection and recovery stay available without cluttering the
            // everyday menu.
            let advanced = NSMenu(title: "Avancé")
            technicalStatusItem.isEnabled = false
            advanced.addItem(technicalStatusItem)
            advanced.addItem(.separator())
            advanced.addItem(makeItem("Exporter un fichier signé…", action: #selector(openShare)))
            advanced.addItem(makeItem("Ouvrir le fichier d’activité du jour", action: #selector(openTodayFile)))
            advanced.addItem(makeItem("Ouvrir le dossier des données", action: #selector(openDataFolder)))
            advanced.addItem(makeItem("Ouvrir la configuration", action: #selector(openConfiguration)))
            advanced.addItem(makeItem("Recharger la configuration", action: #selector(reloadConfiguration)))
            advanced.addItem(.separator())

            let permissionsMenu = NSMenu(title: "Autorisations")
            permissionsMenu.addItem(makeItem("Demander les accès nécessaires", action: #selector(requestPermissions)))
            permissionsMenu.addItem(makeItem("Réglage Accessibilité…", action: #selector(openAccessibilitySettings)))
            permissionsMenu.addItem(makeItem("Réglage Surveillance de l’entrée…", action: #selector(openInputMonitoringSettings)))
            let permissionsItem = NSMenuItem(title: "Autorisations", action: nil, keyEquivalent: "")
            permissionsItem.submenu = permissionsMenu
            advanced.addItem(permissionsItem)

            let clearMenu = NSMenu(title: "Effacer l’historique détaillé")
            clearMenu.addItem(makeItem("10 dernières minutes…", action: #selector(clearLastTenMinutes)))
            clearMenu.addItem(makeItem("Dernière heure…", action: #selector(clearLastHour)))
            clearMenu.addItem(makeItem("Dernières 24 heures…", action: #selector(clearLastDay)))
            clearMenu.addItem(makeItem("Tout l’historique détaillé…", action: #selector(clearAllHistory)))
            let clearItem = NSMenuItem(title: "Effacer l’historique détaillé", action: nil, keyEquivalent: "")
            clearItem.submenu = clearMenu
            advanced.addItem(clearItem)
            let advancedItem = NSMenuItem(title: "Avancé", action: nil, keyEquivalent: "")
            advancedItem.submenu = advanced
            menu.addItem(advancedItem)
            menu.addItem(.separator())
            menu.addItem(makeItem("Quitter \(ProductIdentity.displayName)", action: #selector(quit), keyEquivalent: "q"))
        }

        @objc private func checkForUpdates() {
            Task { @MainActor in
                let updates = SoftwareUpdateManager.shared
                if updates.availableVersion != nil { updates.showAvailableUpdate() } else { updates.checkForUpdates() }
            }
        }

        private func makeItem(_ title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
            item.target = self
            return item
        }

        @objc private func openDashboard() {
            onOpenDashboard()
        }

        @objc private func openShare() {
            onOpenShare()
        }

        @objc private func toggleGlobalPause() {
            if GoalongGlobalPause.load().invalid { repairGlobalPause(); return }
            if !GoalongGlobalPause.isPaused(), !MainActor.assumeIsolated({ JevStopGate.confirm(action: "Tout suspendre") }) || !confirmStoppingEverything() { return }
            do {
                try GoalongGlobalPause.setPaused(!GoalongGlobalPause.isPaused(), recordingWasPaused: state.isManuallyPaused)
                updateStatus()
            } catch {
                NSApplication.shared.activate(ignoringOtherApps: true)
                let alert = NSAlert(); alert.messageText = GoalongGlobalPauseText.failureTitle; alert.informativeText = GoalongUserFacingError.message(error)
                alert.runInSight()
            }
        }

        private func repairGlobalPause() {
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = GoalongGlobalPauseText.repairTitle
            alert.informativeText = GoalongGlobalPauseText.repairMessage
            alert.addButton(withTitle: GoalongGlobalPauseText.repair)
            alert.addButton(withTitle: "Annuler")
            guard alert.runInSight() == .alertFirstButtonReturn else { return }
            do {
                try GoalongGlobalPause.repairAndResume()
                updateStatus()
            } catch {
                let failure = NSAlert(); failure.messageText = GoalongGlobalPauseText.repairFailureTitle
                failure.informativeText = GoalongUserFacingError.message(error)
                failure.runInSight()
            }
        }

        private func stopAlert(_ title: String, action: String) -> NSAlert {
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = tu("Votre historique ne sera plus enregistré jusqu’à la reprise. Pour arrêter seulement les rappels de Jev, décochez « Surveillance » dans la règle ou la séance : l’historique continue.")
            alert.addButton(withTitle: "Annuler")
            alert.addButton(withTitle: action)
            return alert
        }
        private func confirmStoppingEverything() -> Bool {
            stopAlert("Suspendre tout l’enregistrement ?", action: "Suspendre tout").runInSight() == .alertSecondButtonReturn
        }
        /// Nil = the recording goes on. One hour is proposed: a pause without an end is a choice, never a slip.
        private func askPauseLength() -> RecordingPauseLength? {
            let now = Date(), choices = RecordingPauseLength.choices(now: now)
            let list = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
            list.addItems(withTitles: choices.map { choice in
                choice.title(now: now) + (choice.hint(now: now).map { ", \($0)" } ?? "")
            })
            list.setAccessibilityLabel("Durée de la pause")
            let alert = stopAlert("Suspendre l’enregistrement ?", action: "Suspendre")
            alert.accessoryView = list
            guard alert.runInSight() == .alertSecondButtonReturn else { return nil }
            return choices.indices.contains(list.indexOfSelectedItem) ? choices[list.indexOfSelectedItem] : nil
        }
        @objc private func retryKeychain() { onRetryKeychain() }

        @objc private func togglePause() {
            // The surveillance stop is asked by `toggleManualPause`, once for every place that pauses.
            if state.isCapturing {
                guard let length = askPauseLength() else { return }
                onPause(length)
            } else { onTogglePause() }
            updateStatus()
        }

        @objc private func openTodayFile() {
            let file = AppPaths.eventFileURL()
            if FileManager.default.fileExists(atPath: file.path) {
                GoalongWorkspaceOpenPolicy.open(file, purpose: .localFile)
            } else {
                GoalongWorkspaceOpenPolicy.open(AppPaths.eventsDirectory, purpose: .localFile)
            }
        }

        @objc private func openDataFolder() {
            GoalongWorkspaceOpenPolicy.open(
                AppPaths.applicationSupportDirectory,
                purpose: .localFile
            )
        }

        @objc private func openConfiguration() {
            GoalongWorkspaceOpenPolicy.open(AppPaths.configFile, purpose: .localFile)
        }

        @objc private func openDiagnostics() {
            Task { @MainActor in SupportRequestController.shared.present() }
        }

        @objc private func requestPermissions() {
            onRequestPermissions()
        }

        @objc private func openAccessibilitySettings() {
            permissions.openAccessibilitySettings()
        }

        @objc private func openInputMonitoringSettings() {
            permissions.openInputMonitoringSettings()
        }

        @objc private func reloadConfiguration() {
            guard onReloadConfig() else {
                showInformation(
                    title: "Configuration non rechargée",
                    message: configManager.statusNotice ?? ConfigManager.reloadFailedNotice
                )
                return
            }
            showInformation(
                title: "Configuration rechargée",
                message: "\(ProductIdentity.displayName) a relu config.json et actualisé ses réglages."
            )
        }

        @objc private func clearLastTenMinutes() {
            clearHistory(since: Date().addingTimeInterval(-10 * 60), label: "des 10 dernières minutes")
        }

        @objc private func clearLastHour() {
            clearHistory(since: Date().addingTimeInterval(-60 * 60), label: "de la dernière heure")
        }

        @objc private func clearLastDay() {
            clearHistory(since: Date().addingTimeInterval(-24 * 60 * 60), label: "des dernières 24 heures")
        }

        @objc private func clearAllHistory() {
            guard
                confirmDestructiveAction(
                    title: "Effacer tout l’historique détaillé ?",
                    message:
                        "Les événements détaillés enregistrés sur ce Mac seront supprimés, ainsi que leurs analyses et mémoires, les appels, l’activité de développement, les notes du jour et les verdicts et corrections du classement du travail. Les sceaux cryptographiques sont conservés : les périodes concernées restent visibles, mais ne pourront plus être partagées qu’en mode privé."
                        + Self.commitmentWarning(since: nil)
                )
            else { return }

            onDeleteDetails(nil) { [weak self] result in
                switch result {
                case .success(let itemCount):
                    self?.showInformation(
                        title: "Historique détaillé effacé",
                        message: "\(Self.deletedItemsMessage(itemCount)) Les sceaux existants sont conservés."
                    )
                case .failure(let error):
                    self?.showError(error)
                }
            }
        }

        static func deletedItemsMessage(_ count: Int) -> String {
            count > 1 ? "\(count) éléments détaillés supprimés." : "\(count) élément détaillé supprimé."
        }

        @objc private func quit() {
            onQuit()
        }

        private func clearHistory(since cutoff: Date, label: String) {
            guard
                confirmDestructiveAction(
                    title: "Effacer l’historique \(label) ?",
                    message:
                        "Les événements détaillés correspondants seront supprimés de ce Mac, ainsi que leurs analyses et mémoires, et les appels et l’activité de développement des jours concernés (journée entière). Un texte vu pendant la période part aussi des autres moments du même jour où il apparaît. Les notes du jour sont conservées. Les sceaux cryptographiques sont conservés ; les périodes effacées apparaîtront comme privées."
                        + Self.commitmentWarning(since: cutoff)
                )
            else { return }

            onDeleteDetails(cutoff) { [weak self] result in
                switch result {
                case .success(let count):
                    self?.showInformation(
                        title: "Historique détaillé effacé",
                        message: "\(Self.deletedItemsMessage(count)) Les sceaux existants sont conservés."
                    )
                case .failure(let error):
                    self?.showError(error)
                }
            }
        }

        /// An open Concentration commitment measured from this history: the clear can make it fail.
        /// Read from disk when Concentration is off (T-045 D-FR1).
        private static func commitmentWarning(since cutoff: Date?) -> String {
            MainActor.assumeIsolated {
                FocusCommitmentRules.historyClearWarning(GoalongWorkStore.openCommitments(controller: ConcentrationRuntime.shared.controller, store: .standard),
                                                         since: cutoff, at: Date()).map { "\n\n" + $0 } ?? ""
            }
        }

        static func destructiveConfirmationAlert(title: String, message: String) -> NSAlert {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = title
            alert.informativeText = message
            // « Annuler » comes first so Return can never erase. In the French app AppKit gives it Escape;
            // no button answers Return.
            alert.addButton(withTitle: "Annuler")
            alert.addButton(withTitle: "Effacer").hasDestructiveAction = true
            return alert
        }

        private func confirmDestructiveAction(title: String, message: String) -> Bool {
            NSApplication.shared.activate(ignoringOtherApps: true)
            return Self.destructiveConfirmationAlert(title: title, message: message).runInSight() == .alertSecondButtonReturn
        }

        private func showInformation(title: String, message: String) {
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = title
            alert.informativeText = message
            alert.runInSight()
        }

        private func showError(_ error: Error) {
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Échec de la suppression"
            alert.informativeText = GoalongUserFacingError.message(error)
            alert.addButton(withTitle: "OK")
            alert.runInSight()
        }
    }
#endif
