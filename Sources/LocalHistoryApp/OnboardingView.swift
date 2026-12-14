#if os(macOS)
    import SwiftUI

    struct LocalHistoryOnboardingView: View {
        @Environment(\.colorSchemeContrast) var contrast
        @Environment(\.goalongReduceMotion) var reduceMotion
        let model: DashboardViewModel
        @ObservedObject var alertStore: DashboardAlertCenter
        @ObservedObject var settingsStore: DashboardSettingsState

        init(model: DashboardViewModel) {
            self.model = model
            _alertStore = ObservedObject(wrappedValue: model.alertStore)
            _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
        }
        @StateObject var launchAtLogin = LaunchAtLoginManager()
        @ObservedObject var consents = GoalongCapabilityConsentStore.shared
        @AppStorage("goalongOnboardingStep") var step: SetupStep = .privacy
        @State var launchAtLoginPreference = true
        @State var note: String?
        /// Site typed in the exclusions field but not yet added.
        @State var pendingWebsite = ""
        @State var exclusionsExpanded = false
        @State private var siteCorrection = 0
        private static let invalidSite = "Vérifiez le site à exclure. Saisissez un domaine comme exemple.fr ou videz le champ."
        /// Bumped when the global pause changes so the « Prêt » text follows it.
        @State var pauseRevision = 0
        @State var visibleTextDraft = true
        @State var localRecordingDraft = true
        @State private var showingLocalActivation = false
        @Environment(\.sourceAccessCheck) private var checkAccess
        @State private var loadedProposal = false
        @State var showingRetention = false
        @AppStorage("goalongOnboardingPrivacyReviewedV1") var privacyReviewed = false
        @Environment(\.goalongDefaults) private var defaults
        @State var checkingSources: Set<GoalongCapability> = []
        /// Bottom of the page content and top of the footer, in window space: the footer's hairline shows only
        /// while content runs under it (UI-16C, screen 19).
        @State private var contentBottom: CGFloat = 0
        @State private var footerTop: CGFloat = .infinity

        var body: some View {
            HStack(spacing: 0) {
                sidebar.frame(width: 208)
                Rectangle().fill(LHTheme.separator).frame(width: 1)
                VStack(spacing: 0) {
                    GoalongGlobalPauseBanner(model: model)
                    ScrollViewReader { reader in
                        ScrollView {
                            page
                                .frame(maxWidth: 680, alignment: .leading)
                                .padding(.horizontal, LHTheme.pageInset).padding(.top, 28).padding(.bottom, 24)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .background(GeometryReader { proxy in
                                    Color.clear.preference(key: OnboardingContentBottomKey.self, value: proxy.frame(in: .global).maxY)
                                })
                        }
                        .onPreferenceChange(OnboardingContentBottomKey.self) { contentBottom = $0 }
                        .scrollIndicators(.visible)
                        .onChange(of: siteCorrection) { _ in
                            // Validate also runs when the exclusion section was folded after typing.
                            withAnimation(reduceMotion ? nil : LHTheme.settle) {
                                reader.scrollTo("onboarding-site", anchor: .center)
                            }
                        }
                        .onChange(of: pendingWebsite) { _ in if note == Self.invalidSite { note = nil } }
                    }
                    // The footer is the scroll view's bottom inset, not a block under it: the content runs under its
                    // edge, and scrolled to the end it stops 24 pt above it, on a whole row (UI-12C, screen 19).
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        VStack(spacing: 0) {
                            // UI-16C (19): the hairline marks the edge only while the page goes on under the footer;
                            // scrolled to the end (or a short page) the footer sits flat on the page.
                            Rectangle().fill(contentBottom > footerTop + 0.5 ? LHTheme.separator : Color.clear)
                                .frame(height: 1)
                            if let note {
                                GoalongNote(note, tone: .warning)
                                    .padding(.horizontal, LHTheme.pageInset).padding(.top, 12)
                                    .accessibilityIdentifier("onboarding-validation-error")
                            }
                            footer
                        }
                        .background(LHTheme.pageBackground)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: OnboardingFooterTopKey.self, value: proxy.frame(in: .global).minY)
                        })
                        .onPreferenceChange(OnboardingFooterTopKey.self) { footerTop = $0 }
                    }
                }
                .background(LHTheme.pageBackground)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.goalongRecordingModel, model)
            .sheet(isPresented: $showingLocalActivation) {
                SourceActivationSheet(capability: .localComputerHistory, surface: .onboarding,
                    prepare: {}, check: checkAccess)
                    .environment(\.goalongRecordingModel, model)
                    .goalongControls()
            }
            .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in pauseRevision += 1 }
            .onAppearWhenShown {
                if step == .welcome || !privacyReviewed { step = .privacy }
                if !loadedProposal {
                    let previouslyReviewed = GoalongRecordingSetup.hasReviewedChoices(defaults: defaults)
                    let proposed = GoalongRecordingSetup.proposal(from: settingsStore.appliedSettings,
                        visibleText: defaults.bool(forKey: ActivityAnalysisPreferences.richContextEnabledKey), defaults: defaults)
                    settingsStore.settingsDraft = proposed.settings
                    visibleTextDraft = proposed.visibleText
                    localRecordingDraft = previouslyReviewed ? consents.isEnabled(.localComputerHistory) : true
                    loadedProposal = true
                }
                launchAtLogin.refresh()
                launchAtLoginPreference = launchAtLogin.suggestedOnboardingPreference(defaults: defaults)
            }
        }

        var sidebar: some View {
            VStack(alignment: .leading, spacing: 32) {
                HStack(spacing: 11) {
                    GoalongMark()
                        .stroke(LHTheme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .frame(width: 28, height: 20)
                        .accessibilityHidden(true)
                    Text("Goalong")
                        .font(.system(size: 17, weight: .bold))
                        .tracking(-0.5)
                }
                .accessibilityLabel(ProductIdentity.displayName)
                // The steps hang on one thread: walked in lime, still to come as a hairline.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(SetupStep.allCases) { item in
                        let done = item.position < step.position, current = item == step
                        HStack(spacing: 12) {
                            // R-79 (R4d-21): a walked step is ticked; the current one is a plain lime mark.
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(done || current ? LHTheme.accent : LHTheme.sidebarBackground)
                                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(done || current ? .clear : LHTheme.tertiaryText, lineWidth: 1.5))
                                .overlay {
                                    if done {
                                        Image(systemName: "checkmark").font(.system(size: 7, weight: .heavy))
                                            .foregroundStyle(LHTheme.text)
                                    }
                                }
                                .frame(width: 11, height: 11)
                            Text(item.navigationTitle)
                                .font(.system(size: 13, weight: current ? .semibold : .regular))
                                .foregroundStyle(current ? LHTheme.text : LHTheme.secondaryText)
                        }
                        .frame(height: 20)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(item.navigationTitle), étape \(item.position) sur \(SetupStep.allCases.count)\(current ? ", en cours" : done ? ", terminée" : "")")
                        if item != SetupStep.allCases.last {
                            Rectangle().fill(done ? LHTheme.accent : LHTheme.separator)
                                .frame(width: done ? 2 : 1, height: 18)
                                .frame(width: 11)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .animation(reduceMotion ? nil : LHTheme.settle, value: step)
                Spacer()
                Text("Tout reste sur ce Mac. Chaque choix se modifie ensuite dans Réglages.")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(LHTheme.sidebarBackground)
        }

        var footer: some View {
            HStack(spacing: 14) {
                if step == .privacy {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Self.recordingSummary(recording: localRecordingDraft, visibleText: visibleTextDraft))
                            .font(.system(size: 13, weight: .medium))
                        Text(localRecordingDraft
                             ? "Le suivi nécessite les accès macOS. Cette étape n’autorise aucun envoi."
                             : "Vous pourrez activer le suivi dans Réglages › Enregistrement.")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("onboarding-recording-summary")
                } else {
                    Button("Retour") { note = nil; step = step.previous ?? .privacy }
                        .buttonStyle(LHSecondaryButtonStyle())
                }
                Spacer()
                if !checkingSources.isEmpty { ProgressView("Vérification des accès…").controlSize(.small) }
                // Two steps follow « Vos données »: its button never says « démarrer ».
                Button(step.actionTitle) {
                    note = nil
                    if step == .ready { finishSetup() }
                    else {
                        if step == .privacy {
                            // Return in the exclusion field can reach this default button: never drop the typed site.
                            if GoalongOnboardingExclusionEdit.commitPendingWebsite(&pendingWebsite, to: &settingsStore.settingsDraft) == .invalid {
                                exclusionsExpanded = true
                                siteCorrection &+= 1
                                note = Self.invalidSite
                                return
                            }
                            let choices = GoalongRecordingSetup.Proposal(settings: settingsStore.settingsDraft,
                                visibleText: visibleTextDraft)
                            guard model.applyRecordingSetup(choices) else {
                                note = alertStore.alert?.message ?? "Les choix n’ont pas pu être enregistrés. Réessayez."
                                alertStore.alert = nil; return
                            }
                            privacyReviewed = true
                            if !localRecordingDraft && consents.isEnabled(.localComputerHistory) {
                                guard consents.set(.localComputerHistory, enabled: false, surface: .onboarding) else {
                                    note = "L’arrêt du suivi n’a pas pu être enregistré."; return
                                }
                            }
                            step = .sources
                            if localRecordingDraft && !consents.isEnabled(.localComputerHistory) {
                                showingLocalActivation = true
                            }
                            return
                        }
                        step = step.next ?? .ready
                    }
                }
                .buttonStyle(LHPrimaryButtonStyle())
                .fixedSize()
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding-continue")
                .disabled(!checkingSources.isEmpty)
            }
            .controlSize(.large)
            .padding(.horizontal, LHTheme.pageInset).padding(.vertical, 12).frame(minHeight: 68)
        }

        static func recordingSummary(recording: Bool, visibleText: Bool) -> String {
            guard recording else { return "Enregistrement local désactivé" }
            return visibleText ? "Suivi local avec lecture du texte affiché" : "Suivi local sans lecture du texte affiché"
        }

        func finishSetup() {
            // Source activation already saved the user's choices. Do not reset their
            // recording, privacy or analysis preferences when setup is revisited.
            // Goalong Dev never owns the login item: its refusal must not trap setup on « Prêt ».
            guard launchAtLogin.setUserPreference(launchAtLoginPreference, surface: .onboarding)
                    || !GoalongLoginItemGate.isAllowed else {
                note = launchAtLogin.message ?? "macOS n’a pas enregistré ce choix. Réessayez ou désactivez le démarrage automatique."
                return
            }
            if launchAtLoginPreference && launchAtLogin.requiresApproval {
                note = "Autorisez le démarrage dans les réglages macOS, ou désactivez cette option pour continuer."
                return
            }
            defaults.set(launchAtLoginPreference, forKey: "launchAtLoginPreference")
            model.selectSection(.overview)
            model.dismissWelcome()
            step = .privacy
        }
    }

    enum SetupStep: Int, CaseIterable, Identifiable {
        // Preserve the raw values used by previous installations.
        case welcome = 0, sources = 1, ready = 2, privacy = 3
        static let allCases: [SetupStep] = [.privacy, .sources, .ready]
        var id: Int { rawValue }
        var position: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
        var previous: SetupStep? { position > 1 ? Self.allCases[position - 2] : nil }
        var next: SetupStep? { self == .welcome ? .privacy : position < Self.allCases.count ? Self.allCases[position] : nil }
        var actionTitle: String {
            switch self {
            case .welcome: return "Commencer"
            case .privacy: return "Valider mes choix"
            case .sources: return "Continuer"
            case .ready: return "Ouvrir Goalong"
            }
        }
        var navigationTitle: String {
            switch self {
            case .welcome: return "Vos données"
            case .privacy: return "Vos données"
            case .sources: return "Vos sources"
            case .ready: return "Prêt"
            }
        }
    }

    private struct OnboardingContentBottomKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    private struct OnboardingFooterTopKey: PreferenceKey {
        static let defaultValue: CGFloat = .infinity
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
    }
#endif
