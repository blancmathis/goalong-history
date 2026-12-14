#if os(macOS)
import SwiftUI
import AppKit

@MainActor struct SettingsPage: View {
    /// R14b: counts this body's evaluations in DashboardRestTests (off in the app).
    var bodyProbe = DashboardBodyProbe("reglages")
    let model: DashboardViewModel
    @ObservedObject private var route: DashboardNavigation.SettingsRoute
    @ObservedObject var settingsStore: DashboardSettingsState

    init(model: DashboardViewModel, initialSearch: String = "") {
        self.model = model
        _search = State(initialValue: initialSearch)
        _route = ObservedObject(wrappedValue: model.settingsRoute)
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
    }
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var updates = SoftwareUpdateManager.shared
    @ObservedObject private var modules = GoalongModuleStore.shared
    @ObservedObject private var workContext = JevWorkContextStore.shared
    @State private var search = ""
    @State private var advancedPrivacyExpanded = false
    @State private var pauseExpanded = false
    /// T-057 idée 8: ⌘F focuses the field; a result scrolls to its item and lights it for a moment.
    @State private var searchFocusToken = 0
    @State private var highlighted: String?
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @State private var scrollRequest: (id: String, pane: SettingsPane, serial: Int)?
    @State private var scrollSerial = 0
    @State private var showingDeveloperProjects = false
    @StateObject private var system = GoalongSystemSourcesModel()
    @State private var pendingPrivate = false
    @State private var pendingUnredacted = false
    private var pane: SettingsPane {
        get { route.pane }
        nonmutating set { model.openSettingsPane(newValue) }
    }
    private var recording: Binding<DashboardSettingsDraft> {
        Binding(get: { settingsStore.appliedSettings }, set: { _ = model.applyRecordingChoice($0) })
    }
    @ViewBuilder private var calendarAccess: some View {
        let permissions = [system.calendarPermission, system.remindersPermission]
        if consents.isEnabled(.calendar), permissions.contains(where: { $0 != .ready }) {
            let denied = permissions.contains(.permissionDenied)
            VStack(alignment: .leading, spacing: 6) {
                Text(denied ? "macOS refuse l’accès à l’agenda ou aux rappels." : "macOS doit encore donner l’accès à l’agenda et aux rappels.")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                Button(denied ? "Ouvrir Réglages Système…" : "Autoriser l’accès…") {
                    if denied { GoalongCalendarSettings.open() } else { Task { await system.requestCalendarPermissions() } }
                }
                .buttonStyle(LHSecondaryButtonStyle()).accessibilityIdentifier("settings-calendar-access")
            }
        }
    }
    /// Where an index entry lives: the tag of the group that holds its control. Nil = a command with its own action.
    private static func target(of entry: SettingsSearchEntry) -> String? {
        switch entry.id {
        case "storage-retention", "storage-erase": return "storage"
        case "perm-calendar": return "permissions"
        case "apps-exclude": return "applications"
        case "rec-idle": return "rec-activity"
        case "rec-private", "rec-calls": return entry.id
        case "home-login", "home-motion", "home-keyboard", "chatgpt", "privacy-stop", "guide", "guardrails": return entry.id
        case "cmd-pause": return "privacy-stop"
        case "site-daily": return "website"
        case "adv-version": return "adv-updates"
        default: return nil
        }
    }

    private func open(_ entry: SettingsSearchEntry) {
        switch entry.id {
        case "phone": model.selectSection(.phone); return
        case "jev": model.selectSection(.monitoring); return
        case "current-blocks": model.selectSection(.blocking); return
        case "lists": model.selectSection(.distractions); return
        case "sessions": model.selectSection(.concentration); return
        case "cmd-report": SupportRequestController.shared.present(); return
        case "cmd-welcome": model.reviewOnboarding(); return
        default: break
        }
        // A result in a subpage keeps its query for Back. A home control replaces the results.
        if entry.pane == .home || entry.pane == nil { search = "" }
        if entry.id == "rec-private" { advancedPrivacyExpanded = true }
        if entry.id == "cmd-pause" { pauseExpanded = true }
        if let destination = entry.pane { pane = destination }
        guard let id = Self.target(of: entry) else { return }
        scrollSerial += 1
        scrollRequest = (id, pane, scrollSerial)
    }

    private func reveal(with proxy: ScrollViewProxy, serial: Int) async {
        guard let request = scrollRequest, request.serial == serial else { return }
        scrollRequest = nil
        // The pane is rebuilt on a change: wait one layout pass before scrolling to its item.
        try? await Task.sleep(nanoseconds: 180_000_000)
        guard !Task.isCancelled, scrollSerial == serial, pane == request.pane, pane != .home || query.isEmpty else { return }
        withAnimation(reduceMotion ? nil : LHTheme.settle) {
            // The lazy stack can locate its direct children before it has built the individual controls.
            let display = request.id == "home-motion" || request.id == "home-keyboard"
            proxy.scrollTo(display ? "home-display" : request.id, anchor: .top)
        }
        highlighted = request.id
        try? await Task.sleep(nanoseconds: 2_200_000_000)
        if scrollSerial == serial { highlighted = nil }
    }

    /// The tag a search result scrolls to, and the light it shows there.
    private func searchTarget<Content: View>(_ id: String, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .background(GoalongTargetHighlight(active: highlighted == id).padding(-8))
            .id(id)
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // UI-9 (38, 42): a title, then its sentence close under it (DESIGN §7, §9).
                if pane != .home {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(pane.title).goalongPageTitle()
                        if let lead = pane.lead {
                            Text(lead).font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                GoalongConfigStatusBanner(model: model)
                // While config.json is unreadable, nothing may be saved over it. « Définition du travail » stays
                // usable, as its former page was: it never writes config.json (the definition has its own file,
                // the agreements are in the consent store).
                content.disabled(settingsStore.configLocked && pane != .home && pane != .work)
            }
            .frame(maxWidth: LHTheme.pageWidth, alignment: .leading)
            .padding(.horizontal, LHTheme.pageInset).padding(.top, pane == .home ? 20 : 28).padding(.bottom, LHTheme.pageBottomInset)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .id("settings-top")
        }
        .id(pane)
        .onChange(of: query) { _ in
            // The pinned field can start a search from anywhere, including the bottom of a long results list.
            if pane == .home { proxy.scrollTo("settings-top", anchor: .top) }
        }
        .onChange(of: pane) { value in
            if value != .recording && advancedPrivacyExpanded { advancedPrivacyExpanded = false }
        }
        .taskWhenShown(id: scrollSerial) {
            await reveal(with: proxy, serial: scrollSerial)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if pane == .home {
                homeHeader
            } else {
                SettingsBackBar(title: backTitle) {
                    pane = pane.parent
                }
            }
        }
        .background(LHTheme.pageBackground)
        // The home field must already exist when its focus token changes.
        .onChange(of: route.searchRequest) { token in searchFocusToken = token }
        .sheet(isPresented: $showingDeveloperProjects) { GoalongDeveloperProjectsSheet().goalongControls().goalongDismissOnOutsideClick() }
        .alert("Inclure la navigation privée ?", isPresented: $pendingPrivate) {
            Button("Annuler", role: .cancel) {}
            Button("Inclure") { var next = settingsStore.appliedSettings; next.capturePrivateBrowsing = true; _ = model.applyRecordingChoice(next) }
        } message: { Text("Les fenêtres privées détectées pourront être enregistrées sur ce Mac. Aucun envoi n’est autorisé par ce choix.") }
        .alert("Conserver les paramètres des adresses ?", isPresented: $pendingUnredacted) {
            Button("Annuler", role: .cancel) {}
            Button("Conserver les valeurs") { var next = settingsStore.appliedSettings; next.redactAllURLQueryValues = false; _ = model.applyRecordingChoice(next) }
        } message: { Text("Les paramètres peuvent contenir des recherches ou des informations personnelles. Ils seront conservés sur ce Mac lorsque l’enregistrement des adresses est activé.") }
        }
    }

    private var backTitle: String {
        if pane.parent != .home { return "Retour à « \(pane.parent.title) »" }
        return query.isEmpty ? "Retour aux réglages" : "Retour aux résultats"
    }

    private var homeHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 24) {
                Text(SettingsPane.home.title).goalongPageTitle().fixedSize()
                Spacer(minLength: 0)
                GoalongSearchField("Rechercher un réglage ou une action…", text: $search, accessibilityLabel: "Rechercher un réglage",
                                   identifier: "settings-search", trailing: query.isEmpty ? "⌘F" : nil,
                                   focusRequest: searchFocusToken)
                    .frame(maxWidth: 420)
                    .onSubmit { openSingleResult() }
            }
            .frame(maxWidth: LHTheme.pageWidth)
            .padding(.horizontal, LHTheme.pageInset).padding(.top, 28).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(LHTheme.separator).frame(height: 1)
        }
        .background(LHTheme.pageBackground)
    }

    private func openSingleResult() {
        guard !query.isEmpty else { return }
        let results = SettingsMatches(query)
        guard results.count == 1 else { return }
        if let entry = results.controls.first { open(entry) }
        else if let section = results.panes.first { pane = section }
        else if results.showJev { model.selectSection(.monitoring) }
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .home:
            LazyVStack(alignment: .leading, spacing: 24) {
                if query.isEmpty {
                    GoalongDataStatus(model: model)
                    GoalongSettingsList(title: "Activité et appareils") {
                        paneRows(SettingsPane.activityItems)
                        GoalongRowDivider()
                        GoalongSettingsLink(title: "Téléphone", value: "", symbol: "iphone",
                                            detail: "Votre journée et vos limites sur le téléphone") { model.selectSection(.phone) }
                            .accessibilityIdentifier("settings-phone")
                    }
                    GoalongSettingsList(title: "Système") { paneRows(SettingsPane.systemItems) }
                    searchTarget("home-login") { BackgroundContinuitySettings() }
                    GoalongSettingsGroup(title: "Affichage et clavier") {
                        searchTarget("home-motion") { GoalongMotionSettings() }
                        Divider()
                        searchTarget("home-keyboard") { KeyboardBacklightSettings() }
                    }.id("home-display")
                    // The scroll target must be a direct child, even before its rows are on screen.
                    searchTarget("privacy-stop") { helpAndPrivacy }
                } else {
                    settingsLinks
                }
            }
        case .recording:
            GoalongRecordingCoverageNotice(model: model)
            GoalongSettingsGroup(title: "Sur ce Mac") {
                SourceActivationToggle(capability: .localComputerHistory) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Enregistrer mon activité").font(.system(size: 14, weight: .medium))
                        // UI-15A (24, 44): one sentence.
                        Text("Reste sur ce Mac et n’autorise aucun envoi.")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            // Details stay readable but inert while recording is off (UI-48).
            Group {
                searchTarget("rec-activity") { GoalongSettingsGroup(title: "Activité") {
                    // UI-9 (24, 44): one help sentence per setting, the rest in « En savoir plus » (DESIGN §12).
                    // UI-15A (24, 44): the app's menu, as in Activité and Historique, not the system pop-up.
                    HStack(spacing: 12) {
                        Text("Sans interaction, continuer à compter").font(.system(size: 13))
                        Spacer(minLength: 12)
                        GoalongMenuPicker("Sans interaction, continuer à compter", selection: recording.foregroundIdleSeconds,
                                          options: Self.idleOptions(current: settingsStore.appliedSettings.foregroundIdleSeconds))
                            .fixedSize()
                            .accessibilityIdentifier("settings-foreground-idle-limit")
                    }.disabled(!consents.isEnabled(.localComputerHistory))
                    Text("Lire, réfléchir ou regarder sans cliquer compte aussi, tant que le délai ne s’écoule pas.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    GoalongDisclosureGroup("En savoir plus") {
                        Text("Seule la fenêtre au premier plan est suivie. Appels et vidéos au premier plan continuent au‑delà. Verrouillage, veille et arrêt de confidentialité interrompent toujours le suivi.")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                    }.font(.system(size: 12))
                    if settingsStore.appliedSettings.foregroundIdleSeconds == 0 {
                        Label("Ce mode peut compter votre absence si vous laissez une fenêtre visible et le Mac déverrouillé.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(LHTheme.warning)
                    }
                } }
                searchTarget("rec-data") { GoalongSettingsGroup(title: "Données enregistrées") {
                    RecordingChoicesView(draft: recording, columns: 1, locked: !consents.isEnabled(.localComputerHistory))
                } }
                // UI-9 (24, 44): inert but readable; the controls dim themselves, a group fade made the help ~2:1.
                // R281-7: only the controls are disabled; « En savoir plus » stays usable.
                VisibleContextControl().disabled(!consents.isEnabled(.localComputerHistory))
            }
            searchTarget("rec-private") { GoalongDisclosureGroup("Confidentialité avancée", isExpanded: $advancedPrivacyExpanded) {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("Inclure les fenêtres privées détectées", isOn: Binding(
                        get: { settingsStore.appliedSettings.capturePrivateBrowsing },
                        set: { value in
                            if value { pendingPrivate = true }
                            else { var next = settingsStore.appliedSettings; next.capturePrivateBrowsing = false; _ = model.applyRecordingChoice(next) }
                        })).toggleStyle(.goalongSwitch)
                        .accessibilityIdentifier("settings-private-windows")
                    Toggle("Masquer les valeurs des paramètres d’URL", isOn: Binding(
                        get: { settingsStore.appliedSettings.redactAllURLQueryValues },
                        set: { value in
                            if !value { pendingUnredacted = true }
                            else { var next = settingsStore.appliedSettings; next.redactAllURLQueryValues = true; _ = model.applyRecordingChoice(next) }
                        }))
                        .toggleStyle(.goalongSwitch)
                    Text("La détection des fenêtres privées dépend du navigateur. Utilisez Pause pour une activité sensible. Pendant un blocage, Goalong lit l’adresse en mémoire pour appliquer vos listes ; il ne l’enregistre jamais.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                }.padding(.top, 12)
            }.font(.system(size: 13)) }
            GoalongSettingsGroup(title: "Autres sources, facultatives") {
                SourceActivationToggle(capability: .appleScreenTime) { Text("Temps d’écran Apple") }
                Divider()
                SourceActivationToggle(capability: .aiConversations) { Text("Conversations locales") }
                Button("Choisir les dossiers de conversations…") { model.selectSection(.agentActivity) }.buttonStyle(LHSecondaryButtonStyle())
                Divider()
                SourceActivationToggle(capability: .developerActivity) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Activité de développement")
                        Text("Nombre de validations Git et de fichiers modifiés dans les projets choisis. Ni code, ni messages.")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if consents.isEnabled(.developerActivity) {
                    Button("Choisir les projets…") { showingDeveloperProjects = true }.buttonStyle(LHSecondaryButtonStyle())
                        .accessibilityIdentifier("settings-developer-projects")
                }
                Divider()
                SourceActivationToggle(capability: .calendar) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Agenda et rappels")
                        Text("Événements et rappels terminés de ce Mac, pour comparer le prévu et l’observé. Rien n’est modifié.")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                calendarAccess
            }
            // macOS asks once, right after the choice; a refusal is then changed only in System Settings.
            .onChange(of: consents.isEnabled(.calendar)) { enabled in
                if enabled { Task { await system.requestCalendarPermissions() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                system.objectWillChange.send()
            }
        case .applications:
            searchTarget("applications") { GoalongApplicationsSettings(model: model) }
        case .connections:
            LHCard(padding: 0) {
                VStack(spacing: 0) {
                    // UI-12B (20): the description under the title, the value column for the state only.
                    GoalongSettingsLink(title: "Envoyer au site Goalong", value: "", symbol: "arrow.up.circle", detail: detail(.website)) { pane = .website }
                    GoalongRowDivider()
                    GoalongSettingsLink(title: "Analyse ChatGPT", value: "", symbol: "sparkles", detail: detail(.chatGPT)) { pane = .chatGPT }
                    GoalongRowDivider()
                    jevLink.accessibilityIdentifier("settings-connections-jev")
                }
            }
        case .website:
            searchTarget("website") { GoalongWebsiteSettings(model: model) }
        case .chatGPT:
            searchTarget("chatgpt") { GoalongChatGPTSettings(model: model) }
        case .work:
            GoalongWorkPage(model: model, placement: .settings)
        case .modules:
            GoalongModulesSettings(onOpen: { model.selectSection($0) }, onChange: { module, on in
                if module == .ambiance { model.ambianceModule.setEnabled(on) }
            }, highlightsGuide: highlighted == "guide", highlightsGuardrails: highlighted == "guardrails")
        case .permissions:
            searchTarget("permissions") { GoalongSettingsGroup(title: "Accès nécessaires à vos choix") {
                GoalongPermissionRow(capability: .localComputerHistory)
                Divider()
                GoalongPermissionRow(capability: .appleScreenTime)
                Divider()
                GoalongPermissionRow(capability: .aiConversations)
            } }
            Text("Les fonctions désactivées ne demandent aucune autorisation.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            GoalongDisclosureGroup("Résoudre un problème") {
                Button("Ouvrir les diagnostics d’accès") { model.selectSection(.privacy) }.buttonStyle(LHSecondaryButtonStyle()).padding(.top, 10)
            }.font(.system(size: 13))
        case .storage:
            searchTarget("storage") { GoalongStorageSettings(model: model) }
        case .advanced:
            // UI-15A (58): the developer mode first, the pane's subject in view; it is two lines high,
            // so « Installer la version… » stays in view without scrolling (UI-9, 54).
            GoalongDeveloperSettings()
            searchTarget("adv-updates") { GoalongSettingsGroup(title: "Mises à jour") {
                GoalongUpdateStatusRow()
                // T-057: perso builds only, folded: the bounded history of `make perso` hand-offs.
                if updates.persoBuild != nil { PersoUpdateHistoryList(model: PersoUpdateStatusModel.shared) }
                Toggle("Rechercher les mises à jour automatiquement", isOn: Binding(
                    get: { updates.automaticallyChecksForUpdates }, set: { updates.setAutomaticallyChecksForUpdates($0) })).toggleStyle(.goalongSwitch)
                    .disabled(!updates.isConfigured)
                // R-82: the status row above already says why the switch is locked (one message, not two).
                Text("Chaque mise à jour est signée et vérifiée avant installation ; rien ne s’installe sans votre accord. Vos réglages et votre historique sont conservés.")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } }
            SupportDiagnosticsPanel()
            GoalongSettingsList(title: "Outils") {
                GoalongSettingsLink(title: "Outils de partage et analyses", value: "", symbol: "square.and.arrow.up") { pane = .tools }
                GoalongRowDivider()
                GoalongSettingsLink(title: "Terminal et agents", value: "", symbol: "terminal") { model.selectSection(.cli) }
                GoalongRowDivider()
                GoalongSettingsLink(title: "Diagnostic et preuves", value: "", symbol: "checkmark.shield") { model.selectSection(.privacy) }
                GoalongRowDivider()
                // UI-51: a row of the list, no longer a button alone under the last section.
                GoalongSettingsLink(title: "Revoir le démarrage", value: "", symbol: "sparkles") { model.reviewOnboarding() }
                GoalongRowDivider()
                // UI-9 (54): a row of the list, no longer a bold link between two groups.
                GoalongSettingsLink(title: "Ouvrir le fichier de configuration", value: "", symbol: "doc.text") { model.openConfiguration() }
            }
        case .tools:
            GoalongAdvancedTools(model: model)
        }
    }
    /// The idle limits offered, plus a custom value from config.json so the menu always names the current one.
    static func idleOptions(current: Int) -> [(Int, String)] {
        var options: [(Int, String)] = [(120, "2 minutes"), (300, "5 minutes, recommandé"), (600, "10 minutes"),
                                        (900, "15 minutes"), (1_800, "30 minutes"), (0, "Tant que l’écran reste allumé")]
        if !options.contains(where: { $0.0 == current }) { options.append((current, "\(current) secondes, personnalisé")) }
        return options
    }
    private var helpAndPrivacy: some View {
        GoalongSettingsList(title: "Aide et confidentialité") {
            GoalongSettingsLink(title: "Signaler un problème…", value: "", symbol: "stethoscope") { SupportRequestController.shared.present() }
                .accessibilityIdentifier("settings-report-problem")
            GoalongRowDivider()
            GoalongUpdateStatusRow().font(.system(size: 13))
                .padding(.horizontal, LHTheme.cardInset).padding(.vertical, 10)
            GoalongRowDivider()
            GoalongDisclosureGroup("Tout suspendre, pour une activité sensible", isExpanded: $pauseExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("À réserver aux activités sensibles. Cet arrêt suspend l’historique, les analyses et les envois. Pour arrêter seulement les rappels, décochez « Surveillance » dans la règle ou la séance : l’historique continue.")
                        .font(.callout).foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    GoalongGlobalPauseControl(model: model)
                }.padding(.top, 12)
            }
            .accessibilityIdentifier("settings-privacy-stop")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, LHTheme.cardInset).padding(.vertical, 12)
        }
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func paneRows(_ panes: [SettingsPane]) -> some View {
        ForEach(panes, id: \.self) { item in
            GoalongSettingsLink(title: item.title, value: summary(item), symbol: item.symbol, detail: detail(item)) { pane = item }
                .accessibilityIdentifier("settings-\(item.identifier)")
            if item != panes.last { GoalongRowDivider() }
        }
    }

    @ViewBuilder private var settingsLinks: some View {
        let results = SettingsMatches(query)
        SettingsSearchResults(query: query, matches: results.controls, sectionCount: results.sectionCount, onOpen: open)
        if results.sectionCount > 0 {
            GoalongSettingsList(title: results.controls.isEmpty ? "" : "Rubriques") {
                paneRows(results.panes)
                if results.showJev {
                    if !results.panes.isEmpty { GoalongRowDivider() }
                    jevLink.accessibilityIdentifier("settings-jev")
                }
            }
        }
    }
    /// Jev's settings are in its rule, on the page « Blocages »: this row opens that rule.
    private var jevLink: some View {
        GoalongSettingsLink(title: "Jev", value: consents.isEnabled(.jevMonitoring) ? "Activé" : "Désactivé",
                            symbol: "eye.circle", detail: "Une règle de la page Garde-fous") { model.selectSection(.monitoring) }
    }
    /// The value column holds a state only (UI-12B, 20); descriptions go under the title (`detail`).
    private func summary(_ item: SettingsPane) -> String {
        switch item {
        case .recording: return consents.isEnabled(.localComputerHistory) ? "Activé" : "Désactivé"
        case .work: return workContext.context.isEmpty ? "À définir" : "Définie"
        case .modules: return modules.enabled.isEmpty ? "Aucun activé" : Set(modules.enabled.map(\.title)).sorted().joined(separator: ", ")
        default: return ""
        }
    }
    private func detail(_ item: SettingsPane) -> String? {
        switch item {
        case .applications: return "Choisir les exclusions"
        case .modules: return "Choisir les fonctions à activer"
        case .connections: return "Choisir une connexion"
        case .website: return "Compte, données et fréquence"
        case .chatGPT: return "Données et personnalisation"
        case .work: return "Ce qui compte comme travail, classement et corrections"
        case .permissions: return "Accès accordés à Goalong"
        case .storage: return "Conservation et effacement"
        case .advanced: return "Outils et diagnostics"
        default: return nil
        }
    }
}

enum SettingsPane: Hashable {
    case home, recording, applications, connections, website, chatGPT, work, modules, permissions, storage, advanced, tools
    static let primary: [Self] = [.recording, .applications, .website, .chatGPT, .work, .modules, .permissions, .storage]
    static let activityItems: [Self] = [.work, .applications, .modules]
    static let systemItems: [Self] = [.permissions, .storage, .advanced]
    /// Start at login and background running live on the Settings home, not in a pane.
    static func matchesStartup(_ raw: String) -> Bool {
        let keywords = "démarrage démarrer ouverture session connexion login arrière-plan fermer quitter"
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return false }
        if keywords.localizedStandardContains(query) { return true }
        // "ouverture de session": any meaningful word of the query is enough.
        return query.split(whereSeparator: \.isWhitespace).contains { $0.count >= 4 && keywords.localizedStandardContains(String($0)) }
    }
    /// Jev has no pane: it is a rule of the page « Blocages ». The Settings home links to it for these words.
    static func matchesJev(_ raw: String) -> Bool {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return !query.isEmpty
            && "jev surveillance temps réel clé api typesafe rappel rappels distraction pause".localizedStandardContains(query)
    }
    static func matches(_ raw: String) -> [Self] {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return activityItems + systemItems }
        return (primary + [.advanced, .tools]).filter { ($0.title + " " + $0.keywords).localizedStandardContains(query) }
    }
    var title: String {
        switch self {
        case .home: return "Réglages"
        case .recording: return "Enregistrement"
        case .applications: return "Apps et sites"
        case .connections: return "Connexions"
        case .website: return "Envoyer au site Goalong"
        case .chatGPT: return "Analyse ChatGPT"
        case .work: return "Définition du travail"
        case .modules: return "Modules"
        case .permissions: return "Autorisations macOS"
        case .storage: return "Stockage"
        case .advanced: return "Avancé"
        case .tools: return "Outils de partage et analyses"
        }
    }
    /// The sentence under the pane's title, when the pane has one.
    var lead: String? {
        switch self {
        // UI-15A (20, 24): every main pane says what it is for under its title.
        case .home: return "Choisissez ce que Goalong enregistre, ce qu’il envoie et comment il démarre."
        case .recording: return "Choisissez ce que Goalong enregistre sur ce Mac. Rien n’est envoyé sans un autre choix."
        case .chatGPT: return "Avec votre compte ChatGPT, Goalong rédige le bilan d’une journée à partir des seules données que vous choisissez."
        case .modules: return "Activez seulement les fonctions dont vous avez besoin."
        // The former page « Mon travail » (spec-blocages-20261110 § 6): its sentence is the pane's lead like the others.
        case .work: return GoalongWorkPage.subtitle
        // UI-13C (27, 40): the page's sentence sits under its title, as on ChatGPT and Modules.
        case .applications: return "Désactivez une app ou un site pour l’exclure du suivi détaillé et des prochains envois."
        case .storage: return "Votre historique reste sur ce Mac. Choisissez combien de temps le garder et ce qu’il faut effacer."
        default: return nil
        }
    }
    /// Stable accessibility identifier of the pane's entry on the Settings home.
    var identifier: String {
        switch self {
        case .home: return "home"
        case .recording: return "recording"
        case .applications: return "applications"
        case .connections: return "connections"
        case .website: return "website"
        case .chatGPT: return "chatGPT"
        case .work: return "work"
        case .modules: return "modules"
        case .permissions: return "permissions"
        case .storage: return "storage"
        case .advanced: return "advanced"
        case .tools: return "tools"
        }
    }
    /// Tools are opened from Avancé; every other pane from the Settings home.
    var parent: SettingsPane { self == .tools ? .advanced : .home }
    var symbol: String {
        switch self {
        case .recording: return "record.circle"
        case .applications: return "app.badge.checkmark"
        case .connections: return "link"
        case .website: return "arrow.up.circle"
        case .chatGPT: return "sparkles"
        case .work: return "briefcase"
        case .modules: return "square.stack.3d.up"
        case .permissions: return "hand.raised"
        case .storage: return "internaldrive"
        case .advanced: return "wrench.and.screwdriver"
        default: return "slider.horizontal.3"
        }
    }
    var keywords: String {
        switch self {
        case .recording: return "arrêter pause clavier clic souris texte activité sources temps écran lecture vidéo réunion zoom inactivité présence"
        case .applications: return "ignorer exclure exclusions masquer application navigateur domaine"
        case .connections: return "connexions"
        case .website: return "compte goalong connecter partager envoyer synchroniser fréquence quotidien"
        case .modules: return "garde-fous garde-fou module modules ambiance braise filtre rouge luminosité horaires musique son sons concentration détente blocage bloquer site sites app apps verrouiller cold turkey geler activer"
        case .work: return "travail définition définir projet projets objectif objectifs tâche tâches classement classer agent verdict verdicts corriger productif procrastination mon travail"
        case .chatGPT: return "chatgpt analyse prompt consignes remplacement masquer pseudonyme sources données"
        case .permissions: return "accès accessibilité disque autoriser problème réparer"
        case .storage: return "supprimer effacer historique conserver durée espace mémoire"
        case .advanced: return "terminal cli configuration json diagnostic diagnostics version mise à jour démarrage développeur developer mocks fictives aperçu"
        case .tools: return "export fichier signé signature preuve santé récapitulatif"
        default: return ""
        }
    }
}
/// Version, last check and the one relevant action, in plain words.
/// config.json could not be read: says what is applied and offers the only ways out.
@MainActor struct GoalongConfigStatusBanner: View {
    let model: DashboardViewModel
    @ObservedObject var settingsStore: DashboardSettingsState

    init(model: DashboardViewModel) {
        self.model = model
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
    }
    @State private var confirmingReset = false

    var body: some View {
        if let notice = settingsStore.configNotice {
            VStack(alignment: .leading, spacing: 10) {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Ouvrir le fichier de configuration") { model.openConfiguration() }.buttonStyle(LHQuietButtonStyle())
                    Button("Recharger") { model.reloadConfigurationFromSettings() }.buttonStyle(LHSecondaryButtonStyle())
                    if settingsStore.configLocked {
                        Button("Réinitialiser les réglages…") { confirmingReset = true }.buttonStyle(LHQuietButtonStyle())
                    }
                }
            }
            .padding(14)
            .background(LHTheme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityIdentifier("settings-config-unreadable")
            .alert("Réinitialiser les réglages ?", isPresented: $confirmingReset) {
                Button("Annuler", role: .cancel) {}
                Button("Réinitialiser", role: .destructive) { model.resetConfigurationFromSettings() }
            } message: {
                Text("Le fichier illisible est conservé à côté sous le nom config.damaged-<date>.json. Les réglages par défaut le remplacent.")
            }
        } else if let backup = settingsStore.configBackupName {
            Text("Ancien fichier conservé : \(backup)")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                .accessibilityIdentifier("settings-config-backup")
        }
    }
}

@MainActor struct GoalongUpdateStatusRow: View {
    @ObservedObject private var updates = SoftwareUpdateManager.shared

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint).font(.system(size: 14, weight: .medium)).frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Goalong \(updates.currentVersion)").font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                // `make perso`: which worktree is installed, and why a release was not offered.
                if let perso = updates.persoBuild {
                    Text(perso.label).font(.system(size: 12, design: .monospaced)).foregroundStyle(LHTheme.secondaryText)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("settings-perso-build")
                        .taskWhenShown { await PersoUpdateStatusModel.shared.follow() }
                    if let notice = updates.persoNotice {
                        Text(notice).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings-perso-notice")
                    }
                    // T-057: the last `make perso` hand-off, its phase while it runs, the commit relaunched.
                    PersoUpdateStatusLine(model: PersoUpdateStatusModel.shared, runningCommit: perso.commit)
                }
            }
            Spacer(minLength: 12)
            if updates.isChecking || updates.isPreparingAvailableUpdate {
                // UI-51: the busy state keeps the button's place and says it, a lone small spinner was hardly visible.
                // It names the real work, as the sidebar does: preparing an update is not a search.
                Button {} label: {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini).progressViewStyle(GoalongSpinnerStyle()); Text(updates.isChecking ? "Recherche…" : "Préparation…")
                    }
                }
                .buttonStyle(LHSecondaryButtonStyle()).disabled(true)
            } else if let version = updates.availableVersion {
                Button("Installer la version \(version)") { updates.showAvailableUpdate() }
                    .buttonStyle(LHPrimaryButtonStyle())
            } else if updates.requiresSignedBuild {
                // This copy cannot update itself: the way out is the published version.
                Button("Voir les versions") { updates.openRollingReleasePage() }.buttonStyle(LHSecondaryButtonStyle())
            } else {
                // UI-51: greyed when this build has no update configuration; the detail line says why.
                Button(updates.lastCheckResult == .failed ? "Réessayer" : "Rechercher une mise à jour") { updates.checkForUpdates() }.buttonStyle(LHSecondaryButtonStyle())
                    .disabled(!updates.isConfigured)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings-update-status")
    }

    private var symbol: String {
        if updates.availableVersion != nil { return "arrow.down.circle.fill" }
        switch updates.lastCheckResult {
        case .failed: return "exclamationmark.triangle.fill"
        case .upToDate: return "checkmark.circle.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var tint: Color {
        if updates.availableVersion != nil { return LHTheme.accent }
        switch updates.lastCheckResult {
        case .failed: return LHTheme.warning
        case .upToDate: return LHTheme.success
        default: return LHTheme.secondaryText
        }
    }

    private var detail: String {
        if updates.requiresSignedBuild { return "Cette version ne se met pas à jour toute seule." }
        if !updates.isConfigured { return updates.statusMessage }
        // R-82: while checking, the button already says « Recherche… »; the row keeps the last state.
        if let version = updates.availableVersion { return "La version \(version) est prête à être installée." }
        let when = updates.lastCheckedAt.map { ", vérifié " + Self.relative($0) } ?? ""
        switch updates.lastCheckResult {
        case .failed:
            return updates.automaticallyChecksForUpdates
                ? updates.statusMessage + " Goalong réessaiera automatiquement à la prochaine vérification."
                : updates.statusMessage
        case .upToDate: return "À jour" + when
        default: return updates.automaticallyChecksForUpdates ? "Vérification automatique activée" + when : "Vérification automatique désactivée" + when
        }
    }

    private static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: GoalongToday.now)
    }
}
#endif
