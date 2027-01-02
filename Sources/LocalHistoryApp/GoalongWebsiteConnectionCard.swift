#if os(macOS)
import AppKit
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI
import SwiftUI

extension Notification.Name {
    static let goalongWebsiteConnected = Notification.Name("goalong.website.connected")
    /// A site "share" link: reveals the picker without changing the credential.
    static let goalongWebsiteShareRequested = Notification.Name("goalong.website.shareRequested")
    /// The sharing sheet asks the main window for Réglages › Enregistrement (the sheet has no dashboard model).
    static let goalongOpenRecordingSettings = Notification.Name("goalong.website.openRecordingSettings")
    /// The site refused the stored access (HTTP 401/403): the account card offers to pair again.
    static let goalongWebsiteAccessRefused = Notification.Name("goalong.website.accessRefused")
}

/// Explicit pairing and reviewed export. Credentials stay in private files, outside preferences.
@MainActor struct GoalongWebsiteConnectionCard: View {
    @AppStorage("goalong.website.tokenFilePath") private var tokenPath = ""
    @Environment(\.goalongDefaults) private var defaults
    @AppStorage("goalong.website.origin") private var origin = ""
    @ObservedObject private var sender = GoalongWebsiteAutoSender.shared
    @State private var showsConnection = false
    @State private var disconnecting = false
    @State private var credentialAvailable = false
    @State private var accessRefused = false
    /// Set after a disconnect that could not delete the access file (a file the user picked).
    @State private var keptTokenFile = false
    var body: some View {
        GoalongSettingsGroup(title: "Compte Goalong") {
            HStack(spacing: 14) {
                Image(systemName: "link").font(.system(size: 14, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                    .frame(width: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(credentialAvailable ? "Connexion enregistrée" : accessRefused ? "Accès refusé par le site" : "Compte non relié").font(.system(size: 13, weight: .semibold))
                    Text(credentialAvailable ? (URL(string: origin)?.host ?? "Goalong")
                         : accessRefused ? tu("Reliez de nouveau ce Mac pour reprendre les envois.") : "La connexion ne transmet aucune activité.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                }
                Spacer()
                // A refused access can still be disconnected, so the user can stop Goalong on this Mac.
                if credentialAvailable || accessRefused {
                    Button("Déconnecter") { disconnecting = true }.buttonStyle(LHSecondaryButtonStyle())
                }
                if !credentialAvailable {
                    Button("Relier mon Mac") { openWebsite() }.buttonStyle(LHPrimaryButtonStyle())
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sender.enabled ? "Envoi quotidien activé"
                         : sender.savedConfiguration != nil || sender.pauseReason != nil ? "Envoi quotidien suspendu" : "Envois automatiques désactivés")
                        .font(.system(size: 13, weight: .medium))
                    if !sender.enabled, let reason = sender.pauseReason { Text(reason).font(.system(size: 12)).foregroundStyle(LHTheme.warning) }
                    if let day = sender.lastSuccess { Text("Dernière journée reçue : \(GoalongUIFormat.day(key: day))").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText) }
                    // UI-13B (4): a disabled button says why, beside it.
                    if !credentialAvailable, sender.pauseReason == nil {
                        Text(tu("Reliez d’abord votre compte.")).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    }
                }
                Spacer()
                if sender.enabled { Button("Suspendre") { sender.stop() }.buttonStyle(LHSecondaryButtonStyle()) }
                Button(!sender.enabled && sender.savedConfiguration != nil ? "Relire et reprendre…" : "Choisir les données…") { showsConnection = true }.buttonStyle(LHSecondaryButtonStyle()).disabled(!credentialAvailable)
            }
        }
        .onAppearWhenShown {
            refreshCredential()
            if defaults.bool(forKey: "goalong.website.openAfterPairing") {
                defaults.set(false, forKey: "goalong.website.openAfterPairing"); showsConnection = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongWebsiteConnected)
            .merge(with: NotificationCenter.default.publisher(for: .goalongWebsiteShareRequested))) { _ in
            refreshCredential(); defaults.set(false, forKey: "goalong.website.openAfterPairing"); showsConnection = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongWebsiteAccessRefused)) { _ in refreshCredential() }
        .onChange(of: tokenPath) { _ in refreshCredential() }
        .sheet(isPresented: $showsConnection) { GoalongWebsiteSharingSheet().goalongControls() }
        .alert("Déconnecter ce compte ?", isPresented: $disconnecting) {
            Button("Annuler", role: .cancel) {}
            Button("Déconnecter") {
                sender.forget()
                let deleted = GoalongWebsitePairingCoordinator.forgetStoredToken(path: tokenPath)
                keptTokenFile = !deleted && !tokenPath.isEmpty
                tokenPath = ""; origin = ""; credentialAvailable = false; accessRefused = false
            }
        } message: { Text(Self.disconnectMessage(tokenPath: tokenPath)) }
        .alert("Fichier d’accès conservé", isPresented: $keptTokenFile) {
            Button("OK", role: .cancel) {}
        } message: { Text(Self.keptFileMessage) }
    }
    nonisolated static var keptFileMessage: String { tu("Ce Mac n’utilise plus ce compte, mais le fichier d’accès que vous aviez choisi reste à sa place. Supprimez-le vous-même ou révoquez l’accès dans les réglages du site.") }
    /// Only a file created by « Relier mon Mac » is deleted; a file the user picked stays where it is.
    static func disconnectMessage(tokenPath: String) -> String {
        let file = GoalongWebsitePairingCoordinator.isManagedTokenPath(tokenPath)
            ? "le fichier d’accès sera supprimé de ce Mac"
            : tu("le fichier d’accès que vous avez choisi restera à sa place")
        return tu("Les prochains envois seront arrêtés et \(file). Les données déjà reçues restent sur le site. Un envoi déjà commencé peut encore aboutir. Pour révoquer l’accès immédiatement, utilisez les réglages du site.")
    }
    private func refreshCredential() {
        let readable = !origin.isEmpty && !tokenPath.isEmpty
            && (try? GoalongSiteSubmission.readToken(file: URL(fileURLWithPath: tokenPath))) != nil
        accessRefused = readable && GoalongWebsiteAutoSender.accessWasRefused(tokenPath: tokenPath, defaults: defaults)
        credentialAvailable = readable && !accessRefused
    }
    private func openWebsite() {
        let site = origin.isEmpty ? "https://goalong.spry-crumb-3668.chatgpt.site" : origin
        guard let endpoint = try? GoalongSiteSubmission.endpoint(origin: site),
              var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return }
        parts.path = "/goalong.dc.html"; parts.fragment = "settings"
        if let url = parts.url { _ = GoalongWorkspaceOpenPolicy.open(url, purpose: .goalongWebsite) }
    }
}

struct GoalongWebsiteConnectionSheet: View {
    private let preparedAnalysis: Data?
    /// Exports are reviewed once, then sent only if the exclusions are unchanged since that review.
    struct ReviewedExport { let payload: Data; let privacyRevision: String }
    /// Builds the export and binds it to the exclusions in force while its bytes were produced.
    nonisolated static func reviewedExport(root: URL, day: String, options: GoalongSiteExportOptions,
        isHidden: (String) -> Bool = SharingRulesStore().hiddenWebsiteFilter(),
        isApplicationHidden: ((String?, String) -> Bool)? = nil,
        applicationCatalog: (URL, String) throws -> GoalongSiteSelectionCatalog = { try GoalongQueryCLI.siteSelectionCatalog(rootDirectory: $0, day: $1, includeWebsites: false) },
        websiteCatalog: (URL, String) throws -> GoalongSiteSelectionCatalog = { try GoalongQueryCLI.siteSelectionCatalog(rootDirectory: $0, day: $1, includeWebsites: true) },
        export: (URL, String, GoalongSiteExportOptions) throws -> Data = { try GoalongQueryCLI.siteExportPayload(rootDirectory: $0, day: $1, options: $2) }) throws -> ReviewedExport {
        let before = GoalongPrivacyPolicy.load(in: root)
        guard !before.blocked else { throw GoalongSiteExportError.invalid(tu("Les exclusions sont illisibles. Vérifiez-les dans les réglages, puis préparez un nouvel aperçu.")) }
        var options = options
        if options.includeWebsites {
            // A nil list means "every domain": resolve it, so sites hidden in every share never leave.
            if options.selectedWebsiteDomains == nil {
                options.selectedWebsiteDomains = try websiteCatalog(root, day).websites.map(\.domain)
            }
            options = GoalongWebsiteAutoSender.removingHiddenWebsites(options, isHidden: isHidden)
        }
        if let isApplicationHidden, options.includeApplications {
            // A nil list means "every application": resolve it, so hidden applications never leave.
            if options.selectedApplicationIDs == nil {
                let wanted = Set(options.deviceIDs)
                let devices = try applicationCatalog(root, day).devices.filter { wanted.isEmpty || wanted.contains($0.id) }
                options.selectedApplicationIDs = devices.flatMap { $0.applications }.filter { !isApplicationHidden($0.id, $0.name) }.map(\.id)
            }
            options = GoalongWebsiteAutoSender.removingHiddenWebsites(options, isHidden: { _ in false }, isApplicationHidden: isApplicationHidden)
        }
        let bytes = try export(root, day, options)
        guard GoalongPrivacyPolicy.load(in: root).revision == before.revision else {
            throw GoalongSiteExportError.invalid(tu("Les exclusions ont changé pendant la préparation. Préparez un nouvel aperçu."))
        }
        return ReviewedExport(payload: bytes, privacyRevision: before.revision)
    }
    /// `privacyRevision` is the exclusions revision captured when `preparedAnalysis` was produced.
    /// Without it, the send is refused whenever exclusions exist (fail closed).
    init(preparedAnalysis: Data? = nil, privacyRevision: String? = nil) {
        self.preparedAnalysis = preparedAnalysis
        _previewPrivacyRevision = State(initialValue: preparedAnalysis == nil ? nil : privacyRevision)
        _payload = State(initialValue: preparedAnalysis)
        _previewSummary = State(initialValue: preparedAnalysis == nil ? "" : "Cartes relues et sélectionnées. Les preuves et règles privées restent locales.")
    }
    @Environment(\.dismiss) private var dismiss
    @StateObject private var windowHost = GoalongWebsiteWindowHost()
    @AppStorage("goalong.website.origin") private var origin = ""
    // Only the user's chosen file path is remembered. The token itself stays in that file.
    @AppStorage("goalong.website.tokenFilePath") private var tokenFilePath = ""
    @State private var date = Calendar.current.date(byAdding: .day, value: -1, to: GoalongToday.now) ?? GoalongToday.now
    @State private var includeApps = false
    @State private var includeHourly = false
    @State private var includeWebsites = false
    @State private var includeRecap = false
    @State private var structuredReport = false
    @State private var maskedApps = ""
    @State private var recapExcerpt = ""
    @State private var recapSections: [String] = []
    @State private var selectedRecapSections = Set<Int>()
    @State private var recapNotice = ""
    @ObservedObject private var recapRuntime = ChatGPTRecapRuntime.shared
    @State private var showsRhythmStudio = false
    @State private var contextualRhythm: GoalongContextualRhythm.Rhythm?
    @State private var rhythmContext = false
    @State private var automaticHour = 9
    @State private var includeRhythm = false
    @State private var rhythmProject = ""
    @State private var rhythmApps = ""
    @State private var rhythmTimeline = false
    @State private var rhythmTimes = false
    @ObservedObject private var autoSender = GoalongWebsiteAutoSender.shared
    @State private var payload: Data?
    @State private var previewPrivacyRevision: String?
    @State private var devices: [(id: String, name: String)] = []
    @State private var excludedDevices: Set<String> = []
    @State private var previewSummary = ""
    @State private var status: String?
    @State private var error: String?
    @State private var busy = false
    @State private var showsExactData = false
    @State private var showsTokenPath = false
    @State private var confirmsForgetFile = false
    @State private var tokenPathInput = ""
    /// What was typed when the site took the last send: nothing to lose there.
    @State private var sent = ["", "", "", ""]
    private var typed: [String] { [maskedApps, rhythmProject, rhythmApps, recapExcerpt] }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tu("Relier votre compte Goalong")).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(tu("Envoi dans votre compte. Les règles de partage configurées sur le site s’appliquent aux dates et champs autorisés."))
                        .font(.subheadline).foregroundStyle(LHTheme.secondaryText)
                }
                Spacer()
                Button("Terminé") { dismiss() }.disabled(busy)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(24)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tu("1. Votre compte Goalong")).font(.headline)
                        if !tokenFilePath.isEmpty && !origin.isEmpty {
                            Label("Accès enregistré sur ce Mac", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(LHTheme.success)
                            Text(origin).font(.caption).foregroundStyle(LHTheme.secondaryText)
                        } else {
                            Text(tu("Depuis le site, ouvrez Sources et connexions puis Relier mon Mac. L’app reçoit votre accès automatiquement."))
                                .font(.subheadline).foregroundStyle(LHTheme.secondaryText)
                            Button("Relier depuis le site") {
                                _ = GoalongWorkspaceOpenPolicy.open(URL(string: "https://goalong.spry-crumb-3668.chatgpt.site/goalong.dc.html#settings")!, purpose: .goalongWebsite)
                            }
                        }
                        GoalongDisclosureGroup("Connexion manuelle et options avancées") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Adresse et accès enregistrés").font(.headline)
                        TextField(tu("Adresse du site, par exemple https://votre-hote-goalong"), text: $origin)
                            .textFieldStyle(GoalongFieldStyle())
                            .accessibilityLabel("Adresse HTTPS du site Goalong")
                        Text(tu("Créez un accès en envoi seul dans la page Sources du site, puis choisissez ici le fichier téléchargé. Si besoin, Goalong propose « Protéger ce fichier » pour en limiter l’accès à votre compte. Le fichier reste sur votre Mac ; il autorise uniquement les envois que vous demandez vers ce site et peut y être révoqué."))
                            .font(.caption).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Choisir le fichier d’accès…", action: chooseTokenFile)
                            if !tokenFilePath.isEmpty {
                                Text(URL(fileURLWithPath: tokenFilePath).lastPathComponent)
                                    .font(.caption).lineLimit(1).truncationMode(.middle)
                                Button("Oublier le fichier") { confirmsForgetFile = true }
                                    .buttonStyle(LHQuietButtonStyle())
                                    .alert("Déconnecter ce compte ?", isPresented: $confirmsForgetFile) {
                                        Button("Annuler", role: .cancel) {}
                                        Button("Déconnecter") { GoalongWebsitePairingCoordinator.forgetStoredToken(path: tokenFilePath); tokenFilePath = ""; status = nil }
                                    } message: { Text(GoalongWebsiteConnectionCard.disconnectMessage(tokenPath: tokenFilePath)) }
                                    .help(GoalongWebsiteConnectionCard.disconnectMessage(tokenPath: tokenFilePath))
                            }
                        }
                        GoalongDisclosureGroup("Autre méthode : coller le chemin du fichier", isExpanded: $showsTokenPath) {
                            VStack(alignment: .leading, spacing: 8) {
                                TextField("~/Downloads/goalong-token.txt", text: $tokenPathInput)
                                    .textFieldStyle(GoalongFieldStyle())
                                    .accessibilityLabel("Chemin local du fichier de connexion")
                                Text(tu("Collez le chemin du fichier téléchargé, pas la clé. Seul ce fichier sera lu ; la même protection et la même validation s’appliquent."))
                                    .font(.caption).foregroundStyle(LHTheme.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button("Valider ce fichier", action: validateTokenPath)
                                    .disabled(tokenPathInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            .padding(.top, 6)
                        }
                        Button("Ouvrir « Sources » sur le site", action: openWebsite)
                            .buttonStyle(LHQuietButtonStyle())
                    }
                        }
                    }
                    Divider()
                    if preparedAnalysis == nil {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tu("2. Choisir vos données")).font(.headline)
                        DatePicker("Journée enregistrée", selection: $date, in: ...GoalongToday.now, displayedComponents: .date)
                            .goalongDateField(label: "Journée enregistrée")
                            .environment(\.locale, GoalongUIFormat.locale)
                        Text("Les noms d’appareils et les totaux de temps d’écran sont inclus. Les sources doivent être activées dans Goalong. Rien n’est collecté ni analysé pendant l’export.")
                            .font(.caption).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Toggle("Noms des applications et durées", isOn: $includeApps)
                        Toggle("Répartition par heure, si elle est enregistrée", isOn: $includeHourly)
                        Toggle("Sites observés sur ce Mac", isOn: $includeWebsites)
                        Toggle("Résumé d’analyse enregistré", isOn: $includeRecap)
                        if includeRecap {
                            recapSelection
                        }
                        TextField("Applications à masquer avant envoi (noms séparés par des virgules)", text: $maskedApps)
                        if !maskedApps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Leurs noms et identifiants sont neutralisés ; leurs durées sont conservées. Les domaines et le récap sont exclus pour éviter de réintroduire ces noms.").font(.caption)
                        }
                        Toggle("Rapport structuré de productivité", isOn: $structuredReport)
                        Toggle("Calculer le rythme à partir de l’enregistrement de ce Mac", isOn: $includeRhythm)
                        if includeRhythm {
                            Button(contextualRhythm == nil ? "Analyser le contexte d’une session…" : "Choisir une autre session…") { showsRhythmStudio = true }
                            if let rhythm = contextualRhythm {
                                Text("\(rhythm.project), \(rhythm.episodes?.count ?? 0) épisodes relus").font(.subheadline)
                                if let interpretation = rhythm.interpretation { Text(interpretation).font(.caption) }
                                Button("Retirer cette analyse") { contextualRhythm = nil; invalidatePreview() }
                            } else {
                                GoalongDisclosureGroup("Association simple par application, sans analyse du contexte") {
                                    TextField("Nom du projet", text: $rhythmProject)
                                    TextField("Applications liées au projet, séparées par des virgules", text: $rhythmApps)
                                }
                            }
                            Toggle("Inclure les épisodes simplifiés", isOn: $rhythmTimeline)
                            if contextualRhythm != nil && rhythmTimeline { Toggle("Inclure les sujets, explications et éléments de contexte relus", isOn: $rhythmContext) }
                            Toggle("Inclure l’heure de début précise", isOn: $rhythmTimes)
                            Text(tu("Agrégats, épisodes, contexte et horaires sont des choix distincts. Relisez l’aperçu final avant de transmettre.")).font(.caption)
                        }
                        if structuredReport {
                            Text(tu("Les mêmes durées deviennent un rapport modifiable. Une application n’est pas considérée productive d’office : précisez son contexte sur le site, ou laissez votre agent préparer le rapport avant l’import. Les événements bruts et les conversations restent hors de cet export."))
                                .font(.caption).foregroundStyle(LHTheme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !devices.isEmpty {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Appareils de la journée enregistrée").font(.subheadline.weight(.medium))
                                ForEach(devices, id: \.id) { device in
                                    Toggle(device.name, isOn: Binding(
                                        get: { !excludedDevices.contains(device.id) },
                                        set: { enabled in
                                            if enabled { excludedDevices.remove(device.id) }
                                            else { excludedDevices.insert(device.id) }
                                            invalidatePreview()
                                        }
                                    ))
                                }
                            }
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Partage ponctuel avancé").font(.headline)
                        Text(tu("Les récaps et analyses sont envoyés uniquement après votre relecture. Configurez l’envoi quotidien dans Réglages › Envoyer au site Goalong › Configurer les envois.")).font(.caption)
                        if autoSender.enabled { Button("Suspendre la synchronisation") { autoSender.stop() } }
                    }
                    Divider()
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("3. Vérifier avant l’envoi").font(.headline)
                        if preparedAnalysis == nil { Button(payload == nil ? "Préparer l’aperçu hors ligne" : "Actualiser l’aperçu", action: preparePreview)
                            .buttonStyle(LHSecondaryButtonStyle()) }
                        if let payload {
                            Text(previewSummary).font(.subheadline)
                            GoalongDisclosureGroup("Voir les données exactes", isExpanded: $showsExactData) {
                                ScrollView([.horizontal, .vertical]) {
                                    Text(String(decoding: payload, as: UTF8.self))
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled).padding(10)
                                }
                                .frame(height: 230)
                                .background(LHTheme.pageBackground, in: RoundedRectangle(cornerRadius: 8))
                            }
                            Text(tu("Seuls les champs affichés sont transmis, y compris les extraits de contexte si vous les avez sélectionnés. Relisez-les : les conversations et journaux complets restent hors de cet export. Les données restent déclaratives."))
                                .font(.caption).foregroundStyle(LHTheme.secondaryText)
                        }
                        if let status {
                            Label(status, systemImage: "checkmark.circle")
                                .font(.subheadline).foregroundStyle(LHTheme.success)
                                .textSelection(.enabled)
                        }
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.subheadline).foregroundStyle(LHTheme.warning)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(24)
                .disabled(busy)
            }
            Divider()
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(tu("Vous gardez le contrôle des destinataires sur le site."))
                    .font(.caption).foregroundStyle(LHTheme.secondaryText)
                Spacer()
                Button("Envoyer les données vérifiées", action: sendReviewedData)
                    .buttonStyle(LHPrimaryButtonStyle())
                    .disabled(busy || payload == nil || tokenFilePath.isEmpty || origin.isEmpty)
            }
            .padding(20)
        }
        .frame(width: 660, height: 760)
        .background(GoalongWebsiteWindowReader(host: windowHost).frame(width: 0, height: 0))
        .interactiveDismissDisabled(busy)
        .onChange(of: date) { _ in devices = []; excludedDevices = []; recapSections = []; selectedRecapSections = []; contextualRhythm = nil; invalidatePreview() }
        .onChange(of: includeApps) { _ in invalidatePreview() }
        .onChange(of: includeHourly) { _ in invalidatePreview() }
        .onChange(of: includeWebsites) { _ in invalidatePreview() }
        .onChange(of: includeRecap) { _ in invalidatePreview() }
        .onChange(of: structuredReport) { _ in invalidatePreview() }
        .onChange(of: maskedApps) { _ in invalidatePreview() }
        .onChange(of: selectedRecapSections) { _ in invalidatePreview() }
        .onChange(of: recapSections) { _ in invalidatePreview() }
        .onChange(of: rhythmContext) { _ in invalidatePreview() }
        .onChange(of: recapRuntime.recap?.generatedAt) { _ in if includeRecap { loadSavedRecap() } }
        .sheet(isPresented: $showsRhythmStudio) { GoalongRhythmStudio(day: date, masks: splitNames(maskedApps)) { rhythm in contextualRhythm = rhythm; invalidatePreview() }.goalongControls() }
        .onChange(of: recapExcerpt) { _ in invalidatePreview() }
        .onChange(of: includeRhythm) { _ in invalidatePreview() }
        .onChange(of: rhythmProject) { _ in invalidatePreview() }
        .onChange(of: rhythmApps) { _ in invalidatePreview() }
        .onChange(of: rhythmTimeline) { _ in invalidatePreview() }
        .onChange(of: rhythmTimes) { _ in invalidatePreview() }
        .onChange(of: origin) { _ in if preparedAnalysis == nil { invalidatePreview() }; autoSender.stop() }
        .onChange(of: tokenFilePath) { _ in if preparedAnalysis == nil { invalidatePreview() }; autoSender.stop() }
        .goalongDismissOnOutsideClick(isDirty: { typed != sent || !tokenPathInput.isEmpty }, isEnabled: { !busy })
    }

    private func invalidatePreview() { payload = nil; previewPrivacyRevision = nil; status = nil; error = nil }

    private func chooseTokenFile() {
        guard let window = windowHost.window else {
            error = tu("Rouvrez la fenêtre de connexion au site avant de choisir un fichier d’accès.")
            return
        }
        let panel = NSOpenPanel()
        panel.title = tu("Choisissez votre fichier d’accès Goalong (envoi uniquement)")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = []
        panel.allowsOtherFileTypes = true
        panel.resolvesAliases = false
        panel.treatsFilePackagesAsDirectories = false
        // A nested runModal loop inside SwiftUI's connection sheet can stall selection,
        // cancellation and accessibility. Return to the normal event loop immediately.
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let file = panel.url else { return }
            DispatchQueue.main.async { reviewSelectedTokenFile(file, in: window) }
        }
    }

    private func reviewSelectedTokenFile(_ file: URL, in window: NSWindow) {
        do {
            let reviewed = try GoalongSiteSubmission.reviewTokenFile(file: file)
            if reviewed.requiresProtection {
                let confirmation = NSAlert()
                confirmation.messageText = "Protéger ce fichier ?"
                confirmation.informativeText = tu("Goalong limitera l’accès à « \(file.lastPathComponent) » à votre compte macOS, puis le sélectionnera pour la connexion. Seul ce fichier sera modifié. Son contenu ne sera pas envoyé.")
                confirmation.alertStyle = .informational
                confirmation.addButton(withTitle: "Protéger ce fichier")
                confirmation.addButton(withTitle: "Annuler")
                confirmation.beginSheetModal(for: window) { response in
                    guard response == .alertFirstButtonReturn else { return }
                    do {
                        try GoalongSiteSubmission.protectTokenFile(file: file, reviewed: reviewed)
                        selectTokenFile(file, in: window)
                    } catch { self.error = goalongUserMessage(error) }
                }
                return
            }
            selectTokenFile(file, in: window)
        } catch { self.error = goalongUserMessage(error) }
    }

    private func validateTokenPath() {
        guard let window = windowHost.window else {
            error = tu("Rouvrez la fenêtre de connexion au site avant de choisir un fichier d’accès.")
            return
        }
        do {
            let file = try GoalongSiteSubmission.tokenFileURL(path: tokenPathInput)
            reviewSelectedTokenFile(file, in: window)
        } catch { self.error = goalongUserMessage(error) }
    }

    private func selectTokenFile(_ file: URL, in window: NSWindow) {
        do {
            _ = try GoalongSiteSubmission.readToken(file: file)
            // The paired credential is replaced here; the old managed file would stay valid yet unreachable.
            GoalongWebsitePairingCoordinator.replaceToken(previous: tokenFilePath, with: file.path,
                confirm: { GoalongWebsitePairingCoordinator.confirmDisconnect(of: $0, in: window, answer: $1) },
                forget: { GoalongWebsitePairingCoordinator.forgetStoredToken(path: $0) },
                apply: {
                    tokenFilePath = file.path
                    tokenPathInput = ""
                    showsTokenPath = false
                    error = nil
                    status = nil
                })
        } catch { self.error = goalongUserMessage(error) }
    }

    private func openWebsite() {
        do {
            let endpoint = try GoalongSiteSubmission.endpoint(origin: origin.trimmingCharacters(in: .whitespacesAndNewlines))
            var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
            parts.path = "/goalong.dc.html"
            parts.fragment = "sources"
            if let url = parts.url, !GoalongWorkspaceOpenPolicy.open(url, purpose: .goalongWebsite) {
                error = tu("Le site configuré n’a pas pu être ouvert. Vérifiez son adresse et réessayez.")
            }
        } catch { self.error = goalongUserMessage(error) }
    }

    private func splitNames(_ text: String) -> [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
    private var recapSelection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tu("Choisissez les parties du récap produit par votre agent. Seuls les éléments cochés seront transmis.")).font(.caption)
            HStack {
                Button("Charger le récap de cette journée", action: loadSavedRecap)
                Button("Produire ou actualiser avec mon agent") { recapRuntime.selectDay(date); recapRuntime.generateRecap() }
                    .disabled(recapRuntime.isGenerating || !GoalongCapabilityConsentStore.shared.isEnabled(.chatGPTAnalysis))
            }
            if recapRuntime.isGenerating { ProgressView("L’agent prépare le récap…") }
            if case .connected = recapRuntime.connectionState {} else { ChatGPTAccountConnectionCard(runtime: recapRuntime) }
            ForEach(recapSections.indices, id: \.self) { index in
                Toggle(isOn: Binding(get: { selectedRecapSections.contains(index) }, set: { include in
                    if include { selectedRecapSections.insert(index) } else { selectedRecapSections.remove(index) }
                })) { Text(recapSections[index]).font(.caption).textSelection(.enabled) }
            }
            if !recapNotice.isEmpty { Text(recapNotice).font(.caption).foregroundStyle(LHTheme.secondaryText) }
            GoalongDisclosureGroup("Ajouter un commentaire personnel") {
                GoalongTextArea(text: $recapExcerpt, minHeight: 70).accessibilityLabel("Commentaire personnel du récap")
            }
            Text("L’analyse utilise les sources autorisées dans l’app. La génération et l’envoi au site sont deux actions distinctes.").font(.caption).foregroundStyle(LHTheme.secondaryText)
        }
    }
    private func loadSavedRecap() {
        guard GoalongCapabilityConsentStore.shared.isEnabled(.chatGPTAnalysis) else { recapNotice = tu("Activez l’accès aux analyses dans les réglages."); return }
        let selectedDay = date
        Task { @MainActor in
            let saved = await Task.detached { ChatGPTRecapPersistence.load(for: selectedDay, from: AppPaths.chatGPTRecapsDirectory) }.value
            guard Calendar.current.isDate(selectedDay, inSameDayAs: date), GoalongCapabilityConsentStore.shared.isEnabled(.chatGPTAnalysis) else { return }
            recapSections = saved.map { $0.summaryLines ?? $0.markdown.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } } ?? []
            selectedRecapSections = []
            recapNotice = saved == nil ? tu("Aucun récap enregistré pour cette journée. Produisez-le avec votre agent, puis choisissez ses éléments.") : "Récap chargé. Aucune partie n’est sélectionnée par défaut."
            invalidatePreview()
        }
    }
    private func selectedOptions() -> GoalongSiteExportOptions {
        let split: (String) -> [String] = { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        return GoalongSiteExportOptions(deviceIDs: devices.filter { !excludedDevices.contains($0.id) }.map(\.id),
            includeApplications: includeApps, includeHourly: includeHourly, includeWebsites: includeWebsites,
            includeRecap: includeRecap, structuredReport: structuredReport || includeRhythm,
            maskedApplications: split(maskedApps), recapText: includeRecap ? (recapSections.enumerated().filter { selectedRecapSections.contains($0.offset) }.map(\.element) + (recapExcerpt.isEmpty ? [] : [recapExcerpt])).joined(separator: "\n\n") : nil, recapSectionIndices: selectedRecapSections.isEmpty ? nil : selectedRecapSections.sorted(),
            rhythmProject: includeRhythm && contextualRhythm == nil ? rhythmProject : nil, rhythmApplications: split(rhythmApps),
            includeRhythmTimeline: rhythmTimeline, includeRhythmTimes: rhythmTimes, includeRhythmContext: rhythmContext, contextualRhythm: includeRhythm ? contextualRhythm : nil)
    }

    private func preparePreview() {
        let selected = devices.filter { !excludedDevices.contains($0.id) }.map(\.id)
        guard devices.isEmpty || !selected.isEmpty else { error = tu("Choisissez au moins un appareil."); return }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        let root = AppPaths.applicationSupportDirectory
        let options = selectedOptions()
        busy = true
        invalidatePreview()
        Task { @MainActor in
            do {
                let reviewed = try await Task.detached(priority: .userInitiated) {
                    try Self.reviewedExport(root: root, day: day, options: options,
                        isApplicationHidden: SharingRulesStore().hiddenApplicationFilter())
                }.value
                let result = reviewed.payload
                let object = try JSONSerialization.jsonObject(with: result) as? [String: Any]
                let value = (object?["days"] as? [[String: Any]])?.first
                let telemetry = value?["telemetry"] as? [String: Any]
                let rows = telemetry?["devices"] as? [[String: Any]] ?? []
                if devices.isEmpty {
                    devices = rows.compactMap { row in
                        guard let id = row["id"] as? String, let name = row["name"] as? String else { return nil }
                        return (id: id, name: name)
                    }
                }
                let applications = rows.reduce(0) { $0 + (($1["apps"] as? [Any])?.count ?? 0) }
                previewSummary = tu("\(GoalongUIFormat.day(date)), \(FrenchCount.count(rows.count, "appareil", "appareils")), \(FrenchCount.count(applications, "ligne", "lignes")) d’applications, \(FrenchCount.count(result.count, "octet", "octets")). Vérifiez les champs exacts ci-dessous.")
                payload = result
                previewPrivacyRevision = reviewed.privacyRevision
            } catch { self.error = goalongUserMessage(error) }
            busy = false
        }
    }

    private func sendReviewedData() {
        guard let reviewedPayload = payload else { return }
        if preparedAnalysis == nil && !GoalongWebsiteAutoSender.sourcesAllowed(selectedOptions()) {
            invalidatePreview(); error = tu("Une source choisie a été désactivée. Préparez un nouvel aperçu."); return
        }
        let target = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokenFile = URL(fileURLWithPath: tokenFilePath)
        let privacyRevision = previewPrivacyRevision
        let privacyRoot = AppPaths.applicationSupportDirectory
        busy = true
        error = nil
        status = nil
        Task { @MainActor in
            do {
                let receipt = try await Task.detached(priority: .userInitiated) {
                    try GoalongSiteSubmission.send(payload: reviewedPayload, origin: target, tokenFile: tokenFile,
                        privacyRoot: privacyRoot, expectedPrivacyRevision: privacyRevision)
                }.value
                let result = try JSONSerialization.jsonObject(with: receipt) as? [String: Any] ?? [:]
                func count(_ key: String) -> Int { (result[key] as? NSNumber)?.intValue ?? 0 }
                status = tu("Reçu par le site : \(FrenchCount.count(count("imported"), "nouveau", "nouveaux")), \(count("updated")) mis à jour, \(FrenchCount.count(count("skipped"), "inchangé", "inchangés")). Données non vérifiées ; vos règles de partage du site s’appliquent.")
                payload = nil; previewPrivacyRevision = nil; sent = typed
            } catch {
                if case GoalongSiteSubmissionError.accessRefused = error,
                   let token = try? GoalongSiteSubmission.readToken(file: tokenFile) {
                    GoalongWebsiteAutoSender.shared.markAccessRefused(fingerprint: SHA256Digest.hashHex(Data(token.utf8)))
                    NotificationCenter.default.post(name: .goalongWebsiteAccessRefused, object: nil)
                }
                self.error = goalongUserMessage(error)
            }
            busy = false
        }
    }
}

/// SwiftUI sheets do not reliably appear as NSApp.keyWindow/mainWindow. Capture the
/// NSWindow that actually owns this sheet's view, without retaining the window or view.
final class GoalongWebsiteWindowHost: ObservableObject {
    weak var window: NSWindow?
}

struct GoalongWebsiteWindowReader: NSViewRepresentable {
    let host: GoalongWebsiteWindowHost

    final class ProbeView: NSView {
        weak var host: GoalongWebsiteWindowHost?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            host?.window = window
        }
    }

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.host = host
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.host = host
        host.window = view.window
    }

    static func dismantleNSView(_ view: ProbeView, coordinator: ()) {
        if view.host?.window === view.window { view.host?.window = nil }
        view.host = nil
    }
}
#endif
