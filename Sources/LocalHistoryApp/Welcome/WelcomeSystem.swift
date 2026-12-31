#if os(macOS)
import AppleScreenTime
import Foundation
import LocalHistoryCore

/// What the recorder really received since Goalong is open. Never what it read.
struct WelcomeProof: Equatable {
    var window: Date?
    var input: Date?
    init(window: Date? = nil, input: Date? = nil) { self.window = window; self.input = input }
    init(_ health: CaptureHealthSnapshot) {
        let fresh = { (date: Date?) in date.flatMap { $0 >= health.launchedAt ? $0 : nil } }
        window = fresh(health.lastAXContextSuccessAt)
        input = [health.lastClickAt, health.lastTypingBurstAt].compactMap(fresh).max()
    }
}

/// Everything the first launch asks of the Mac or changes outside its own file. The tests and the gallery give their own.
@MainActor struct WelcomeSystem {
    var check: SourceAccessService.Check
    var openAccess: (SourceAccessStatus, GoalongCapability) -> Void
    var isOn: (GoalongCapability) -> Bool
    /// Turns a source on. The answer is the refusal.
    var enable: (GoalongCapability) -> String?
    var restart: (@escaping (String?) -> Void) -> Void
    var proof: () -> WelcomeProof
    /// What is recorded now, or would be once turned on.
    var recorded: () -> [String] = { [] }
    var isPaused: () async -> Bool
    var resume: () -> Void
    var calendar: () async -> GoalongSystemSourceStatus
    var askCalendar: () async -> GoalongSystemSourceStatus
    var events: () async -> [GoalongCalendarEvent]
    var openCalendar: () -> Void
    var rules: (MemberProfile) -> [WelcomeRule: [WelcomeHours]]
    var addRule: (WelcomeProposal, MemberProfile) -> WelcomeRuleResult
    var removeRule: (WelcomeRule, MemberProfile) -> WelcomeRuleResult
    /// False in the gallery: one read, and Otto keeps still.
    var isLive = true

    static func live(_ model: DashboardViewModel) -> WelcomeSystem {
        let consents = GoalongCapabilityConsentStore.shared
        return WelcomeSystem(
            check: SourceAccessService.check,
            openAccess: { status, capability in
                PermissionRecovery.rememberSetup(capability)
                SourceAccessService.openAccess(status)
            },
            isOn: consents.isEnabled,
            enable: { capability in
                if capability == .localComputerHistory, !GoalongRecordingSetup.hasReviewedChoices() {
                    guard model.applyRecordingSetup(model.recordingProposal) else { return model.alertMessage ?? unsaved }
                }
                return consents.set(capability, enabled: true, surface: .onboarding) ? nil : unsaved
            },
            restart: { PermissionRecovery.restart(completion: $0) },
            proof: { WelcomeProof(model.liveCaptureHealthSnapshot()) },
            recorded: { names(model.recordingProposal) },
            isPaused: { await Task.detached { GoalongGlobalPause.load().blocksActivity }.value },
            resume: { _ = try? GoalongGlobalPause.setPaused(false) },
            calendar: { await Task.detached { GoalongCalendarSource.authorization(for: .event) }.value },
            askCalendar: { await GoalongCalendarSource.shared.requestAccess(enabled: true).calendar },
            events: { await GoalongCalendarSource.shared.read(day: GoalongToday.now, enabled: true).events },
            openCalendar: { GoalongCalendarSettings.open() },
            rules: WelcomeRuleStore.now, addRule: WelcomeRuleStore.add, removeRule: WelcomeRuleStore.remove)
    }
    /// « clics », « titres des fenêtres »… of a proposal.
    static func names(_ proposal: GoalongRecordingSetup.Proposal) -> [String] {
        RecordingSignal.allCases.filter { proposal.settings[keyPath: $0.keyPath] }.map { $0.title.prefix(1).lowercased() + $0.title.dropFirst() }
            + (proposal.visibleText ? ["texte affiché à l’écran"] : [])
    }
    static let unsaved = "Ton choix n’a pas pu être enregistré. Rien n’a été activé. Réessaie."
}

/// A Mac where Goalong never ran opens on the new interface.
enum WelcomeInstall {
    /// Pure. `hasEvents`: the journal folder is there.
    static func isNew(_ defaults: UserDefaults, hasEvents: Bool) -> Bool {
        !hasEvents && defaults.object(forKey: GoalongNewInterface.key) == nil
            && !["didShowLocalHistoryConsentOnboardingV5", "didPrepareLocalHistoryConsentOnboardingV5"].contains { defaults.object(forKey: $0) != nil }
            && !GoalongRecordingSetup.hasReviewedChoices(defaults: defaults)
    }
    /// Before anything creates the data folder. Never changes a choice already made.
    static func prepare(defaults: UserDefaults = GoalongDefaults.standard, events: URL = AppPaths.eventsDirectory) {
        guard isNew(defaults, hasEvents: FileManager.default.fileExists(atPath: events.path)) else { return }
        defaults.set(true, forKey: GoalongNewInterface.key)
    }
}
#endif
