#if os(macOS)
import AppKit
import SwiftUI
import LocalHistoryCore
import LocalHistoryQueryCLI

@MainActor struct GoalongWebsiteSharingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: GoalongWebsiteSharingModel
    @ObservedObject private var autoSender: GoalongWebsiteAutoSender
    @AppStorage("goalong.website.origin") private var origin = ""
    @AppStorage("goalong.website.tokenFilePath") private var tokenPath = ""
    @State private var exactData = false
    @State private var advanced = false
    @State private var appSearch = ""

    init(model: GoalongWebsiteSharingModel? = nil, initialDay: Date? = nil) {
        let resolved = model ?? GoalongWebsiteSharingModel()
        if let initialDay { resolved.presentSingleDay(initialDay) }
        _model = StateObject(wrappedValue: resolved)
        _autoSender = ObservedObject(wrappedValue: resolved.autoSender)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Envoyer au site Goalong").font(LHTheme.sheetTitleFont)
                    Text(model.preview == nil ? "1. Choisir les données" : "2. Vérifier l’envoi")
                        .font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                }
                Spacer()
                Button("Fermer") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.busy).accessibilityIdentifier("sharing-close")
            }.padding(24)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    account
                    if let approved = model.preview {
                        preview(approved)
                    } else {
                        delivery
                        selection
                    }
                    if autoSender.savedConfiguration != nil {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(autoSender.enabled ? "Envoi quotidien activé" : "Envoi quotidien suspendu").font(.system(size: 13, weight: .medium))
                                if let day = autoSender.lastSuccess { Text("Dernière journée reçue : \(GoalongUIFormat.day(key: day))").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText) }
                            }
                            Spacer()
                            if autoSender.enabled { Button("Suspendre") { autoSender.stop() }.buttonStyle(LHSecondaryButtonStyle()) }
                            GoalongHelpButton(text: autoSender.status)
                        }
                    }
                    if let status = model.status {
                        Label(status, systemImage: "checkmark.circle").font(.system(size: 13)).foregroundStyle(LHTheme.success)
                            .accessibilityIdentifier("sharing-success")
                        Button("Voir la journée sur le site") { openSite(fragment: "history") }.buttonStyle(LHSecondaryButtonStyle())
                    }
                    // UI-11A (4): without a day to read, the error is the one note of the selection.
                    if let error = model.error, model.catalog != nil || model.preview != nil {
                        Label(error, systemImage: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(LHTheme.warning)
                            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("sharing-error")
                    }
                    if model.preview == nil {
                        GoalongDisclosureGroup("Outils avancés") {
                            Button("Récap relu ou connexion manuelle…") { advanced = true }.buttonStyle(LHSecondaryButtonStyle()).padding(.top, 10)
                        }.font(.system(size: 13))
                    }
                }.padding(24)
            }.disabled(model.busy)
            Divider()
            footer
        }
        .frame(minWidth: 680, idealWidth: 840, maxWidth: 980, minHeight: 560, idealHeight: 760, maxHeight: 900)
        .background(LHTheme.pageBackground).foregroundStyle(LHTheme.text).tint(LHTheme.accent)
        .environment(\.locale, Locale(identifier: "fr_FR"))
        .environment(\.timeZone, sharingCalendar.timeZone)
        .environment(\.calendar, sharingCalendar)
        .interactiveDismissDisabled(model.busy)
        .taskWhenShown { if model.catalog == nil { await model.loadCatalog() } }
        .onChange(of: model.draft.date) { _ in Task { await model.loadCatalog() } }
        .onChange(of: model.draft.includeWebsites) { _ in Task { await model.includeWebsitesChanged() } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongWebsiteConnected)) { _ in
            Task { await model.connectionChangedAndReload() }
        }
        .onChange(of: origin) { _ in Task { await model.connectionChangedAndReload() } }
        .onChange(of: tokenPath) { _ in Task { await model.connectionChangedAndReload() } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongExclusionsDidChange)) { _ in model.connectionChanged(); Task { await model.loadCatalog() } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in
            model.cancelPreparation()
            if !GoalongGlobalPause.isPaused() { Task { await model.loadCatalog() } }
        }
        .onDisappear { model.cancelPreparation() }
        .sheet(isPresented: $advanced) { GoalongWebsiteConnectionSheet().goalongControls() }
    }
    private var account: some View {
        GoalongSettingsGroup(title: "Destination") {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(connected ? tu("Votre compte Goalong") : "Compte non relié").font(.system(size: 14, weight: .medium))
                    Text(connected ? (URL(string: origin)?.host ?? "Connexion enregistrée") : "La connexion du compte ne transmet aucune activité.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                }
                Spacer()
                // UI-11A (4): « Relier mon Mac » keeps the rank it has on the page: the main action until linked.
                // At step 2 the footer carries it, so this one steps back: one lime button per sheet.
                Button(connected ? "Règles du site" : "Relier mon Mac") { openSite(fragment: connected ? "privacy" : "settings") }
                    .modifier(GoalongMainActionStyle(primary: !connected && model.preview == nil))
            }
            if connected {
                Text(tu("Visibilité : vos règles du site s’appliquent après l’envoi."))
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            }
        }
    }
    private var connected: Bool { !tokenPath.isEmpty && !origin.isEmpty }
    private var delivery: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Two short choices: the control keeps its own width, like the other segmented controls (UI-13B).
            GoalongSegmentedControl("Fréquence", selection: $model.draft.delivery,
                                    options: [GoalongWebsiteShareDraft.Delivery.once, .daily]) {
                $0 == .once ? "Une fois" : "Chaque jour"
            }.fixedSize().accessibilityIdentifier("sharing-delivery")
            if model.draft.delivery == .daily {
                HStack {
                    DatePicker("La veille, après", selection: scheduleTime, displayedComponents: .hourAndMinute).goalongDateField(label: "La veille, après")
                    Spacer()
                    GoalongHelpButton(text: "Fuseau : \(model.draft.timezone). L’envoi se fait lorsque Goalong est ouvert et le Mac connecté. Chaque jour, la veille est envoyée. Si les envois ont été interrompus, les journées enregistrées en attente sont envoyées à la reprise, au plus les trois dernières. Une journée sans relevé n’est pas envoyée. La sélection ne s’élargit jamais automatiquement.")
                }
                Text("Nouvelles applications, nouveaux sites et textes exclus.").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            }
        }
    }
    private var sharingCalendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: model.draft.timezone) ?? .current; return value
    }
    private var scheduleTime: Binding<Date> {
        Binding(get: { sharingCalendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: model.draft.hour, minute: model.draft.minute)) ?? GoalongToday.now },
                set: { model.draft.hour = sharingCalendar.component(.hour, from: $0); model.draft.minute = sharingCalendar.component(.minute, from: $0) })
    }
    private var selection: some View {
        VStack(alignment: .leading, spacing: 18) {
            // UI-11A (4): the day reads « 23 octobre 2026 », as on the page, not « 23/10/2026 ».
            HStack(spacing: 8) {
                Text(dayLabel).font(.system(size: 13)).accessibilityHidden(true)
                // UI-16A (4): the shared calendar button, with a chevron that says it opens a calendar.
                GoalongCalendarButton(date: model.draft.date, onChange: { model.draft.date = $0 },
                                      label: GoalongUIFormat.day(model.draft.date), chevron: true,
                                      accessibilityName: dayLabel)
                    .accessibilityIdentifier("sharing-selected-date")
            }
            // Same default day as the page (plan UI-13B), but today is not over: say what is sent.
            if model.draft.delivery == .once && GoalongToday.isToday(model.draft.date) {
                GoalongNote("Journée en cours : seules les heures déjà passées seront envoyées.", symbol: "clock")
                    .accessibilityIdentifier("sharing-day-in-progress")
            }
            if model.loading {
                ProgressView("Lecture sur ce Mac…").font(.system(size: 13))
            } else if let catalog = model.catalog {
                GoalongSettingsGroup(title: "Appareils") {
                    GoalongSharingSelector(title: "Choisir les appareils", symbol: "desktopcomputer", items: catalog.devices.map {
                        .init(id: $0.id, title: $0.name, detail: $0.screenSeconds.map(GoalongReadableSharePreview.duration) ?? "Durée non transmise",
                              symbol: $0.kind == "phone" ? "iphone" : $0.kind == "tablet" ? "ipad" : "desktopcomputer")
                    }, selection: $model.draft.deviceIDs)
                }
                GoalongSettingsGroup(title: "Applications") {
                    Toggle("Inclure des applications", isOn: $model.draft.includeApplications).toggleStyle(.goalongSwitch)
                    if model.draft.includeApplications { applicationChoices }
                }
                GoalongSettingsGroup(title: "Sites web") {
                    Toggle("Inclure des sites", isOn: $model.draft.includeWebsites).toggleStyle(.goalongSwitch)
                        .disabled(!model.draft.anonymousApplicationIDs.intersection(model.draft.applicationIDs).isEmpty)
                    if model.draft.includeWebsites {
                        if catalog.websites.isEmpty && !model.draft.applicationIDs.isEmpty {
                            Text("Aucun site pour cette journée. L’aperçu des applications reste disponible.")
                                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        }
                        GoalongSharingSelector(title: "Domaines uniquement", symbol: "globe", items: catalog.websites.map {
                            .init(id: $0.domain, title: $0.domain, detail: GoalongReadableSharePreview.duration($0.seconds))
                        }, selection: $model.draft.websiteDomains)
                    }
                    if !model.draft.anonymousApplicationIDs.intersection(model.draft.applicationIDs).isEmpty {
                        Text("Les domaines sont retirés pour préserver le masquage des applications.").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    }
                }
                GoalongDisclosureGroup("Nom des appareils") {
                    Toggle("Inclure leurs noms personnels", isOn: $model.draft.includeDeviceNames).toggleStyle(.goalongCheckbox).padding(.top, 10)
                }.font(.system(size: 13))
                Text("Les textes ne sont pas inclus. Les adresses locales ou non valides sont ignorées.")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            } else {
                // UI-11A (4): one note says why nothing can be chosen; the footer stays silent.
                // UI-15B (4): the glyph carries the warning colour, the sentence stays in ink (GoalongNote, UI-16A).
                GoalongNote(model.error ?? tu("Aucune donnée disponible pour cette journée. Choisissez une autre date."),
                            tone: model.error != nil ? .warning : .neutral)
                    .accessibilityIdentifier("sharing-error")
                if model.error == GoalongWebsiteSharingModel.screenTimeOffMessage {
                    // A retry cannot succeed while the source is off: the action goes where it is turned on.
                    Button("Ouvrir Enregistrement…") {
                        dismiss()
                        NotificationCenter.default.post(name: .goalongOpenRecordingSettings, object: nil)
                    }
                    .buttonStyle(LHSecondaryButtonStyle())
                    .accessibilityIdentifier("sharing-open-recording")
                } else {
                    Button("Réessayer") { Task { await model.loadCatalog() } }.buttonStyle(LHSecondaryButtonStyle())
                }
            }
        }
    }
    private var availableApps: [GoalongSiteSelectionCatalog.Application] {
        var rows: [String: GoalongSiteSelectionCatalog.Application] = [:]
        for device in model.catalog?.devices ?? [] where model.draft.deviceIDs.contains(device.id) {
            for app in device.applications { rows[app.id] = app }
        }
        return rows.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var applicationChoices: some View {
        VStack(alignment: .leading, spacing: 10) {
            if availableApps.count > 5 { GoalongSearchField("Rechercher une application…", text: $appSearch) }
            if availableApps.isEmpty { Text(tu("Choisissez un appareil disposant de données.")).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText) }
            HStack {
                Button("Sélectionner les résultats") {
                    model.draft.applicationIDs.formUnion(availableApps.filter { appSearch.isEmpty || $0.name.localizedStandardContains(appSearch) }.map(\.id))
                }
                Button("Tout exclure") { model.draft.applicationIDs.removeAll(); model.draft.anonymousApplicationIDs.removeAll() }
            }.buttonStyle(LHQuietButtonStyle()).font(.system(size: 12))
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(availableApps.filter { appSearch.isEmpty || $0.name.localizedStandardContains(appSearch) }) { app in
                        HStack(spacing: 12) {
                            AppIconView(bundleIdentifier: app.id, appName: app.name, size: 28)
                            Text(app.name).font(.system(size: 13)).lineLimit(2)
                            Spacer()
                            Picker("Envoi de \(app.name)", selection: Binding(get: {
                                !model.draft.applicationIDs.contains(app.id) ? 0 : model.draft.anonymousApplicationIDs.contains(app.id) ? 1 : 2
                            }, set: { choice in
                                if choice == 0 { model.draft.applicationIDs.remove(app.id); model.draft.anonymousApplicationIDs.remove(app.id) }
                                else {
                                    model.draft.applicationIDs.insert(app.id)
                                    if choice == 1 { model.draft.anonymousApplicationIDs.insert(app.id); model.draft.includeWebsites = false }
                                    else { model.draft.anonymousApplicationIDs.remove(app.id) }
                                }
                            })) {
                                Text("Ne rien envoyer").tag(0)
                                Text("Durée sans nom").tag(1)
                                Text("Nom et durée").tag(2)
                            }.labelsHidden().frame(width: 168)
                        }.padding(.vertical, 3)
                    }
                }
            }.frame(maxHeight: 230)
            let absent = model.draft.applicationIDs.subtracting(Set(availableApps.map(\.id)))
            if !absent.isEmpty {
                HStack {
                    Text("\(absent.count) choix d’autres journées conservés").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    Spacer()
                    Button("Retirer") { model.draft.applicationIDs.subtract(absent); model.draft.anonymousApplicationIDs.subtract(absent) }
                        .buttonStyle(LHQuietButtonStyle())
                }
            }
        }
    }
    private func preview(_ approved: GoalongWebsiteSharingModel.Preview) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Aperçu local du \(GoalongUIFormat.day(key: approved.draft.day))").font(.system(size: 14, weight: .medium))
                Spacer()
                Button("Modifier") { model.invalidate() }.buttonStyle(LHSecondaryButtonStyle())
            }
            if let data = try? GoalongReadableShareData(payload: approved.payload) {
                GoalongReadableSharePreview(data: data)
            } else {
                Label("Aperçu non lisible. L’envoi est bloqué.", systemImage: "exclamationmark.circle").foregroundStyle(LHTheme.warning)
            }
            if model.draft.delivery == .daily {
                Toggle("J’autorise ces données chaque jour, sans élargir la sélection.", isOn: $model.reviewed)
                    .toggleStyle(.goalongCheckbox).font(.system(size: 13)).accessibilityIdentifier("sharing-confirm-review")
            }
            GoalongDisclosureGroup("Données techniques", isExpanded: $exactData) {
                ScrollView([.horizontal, .vertical]) {
                    Text(String(decoding: approved.payload, as: UTF8.self)).font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled).padding(12)
                }.frame(height: 180)
            }.font(.system(size: 13))
            Text("Suspendre n’efface pas les données déjà reçues.").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
        }
    }
    private var footer: some View {
        HStack {
            if model.busy { ProgressView().controlSize(.small) }
            Text(footerHint).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                .accessibilityIdentifier("sharing-footer-hint")
            Spacer()
            if model.preview == nil {
                Button("Voir l’aperçu") { Task { await model.prepare(origin: origin, tokenPath: tokenPath) } }
                    .modifier(GoalongMainActionStyle(primary: connected)).accessibilityIdentifier("sharing-preview")
                    .disabled(model.busy || model.loading || model.catalog == nil || model.draft.validationMessage != nil )
            } else if !connected || model.preview?.credentialFingerprint.isEmpty == true {
                Button("Relier mon Mac") { openSite(fragment: "settings") }.buttonStyle(LHPrimaryButtonStyle())
            } else {
                Button(model.draft.delivery == .daily ? "Activer l’envoi quotidien" : "Envoyer cette journée") {
                    if model.draft.delivery == .once { model.reviewed = true }
                    Task { await model.confirm(origin: origin, tokenPath: tokenPath) }
                }.buttonStyle(LHPrimaryButtonStyle()).accessibilityIdentifier("sharing-send")
                    .disabled(model.busy || (model.draft.delivery == .daily && !model.reviewed) || (model.preview.flatMap { try? GoalongReadableShareData(payload: $0.payload) } == nil))
            }
        }.padding(20).background(LHTheme.cardBackground)
    }
    private var dayLabel: String { model.draft.delivery == .daily ? "Journée d’exemple" : "Journée à envoyer" }
    private var footerHint: String {
        Self.footerHint(previewReady: model.preview != nil, catalogLoaded: model.catalog != nil,
                        loading: model.loading, selectionHint: model.selectionHint)
    }
    /// The line next to the footer's action. Without a day to read, « Voir l’aperçu » is held back: the line says
    /// why in a few words, the note above gives the cause and its fix (UI16-4, 4).
    static func footerHint(previewReady: Bool, catalogLoaded: Bool, loading: Bool, selectionHint: String?) -> String {
        if previewReady { return "La confirmation autorise l’envoi." }
        if !catalogLoaded && !loading { return "Aperçu indisponible : aucune donnée lue pour cette journée." }
        return selectionHint ?? "Aperçu local, rien n’est envoyé."
    }
    private func openSite(fragment: String) {
        let site = origin.isEmpty ? "https://goalong.spry-crumb-3668.chatgpt.site" : origin
        guard let endpoint = try? GoalongSiteSubmission.endpoint(origin: site), var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return }
        parts.path = "/goalong.dc.html"; parts.fragment = fragment
        if let url = parts.url { _ = GoalongWorkspaceOpenPolicy.open(url, purpose: .goalongWebsite) }
    }
}

struct GoalongSharingSelector: View {
    struct Item: Identifiable { let id: String; let title: String; let detail: String; var symbol: String? = nil }
    let title: String
    let symbol: String
    let items: [Item]
    @Binding var selection: Set<String>
    /// An export carries at most 200 applications or domains.
    static let selectionCap = 200
    @State private var search = ""
    private var absent: [String] { selection.subtracting(Set(items.map(\.id))).sorted() }
    private var present: Set<String> { selection.intersection(Set(items.map(\.id))) }
    private var roomLeft: Int { Self.roomLeft(selection: selection, itemIDs: items.map(\.id)) }
    /// Same cap for the bulk button and for each checkbox: the export refuses more.
    static func roomLeft(selection: Set<String>, itemIDs: [String]) -> Int {
        max(0, selectionCap - selection.intersection(itemIDs).count)
    }
    static func canCheck(_ id: String, selection: Set<String>, itemIDs: [String]) -> Bool {
        selection.contains(id) || roomLeft(selection: selection, itemIDs: itemIDs) > 0
    }
    private var uncheckedResults: [Item] { visible.filter { !selection.contains($0.id) } }
    private var visible: [Item] { items.filter { search.isEmpty || $0.title.localizedStandardContains(search) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.callout.weight(.semibold))
                Spacer()
                Text("\(present.count) / \(items.count)").font(.caption).monospacedDigit().foregroundStyle(LHTheme.secondaryText)
            }
            if items.count > 4 {
                GoalongSearchField("Rechercher…", text: $search, accessibilityLabel: "Rechercher dans \(title)")
            }
            HStack(spacing: 12) {
                Button("Sélectionner les résultats") {
                    selection.formUnion(uncheckedResults.map(\.id).prefix(roomLeft))
                }.disabled(uncheckedResults.isEmpty || roomLeft == 0)
                Button("Tout décocher") { selection.removeAll() }.disabled(selection.isEmpty)
            }.buttonStyle(LHQuietButtonStyle()).font(.caption)
            if uncheckedResults.count > roomLeft {
                let left = uncheckedResults.count - roomLeft
                Text("\(Self.selectionCap) éléments au plus par envoi : \(left) \(left > 1 ? "résultats ne pourront pas être cochés" : "résultat ne pourra pas être coché").")
                    .font(.caption).foregroundStyle(LHTheme.secondaryText)
            }
            if !absent.isEmpty {
                GoalongDisclosureGroup("\(absent.count) choix enregistrés absents de cette journée") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tu("Ils restent autorisés pour les prochains envois s’ils réapparaissent. Retirez ceux que vous ne souhaitez plus autoriser."))
                            .font(.caption).foregroundStyle(LHTheme.secondaryText)
                        ForEach(absent, id: \.self) { id in
                            HStack {
                                Text(id).font(.caption).lineLimit(2).textSelection(.enabled)
                                Spacer()
                                Button("Retirer") { selection.remove(id) }.buttonStyle(LHQuietButtonStyle())
                                    .accessibilityLabel("Retirer l’autorisation de \(id)")
                            }
                        }
                    }.padding(.top, 8)
                }.font(.caption)
            }
            if visible.isEmpty {
                Text(items.isEmpty ? "Aucun élément enregistré pour cette sélection." : tu("Aucun résultat. Essayez un autre nom."))
                    .font(.callout).foregroundStyle(LHTheme.secondaryText).padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { item in
                            Toggle(isOn: Binding(get: { selection.contains(item.id) }, set: {
                                if !$0 { selection.remove(item.id) } else if roomLeft > 0 { selection.insert(item.id) }
                            })) {
                                HStack(spacing: 10) {
                                    Image(systemName: item.symbol ?? symbol).foregroundStyle(LHTheme.secondaryText).frame(width: 20)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title).font(.callout).lineLimit(1)
                                        Text(item.detail).font(.caption).foregroundStyle(LHTheme.secondaryText).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }.toggleStyle(.goalongCheckbox)
                                .disabled(!Self.canCheck(item.id, selection: selection, itemIDs: items.map(\.id)))
                                .padding(.vertical, 8).padding(.horizontal, 9)
                                .background(selection.contains(item.id) ? LHTheme.accent.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                .accessibilityLabel("\(title) : \(item.title)")
                        }
                    }
                }.frame(height: min(CGFloat(visible.count) * 54, 210))
            }
        }
    }
}

#endif
