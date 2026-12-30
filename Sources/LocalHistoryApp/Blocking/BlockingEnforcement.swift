#if os(macOS)
import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

@MainActor protocol BlockingEnforcementBackend: AnyObject {
    var accessibilityAvailable: Bool { get }
    var canLockScreen: Bool { get }
    var browsers: [BlockingBrowserSupport] { get }
    var appStillBlocked: ((BlockingObservation) -> Bool)? { get set }
    var siteActionStillRequired: ((BlockingObservation) -> Bool)? { get set }
    /// T-063 point 3: the block screen's code (list id, then what to lift). Set by the controller.
    var codeRelease: ((String, UUID, BlockingController.CodeRelease) async -> BlockingPasswordResult)? { get set }
    /// « C’est fait » and « Passer » on the screen of a blocked app or site. Set by the controller.
    var screenAct: ((BlockScreenAct, BlockScreenOffer, BlockingObservation) -> BlockScreenAnswer?)? { get set }
    var siteActionDeadline: ((BlockingObservation) -> Date?)? { get set }
    var onBlockPresented: ((BlockingObservation, UUID) -> BlockingListFeedback?)? { get set }
    func observeBrowser(_ target: BlockingObservation)
    func updateProtection(locked: Bool) -> BlockingProtectionState
    func blockApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String)
    /// T-061: Goalong never quits a blocked app by itself. The app in front is covered; a background one,
    /// or one Goalong cannot cover, is hidden. Only the member's click on « Quitter » asks it to quit.
    func blockApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String, returnTo: BlockingCoverReturn?)
    func blockSlowDownApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String)
    /// T-060 L1: a Goalong panel over the app in front, with the keyboard. Never terminate, hide or kill.
    func coverApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String, returnTo: BlockingCoverReturn?)
    func clearCover()
    var coveredTarget: BlockingObservation? { get }
    /// A screen of Blocage is up: a cover, a veil, a pause to wait, or the whole Mac.
    var showsScreen: Bool { get }
    func blockSite(_ target: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void)
    /// T-060 L3: the same veil, with « Finir en cours » when the presentation offers the day's grace.
    func blockSite(_ target: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void,
                   onGrace: @escaping () -> Void)
    /// T-060 L3: a quiet banner, once a day per list, when its quota nears its end. No activation, no focus.
    func softLimitWarning(_ target: BlockingObservation, listName: String, minutesLeft: Int)
    /// T-060 B: a quiet banner a few minutes before a block of `listName` starts (`start` = wall time). No activation, no focus.
    func upcomingBlockWarning(_ target: BlockingObservation, listName: String, start: Date, minutes: Int)
    func clearSite()
    func slowDown(_ target: BlockingObservation, presentation: BlockingFrictionPresentation, onRenounce: @escaping () -> Void, onContinue: @escaping () -> Void)
    func clearSlowDown()
    func renounceSlowDown(_ target: BlockingObservation)
    func continueSlowDown(_ target: BlockingObservation)
    func updateFreeze(_ freeze: BlockFreeze?)
    func returnToShield()
    func shutdown()
    func invalidateSiteActions()
}

extension BlockingEnforcementBackend {
    var siteActionStillRequired: ((BlockingObservation) -> Bool)? { get { nil } set {} }
    var codeRelease: ((String, UUID, BlockingController.CodeRelease) async -> BlockingPasswordResult)? { get { nil } set {} }
    var screenAct: ((BlockScreenAct, BlockScreenOffer, BlockingObservation) -> BlockScreenAnswer?)? { get { nil } set {} }
    var siteActionDeadline: ((BlockingObservation) -> Date?)? { get { nil } set {} }
    var onBlockPresented: ((BlockingObservation, UUID) -> BlockingListFeedback?)? { get { nil } set {} }
    func invalidateSiteActions() {}
    func blockSite(_ target: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void,
                   onGrace: @escaping () -> Void) {
        blockSite(target, presentation: presentation, onBreak: onBreak)
    }
    func softLimitWarning(_ target: BlockingObservation, listName: String, minutesLeft: Int) {}
    func upcomingBlockWarning(_ target: BlockingObservation, listName: String, start: Date, minutes: Int) {}
    func blockSlowDownApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) {}
    func blockApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String, returnTo: BlockingCoverReturn?) {
        blockApp(target, app: app, block: block, listName: listName)
    }
    func coverApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String, returnTo: BlockingCoverReturn?) {}
    func clearCover() {}
    var coveredTarget: BlockingObservation? { nil }
    var showsScreen: Bool { coveredTarget != nil }
    func slowDown(_ target: BlockingObservation, presentation: BlockingFrictionPresentation, onRenounce: @escaping () -> Void, onContinue: @escaping () -> Void) {}
    func clearSlowDown() {}
    func renounceSlowDown(_ target: BlockingObservation) {}
    func continueSlowDown(_ target: BlockingObservation) {}
}

/// Both answer while a modal window of Goalong is open: a block screen whose buttons are dead locks the whole Mac (D68).
final class BlockingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var worksWhenModal: Bool { get { true } set {} }
}
final class BlockingFreezePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var worksWhenModal: Bool { get { true } set {} }
}

/// What a blocked app is asked to do. No force-quit here on purpose: unsaved work is never lost.
protocol BlockingQuittableApp: AnyObject {
    var isTerminated: Bool { get }
    var isHidden: Bool { get }
    func terminate() -> Bool
    func hide() -> Bool
}
extension NSRunningApplication: BlockingQuittableApp {}

/// T-061 (2026-12-06: a list quit T3 Code and its running agents): what Goalong does to a blocked app by itself.
enum BlockingAppAction: Equatable {
    /// The Goalong cover goes over the app in front, with the keyboard.
    case cover
    /// The app was hidden: it keeps running and keeps its work.
    case hide
    /// Already hidden: nothing to do.
    case none
}

enum BlockingAppQuit {
    /// Never terminates: this is the only decision Goalong takes alone for a blocked app.
    static func enforce(_ app: BlockingQuittableApp, foreground: Bool, canCover: Bool) -> BlockingAppAction {
        if foreground, canCover { return .cover }
        guard !app.isTerminated, !app.isHidden else { return .none }
        _ = app.hide()
        return .hide
    }
    /// The one polite quit request, sent only from the member's click on « Quitter » in the cover.
    static func quitOnClick(_ app: BlockingQuittableApp) {
        guard !app.isTerminated else { return }
        _ = app.terminate()
    }
    /// After the polite quit request: an app still open (for example a save dialog) is hidden, never killed.
    /// Returns true when the app was hidden, so the notice stays on screen.
    @discardableResult static func followUp(_ app: BlockingQuittableApp, stillBlocked: Bool) -> Bool {
        guard stillBlocked, !app.isTerminated else { return false }
        _ = app.hide()
        return true
    }
}

/// In-process, user-session enforcement only. No system service or network access.
@MainActor final class StandardBlockingBackend: BlockingEnforcementBackend {
    var accessibilityAvailable: Bool { GoalongAccessibilityTrust.isTrusted }
    var canLockScreen: Bool { accessibilityAvailable }
    var appStillBlocked: ((BlockingObservation) -> Bool)?
    var siteActionStillRequired: ((BlockingObservation) -> Bool)?
    var codeRelease: ((String, UUID, BlockingController.CodeRelease) async -> BlockingPasswordResult)?
    var screenAct: ((BlockScreenAct, BlockScreenOffer, BlockingObservation) -> BlockScreenAnswer?)?
    private var codePanel: NSPanel?
    /// The password window over a blocked site or app is open (tests).
    var codePanelIsOpen: Bool { codePanel?.isVisible == true }
    /// « Noter pour ce soir » over a blocked site.
    private var notePanel: NSPanel?
    /// The page of a blocked site is covered (tests).
    var veilIsShown: Bool { veil != nil }
    /// The member types in this small window. A test answers in place of the window server.
    var typesIn: @MainActor (NSPanel) -> Bool = { NSApp.isActive && $0.isKeyWindow }
    /// The password or the note is being typed over a page that is still blocked.
    private var typesOverVeil: Bool {
        guard let end = veilPresentation?.end, end > Date() else { return false } // wall: the controller sends the veil in the wall frame
        return [codePanel, notePanel].contains { panel in panel.map { $0.isVisible && typesIn($0) } == true }
    }
    var siteActionDeadline: ((BlockingObservation) -> Date?)?
    var onBlockPresented: ((BlockingObservation, UUID) -> BlockingListFeedback?)?
    private(set) var appNoticeFeedback: BlockingListFeedback?
    private var observedBrowserSupport: [String: Bool] = [:]
    private var observedBrowserNames: [String: String] = [:]
    func observeBrowser(_ target: BlockingObservation) {
        guard target.isForeground, target.isBrowser, !target.bundleIdentifier.isEmpty else { return }
        observedBrowserSupport[target.bundleIdentifier] = target.url != nil || target.isInternalPage
        if observedBrowserNames[target.bundleIdentifier] == nil {
            observedBrowserNames[target.bundleIdentifier] = NSRunningApplication(processIdentifier: target.pid)?.localizedName
        }
    }
    var browsers: [BlockingBrowserSupport] {
        var result = [("com.apple.Safari", "Safari"), ("com.google.Chrome", "Chrome"), ("com.microsoft.edgemac", "Edge"),
         ("com.brave.Browser", "Brave"), ("company.thebrowser.Browser", "Arc"), ("at.studio.AsideBrowser", "Aside"), ("org.mozilla.firefox", "Firefox")]
            .map { BlockingBrowserSupport(bundleIdentifier: $0.0, name: $0.1, supported: accessibilityAvailable && (observedBrowserSupport[$0.0] ?? ($0.0 != "org.mozilla.firefox"))) }
        for (id, supported) in observedBrowserSupport where !result.contains(where: { $0.bundleIdentifier == id }) {
            result.append(BlockingBrowserSupport(bundleIdentifier: id, name: observedBrowserNames[id] ?? id, supported: accessibilityAvailable && supported))
        }
        return result
    }
    private let tabLane = BlockingTabAXLane()
    private let tabRuleAuthority = BlockingTabRuleAuthority()
    private var tabPermit: AXRequestPermit?
    private var renouncedTarget: BlockingObservation?
    private var tabIsRenounce = false
    private var frictionPanel: SlowDownPanel?
    private var veil: NSPanel?
    private var veilHost: NSHostingView<AnyView>?
    private var veilPresentation: BlockingVeilPresentation?
    private var notice: NSPanel?
    private var shields: [NSPanel] = []
    private var veilTarget: BlockingObservation?
    private var lastTabClose = Date.distantPast
    private var veilClear: DispatchWorkItem?
    private var noticeClear: DispatchWorkItem?
    private var terminations: [Int32: DispatchWorkItem] = [:]
    private var freeze: BlockFreeze?
    private var savedPresentation: NSApplication.PresentationOptions?
    private var screenToken: NSObjectProtocol?
    private var lockTimer: Timer?
    private var requestedLogin = false
    private var loginError: String?
    private var loginStatus: SMAppService.Status?
    private var loginStatusRead = Date.distantPast
    private var loginStatusReading = false

    /// `SMAppService.status` is a synchronous XPC round trip to smd (measured at ~300 ms)
    /// and `updateProtection` runs on every blocking refresh. The status is read once
    /// synchronously, then refreshed off the main thread at most every 30 s.
    private func currentLoginStatus() -> SMAppService.Status {
        guard let status = loginStatus else {
            let status = SMAppService.mainApp.status
            loginStatus = status; loginStatusRead = Date() // wall: login-status cache
            return status
        }
        if Date().throttleElapsed(since: loginStatusRead) > 30, !loginStatusReading { // wall: login-status cache
            loginStatusReading = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let next = SMAppService.mainApp.status
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loginStatusReading = false
                    if self.loginStatus != nil { self.loginStatus = next; self.loginStatusRead = Date() } // wall: login-status cache
                }
            }
        }
        return status
    }

    func updateProtection(locked: Bool) -> BlockingProtectionState {
        // Goalong Dev: no login item, and no status read. The installed Goalong keeps the real protection.
        guard GoalongLoginItemGate.isAllowed else { return BlockingProtectionState() }
        let preferences = BackgroundContinuityPreferences()
        let before = currentLoginStatus()
        let forced = preferences.blockingForcedLogin
        switch BackgroundContinuityPreferences.blockingLoginAction(
            locked: locked, registered: before == .enabled || before == .requiresApproval, requested: requestedLogin,
            forced: forced, consentEnabled: forced && GoalongCapabilityConsentStore.shared.isEnabled(.launchAtLogin)) {
        case .register:
            requestedLogin = true
            do { try GoalongLoginItemGate.perform { try SMAppService.mainApp.register() }; preferences.blockingForcedLogin = true }
            catch { loginError = "Ouverture de session indisponible : \(GoalongUserFacingError.message(error))" }
            loginStatus = nil
        case .release:
            // The lock is over: give the member back the choice they made (off).
            try? GoalongLoginItemGate.perform { try SMAppService.mainApp.unregister() }
            preferences.blockingForcedLogin = false
            loginStatus = nil
        case .none:
            if !locked && forced { preferences.blockingForcedLogin = false }
        }
        if !locked { requestedLogin = false }
        var result = BlockingProtectionState()
        let status = currentLoginStatus()
        result.launchAtLogin = status == .enabled
        if locked && !result.launchAtLogin {
            result.component = status == .requiresApproval ? .awaitingApproval : .failed(loginError ?? tu("Activez Goalong dans \(LoginItemsPanel.path)."))
        }
        return result
    }
    func blockApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) {
        blockApp(target, app: app, block: block, listName: listName, returnTo: nil)
    }
    func blockApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String, returnTo: BlockingCoverReturn?) {
        guard !BlockingRules.exempt(target), let running = NSRunningApplication(processIdentifier: target.pid),
              running.activationPolicy == .regular, running.bundleIdentifier == target.bundleIdentifier else { return }
        // The covered app stays visible behind its cover, even when Goalong took the keyboard.
        if coverTarget?.pid == target.pid, !coverPanels.isEmpty, !target.isForeground { return }
        switch BlockingAppQuit.enforce(running, foreground: target.isForeground, canCover: !NSScreen.screens.isEmpty) {
        case .cover:
            coverApp(target, app: app, block: block, listName: listName, returnTo: returnTo)
            guard coverPanels.isEmpty else { return }
            // No cover could be shown: hide, never quit.
            if !running.isHidden { _ = running.hide(); showAppNotice(target, app: app, block: block, listName: listName, held: true) }
        case .hide:
            showAppNotice(target, app: app, block: block, listName: listName, held: true)
        case .none:
            break
        }
    }
    private func showAppNotice(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String,
                               held: Bool = false) {
        let screen = target.windowFrame.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(Self.appKitFrame(frame)) } } ?? NSScreen.main
        guard let screen else { return }
        if let id = block.feedback?.listID { appNoticeFeedback = onBlockPresented?(target, id) ?? block.feedback }
        let height = BlockedAppNotice.height(appNoticeFeedback, held: held)
        let frame = NSRect(x: screen.visibleFrame.midX - 190, y: screen.visibleFrame.maxY - 16 - height, width: 380, height: height)
        let panel = notice ?? makePanel(frame: frame)
        panel.contentView = host(BlockedAppNotice(app: app, end: block.end, lock: block.lock, listName: listName,
                                                  feedback: appNoticeFeedback, held: held), frame: frame)
        panel.setFrame(frame, display: true); panel.orderFrontRegardless(); notice = panel
        noticeClear?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.notice?.close(); self?.notice = nil; self?.appNoticeFeedback = nil }
        noticeClear = work; DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }
    func softLimitWarning(_ target: BlockingObservation, listName: String, minutesLeft: Int) {
        showQuietBanner(target, height: BlockingSoftLimitNotice.height,
                        view: BlockingSoftLimitNotice(listName: listName, minutesLeft: minutesLeft), seconds: 6)
    }
    func upcomingBlockWarning(_ target: BlockingObservation, listName: String, start: Date, minutes: Int) {
        showQuietBanner(target, height: BlockingUpcomingNotice.height,
                        view: BlockingUpcomingNotice(listName: listName, start: start, minutes: minutes), seconds: 8)
    }
    /// A banner at the top of the screen in front; never activates Goalong, never takes the keyboard.
    private func showQuietBanner<V: View>(_ target: BlockingObservation, height: CGFloat, view: V, seconds: Double) {
        let screen = target.windowFrame.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(Self.appKitFrame(frame)) } } ?? NSScreen.main
        guard let screen else { return }
        let frame = NSRect(x: screen.visibleFrame.midX - 190, y: screen.visibleFrame.maxY - 16 - height, width: 380, height: height)
        let panel = notice ?? makePanel(frame: frame)
        panel.contentView = host(view, frame: frame)
        panel.setFrame(frame, display: true); panel.orderFrontRegardless(); notice = panel
        noticeClear?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.notice?.close(); self?.notice = nil; self?.appNoticeFeedback = nil }
        noticeClear = work; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    /// Even an exhausted quota of a slow-down list preserves the member's open work.
    func blockSlowDownApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) {
        guard !BlockingRules.exempt(target), let running = NSRunningApplication(processIdentifier: target.pid),
              running.bundleIdentifier == target.bundleIdentifier, running.activationPolicy == .regular else { return }
        terminations[target.pid]?.cancel(); terminations[target.pid] = nil
        running.hide()
        showAppNotice(target, app: app, block: block, listName: listName)
    }
    // MARK: Cover (T-060 L1)

    private var coverPanels: [NSPanel] = []
    private var coverTarget: BlockingObservation?
    private var coverPresentation: CoveredAppPresentation?
    private var coverReturn: BlockingCoverReturn?
    private var coverTokens: [NSObjectProtocol] = []
    private var coverInputs: (app: BlockAppRule, block: BlockingActiveBlock, listName: String)?
    var coveredTarget: BlockingObservation? { coverTarget }
    var showsScreen: Bool { coverTarget != nil || veil != nil || frictionPanel != nil || !shields.isEmpty }

    func coverApp(_ target: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String, returnTo: BlockingCoverReturn?) {
        guard !BlockingRules.exempt(target), let running = NSRunningApplication(processIdentifier: target.pid),
              running.bundleIdentifier == target.bundleIdentifier, running.activationPolicy == .regular else { return }
        coverInputs = (app, block, listName)
        if let id = block.feedback?.listID { _ = onBlockPresented?(target, id) }
        // Only a still-running app is offered: the cover never launches anything.
        let back = returnTo.flatMap { value -> BlockingCoverReturn? in
            guard value.pid != target.pid, value.bundleIdentifier != target.bundleIdentifier,
                  let other = NSRunningApplication(processIdentifier: value.pid), !other.isTerminated,
                  other.bundleIdentifier == value.bundleIdentifier else { return nil }
            return value
        }
        let returnName = back.flatMap { value in NSRunningApplication(processIdentifier: value.pid).map { $0.localizedName ?? value.bundleIdentifier } }
        let presentation = CoveredAppPresentation(appName: running.localizedName ?? app.name, bundleIdentifier: target.bundleIdentifier,
                                                  listName: listName, end: block.end, lock: block.lock, returnName: returnName,
                                                  screen: block.screen ?? BlockScreenOffer())
        coverTarget = target; coverReturn = back
        if coverPresentation != presentation || coverPanels.isEmpty { coverPresentation = presentation; rebuildCover() }
        if coverTokens.isEmpty {
            coverTokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.rebuildCover() }
            })
            coverTokens.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                Task { @MainActor in if let self, pid != nil, pid == self.coverTarget?.pid { self.clearCover() } }
            })
        }
        for panel in coverPanels { panel.orderFrontRegardless() }
        // The keyboard comes to Goalong, so typing never reaches the covered app.
        NSApp.activate(ignoringOtherApps: true); coverPanels.first?.makeKeyAndOrderFront(nil)
        // A question of Goalong already open stays over the cover, with the keyboard.
        if let asked = NSApp.modalWindow { ProofWindow.keepInSight(asked); asked.makeKey() }
    }
    private func rebuildCover() {
        for panel in coverPanels { panel.close() }; coverPanels.removeAll()
        guard let presentation = coverPresentation, coverTarget != nil else { return }
        for screen in NSScreen.screens {
            let panel = BlockingFreezePanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            configure(panel)
            // Above the Dock and every app window, under the menu bar: Goalong's menu stays reachable.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
            panel.contentView = host(CoveredAppShield(presentation: presentation, onReturn: { [weak self] in self?.returnFromCover() },
                                                         onHide: { [weak self] in self?.hideFromCover() },
                                                         onQuit: { [weak self] in self?.quitFromCover() },
                                                         onOpen: { [weak self] in self?.openFromBlockScreen($0) },
                                                         release: codeReleaseAction(presentation.screen),
                                                         onRoutine: { [weak self] in self?.openRoutineFromCover($0) },
                                                         onAct: { [weak self] in self?.actFromCover($0) }), frame: screen.frame)
            panel.setFrame(screen.frame, display: true); panel.orderFrontRegardless(); coverPanels.append(panel)
        }
    }
    /// T-063 point 3: the code closure for one list's screen, nil when the screen offers no code.
    private func codeReleaseAction(_ offer: BlockScreenOffer) -> BlockingCodeReleaseView.Release? {
        guard offer.codeRelease, let listID = offer.listID, codeRelease != nil else { return nil }
        return { [weak self] typed, what in
            guard let release = self?.codeRelease else { return .refused(reason: "Goalong ne peut pas vérifier le code maintenant.") }
            return await release(typed, listID, what)
        }
    }
    /// T-063 point 2: a member's click on an open button. An app already running comes forward; otherwise it opens
    /// through the reviewed LaunchServices policy (a local app bundle, or an https / loopback address). Never automatic.
    private func openFromBlockScreen(_ action: BlockOpenAction) {
        guard action.validationError == nil else { return }
        if let id = action.bundleIdentifier {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { !$0.isTerminated }) {
                running.unhide(); running.activate(options: [.activateIgnoringOtherApps])
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                GoalongWorkspaceOpenPolicy.open(url, purpose: .localFile)
            }
        } else if let value = action.url, let url = BlockOpenAction.openableURL(value) {
            GoalongWorkspaceOpenPolicy.open(url, purpose: .plannedContext)
        }
    }
    /// T-063 point 3: the veil never takes the keyboard; « Saisir le code… » opens this small key panel over it.
    func showCodePanel(_ offer: BlockScreenOffer) {
        guard let release = codeReleaseAction(offer) else { return }
        closeCodePanel()
        let size = CGSize(width: 440, height: 230)
        let anchor = veil?.frame ?? NSScreen.main?.frame ?? .zero
        let frame = CGRect(x: anchor.midX - size.width / 2, y: anchor.midY - size.height / 2, width: size.width, height: size.height)
        let panel = BlockingFreezePanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        configure(panel); panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        let card = BlockingCodeReleaseView(release: release, onCancel: { [weak self] in self?.endTyping { $0.closeCodePanel() } },
                                           onDone: { [weak self] in self?.endTyping { $0.closeCodePanel() } })
            .padding(24).frame(width: size.width, height: size.height)
            .background(LHTheme.pageBackground).foregroundStyle(LHTheme.text)
        panel.contentView = host(card, frame: frame)
        panel.setFrame(frame, display: true)
        codePanel = panel
        // The member asked to type: Goalong takes the keyboard for this field only.
        NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
    }
    private func closeCodePanel() { codePanel?.close(); codePanel = nil }
    /// The veil never takes the keyboard: like the code, the note has its own small panel, on this click only.
    private func showNotePanel() {
        closeNotePanel()
        let size = CGSize(width: 460, height: 210), anchor = veil?.frame ?? NSScreen.main?.frame ?? .zero
        let frame = CGRect(x: anchor.midX - size.width / 2, y: anchor.midY - size.height / 2, width: size.width, height: size.height)
        let panel = BlockingFreezePanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        configure(panel); panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        panel.contentView = host(BlockingNotePanelView(notes: .current) { [weak self] in self?.endTyping { $0.closeNotePanel() } }, frame: frame)
        panel.setFrame(frame, display: true)
        notePanel = panel
        NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
    }
    private func closeNotePanel() { notePanel?.close(); notePanel = nil }
    /// The small window is done: the browser comes back in front (activation only, never a launch), and the next reading of its
    /// page covers it again or opens it. A member who already went elsewhere is not called back.
    private func endTyping(_ close: (StandardBlockingBackend) -> Void) {
        let back = typesOverVeil ? veilTarget : nil
        close(self)
        guard let back, let running = NSRunningApplication(processIdentifier: back.pid), running.bundleIdentifier == back.bundleIdentifier,
              !running.isTerminated else { return }
        running.activate(options: [.activateIgnoringOtherApps])
    }
    private func returnFromCover() {
        guard let back = coverReturn else { return }
        // Activation only, never a launch (privacy audit: one reviewed launcher in this file).
        guard let running = NSRunningApplication(processIdentifier: back.pid), running.bundleIdentifier == back.bundleIdentifier,
              !running.isTerminated else { return }
        running.activate(options: [.activateIgnoringOtherApps])
        // The activation of that app lifts the cover through `enforce`.
    }
    /// « Masquer » (default): the app keeps running, hidden; the cover lifts. Back to the last allowed app if any.
    private func hideFromCover() {
        guard let target = coverTarget else { return }
        let back = coverReturn
        if let running = NSRunningApplication(processIdentifier: target.pid), running.bundleIdentifier == target.bundleIdentifier,
           !running.isTerminated { _ = running.hide() }
        clearCover()
        if let back, let other = NSRunningApplication(processIdentifier: back.pid), other.bundleIdentifier == back.bundleIdentifier,
           !other.isTerminated { other.activate(options: [.activateIgnoringOtherApps]) }
    }
    /// « Continuer la routine »: the app is hidden as by « Masquer », and Goalong comes forward on the routine.
    private func openRoutineFromCover(_ id: UUID) {
        if let target = coverTarget, let running = NSRunningApplication(processIdentifier: target.pid),
           running.bundleIdentifier == target.bundleIdentifier, !running.isTerminated { _ = running.hide() }
        clearCover()
        BlockingRuntime.shared.onRoutine?(id)
    }
    /// « C’est fait » or « Passer ». The engine lifts the cover when nothing closes the app any more: it then comes back in
    /// front (activation only, never a launch).
    private func actFromCover(_ act: BlockScreenAct) -> BlockScreenAnswer? {
        guard let target = coverTarget, let asked = coverPresentation?.screen, let answer = screenAct?(act, asked, target) else { return nil }
        if coverTarget == nil, let running = NSRunningApplication(processIdentifier: target.pid), running.bundleIdentifier == target.bundleIdentifier,
           !running.isTerminated { running.activate(options: [.activateIgnoringOtherApps]) }
        return answer
    }
    /// « Quitter » : a polite quit request, only on this click. An app that stays (a save dialog) is hidden, never killed.
    private func quitFromCover() {
        guard let target = coverTarget, let running = NSRunningApplication(processIdentifier: target.pid),
              running.bundleIdentifier == target.bundleIdentifier, !running.isTerminated else { return }
        let inputs = coverInputs
        BlockingAppQuit.quitOnClick(running)
        terminations[target.pid]?.cancel()
        let work = DispatchWorkItem { [weak self, running] in
            guard let self else { return }
            self.terminations[target.pid] = nil
            // Retain and revalidate the original object, never a potentially recycled PID.
            let stillBlocked = running.activationPolicy == .regular && running.bundleIdentifier == target.bundleIdentifier
                && self.appStillBlocked?(target) == true
            guard BlockingAppQuit.followUp(running, stillBlocked: stillBlocked) else { return }
            if self.coverTarget?.pid == target.pid { self.clearCover() }
            if let inputs { self.showAppNotice(target, app: inputs.app, block: inputs.block, listName: inputs.listName, held: true) }
        }
        terminations[target.pid] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
    func clearCover() {
        guard coverTarget != nil || !coverPanels.isEmpty else { return }
        for panel in coverPanels { panel.close() }; coverPanels.removeAll()
        for token in coverTokens { NotificationCenter.default.removeObserver(token); NSWorkspace.shared.notificationCenter.removeObserver(token) }
        coverTokens.removeAll()
        coverTarget = nil; coverPresentation = nil; coverReturn = nil; coverInputs = nil
    }

    func blockSite(_ target: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void) {
        blockSite(target, presentation: presentation, onBreak: onBreak, onGrace: {})
    }
    func blockSite(_ target: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void,
                   onGrace: @escaping () -> Void) {
        var presentation = presentation
        if let id = presentation.feedback?.listID { presentation.feedback = onBlockPresented?(target, id) ?? presentation.feedback }
        veilClear?.cancel(); veilClear = nil
        let frame = target.windowFrame.map(Self.appKitFrame) ?? (NSScreen.main?.frame ?? .zero)
        let panel = veil ?? makePanel(frame: frame)
        // One hosting view per veil; rebuild its content only when what it says changes.
        if veilHost == nil || veilPresentation != presentation {
            let offer = presentation.screen
            let content = AnyView(BlockedSiteVeil(presentation: presentation, onBreak: onBreak, onGrace: onGrace,
                                                  onOpen: { [weak self] in self?.openFromBlockScreen($0) },
                                                  onCode: { [weak self] in self?.showCodePanel(offer) },
                                                  onNote: { [weak self] in self?.showNotePanel() },
                                                  onRoutine: { BlockingRuntime.shared.onRoutine?($0) },
                                                  onAct: { [weak self] in self?.screenAct?($0, offer, self?.veilTarget ?? target) })
                .tint(LHTheme.accent).goalongControls())
            if let veilHost { veilHost.rootView = content } else {
                let host = NSHostingView(rootView: content)
                host.sizingOptions = []; host.frame = CGRect(origin: .zero, size: frame.size); host.autoresizingMask = [.width, .height]
                panel.contentView = host; veilHost = host
            }
            veilPresentation = presentation
        }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.alphaValue = 1; panel.orderFrontRegardless(); veil = panel
        if !presentation.keepsTab, veilTarget?.pid != target.pid || veilTarget?.windowBoundary != target.windowBoundary
            || veilTarget?.url != target.url || veilTarget?.privateWindow != target.privateWindow
            || target.at.throttleElapsed(since: lastTabClose) >= 1.5 {
            lastTabClose = target.at
            closeTab(target)
        }
        veilTarget = target
    }
    func clearSite() {
        if !tabIsRenounce { invalidateSiteActions() }
        guard veil != nil, veilClear == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // The password or the note being typed puts Goalong in front: the page behind stays covered until that is done.
            if self.typesOverVeil { self.veilClear = nil; self.clearSite(); return }
            let panel = self.veil
            NSAnimationContext.runAnimationGroup { context in
                context.duration = GoalongMotionPreference.reduced() ? 0 : 0.2; panel?.animator().alphaValue = 0
            } completionHandler: { panel?.close() }
            self.veil = nil; self.veilHost = nil; self.veilPresentation = nil; self.veilTarget = nil; self.veilClear = nil
            // The note and the password window stay when the member goes to another app and comes back. Neither opens
            // anything: the password is still asked.
        }
        veilClear = work; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }
    func slowDown(_ target: BlockingObservation, presentation: BlockingFrictionPresentation, onRenounce: @escaping () -> Void, onContinue: @escaping () -> Void) {
        if !target.isBrowser {
            guard let app = NSRunningApplication(processIdentifier: target.pid), app.bundleIdentifier == target.bundleIdentifier, app.activationPolicy == .regular else { return }
            app.hide()
        }
        let panel = frictionPanel ?? SlowDownPanel()
        panel.show(target, presentation: presentation, onRenounce: onRenounce, onContinue: onContinue)
        frictionPanel = panel
    }
    func clearSlowDown() {
        frictionPanel?.close(); frictionPanel = nil
    }
    func renounceSlowDown(_ target: BlockingObservation) { if target.isBrowser { closeTab(target, renounce: true) } }
    func continueSlowDown(_ target: BlockingObservation) {
        guard !target.isBrowser, let app = NSRunningApplication(processIdentifier: target.pid), app.bundleIdentifier == target.bundleIdentifier, app.activationPolicy == .regular else { return }
        app.unhide(); app.activate(options: [.activateIgnoringOtherApps])
    }
    func updateFreeze(_ proposed: BlockFreeze?) {
        var value = proposed
        if value?.mode == .lockScreen && !accessibilityAvailable { value?.mode = .shield }
        guard value != freeze else { return }
        let wasFreezing = freeze != nil
        freeze = value
        lockTimer?.invalidate(); lockTimer = nil
        if value == nil {
            for shield in shields { shield.close() }; shields.removeAll()
            if let savedPresentation { NSApp.presentationOptions = savedPresentation; self.savedPresentation = nil }
            if let screenToken { NotificationCenter.default.removeObserver(screenToken); self.screenToken = nil }
            return
        }
        if let value, value.mode == .lockScreen {
            // A one-second fallback also catches missed unlock notifications without a second foreground observer.
            if !wasFreezing { lockSession() }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.freeze?.end ?? .distantPast > Date() else { return } // wall: the controller sends the freeze in the wall frame
                    if ForegroundSessionAvailability.isAvailable() { self.lockSession() }
                }
            }
            timer.tolerance = 0.1 // ≈10 % of the 1 s fallback poll.
            RunLoop.main.add(timer, forMode: .common); lockTimer = timer
        } else {
            if savedPresentation == nil { savedPresentation = NSApp.presentationOptions }
            // Session termination remains available: disableSessionTermination also disables shutdown/restart.
            NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableForceQuit, .disableHideApplication]
            rebuildShields()
            if screenToken == nil {
                screenToken = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.rebuildShields() }
                }
            }
            returnToShield()
        }
    }
    private func rebuildShields() {
        for shield in shields { shield.close() }; shields.removeAll()
        guard let freeze, freeze.mode == .shield else { return }
        for screen in NSScreen.screens {
            let panel = BlockingFreezePanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            configure(panel)
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
            panel.contentView = host(FrozenMacShield(freeze: freeze, onOpen: { [weak self] app in self?.openAllowed(app) }), frame: screen.frame)
            panel.setFrame(screen.frame, display: true); panel.orderFrontRegardless(); shields.append(panel)
        }
        // A screen change rebuilds the shields in front of everything. An app the current freeze allows stays usable;
        // any other front app keeps them in front, and `enforce` raises them again on the next switch (bugs-cycle-de-vie-03).
        if Self.shieldsStayBehind(frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, freeze: freeze) { lowerShields() }
    }
    /// True only while the front app is one the current freeze allows. Goalong itself, an unknown app or a lifted
    /// permission keep the shields in front.
    nonisolated static func shieldsStayBehind(frontmost bundleIdentifier: String?, freeze: BlockFreeze?) -> Bool {
        guard let freeze, freeze.mode == .shield, let bundleIdentifier else { return false }
        return freeze.allowedApps.contains { $0.bundleIdentifier == bundleIdentifier }
    }
    private func lowerShields() {
        for shield in shields { shield.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1); shield.orderBack(nil) }
    }
    /// The Goalong family is never blocked: a freeze in one Goalong never hides the other one.
    nonisolated static func hidesBehindKeptApps(_ bundleIdentifier: String?, kept: Set<String>) -> Bool {
        guard let bundleIdentifier else { return true }
        return !kept.contains(bundleIdentifier) && !ProductIdentity.isGoalong(bundleIdentifier)
    }
    private func openAllowed(_ app: BlockAppRule) {
        guard freeze?.allowedApps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) == true,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) else { return }
        // Kept apps come forward alone: every other app is hidden, so nothing else shows above the shield.
        let kept = Set(freeze?.allowedApps.map(\.bundleIdentifier) ?? [])
        for other in NSWorkspace.shared.runningApplications where other.activationPolicy == .regular
            && other.processIdentifier != ProcessInfo.processInfo.processIdentifier
            && Self.hidesBehindKeptApps(other.bundleIdentifier, kept: kept) {
            other.hide()
        }
        let config = NSWorkspace.OpenConfiguration(); config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] app, error in
            Task { @MainActor in
                guard error == nil, let app, self?.freeze?.allowedApps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) == true else { return }
                self?.lowerShields()
            }
        }
    }
    func returnToShield() {
        guard freeze?.mode == .shield else { return }
        for shield in shields { shield.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1); shield.orderFrontRegardless() }
        NSApp.activate(ignoringOtherApps: true); shields.first?.makeKeyAndOrderFront(nil)
    }
    private func lockSession() {
        guard accessibilityAvailable else { returnToShield(); return }
        // Fixed macOS Lock Screen shortcut; no text capture or arbitrary automation.
        let down = CGEvent(keyboardEventSource: nil, virtualKey: 12, keyDown: true)
        let up = CGEvent(keyboardEventSource: nil, virtualKey: 12, keyDown: false)
        down?.flags = [.maskControl, .maskCommand]; up?.flags = [.maskControl, .maskCommand]
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
    }
    func shutdown() {
        invalidateSiteActions()
        clearSlowDown()
        clearCover()
        updateFreeze(nil)
        veilClear?.cancel(); noticeClear?.cancel()
        for work in terminations.values { work.cancel() }; terminations.removeAll()
        veil?.close(); veil = nil; veilHost = nil; veilPresentation = nil; notice?.close(); notice = nil
        closeCodePanel(); closeNotePanel()
        // mainApp is shared with LaunchAtLoginManager. Keep registration: ownership may
        // have become the member's preference since this backend first registered it.
    }
    private func makePanel(frame: CGRect) -> NSPanel {
        let panel = BlockingPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configure(panel); panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        return panel
    }
    private func configure(_ panel: NSPanel) {
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = false; panel.hasShadow = false
    }
    private func host<V: View>(_ view: V, frame: CGRect) -> NSView {
        let host = NSHostingView(rootView: view.tint(LHTheme.accent).goalongControls())
        host.sizingOptions = []; host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]; return host
    }
    static func appKitFrame(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - frame.maxY, width: frame.width, height: frame.height)
    }
    func invalidateSiteActions() { tabRuleAuthority.invalidate(); tabPermit?.revoke(); tabPermit = nil; renouncedTarget = nil }

    private func closeTab(_ target: BlockingObservation, renounce: Bool = false) {
        guard accessibilityAvailable, let application = NSRunningApplication(processIdentifier: target.pid),
              application.bundleIdentifier == target.bundleIdentifier, !application.isTerminated else { return }
        invalidateSiteActions()
        guard let deadline = siteActionDeadline?(target), deadline > Date() else { return } // wall: the controller sends the deadline in the wall frame
        let rulePermit = tabRuleAuthority.permit(until: deadline)
        let permit = AXRequestPermit(); tabPermit = permit
        tabIsRenounce = renounce
        if renounce { renouncedTarget = target }
        tabLane.request(target, permit: permit, rulePermit: rulePermit, stillCurrent: {
            !application.isTerminated && application.bundleIdentifier == target.bundleIdentifier
                && NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
                && ForegroundSessionAvailability.isAvailable() && GoalongAccessibilityTrust.isTrusted
        }, revalidate: { [weak self] completion in
            guard let self, permit.isValid else { completion(false); return }
            let veiled = self.veilTarget.map {
                $0.pid == target.pid && $0.windowBoundary == target.windowBoundary && $0.url == target.url
                    && $0.privateWindow == target.privateWindow && (self.veilPresentation?.end ?? .distantPast) > Date() // wall: the controller sends the veil in the wall frame
            } ?? false
            let renounced = self.renouncedTarget.map {
                $0.pid == target.pid && $0.windowBoundary == target.windowBoundary && $0.url == target.url

            } ?? false
            completion((veiled || renounced) && self.accessibilityAvailable
                && (self.siteActionStillRequired?(target) ?? true))
        }, fallback: {
            let down = CGEvent(keyboardEventSource: nil, virtualKey: 13, keyDown: true)
            let up = CGEvent(keyboardEventSource: nil, virtualKey: 13, keyDown: false)
            down?.flags = .maskCommand; up?.flags = .maskCommand
            down?.postToPid(target.pid); up?.postToPid(target.pid)
        })
    }
}
#endif
