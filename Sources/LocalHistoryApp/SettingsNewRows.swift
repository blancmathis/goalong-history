#if os(macOS)
import Ambiance
import AppKit
import LocalHistoryCore
import SwiftUI

/// What each fold of the page needs: the app, what the search leaves, and how to open a sheet. Each fold watches its own
/// stores: closed, it costs its title and its summary.
@MainActor struct SettingsFoldContext {
    let model: DashboardViewModel
    var filter = SettingsFilter()
    /// config.json cannot be read: the lines that write it are inert (`SettingsRow.worksWithUnreadableConfig`).
    var locked = false
    /// macOS took back an access the recording needs.
    var accessLost = false
    /// Its name in Réglages Système: what is missing, never « tes apps », which are still noted.
    var missingAccess = "Accessibilité"
    let open: (SettingsFold) -> Binding<Bool>
    let sheet: (SettingsSheet) -> Void
    let fail: (String) -> Void

    func inert(_ row: SettingsRow) -> Bool { locked && !row.worksWithUnreadableConfig }
}

// MARK: Pages en plus

@MainActor struct SettingsExtrasFold: View {
    let context: SettingsFoldContext
    @ObservedObject private var modules = GoalongModuleStore.shared
    @ObservedObject private var store = ExtraPageStore.shared
    @ObservedObject private var breathe = BreatheRuntime.shared.store

    var body: some View {
        let filter = context.filter, pages = ExtraPage.all
        SettingsFoldCard(title: SettingsFold.extras.title,
                         summary: SettingsSummary(strong: "\(pages.filter(isInMenu).count) sur \(pages.count)", "dans le menu", separator: " "),
                         open: context.open(.extras), id: "extras") {
            ForEach(pages.filter { filter.shows($0.row) }) { page in
                SettingsFoldRow(title: page.title, detail: page.text, links: links(page), icon: page.section.homeMenuIcon,
                                first: filter.first(page.row, page.id == pages.first?.id)) {
                    SettingsSwitch(page.title, isOn: Binding(get: { isInMenu(page) }, set: { set(page, $0) }), id: "settings-page-\(page.id)")
                        .disabled(context.inert(page.row))
                }
            }
        }
    }

    private func isInMenu(_ page: ExtraPage) -> Bool { page.isInMenu(modules: modules.enabled, choices: store.choices) }

    private func set(_ page: ExtraPage, _ value: Bool) {
        switch page.choice {
        case .module(let module):
            modules.setEnabled(module, value)
            if module == .ambiance { context.model.ambianceModule.setEnabled(value) }
        case .key(let key, _): store.set(key, value)
        }
    }

    /// Out of the menu, « Écran » still opens from here: a rule that runs stays within reach.
    private func links(_ page: ExtraPage) -> [SettingsLink] {
        if page.row == .breathe, !isInMenu(page), !breathe.rules.isEmpty {
            return [SettingsLink("Ouvrir la page →", id: "settings-breathe-open") { context.model.selectSection(.breathe) }]
        }
        guard page.row == .screen else { return [] }
        return [SettingsLink("Ouvrir la page →", id: "settings-screen-open") { context.model.selectSection(.braise) },
                SettingsLink("Filtre et secours…", id: "settings-screen-safety") { context.sheet(.work(.redSafety)) }]
    }
}

// MARK: Ce que Goalong enregistre

/// « 5 min », « Écran allumé »: the delay without any key or click.
enum SettingsIdle {
    static let short = [120, 300, 600]
    static func label(_ seconds: Int) -> String {
        if seconds == 0 { return "Écran allumé" }
        return seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds) s"
    }
    static func summary(_ seconds: Int) -> String { seconds == 0 ? "Absence non détectée" : "Absence après \(label(seconds))" }
}

@MainActor struct SettingsRecordsFold: View {
    let context: SettingsFoldContext
    @ObservedObject var settingsStore: DashboardSettingsState
    @ObservedObject var pause: SettingsPause
    let resume: () -> Void
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared

    init(context: SettingsFoldContext, pause: SettingsPause, resume: @escaping () -> Void) {
        (self.context, self.resume) = (context, resume)
        _settingsStore = ObservedObject(wrappedValue: context.model.settingsStore)
        _pause = ObservedObject(wrappedValue: pause)
    }

    private var recording: Bool { consents.isEnabled(.localComputerHistory) }

    private var summary: SettingsSummary {
        if pause.title != nil { return SettingsSummary(strong: pause.title) }
        if context.locked { return SettingsSummary(strong: "Suspendu") }
        guard recording else { return SettingsSummary("Enregistrement éteint") }
        return SettingsSummary(strong: "Enregistrement actif", SettingsIdle.summary(settingsStore.appliedSettings.foregroundIdleSeconds))
    }

    var body: some View {
        SettingsFoldCard(title: SettingsFold.records.title, summary: summary, open: context.open(.records), id: "records") { rows }
    }

    @ViewBuilder private var rows: some View {
        let filter = context.filter
        if filter.shows(.recording) {
            SettingsFoldLine(first: filter.first(.recording, true)) {
                HStack(spacing: 14) {
                    SettingsRowText(title: pause.title ?? SettingsRow.recording.title,
                                    detail: pause.title != nil ? pause.detail : context.locked ? "Rien n’est enregistré tant que tes réglages sont illisibles." : recording ? "Tes apps et ton temps, gardés sur ce Mac." : "Éteint. Rien n’est enregistré sur ce Mac.")
                    if pause.title != nil {
                        Button(pause.state.invalid ? "Réparer…" : "Reprendre", action: resume).buttonStyle(HomeSecondaryButtonStyle())
                            .accessibilityIdentifier("settings-resume")
                    } else {
                        Button("Pause…") { if pause.mayPause() { context.sheet(.pause) } }.buttonStyle(HomeSecondaryButtonStyle())
                            .accessibilityIdentifier("settings-pause")
                    }
                    SourceActivationToggle(capability: .localComputerHistory) { EmptyView() }.fixedSize().disabled(context.locked)
                }
            }
        }
        signal(.typing, .typing, "Seulement le rythme, jamais le texte.")
        signal(.windowTitles, .windowTitles, "Pour relier un fichier à ton travail.")
        signal(.browserURLs, .browserURLs, "La page ouverte, pour trier ton temps.")
        if filter.shows(.exclusions) {
            SettingsFoldLine(first: filter.first(.exclusions)) {
                HStack(spacing: 14) {
                    SettingsRowText(title: SettingsRow.exclusions.title)
                    SettingsExclusionTags(model: context.model)
                    Button("Choisir…") { context.sheet(.exclusions) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-exclusions")
                }
            }
            .disabled(context.inert(.exclusions))
        }
        if filter.shows(.idle) { idle }
        if filter.shows(.sources) {
            SettingsFoldRow(title: SettingsRow.sources.title, first: filter.first(.sources)) {
                Button("Choisir les sources →") { context.model.selectSection(.sources) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("settings-sources")
            }
            .disabled(context.inert(.sources))
        }
        if filter.shows(.health) {
            SettingsFoldRow(title: SettingsRow.health.title, detail: "Sommeil, récupération et activité, lus sur ce Mac.", first: filter.first(.health)) {
                Button("Importer…") { context.sheet(.health) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-data-health")
            }
            .disabled(context.inert(.health))
        }
        if !filter.searching { SettingsGroupTitle("Plus de détails") }
        if filter.shows(.details) {
            SettingsFoldRow(title: SettingsRow.details.title, detail: "Clics, défilement, raccourcis, noms des boutons, appels et texte affiché.", first: filter.first(.details, true)) {
                Button("Choisir…") { context.sheet(.details) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-details")
            }
            .disabled(context.inert(.details))
        }
        if filter.shows(.privacy) {
            SettingsFoldRow(title: SettingsRow.privacy.title, detail: "Fenêtres privées et valeurs dans les adresses.", first: filter.first(.privacy)) {
                Button("Régler…") { context.sheet(.privacy) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-privacy")
            }
            .disabled(context.inert(.privacy))
        }
    }

    @ViewBuilder private func signal(_ row: SettingsRow, _ signal: RecordingSignal, _ detail: String) -> some View {
        if context.filter.shows(row) {
            SettingsFoldRow(title: row.title, detail: detail, first: context.filter.first(row)) {
                SettingsSwitch(row.title, isOn: Binding(get: { settingsStore.appliedSettings[keyPath: signal.keyPath] }, set: { value in
                    var next = settingsStore.appliedSettings
                    next[keyPath: signal.keyPath] = value
                    _ = context.model.applyRecordingChoice(next)
                }), id: "recording-\(signal.rawValue)")
                .disabled(context.locked || !recording)
            }
        }
    }

    private var idle: some View {
        let current = settingsStore.appliedSettings.foregroundIdleSeconds
        let set: (Int) -> Void = { value in
            var next = settingsStore.appliedSettings
            next.foregroundIdleSeconds = value
            _ = context.model.applyRecordingChoice(next)
        }
        return SettingsFoldRow(title: SettingsRow.idle.title, detail: "Sans frappe ni clic. Un appel ou une vidéo au premier plan compte toujours.",
                               warning: current == 0 ? "Ton absence peut compter si une fenêtre reste visible sur un Mac déverrouillé." : nil,
                               first: context.filter.first(.idle)) {
            HStack(spacing: 6) {
                SettingsSegments(title: SettingsRow.idle.title, options: SettingsIdle.short.map { ($0, SettingsIdle.label($0)) }, selection: current, id: "settings-idle", onSelect: set)
                Menu {
                    ForEach(SettingsPage.idleOptions(current: current), id: \.0) { seconds, label in
                        Button(label) { set(seconds) }
                    }
                } label: {
                    Text(SettingsIdle.short.contains(current) ? "Autre…" : SettingsIdle.label(current))
                        .homeText(12, .medium, SettingsIdle.short.contains(current) ? HomeTheme.muted : HomeTheme.ink)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Autre délai").accessibilityIdentifier("settings-foreground-idle-limit")
            }
            .disabled(context.locked || !recording)
        }
    }
}

/// The apps and the sites never recorded: four at most, then « +9 ». The ones on this Mac come first.
@MainActor struct SettingsExclusionTags: View {
    let model: DashboardViewModel
    @ObservedObject var settingsStore: DashboardSettingsState
    @ObservedObject private var exclusions = GoalongExclusionStore.shared

    init(model: DashboardViewModel) {
        self.model = model
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
    }

    static func names(applications: [GoalongApplicationChoice], domains: [String], privateWindows: Bool) -> [String] {
        let here = applications.filter(\.installed).map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let away = applications.filter { !$0.installed }.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var seen = Set<String>()
        return (here + domains.sorted() + (privateWindows ? ["Fenêtres privées"] : []) + away).filter { seen.insert($0.lowercased()).inserted }
    }
    static func shown(_ names: [String], most: Int = 4) -> (names: [String], more: Int) { (Array(names.prefix(most)), max(0, names.count - most)) }

    private var names: [String] {
        let settings = settingsStore.appliedSettings
        var ids = Dictionary(exclusions.policy.applications.map { ($0.key.lowercased(), (id: $0.key, name: Optional($0.value))) }, uniquingKeysWith: { a, _ in a })
        for id in GoalongOnboardingExclusionEdit.lines(settings.excludedApplicationsText) where ids[id.lowercased()] == nil { ids[id.lowercased()] = (id, nil) }
        let domains = Set((exclusions.policy.domains + GoalongOnboardingExclusionEdit.lines(settings.excludedDomainsText)).map { $0.lowercased() })
        return Self.names(applications: ids.values.map { GoalongApplicationsSettings.choice(id: $0.id, storedName: $0.name) }, domains: Array(domains),
                          privateWindows: !settings.capturePrivateBrowsing)
    }

    var body: some View {
        let all = names
        ViewThatFits(in: .horizontal) { tags(all, 4); tags(all, 3); tags(all, 2); tags(all, 1) }
            .accessibilityElement(children: .combine)
    }

    private func tags(_ names: [String], _ most: Int) -> some View {
        let all = Self.shown(names, most: most)
        return HStack(spacing: 6) {
            ForEach(all.names, id: \.self) { SettingsTag($0) }
            if all.more > 0 { Text("+\(all.more)").homeText(12, .medium, HomeTheme.muted).monospacedDigit().fixedSize() }
        }
    }
}

// MARK: Ce qui sort de ce Mac

@MainActor struct SettingsLeavesFold: View {
    let context: SettingsFoldContext
    @ObservedObject private var sender = GoalongWebsiteAutoSender.shared
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var exclusions = GoalongExclusionStore.shared
    @State private var selection = GoalongAnalysisSelection.load()
    @State private var allowingJev = false

    private var analysis: Bool { selection.allowsAnalysis(consented: consents.isEnabled(.chatGPTAnalysis), policy: exclusions.policy) }
    private var jev: Bool { consents.isEnabled(.jevMonitoring) }

    static func summary(together: Bool, chatGPT: Bool, jev: Bool) -> SettingsSummary {
        let on = [together ? SettingsRow.together.title : nil, chatGPT ? SettingsRow.chatGPT.title : nil, jev ? SettingsRow.jev.title : nil].compactMap { $0 }
        return on.isEmpty ? SettingsSummary("Rien") : SettingsSummary(strong: on.joined(separator: " · "))
    }

    var body: some View {
        SettingsFoldCard(title: SettingsFold.leaves.title, summary: Self.summary(together: sender.enabled, chatGPT: analysis, jev: jev), open: context.open(.leaves), id: "leaves") {
            if !context.filter.searching { Text("Rien ne sort de ce Mac sans que tu l’actives ici.").homeText(12, HomeTheme.muted).padding(.vertical, 14) }
            rows
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongAnalysisSelectionDidChange)) { _ in selection = .load() }
        .onAppearWhenShown { selection = .load() }
        .alert(JevMonitoringPage.consentTitle, isPresented: $allowingJev) {
            Button("Annuler", role: .cancel) {}
            Button(JevMonitoringPage.consentButton) { JevMonitor.shared.setEnabled(true) }
        } message: { Text(JevMonitoringPage.consentMessage) }
    }

    @ViewBuilder private var rows: some View {
        let filter = context.filter
        if filter.shows(.together) {
            SettingsFoldRow(title: SettingsRow.together.title,
                            detail: ["Partager ta journée avec tes proches. Seulement ce que tu choisis.", sender.lastSuccess.map { "Dernière journée reçue : \(GoalongUIFormat.day(key: $0))." }].compactMap { $0 }.joined(separator: " "),
                            warning: sender.enabled ? nil : sender.pauseReason.map { tu($0) },
                            links: [SettingsLink("Choisir ce qui part →", id: "settings-together-open") { context.sheet(.together) }], first: filter.first(.together)) {
                // On: the sheet, where each send is read then confirmed. Off: at once.
                SettingsSwitch(SettingsRow.together.title, isOn: Binding(get: { sender.enabled }, set: { value in
                    if value { context.sheet(.together) } else { sender.stop(); GoalongToastCenter.shared.show("Plus rien n’est envoyé au site") }
                }), id: "settings-together")
            }
            .disabled(context.inert(.together))
        }
        if filter.shows(.chatGPT) {
            SettingsFoldRow(title: SettingsRow.chatGPT.title, detail: "Avec ton propre compte. Il voit seulement les données que tu choisis.",
                            links: [SettingsLink("Voir les données qui partiront", id: "settings-chatgpt-preview") { context.sheet(.analysis(tab: 3)) },
                                    SettingsLink("Régler…", id: "settings-chatgpt-open") { context.sheet(.chatGPT) }], first: filter.first(.chatGPT)) {
                SettingsChatGPTSwitch(isOn: analysis, context: context)
            }
            .disabled(context.inert(.chatGPT))
        }
        if filter.shows(.jev) {
            SettingsFoldRow(title: SettingsRow.jev.title, detail: "Un rappel quand tu te disperses. Il envoie un court extrait de ce que tu fais à TypeSafe, le service d’IA de Jev.",
                            links: [SettingsLink("Régler…", id: "settings-jev-open") { context.sheet(.work(.jev)) }], first: filter.first(.jev)) {
                SettingsSwitch(SettingsRow.jev.title, isOn: Binding(get: { jev }, set: { turnJev($0) }), id: "settings-jev")
            }
        }
    }

    private func turnJev(_ on: Bool) {
        if on {
            let ready = JevActivationAvailability(hasKey: JevMonitor.shared.hasKey, localHistoryEnabled: consents.isEnabled(.localComputerHistory)).isReady
            if ready { allowingJev = true } else { context.sheet(.work(.jev)) }
        } else if JevStopGate.confirm(action: "Désactiver Jev", step: JevStopGate.protectedStep()) {
            JevMonitor.shared.setEnabled(false)
        }
    }
}

/// « ChatGPT » : on, the sheet of the data, where the consent is given; off, at once.
@MainActor struct SettingsChatGPTSwitch: View {
    let isOn: Bool
    let context: SettingsFoldContext
    @ObservedObject private var runtime = ChatGPTRecapRuntime.shared

    var body: some View {
        SettingsSwitch(SettingsRow.chatGPT.title, isOn: Binding(get: { isOn }, set: { value in
            if value { context.sheet(.analysis(tab: 0)); return }
            runtime.stop()
            if GoalongCapabilityConsentStore.shared.set(.chatGPTAnalysis, enabled: false, surface: .settings) {
                GoalongToastCenter.shared.show("Plus rien n’est envoyé à ChatGPT")
            } else {
                context.fail(tu("L’autorisation n’a pas pu être modifiée. Les analyses en cours ont été arrêtées ; réessayez pour enregistrer ce choix."))
            }
        }), id: "analysis-allow")
        .disabled(GoalongChatGPTSettings.switchDisabled(isOn: isOn, locked: GoalongChatGPTSettings.analysisLocked(runtime.connectionState), otherwiseBlocked: false))
        .help(!isOn && GoalongChatGPTSettings.analysisLocked(runtime.connectionState) ? "Cette version ne peut pas joindre ChatGPT. Mets Goalong à jour." : "")
    }
}

// MARK: Affichage

@MainActor struct SettingsComfortFold: View {
    let context: SettingsFoldContext
    @AppStorage(GoalongMotionPreference.offKey) private var motionOff = false
    @AppStorage(GoalongNewInterface.key) private var newInterface: Bool?
    /// Why the new interface stays on, after a click that was refused.
    @State private var interfaceRefusal: String?
    @Environment(\.accessibilityReduceMotion) private var system

    var body: some View {
        let offered = GoalongNewInterface.isOffered(stored: newInterface)
        SettingsFoldCard(title: SettingsFold.comfort.title, summary: SettingsSummary(offered ? "Animations · Nouvelle interface" : "Animations"), open: context.open(.comfort), id: "comfort") {
            let filter = context.filter
            if filter.shows(.motion) {
                SettingsFoldRow(title: SettingsRow.motion.title, detail: system ? "« Réduire les animations » est actif dans macOS : Goalong n’anime rien." : "Des passages en douceur d’une page à l’autre.",
                                first: filter.first(.motion, true)) {
                    SettingsSwitch(SettingsRow.motion.title, isOn: Binding(get: { !motionOff }, set: { motionOff = !$0 }), id: "settings-animations")
                }
            }
            if offered, filter.shows(.newInterface) {
                SettingsFoldRow(title: SettingsRow.newInterface.title, detail: "Éteins-la pour revenir à l’ancienne. Tes données ne changent pas.",
                                warning: interfaceRefusal, first: filter.first(.newInterface)) {
                    SettingsSwitch(SettingsRow.newInterface.title, isOn: Binding(get: { GoalongNewInterface.isOn(stored: newInterface) }, set: { turnInterface($0) }),
                                   id: "settings-new-interface")
                }
            }
        }
    }

    private func turnInterface(_ on: Bool) {
        let why = on ? nil : GoalongNewInterface.offRefusal
        interfaceRefusal = why
        guard why == nil else { return }
        GoalongNewInterface.follow(on)
        newInterface = on
    }
}

/// The last line of « Travail et concentration ».
@MainActor struct SettingsGuidanceRow: View {
    let context: SettingsFoldContext
    @State private var selection = GoalongAnalysisSelection.load()

    var body: some View {
        SettingsFoldRow(title: SettingsRow.guidance.title, detail: "Ce que ChatGPT doit dire ou laisser de côté, avec tes mots.", first: context.filter.first(.guidance, true)) {
            Button(selection.outputGuidance?.isEmpty == false ? "Modifier…" : "Écrire…") {
                // Nothing chosen for ChatGPT yet: the sheet of the data keeps the text with the consent.
                context.sheet(selection.scope == nil ? .analysis(tab: 2) : .guidance)
            }
            .buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-guidance")
        }
        .disabled(context.inert(.guidance))
        .onReceive(NotificationCenter.default.publisher(for: .goalongAnalysisSelectionDidChange)) { _ in selection = .load() }
        .onAppearWhenShown { selection = .load() }
    }
}

// MARK: Export

@MainActor struct SettingsDataFold: View {
    let context: SettingsFoldContext

    var body: some View {
        SettingsFoldCard(title: SettingsFold.data.title, summary: "Tableur, fichier signé, dossier", open: context.open(.data), id: "data") {
            row(.exportActivity, "Tes totaux de chaque jour, par app ou par site, dans un fichier pour tableur.", "Exporter…", first: true) { context.sheet(.export) }
            row(.signedFile, "Un fichier vérifiable de tes journées, à transmettre toi-même.", "Préparer…") { context.model.selectSection(.share) }
            row(.dayFile, "Goalong écrit chaque journée dans un fichier lisible.", "Ouvrir") { context.model.revealTodayJSON() }
            row(.dataFolder, "Tout ce que Goalong garde sur ce Mac.", "Afficher") { context.model.openDataFolder() }
        }
    }

    @ViewBuilder private func row(_ row: SettingsRow, _ detail: String, _ action: String, first: Bool = false, perform: @escaping () -> Void) -> some View {
        if context.filter.shows(row) {
            SettingsFoldRow(title: row.title, detail: detail, first: context.filter.first(row, first)) {
                Button(action, action: perform).buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-data-\(row.rawValue)")
            }
            .disabled(context.inert(row))
        }
    }
}

// MARK: Ce Mac

@MainActor struct SettingsMacFold: View {
    let context: SettingsFoldContext
    @ObservedObject var snapshotStore: DashboardSnapshotStore
    @ObservedObject var navigationStore: DashboardNavigation
    @ObservedObject private var updates = SoftwareUpdateManager.shared

    init(context: SettingsFoldContext) {
        self.context = context
        _snapshotStore = ObservedObject(wrappedValue: context.model.snapshotStore)
        _navigationStore = ObservedObject(wrappedValue: context.model.navigationStore)
    }

    static func summary(bytes: String, update: String?, accessLost: Bool) -> SettingsSummary {
        SettingsSummary(strong: accessLost ? "Un accès manque" : nil, ["\(bytes) d’historique", update].compactMap { $0 }.joined(separator: " · "))
    }
    private var update: String? {
        if let version = updates.availableVersion { return "Version \(version) prête" }
        return updates.lastCheckResult == .upToDate ? "À jour" : updates.lastCheckResult == .failed ? "Recherche échouée" : nil
    }

    var body: some View {
        SettingsFoldCard(title: SettingsFold.mac.title,
                         summary: Self.summary(bytes: GoalongUIFormat.bytes(snapshotStore.snapshot.storageBytes), update: update, accessLost: context.accessLost),
                         open: context.open(.mac), id: "mac") {
            let filter = context.filter
            if filter.shows(.permissions) { SettingsPermissionsRow(context: context) }
            if filter.shows(.updates) { SettingsUpdateLine(first: filter.first(.updates)) }
            if filter.shows(.automaticUpdates) {
                SettingsFoldRow(title: SettingsRow.automaticUpdates.title, detail: "Rien ne s’installe sans ton accord.", first: filter.first(.automaticUpdates)) {
                    SettingsSwitch(SettingsRow.automaticUpdates.title, isOn: Binding(get: { updates.automaticallyChecksForUpdates }, set: { updates.setAutomaticallyChecksForUpdates($0) }),
                                   id: "settings-automatic-updates").disabled(!updates.isConfigured)
                }
                .disabled(context.inert(.automaticUpdates))
            }
            if filter.shows(.retention) { SettingsRetentionRow(context: context) }
            if filter.shows(.storage) { SettingsStorageRow(context: context) }
            if filter.shows(.soundFiles) { SettingsSoundFilesRow(context: context) }
            if filter.shows(.welcome) {
                SettingsFoldRow(title: SettingsRow.welcome.title, detail: "Tes réponses, celles de quelqu’un d’autre, ou tout remettre en place depuis un fichier JSON.", first: filter.first(.welcome)) {
                    Button("Revoir") { navigationStore.showWelcome = true }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-welcome")
                    Button("Autres personnes") { WelcomePeople.current.sheet = .init() }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-welcome-people")
                    Button("Depuis un fichier") { WelcomePeople.current.pickSetup() }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-welcome-file")
                }
                .disabled(context.inert(.welcome))
            }
            if filter.shows([.login, .background]) { SettingsStartRows(filter: filter) }
            if filter.shows(.account) { SettingsAccountRow(context: context) }
        }
    }
}

@MainActor private struct SettingsPermissionsRow: View {
    let context: SettingsFoldContext
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @StateObject private var local = SourceAccessValidation()
    @StateObject private var screenTime = SourceAccessValidation()
    @StateObject private var conversations = SourceAccessValidation()
    @Environment(\.sourceAccessCheck) private var checkAccess

    private var all: [(GoalongCapability, SourceAccessValidation)] { [(.localComputerHistory, local), (.appleScreenTime, screenTime), (.aiConversations, conversations)] }

    var body: some View {
        let asked = all.filter { consents.isEnabled($0.0) }
        let missing = context.accessLost || asked.contains { $0.1.result.map { $0 != .ready } == true }
        let waiting = !missing && asked.contains { $0.1.result == nil }
        SettingsFoldRow(title: SettingsRow.permissions.title,
                        detail: context.accessLost ? "Il manque l’accès \(context.missingAccess)." : missing ? "Un accès manque pour ce que tu as activé." : "Accessibilité, Surveillance de l’entrée, Accès complet au disque.",
                        links: missing ? [] : [SettingsLink("Voir chaque accès →", id: "settings-permissions-open") { context.sheet(.permissions) }],
                        first: context.filter.first(.permissions, true)) {
            if missing {
                // White: when macOS took an access back, the card at the top has the black one.
                Button("Rétablir l’accès") { context.sheet(context.accessLost ? .access : .permissions) }.buttonStyle(HomeSecondaryButtonStyle())
                    .accessibilityIdentifier("settings-permissions-repair")
            } else {
                Text(asked.isEmpty ? "Aucun accès demandé" : waiting ? "Vérification…" : "Tout est activé").homeText(13, HomeTheme.body)
            }
        }
        .disabled(context.inert(.permissions))
        .onAppearWhenShown { check() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in check() }
        .onDisappear { all.forEach { $0.1.cancel() } }
    }

    private func check() { all.forEach { $0.1.validate($0.0, check: checkAccess) } }
}

/// « Version 2.4.1, à jour. », the perso build, and the one useful action.
@MainActor private struct SettingsUpdateLine: View {
    let first: Bool
    @ObservedObject private var updates = SoftwareUpdateManager.shared

    var body: some View {
        SettingsFoldLine(first: first) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 20) {
                    SettingsRowText(title: SettingsRow.updates.title, detail: "Version \(updates.currentVersion). \(tu(GoalongUpdateStatusRow.detail(updates)))")
                    button
                }
                if let perso = updates.persoBuild {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(perso.label).font(.system(size: 12, design: .monospaced)).foregroundStyle(HomeTheme.muted).textSelection(.enabled)
                            .accessibilityIdentifier("settings-perso-build")
                            .taskWhenShown { await PersoUpdateStatusModel.shared.follow() }
                        if let notice = updates.persoNotice {
                            Text(tu(notice)).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("settings-perso-notice")
                        }
                        PersoUpdateStatusLine(model: .shared, runningCommit: perso.commit)
                        PersoUpdateHistoryList(model: .shared)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("settings-update-status")
    }

    @ViewBuilder private var button: some View {
        if updates.isChecking || updates.isPreparingAvailableUpdate {
            Button(updates.isChecking ? "Recherche…" : "Préparation…") {}.buttonStyle(HomeSecondaryButtonStyle()).disabled(true)
        } else if updates.availableVersion != nil {
            Button("Installer…") { updates.showAvailableUpdate() }.buttonStyle(HomeMainButtonStyle(small: true))
        } else if updates.requiresSignedBuild {
            Button("Voir les versions") { updates.openRollingReleasePage() }.buttonStyle(HomeSecondaryButtonStyle())
        } else {
            Button(updates.lastCheckResult == .failed ? "Réessayer" : "Rechercher") { updates.checkForUpdates() }.buttonStyle(HomeSecondaryButtonStyle())
                .disabled(!updates.isConfigured).accessibilityLabel(updates.lastCheckResult == .failed ? "Réessayer" : "Rechercher une mise à jour")
        }
    }
}

@MainActor private struct SettingsRetentionRow: View {
    let context: SettingsFoldContext
    @ObservedObject var settingsStore: DashboardSettingsState
    @State private var current: SettingsRetention?

    init(context: SettingsFoldContext) {
        self.context = context
        let settings = context.model.settingsStore
        _settingsStore = ObservedObject(wrappedValue: settings)
        _current = State(initialValue: Self.read(settings.appliedSettings.retentionDays))
    }

    private static func read(_ legacyDays: Int) -> SettingsRetention? {
        let store = HistoryRetentionStore(legacyRetentionDays: legacyDays)
        return SettingsRetention.current(store.policy, cleans: store.isAutomaticCleanupEnabled)
    }

    var body: some View {
        SettingsFoldRow(title: SettingsRow.retention.title,
                        detail: current == .forever ? "Rien ne s’efface tout seul."
                            : current == nil ? "Personnalisé : une durée pour chaque type de donnée." : "Ce qui est plus ancien s’efface tout seul. Les totaux de chaque jour restent.",
                        links: [SettingsLink("Régler par type…", id: "settings-retention-types") { context.sheet(.retentionByType) }],
                        first: context.filter.first(.retention)) {
            SettingsSegments(title: SettingsRow.retention.title, options: SettingsRetention.allCases.map { ($0, $0.title) }, selection: current, id: "settings-retention") { choose($0) }
        }
        .disabled(context.inert(.retention))
        .onReceive(NotificationCenter.default.publisher(for: .goalongRetentionPolicyDidChange)) { _ in current = Self.read(settingsStore.appliedSettings.retentionDays) }
        .onAppearWhenShown { current = Self.read(settingsStore.appliedSettings.retentionDays) }
    }

    /// Keeping longer erases nothing: at once. Keeping less asks first.
    private func choose(_ value: SettingsRetention) {
        guard value != current else { return }
        guard value == .forever else { context.sheet(.keep(days: value.rawValue)); return }
        let edit = HistoryRetentionSettingsModel(legacyRetentionDays: settingsStore.appliedSettings.retentionDays)
        edit.automaticCleanup = false
        if edit.apply(proofDeletionConfirmed: false) { GoalongToastCenter.shared.show("L’historique ne s’efface plus tout seul") }
        else if let error = edit.error { context.fail(tu(error)) }
    }
}

@MainActor private struct SettingsStorageRow: View {
    let context: SettingsFoldContext
    @ObservedObject var snapshotStore: DashboardSnapshotStore
    @ObservedObject var runtimeStore: DashboardRuntimeState

    init(context: SettingsFoldContext) {
        self.context = context
        _snapshotStore = ObservedObject(wrappedValue: context.model.snapshotStore)
        _runtimeStore = ObservedObject(wrappedValue: context.model.runtimeStore)
    }

    var body: some View {
        let used = "\(GoalongUIFormat.bytes(snapshotStore.snapshot.storageBytes)) utilisés."
        SettingsFoldRow(title: SettingsRow.storage.title,
                        detail: runtimeStore.freeDiskBytes.map { "\(used) \(StorageHealth.formatted($0)) libres sur le disque." } ?? used,
                        warning: StorageHealth.isLow(runtimeStore.freeDiskBytes) ? "Sous \(StorageHealth.lowSpaceThresholdText) environ, macOS peut empêcher l’enregistrement." : nil,
                        first: context.filter.first(.storage)) {
            Button("Effacer l’historique…") { context.sheet(.deletion) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-erase")
        }
        .disabled(context.inert(.storage))
    }
}

/// The sounds that came down, and the three promises of the module.
@MainActor private struct SettingsSoundFilesRow: View {
    let context: SettingsFoldContext
    @ObservedObject private var modules = GoalongModuleStore.shared

    var body: some View {
        ObservedOptional(object: modules.isEnabled(.ambiance) ? context.model.ambianceModule.controller : nil) { controller in
            // Nothing came down: the line has nothing to do here. The search still finds it, with its promises.
            if context.filter.searching || !AmbiancePageContent.keptPacks(controller?.packs ?? []).isEmpty {
                SettingsSoundFiles(packs: controller?.packs, first: context.filter.first(.soundFiles)) { controller?.remove($0) }
            }
        }
    }
}

struct SettingsSoundFiles: View {
    /// Nil while the sounds are off: what is on this Mac is not read.
    let packs: [AmbiancePackState]?
    var first = false
    let remove: (String) -> Void
    static let promises = "Rien ne joue sans toi. Goalong n’enregistre pas le micro. Les sons sont téléchargés à la demande."

    var body: some View {
        let kept = AmbiancePageContent.keptPacks(packs ?? [])
        let failure = kept.compactMap { pack -> String? in if case .failed(let message) = pack.status { return tu(message) } else { return nil } }.first
        SettingsFoldRow(title: SettingsRow.soundFiles.title, detail: (packs != nil && kept.isEmpty ? "Aucun son sur ce Mac. " : "") + Self.promises,
                        warning: failure, first: first) {
            if !kept.isEmpty {
                VStack(alignment: .trailing, spacing: 8) {
                    ForEach(kept) { pack in
                        HStack(spacing: 12) {
                            Text("\(pack.title), \(pack.status == .installed ? AmbiancePageContent.megabytes(pack.bytes) : "incomplet")")
                                .homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1)
                            Button("Supprimer") { remove(pack.id) }.buttonStyle(HomeSecondaryButtonStyle())
                                .accessibilityLabel("Supprimer \(pack.title)").accessibilityIdentifier("settings-remove-sounds-\(pack.id)")
                        }
                    }
                }
                .fixedSize()
            }
        }
    }
}

@MainActor private struct SettingsStartRows: View {
    let filter: SettingsFilter
    @AppStorage(BackgroundContinuityPreferences.keepRunningKey) private var keepRunning = true
    @ObservedObject private var login = LaunchAtLoginManager.shared
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var blocking = BlockingRuntime.shared

    private var held: Bool { login.isRegistered && blocking.controller?.hasLocks == true }
    private var warning: String? {
        switch BackgroundContinuitySettings.loginWarning(message: login.message, state: login.state, consentEnabled: consents.isEnabled(.launchAtLogin)) {
        case .failure(let message): return tu(message)
        case .unknownState: return tu(BackgroundContinuitySettings.unknownStateText)
        case .needsAttention: return tu(BackgroundContinuitySettings.needsAttentionText)
        case nil: return nil
        }
    }

    var body: some View {
        Group {
            if filter.shows(.login) {
                SettingsFoldRow(title: SettingsRow.login.title,
                                detail: held ? tu(LaunchAtLoginManager.heldMessage) : login.state == .enabled || login.state == .disabled ? "Il démarre discrètement, dans la barre des menus. Il n’allume aucune source."
                                    : tu(login.statusDetail),
                                warning: warning,
                                links: login.requiresApproval || login.state == .unavailable ? [SettingsLink("Ouvrir Réglages Système…", id: "settings-login-system") { login.openLoginItemsSettings() }] : [],
                                first: filter.first(.login)) {
                    if login.switchValue != nil {
                        SettingsSwitch(SettingsRow.login.title, isOn: Binding(get: { login.isRegistered }, set: { _ = login.setUserPreference($0, surface: .settings) }), id: "settings-login")
                            .disabled(login.isChanging || held)
                    } else {
                        Text(BackgroundContinuitySettings.unknownStateTitle).homeText(12, .medium, HomeTheme.ink).accessibilityIdentifier("settings-login-unknown")
                    }
                }
            }
            if filter.shows(.background) {
                SettingsFoldRow(title: SettingsRow.background.title, detail: "Fermer la fenêtre n’arrête pas l’enregistrement, et Quitter demande confirmation.", first: filter.first(.background)) {
                    SettingsSwitch(SettingsRow.background.title, isOn: $keepRunning, id: "settings-background")
                }
            }
        }
        .onAppearWhenShown { login.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
    }
}

@MainActor private struct SettingsAccountRow: View {
    let context: SettingsFoldContext
    @AppStorage("goalong.website.tokenFilePath") private var tokenPath = ""
    @AppStorage("goalong.website.origin") private var origin = ""

    var body: some View {
        SettingsFoldRow(title: SettingsRow.account.title, detail: tokenPath.isEmpty ? "Compte non relié." : "Compte relié à \(URL(string: origin)?.host ?? "Goalong").",
                        first: context.filter.first(.account)) {
            HStack(spacing: 16) {
                Button("Mon compte") { context.sheet(.account) }.accessibilityIdentifier("settings-account").disabled(context.locked)
                Button("Signaler un problème") { SupportRequestController.shared.present() }.accessibilityIdentifier("settings-report-problem")
                Button("CLI et diagnostics") { context.sheet(.tools) }.accessibilityIdentifier("settings-tools")
            }
            .buttonStyle(HomeLinkButtonStyle())
        }
    }
}
#endif
