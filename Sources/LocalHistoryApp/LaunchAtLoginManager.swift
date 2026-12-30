import AppleScreenTime
#if os(macOS)
    import AppKit
    import Combine
    import Foundation
    import LocalHistoryCore
    import ServiceManagement

    /// The System Settings pane where macOS lets an app open at login and run in the background.
    /// macOS 15 renamed it « Ouverture et extensions »; every help text names it through here (UI-13).
    enum LoginItemsPanel {
        static let path: String = {
            if #available(macOS 15, *) { return "Réglages Système › Général › Ouverture et extensions" }
            return "Réglages Système › Général › Ouverture"
        }()
    }

    @MainActor
    final class LaunchAtLoginManager: ObservableObject {
        enum State: Equatable {
            case enabled
            case disabled
            case requiresApproval
            case unavailable
        }

        @Published private(set) var state: State = .disabled
        @Published private(set) var isChanging = false
        @Published private(set) var message: String?

        private var reading = false
        private var generation = 0
        /// The one Settings shows. Its rows come and go with each letter typed in the search: a manager per appearance asked
        /// macOS for the login state each time, on the main thread (measured: two thirds of the typing lag, 2026-12-30).
        static let shared = LaunchAtLoginManager()
        /// Gallery only: a fixed state instead of the system's, never read again by `refresh()`.
        nonisolated(unsafe) static var galleryState: State?

        init() {
            state = Self.galleryState ?? Self.state(for: SMAppService.mainApp.status)
        }

        var isEnabled: Bool {
            state == .enabled
        }

        var isRegistered: Bool {
            state == .enabled || state == .requiresApproval
        }

        var requiresApproval: Bool {
            state == .requiresApproval
        }

        var statusTitle: String {
            switch state {
            case .enabled:
                return "Démarre automatiquement"
            case .requiresApproval:
                return "Autorisation requise"
            case .disabled:
                return "Démarre seulement à l’ouverture"
            case .unavailable:
                return "État indisponible"
            }
        }

        var statusDetail: String {
            switch state {
            case .enabled:
                return "\(ProductIdentity.displayName) sera prêt après chaque ouverture de session."
            case .requiresApproval:
                return tu("Autorisez \(PermissionSetupCopy.macOSListName()) dans \(LoginItemsPanel.path).")
            case .disabled:
                return tu("Vous pouvez toujours ouvrir \(ProductIdentity.displayName) vous-même à tout moment.")
            case .unavailable:
                return "macOS n’a pas pu lire l’état de l’ouverture de session."
            }
        }

        /// The value a switch may show. An unread state is unknown, never drawn as "off" (UI-43).
        var switchValue: Bool? { Self.switchValue(for: state) }

        nonisolated static func switchValue(for state: State) -> Bool? {
            switch state {
            case .enabled, .requiresApproval: return true
            case .disabled: return false
            case .unavailable: return nil
            }
        }

        nonisolated static func state(for status: SMAppService.Status) -> State {
            switch status {
            case .enabled: return .enabled
            case .requiresApproval: return .requiresApproval
            case .notRegistered: return .disabled
            case .notFound: return .unavailable
            @unknown default: return .unavailable
            }
        }

        /// `SMAppService.status` is a synchronous XPC round trip: read it off the main thread,
        /// one read at a time, and drop a result older than a change made meanwhile.
        func refresh() {
            if let fixed = Self.galleryState { if state != fixed { state = fixed }; return }
            guard !reading else { return }
            reading = true
            let started = generation
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let next = Self.state(for: SMAppService.mainApp.status)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.reading = false
                    if self.generation == started { self.state = next }
                }
            }
        }

        /// A user action needs the result now (the caller reads `requiresApproval` right after).
        private func readNow() {
            generation += 1
            state = Self.state(for: SMAppService.mainApp.status)
        }

        /// Same rule as Settings: a locked block keeps Goalong at login until it ends.
        var heldByBlocking: Bool {
            isRegistered && BlockingRuntime.shared.controller?.hasLocks == true
        }

        @discardableResult
        func setEnabled(_ enabled: Bool, channel: GoalongBuildChannel = .current) -> Bool {
            guard channel.allowsLoginItems else {
                message = "Goalong Dev ne gère pas l’ouverture de session : c’est le rôle de Goalong installé."
                // Turning it off needs no change, so it succeeds; only turning it on is refused.
                return !enabled
            }
            isChanging = true
            message = nil
            defer {
                isChanging = false
                readNow()
            }

            do {
                let service = SMAppService.mainApp
                if enabled {
                    switch service.status {
                    case .enabled, .requiresApproval:
                        break
                    case .notRegistered, .notFound:
                        try service.register()
                    @unknown default:
                        try service.register()
                    }
                } else {
                    switch service.status {
                    case .notRegistered, .notFound:
                        break
                    case .enabled, .requiresApproval:
                        try service.unregister()
                    @unknown default:
                        try service.unregister()
                    }
                }
                return true
            } catch {
                message = "Le lancement à l’ouverture de session n’a pas pu être modifié."
                return false
            }
        }

        func suggestedOnboardingPreference(defaults: UserDefaults = GoalongDefaults.standard) -> Bool {
            let consent = GoalongCapabilityConsentStore.shared.document.consent(for: .launchAtLogin)
            return BackgroundContinuityPreferences.suggestedLoginPreference(
                storedPreference: defaults.object(forKey: "launchAtLoginPreference") as? Bool,
                consentEnabled: consent.enabled,
                consentWasRecorded: consent.changedAt != nil,
                systemEnabled: isRegistered
            )
        }

        @discardableResult
        func setUserPreference(_ enabled: Bool, surface: GoalongConsentSurface) -> Bool {
            guard GoalongCapabilityConsentStore.shared.set(.launchAtLogin, enabled: enabled, surface: surface) else {
                message = tu("Votre préférence de démarrage n’a pas pu être enregistrée. Réessayez.")
                return false
            }
            // Save explicit opt-outs even when the previous consent was already off.
            // Never re-register in refresh(), after a wake, or merely after an update.
            GoalongDefaults.standard.set(enabled, forKey: "launchAtLoginPreference")
            let preferences = BackgroundContinuityPreferences()
            if BackgroundContinuityPreferences.keepsLoginItem(enabled: enabled, registered: isRegistered,
                                                              lockActive: BlockingRuntime.shared.controller?.hasLocks == true) {
                // Never escape a lock by a reboot. Blocage removes the item when the lock ends.
                preferences.blockingForcedLogin = true
                message = Self.heldMessage
                return true
            }
            // An explicit choice belongs to the member: Blocage must not undo it later.
            preferences.blockingForcedLogin = false
            return setEnabled(enabled)
        }

        static let heldMessage = "Un blocage verrouillé est en cours : Goalong reste dans l’ouverture de session jusqu’à la fin."


        func openLoginItemsSettings() {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
#endif
