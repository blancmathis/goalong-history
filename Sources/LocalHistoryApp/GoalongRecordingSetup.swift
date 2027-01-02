#if os(macOS)
import SwiftUI
import Foundation
import LocalHistoryCore
import AppleScreenTime

/// The dormant recorder stays off until consent. Every first-activation surface
/// uses this complete proposal instead of exposing the dormant defaults as choices.
enum GoalongRecordingSetup {
    static let preparedKey = "goalong.recordingProposal.v2"
    static let reviewedKey = "goalong.recordingChoicesReviewed.v3"
    static let explicitChoicesKey = "goalong.recordingExplicitChoices.v3"
    struct Proposal: Equatable {
        var settings: DashboardSettingsDraft
        var visibleText: Bool
    }
    static func proposed(from current: DashboardSettingsDraft) -> DashboardSettingsDraft {
        var next = current
        for signal in RecordingSignal.allCases { next[keyPath: signal.keyPath] = true }
        return next // Do not change private windows, exclusions, retention or sends.
    }
    static func hasReviewedChoices(defaults: UserDefaults = GoalongDefaults.standard) -> Bool {
        defaults.bool(forKey: reviewedKey) || defaults.bool(forKey: preparedKey)
            || defaults.bool(forKey: "goalongOnboardingPrivacyReviewedV1")
    }
    static func proposal(from current: DashboardSettingsDraft, visibleText: Bool,
                         complete: Bool = false, defaults: UserDefaults = GoalongDefaults.standard) -> Proposal {
        if !complete && hasReviewedChoices(defaults: defaults) {
            return Proposal(settings: current, visibleText: visibleText)
        }
        var result = Proposal(settings: proposed(from: current), visibleText: true)
        if !complete {
            let explicit = defaults.dictionary(forKey: explicitChoicesKey) ?? [:]
            for signal in RecordingSignal.allCases {
                if let value = explicit[signal.rawValue] as? Bool { result.settings[keyPath: signal.keyPath] = value }
            }
            if let value = explicit["visibleText"] as? Bool { result.visibleText = value }
        }
        return result
    }
    static func rememberChanges(from before: DashboardSettingsDraft, to after: DashboardSettingsDraft,
                                defaults: UserDefaults = GoalongDefaults.standard) {
        var choices = defaults.dictionary(forKey: explicitChoicesKey) ?? [:]
        for signal in RecordingSignal.allCases where before[keyPath: signal.keyPath] != after[keyPath: signal.keyPath] {
            choices[signal.rawValue] = after[keyPath: signal.keyPath]
        }
        defaults.set(choices, forKey: explicitChoicesKey)
    }
    static func rememberVisibleText(_ enabled: Bool, defaults: UserDefaults = GoalongDefaults.standard) {
        var choices = defaults.dictionary(forKey: explicitChoicesKey) ?? [:]
        choices["visibleText"] = enabled
        defaults.set(choices, forKey: explicitChoicesKey)
    }
    static func enabledCount(_ settings: DashboardSettingsDraft, visibleText: Bool) -> Int {
        RecordingSignal.allCases.filter { settings[keyPath: $0.keyPath] }.count + (visibleText ? 1 : 0)
    }
    static func profile(_ settings: DashboardSettingsDraft, visibleText: Bool) -> String {
        let count = enabledCount(settings, visibleText: visibleText)
        if count == 8 { return "Complet, 8/8" }
        if count == 0 { return "Applications seules" }
        return "Personnalisé, \(count)/8"
    }
}

private struct GoalongRecordingModelKey: EnvironmentKey {
    static let defaultValue: DashboardViewModel? = nil
}
extension EnvironmentValues {
    var goalongRecordingModel: DashboardViewModel? {
        get { self[GoalongRecordingModelKey.self] }
        set { self[GoalongRecordingModelKey.self] = newValue }
    }
}

struct GoalongVisibleTextChoice: View {
    @Binding var enabled: Bool
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Texte affiché").font(.system(size: 13, weight: .medium))
                Text("Peut contenir des messages et documents personnels.").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            }
            Spacer()
            Toggle("Texte affiché", isOn: $enabled).labelsHidden().toggleStyle(.goalongSwitchOnly)
                .accessibilityIdentifier("recording-visible-text-draft")
        }
    }
}

/// Used by initial activation AND by completion of an older partial profile.
/// Merely opening or cancelling this view never changes recording or sharing.
struct GoalongRecordingSetupSheet: View {
    let model: DashboardViewModel
    @ObservedObject var alertStore: DashboardAlertCenter
    @ObservedObject var settingsStore: DashboardSettingsState
    var activating = false
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var proposal: GoalongRecordingSetup.Proposal
    private let initialProposal: GoalongRecordingSetup.Proposal
    @State private var error: String?
    init(model: DashboardViewModel, activating: Bool = false, complete: Bool = false,
         onSaved: @escaping () -> Void = {}) {
        let settings = model.settingsStore
        self.model = model; _alertStore = ObservedObject(wrappedValue: model.alertStore); _settingsStore = ObservedObject(wrappedValue: model.settingsStore); self.activating = activating; self.onSaved = onSaved
        let start = GoalongRecordingSetup.proposal(from: settings.appliedSettings,
            visibleText: ActivityAnalysisPreferences.richContextEnabled, complete: complete)
        _proposal = State(initialValue: start)
        initialProposal = start
    }
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                Text(tu("Votre enregistrement local")).font(LHTheme.sheetTitleFont)
                Text(tu("Tout est proposé. Décochez ce que vous ne souhaitez pas conserver."))
                    .font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    LHCard {
                        VStack(spacing: 16) {
                            GoalongVisibleTextChoice(enabled: $proposal.visibleText)
                            Divider()
                            RecordingChoicesView(draft: $proposal.settings)
                        }
                    }
                    Text(tu("Sur ce Mac uniquement. Les exclusions et la navigation privée gardent vos réglages. Aucun envoi n’est autorisé ici."))
                        .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    if let error { Label(error, systemImage: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(LHTheme.warning) }
                }.padding(24)
            }
            Divider()
            HStack {
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("recording-setup-cancel")
                Spacer()
                Button(activating ? "Valider et activer" : "Enregistrer mes choix") {
                    guard model.applyRecordingSetup(proposal) else {
                        error = alertStore.alert?.message ?? tu("Les choix n’ont pas été enregistrés. Réessayez.")
                        alertStore.alert = nil; return
                    }
                    onSaved(); dismiss()
                    if !activating { GoalongToastCenter.shared.show("Choix d’enregistrement mis à jour") }
                }.buttonStyle(LHPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("recording-setup-confirm")
            }.padding(20)
        }.frame(width: 700, height: 610).background(LHTheme.pageBackground)
        .goalongDismissOnOutsideClick(isDirty: { proposal != initialProposal })
    }
}

struct GoalongCompleteRecordingButton: View {
    let model: DashboardViewModel
    @State private var showing = false
    var body: some View {
        Button("Configurer l’enregistrement complet") { showing = true }
            .buttonStyle(LHSecondaryButtonStyle())
            .accessibilityIdentifier("recording-complete-setup")
            .sheet(isPresented: $showing) { GoalongRecordingSetupSheet(model: model, complete: true).goalongControls() }
    }
}

/// Says on the landing page why no new activity arrives, with the one useful action.
/// The global privacy stop and storage failures keep their own banners.
struct GoalongRecordingStateNotice: View {
    let model: DashboardViewModel
    /// The white card of the Journal, for a page of the new interface. The tinted banner otherwise.
    var isCard = false
    @ObservedObject var navigationStore: DashboardNavigation
    @ObservedObject var settingsStore: DashboardSettingsState
    @ObservedObject var runtimeStore: DashboardRuntimeState

    init(model: DashboardViewModel, isCard: Bool = false) {
        self.model = model
        self.isCard = isCard
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
    }
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @State private var globalPause = GoalongGlobalPause.load()

    enum Kind: Equatable { case off, paused, permissions, input }

    /// `captureHealth` tells a failed input tap apart from a recorder still waiting for its first event.
    static func kind(localEnabled: Bool, globallyPaused: Bool, dashboardVisible: Bool,
                     runtime: RuntimeStateKind, captureHealth: CaptureHealthState? = nil) -> Kind? {
        guard !globallyPaused else { return nil }
        guard localEnabled else { return .off }
        // The runtime is only refreshed while the window is visible; never alarm on a stale value.
        guard dashboardVisible else { return nil }
        switch runtime {
        case .paused, .suppressed(.manualPause): return .paused
        case .permissionsMissing: return .permissions
        case .inputTapUnavailable: return captureHealth == .inputTapUnavailable ? .input : nil
        default: return nil
        }
    }

    private var kind: Kind? {
        Self.kind(localEnabled: consents.isEnabled(.localComputerHistory),
                  globallyPaused: globalPause.blocksActivity,
                  dashboardVisible: runtimeStore.recordingStatusIsLive, runtime: runtimeStore.runtime.state,
                  captureHealth: runtimeStore.runtime.captureHealth?.state)
    }

    var body: some View {
        Group {
            if let kind, isCard {
                card(kind).accessibilityElement(children: .contain).accessibilityIdentifier("activity-recording-state")
            } else if let kind {
                // The shared banner (DESIGN §9): tinted block, no border, one action on the right (UI-12C, screens 24/44).
                GoalongBanner(symbol: symbol(kind), title: title(kind), detail: detail(kind),
                              tone: kind == .permissions || kind == .input ? .warning : .neutral) {
                    // One lime per screen: pending changes own the primary action (UI-42).
                    if settingsStore.settingsHaveChanges {
                        Button(actionTitle(kind)) { perform(kind) }
                            .buttonStyle(LHSecondaryButtonStyle())
                            .accessibilityIdentifier("activity-recording-action")
                    } else {
                        Button(actionTitle(kind)) { perform(kind) }
                            .buttonStyle(LHPrimaryButtonStyle())
                            .accessibilityIdentifier("activity-recording-action")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("activity-recording-state")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in globalPause = .load() }
    }

    /// The words and the action of « Tendances », the page before this one.
    @ViewBuilder private func card(_ kind: Kind) -> some View {
        switch kind {
        case .paused: HomePauseRow(text: "Rien de nouveau ne s’ajoute à tes chiffres.", onResume: model.resumeRecording)
        case .off:
            JournalNotice(title: "L’enregistrement est coupé", text: "Tes chiffres restent. Rien ne s’y ajoute tant que Goalong ne voit pas ce Mac.",
                          action: "Autoriser…") { perform(kind) }
        case .permissions:
            let missing = JournalText.missingAccess(titles: JournalText.missesTitles(runtimeStore.runtime))
            JournalNotice(title: missing.title, text: missing.text, action: "Autoriser…") { perform(kind) }
        case .input: JournalNotice(title: title(kind), text: detail(kind), action: actionTitle(kind)) { perform(kind) }
        }
    }

    private func symbol(_ kind: Kind) -> String {
        switch kind {
        case .off: return "record.circle"
        case .paused: return "pause.circle"
        case .permissions: return "exclamationmark.triangle"
        case .input: return "keyboard.badge.ellipsis"
        }
    }
    private func title(_ kind: Kind) -> String {
        switch kind {
        case .off: return "L’enregistrement de ce Mac est désactivé"
        case .paused: return "Enregistrement suspendu"
        case .permissions: return JournalText.missingAccess(titles: JournalText.missesTitles(runtimeStore.runtime)).title
        case .input: return "Interactions non reçues"
        }
    }
    private func detail(_ kind: Kind) -> String {
        switch kind {
        case .off: return tu("Activez-le pour voir ici votre temps actif, vos blocs de travail et vos apps et sites. Tout reste sur ce Mac.")
        case .paused: return "Aucune nouvelle activité n’est enregistrée. L’historique existant reste consultable."
        case .permissions: return tu(JournalText.missesTitles(runtimeStore.runtime)
            ? "Il manque l’accès Accessibilité. Vos apps et leur temps sont encore notés." : "Vos apps sont encore notées, mais une partie de votre activité peut manquer.")
        case .input: return tu("Une partie de votre activité peut manquer.")
        }
    }
    private func actionTitle(_ kind: Kind) -> String {
        switch kind {
        case .off: return "Activer…"
        case .paused: return "Reprendre"
        case .permissions: return "Rétablir l’accès…"
        case .input: return "Vérifier l’accès…"
        }
    }
    private func perform(_ kind: Kind) {
        switch kind {
        case .off: model.openRecordingSettings()
        case .paused: model.togglePause()
        case .permissions, .input: model.selectSection(.settings); navigationStore.settingsPane = .permissions
        }
    }
}

struct GoalongRecordingCoverageNotice: View {
    static let dismissedProfileKey = "goalong.activity.coverageNoticeDismissedProfile"
    let model: DashboardViewModel
    @ObservedObject var settingsStore: DashboardSettingsState

    init(model: DashboardViewModel, dismissible: Bool = false, hidden: Bool = false) {
        self.model = model
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
        self.dismissible = dismissible
        self.hidden = hidden
    }
    /// On Activité a deliberate custom profile can be acknowledged once; Settings always shows it.
    var dismissible = false
    /// Activité shows one banner only: a stopped or broken recording outranks a choice of details.
    var hidden = false

    static func showsOnActivity(recording: GoalongRecordingStateNotice.Kind?, globallyPaused: Bool) -> Bool {
        recording == nil && !globallyPaused
    }
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @AppStorage(ActivityAnalysisPreferences.richContextEnabledKey) private var visibleText = false
    @AppStorage(GoalongRecordingCoverageNotice.dismissedProfileKey) private var dismissedProfile = ""
    private var count: Int { GoalongRecordingSetup.enabledCount(settingsStore.appliedSettings, visibleText: visibleText) }
    private var profile: String { GoalongRecordingSetup.profile(settingsStore.appliedSettings, visibleText: visibleText) }
    var body: some View {
        if !hidden && consents.isEnabled(.localComputerHistory) && count < 8 && !(dismissible && dismissedProfile == profile) {
            // A note is a tinted block without a border (DESIGN §8).
            HStack(spacing: 16) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(count == 0 ? "Seules les applications sont enregistrées" : "Suivi personnalisé, \(count)/8 types de détails")
                            .font(.system(size: 13, weight: .semibold))
                        Text(tu("Selon vos choix, une partie des interactions et des textes n’est pas enregistrée. Les durées et les applications restent mesurées."))
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    GoalongCompleteRecordingButton(model: model)
                    if dismissible {
                        Button { dismissedProfile = profile } label: {
                            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
                        }
                        .buttonStyle(LHQuietButtonStyle())
                        .help("Garder mes choix et masquer ce message")
                        .accessibilityLabel("Garder mes choix et masquer ce message")
                        .accessibilityIdentifier("recording-incomplete-dismiss")
                    }
                }
            }
            .padding(14)
            .background(LHTheme.insetBackground, in: RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous))
            .accessibilityIdentifier("recording-incomplete-notice")
        }
    }
}
#endif
