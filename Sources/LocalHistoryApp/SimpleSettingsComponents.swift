#if os(macOS)
import SwiftUI
import AppKit
import LocalHistoryCore

extension Notification.Name {
    static let goalongRecordingChoicesDidChange = Notification.Name("goalong.recording.choices.changed")
    static let goalongAnalysisSelectionDidChange = Notification.Name("goalong.analysis.selection.changed")
}

struct GoalongHelpButton: View {
    let text: String
    @State private var presented = false
    var body: some View {
        Button { presented.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
            .buttonStyle(LHNavigationButtonStyle(cornerRadius: 6, readableWhenDisabled: true)).accessibilityLabel("En savoir plus").help("En savoir plus")
            .popover(isPresented: $presented) {
                Text(text).font(.system(size: 13)).padding(18).frame(width: 320, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
    }
}

/// A row that leads somewhere: neutral glyph, name, current value, chevron.
struct GoalongSettingsLink: View {
    let title: String
    let value: String
    let symbol: String
    var detail: String?
    /// Alert color for a value that needs the user (e.g. a plan the app paused by itself).
    var valueTint: Color? = nil
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                GoalongNavigationSymbol(symbol: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                    .frame(width: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    if let detail {
                        Text(detail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                if !value.isEmpty {
                    Text(value).font(.system(size: 13)).foregroundStyle(valueTint ?? LHTheme.secondaryText)
                        .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
                GoalongRowChevron()
            }.padding(.horizontal, LHTheme.cardInset).padding(.vertical, 8)
                .frame(minHeight: detail == nil ? 44 : 56).contentShape(Rectangle())
        }.buttonStyle(LHNavigationButtonStyle(cornerRadius: 0))
            // Read the state before the explanatory text, including when a long value is truncated.
            .accessibilityLabel(Text([title, value, detail ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")))
    }
}

/// Hairline between two rows of a group, aligned on the text column.
struct GoalongRowDivider: View {
    var inset: CGFloat = LHTheme.cardInset + 34
    var body: some View {
        Rectangle().fill(LHTheme.separator).frame(height: 1).padding(.leading, inset)
    }
}

struct GoalongSettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title).font(LHTheme.cardTitleFont).foregroundStyle(LHTheme.text)
                    .accessibilityAddTraits(.isHeader)
            }
            LHCard { VStack(alignment: .leading, spacing: 14, content: content).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
}

/// A titled list of full-width rows (links, switches) with hairlines between them.
struct GoalongSettingsList<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title).font(LHTheme.cardTitleFont).foregroundStyle(LHTheme.text)
                    .accessibilityAddTraits(.isHeader)
            }
            LHCard(padding: 0) { VStack(spacing: 0, content: content) }
        }
    }
}

/// Symbols and short labels of the settings home rows, kept apart from the views so tests can assert them.
enum GoalongHomeRows {
    static let recordingSymbol = SettingsPane.recording.symbol
    static let sendSymbol = "arrow.up.circle"
    static let chatGPTSymbol = "sparkles"
    static func jevSummary(enabled: Bool) -> String { enabled ? "Activé" : "Repère les distractions pendant vos séances" }
    /// One glyph per permission row, shared with the activation sheet.
    static func permissionSymbol(_ capability: GoalongCapability) -> String {
        PermissionSetupCopy(capability: capability, status: .ready).symbol
    }
}

@MainActor struct GoalongDataStatus: View {
    let model: DashboardViewModel
    @ObservedObject var settingsStore: DashboardSettingsState
    @ObservedObject var runtimeStore: DashboardRuntimeState

    init(model: DashboardViewModel) {
        self.model = model
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
    }
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var sender = GoalongWebsiteAutoSender.shared
    @ObservedObject private var analysis = ChatGPTRecapRuntime.shared
    @ObservedObject private var work = GoalongWorkStore.shared
    @State private var pause = GoalongGlobalPause.load()
    @State private var analysisSelection = GoalongAnalysisSelection.load()
    @ObservedObject private var exclusions = GoalongExclusionStore.shared
    @AppStorage(ActivityAnalysisPreferences.richContextEnabledKey) private var visibleText = false
    var body: some View {
        GoalongSettingsList(title: "Données et partage") {
            row("Enregistrement", status: !consents.isEnabled(.localComputerHistory) ? "Désactivé" : runtimeStore.runtime.state == .paused ? "Suspendu" : GoalongRecordingSetup.profile(settingsStore.appliedSettings, visibleText: visibleText),
                detail: "Ce que Goalong conserve sur ce Mac", symbol: GoalongHomeRows.recordingSymbol, pane: .recording)
            GoalongRowDivider()
            row("Envoyer au site Goalong", status: Self.websiteStatus(enabled: sender.enabled, hasPlan: sender.savedConfiguration != nil, pauseReason: sender.pauseReason),
                detail: "Compte, données et fréquence des envois",
                symbol: GoalongHomeRows.sendSymbol, pane: .website, tint: !sender.enabled && sender.pauseReason != nil ? LHTheme.warning : nil)
            GoalongRowDivider()
            row("Analyse ChatGPT", status: chatGPTStatus,
                detail: "Applications, textes, noms masqués et consignes", symbol: GoalongHomeRows.chatGPTSymbol, pane: .chatGPT)
        }.onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in pause = .load() }
            .onReceive(NotificationCenter.default.publisher(for: .goalongAnalysisSelectionDidChange)) { _ in analysisSelection = .load() }
    }
    /// Two automations run through ChatGPT: classifying time in the background (2 calls a day at most), and daily
    /// reports. The status names the ones that really run, not only the report schedule.
    private var chatGPTStatus: String {
        guard consents.isEnabled(.chatGPTAnalysis), analysisSelection.isValid(for: exclusions.policy) else { return "À configurer" }
        switch analysis.connectionState {
        case .signedOut, .codexUnavailable, .unsupportedCredentialMode, .failed: return "Non connecté"
        case .checking, .connected: break
        }
        switch (work.backgroundConsent && !work.definition.isEmpty, analysis.automaticRecapsEnabled) {
        case (true, true): return "Automatique"
        case (true, false): return "Classement automatique"
        case (false, true): return "Bilans automatiques"
        case (false, false): return "À la demande"
        }
    }
    /// A saved plan that is not running is never shown as "on demand": it waits for the user.
    static func websiteStatus(enabled: Bool, hasPlan: Bool, pauseReason: String?) -> String {
        if enabled { return "Chaque jour" }
        if pauseReason != nil { return "À reprendre" }
        return hasPlan ? "Suspendu" : "À la demande"
    }
    private func row(_ title: String, status: String, detail: String, symbol: String, pane: SettingsPane, tint: Color? = nil) -> some View {
        // A disabled or unconfigured service is not "suspended": the global pause changes nothing for it.
        GoalongSettingsLink(title: title, value: pause.blocksActivity && !["Désactivé", "À configurer", "Non connecté"].contains(status) ? "Suspendu" : status,
                            symbol: symbol, detail: detail, valueTint: pause.blocksActivity ? nil : tint) {
            model.openSettingsPane(pane)
        }
        .accessibilityIdentifier("settings-\(pane)")
    }
}

@MainActor struct GoalongPermissionRow: View {
    let capability: GoalongCapability
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @StateObject private var validation = SourceAccessValidation()
    /// The real probe by default; the test gallery answers with simulated permissions.
    @Environment(\.sourceAccessCheck) private var checkAccess
    @State private var showing = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: GoalongHomeRows.permissionSymbol(capability))
                .font(.system(size: 14, weight: .medium)).frame(width: 22).foregroundStyle(LHTheme.secondaryText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(capability.title).font(.system(size: 13, weight: .medium))
                Text(status).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            }
            Spacer()
            if consents.isEnabled(capability) {
                if validation.checking { ProgressView().controlSize(.small) }
                else if validation.result == .ready {
                    Label("Autorisé", systemImage: "checkmark").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LHTheme.success)
                }
                else { Button("Configurer") { showing = true }.buttonStyle(LHSecondaryButtonStyle()) }
            }
        }
        .onAppearWhenShown { check() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in check() }
        .onDisappear { validation.cancel() }
        .sheet(isPresented: $showing, onDismiss: check) {
            SourceActivationSheet(capability: capability, surface: .settings, prepare: {}, check: checkAccess)
                .goalongControls()
        }
    }
    private var status: String {
        // The page says once that a disabled feature asks for nothing; each row only says it is off.
        guard consents.isEnabled(capability) else { return "Désactivée" }
        guard let result = validation.result else { return "Vérification…" }
        switch result {
        case .ready: return "L’accès nécessaire est disponible"
        case .accessibility: return "Accessibilité requise"
        case .inputMonitoring: return "Surveillance de l’entrée requise"
        case .fullDiskAccess: return "Accès complet au disque requis"
        case .screenTimeSetup: return "Aucune donnée Apple disponible"
        case .unavailable: return "Source indisponible"
        }
    }
    private func check() { validation.validate(capability, check: checkAccess) }
}
#endif
