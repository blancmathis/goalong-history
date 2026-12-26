#if os(macOS)
import AppKit
import AppleScreenTime
import LocalHistoryCore
import SwiftUI

/// The sheet of a line of Réglages. The forms are the ones of the app: each keeps its own checks, refusals and
/// confirmations. A form written for a window of its own keeps its frame and gets the cross.
@MainActor struct SettingsSheetView: View {
    let sheet: SettingsSheet
    let model: DashboardViewModel
    @ObservedObject var pause: SettingsPause
    var maxHeight: CGFloat?
    /// Another sheet of the page takes the place of this one.
    let open: (SettingsSheet) -> Void
    let onClose: () -> Void
    @ObservedObject var settingsStore: DashboardSettingsState
    @ObservedObject var snapshotStore: DashboardSnapshotStore
    @Environment(\.sourceAccessCheck) private var checkAccess

    init(sheet: SettingsSheet, model: DashboardViewModel, pause: SettingsPause, maxHeight: CGFloat? = nil, open: @escaping (SettingsSheet) -> Void, onClose: @escaping () -> Void) {
        (self.sheet, self.model, self.maxHeight, self.open, self.onClose) = (sheet, model, maxHeight, open, onClose)
        _pause = ObservedObject(wrappedValue: pause)
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
        _snapshotStore = ObservedObject(wrappedValue: model.snapshotStore)
    }

    var body: some View {
        content.environment(\.openJevSettings) { open(.work(.jev)) }.goalongControls()
    }

    /// To another page: the sheet goes first.
    private func leave(_ action: @escaping () -> Void) {
        onClose()
        DispatchQueue.main.async(execute: action)
    }

    @ViewBuilder private var content: some View {
        // While config.json is unreadable, nothing may be saved over it: the forms stay readable and inert.
        let locked = settingsStore.configLocked
        switch sheet {
        case .pause: SettingsPauseSheet(pause: pause, model: model, onClose: onClose)
        case .exclusions:
            SettingsSheetFrame(title: SettingsRow.exclusions.title, width: 620, maxHeight: maxHeight, onClose: onClose) {
                GoalongApplicationsSettings(model: model).disabled(locked)
            }
        case .sources:
            SettingsSheetFrame(title: SettingsRow.sources.title, width: 560, maxHeight: maxHeight, onClose: onClose) {
                SettingsSourcesForm(model: model, leave: leave).disabled(locked)
            }
        case .details:
            SettingsSheetFrame(title: SettingsRow.details.title, width: 520, maxHeight: maxHeight, onClose: onClose) { SettingsDetailsForm(model: model).disabled(locked) }
        case .privacy:
            SettingsSheetFrame(title: SettingsRow.privacy.title, width: 480, maxHeight: maxHeight, onClose: onClose) { SettingsPrivacyForm(model: model).disabled(locked) }
        case .together:
            SettingsSheetFrame(title: SettingsRow.together.title, width: 620, maxHeight: maxHeight, onClose: onClose) {
                VStack(alignment: .leading, spacing: 18) {
                    GoalongWebsiteSettings(model: model)
                    SettingsSheetRows {
                        SettingsFoldRow(title: "Partager un bilan relu", detail: "Un bilan que tu relis avant l’envoi.", first: true) {
                            Button("Préparer…") { open(.shareReport) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-share-report")
                        }
                        SettingsFoldRow(title: "Analyser une demande du site", detail: "Une demande du site Goalong, traitée avec ton ChatGPT.") {
                            Button("Ouvrir…") { open(.siteRequest) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-site-request")
                        }
                    }
                }
                .disabled(locked)
            }
        case .chatGPT:
            SettingsSheetFrame(title: SettingsRow.chatGPT.title, width: 620, maxHeight: maxHeight, onClose: onClose) { GoalongChatGPTSettings(model: model).disabled(locked) }
        case .analysis(let tab): SettingsAnalysisSheet(model: model, tab: tab).modifier(SettingsSheetCross(onClose: onClose))
        case .shareReport: GoalongWebsiteConnectionSheet()
        case .siteRequest: GoalongSiteAnalysisSheet(onOpenSettings: { open(.chatGPT) })
        case .definition:
            SettingsSheetFrame(title: SettingsRow.definition.title, width: 760, maxHeight: maxHeight, onClose: onClose) {
                GoalongWorkPage(model: model, placement: .settings)
                SettingsSheetRows {
                    SettingsFoldRow(title: "Comprendre mon travail", detail: "Tes projets et tes tâches, sur une période choisie.", first: true) {
                        Button("Ouvrir…") { leave { model.profileStudio.show(earliestDay: snapshotStore.snapshot.availableDays.min()) } }
                            .buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-profile-studio")
                    }
                }
            }
        case .modules:
            SettingsSheetFrame(title: SettingsRow.modules.title, width: 620, maxHeight: maxHeight, onClose: onClose) {
                GoalongModulesSettings(onOpen: { section in leave { model.selectSection(section) } }, onChange: { module, on in
                    if module == .ambiance { model.ambianceModule.setEnabled(on) }
                }).disabled(locked)
            }
        case .work(let part):
            SettingsWorkSheet(part: part, maxHeight: maxHeight, onRecording: { leave { model.openRecordingSettings() } }, onWork: { open(.definition) }, onClose: onClose)
        case .guidance: SettingsGuidanceSheet(onClose: onClose)
        case .keyboard:
            SettingsSheetFrame(title: SettingsRow.keyboard.title, width: 480, maxHeight: maxHeight, onClose: onClose) { KeyboardBacklightSettings() }
        case .export: SettingsExportSheet(onClose: onClose)
        case .health: GoalongHealthImportSheet()
        case .permissions:
            SettingsSheetFrame(title: SettingsRow.permissions.title, width: 560, maxHeight: maxHeight, onClose: onClose) {
                VStack(alignment: .leading, spacing: 14) {
                    GoalongPermissionRow(capability: .localComputerHistory)
                    HomeLine()
                    GoalongPermissionRow(capability: .appleScreenTime)
                    HomeLine()
                    GoalongPermissionRow(capability: .aiConversations)
                    BlocageHelp("Ce qui est éteint ne demande aucun accès.")
                    Button("Diagnostics d’accès →") { leave { model.selectSection(.privacy) } }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("settings-access-diagnostics")
                }
                .disabled(locked)
            }
        case .access: SourceActivationSheet(capability: .localComputerHistory, surface: .settings, prepare: {}, check: checkAccess)
        case .keep(let days):
            if let duration = SettingsRetention(rawValue: days) {
                SettingsKeepSheet(duration: duration, model: model, legacyRetentionDays: settingsStore.appliedSettings.retentionDays, onExport: { open(.export) }, onClose: onClose)
            }
        case .retentionByType:
            HistoryRetentionSettingsSheet(legacyRetentionDays: settingsStore.appliedSettings.retentionDays).modifier(SettingsSheetCross(onClose: onClose))
        case .deletion: SettingsEraseSheet(model: model, onExport: { open(.export) }, onClose: onClose)
        case .account:
            SettingsSheetFrame(title: "Mon compte", width: 560, maxHeight: maxHeight, onClose: onClose) {
                GoalongWebsiteConnectionCard().disabled(locked)
                SettingsSheetRows {
                    SettingsFoldRow(title: "Tes appareils", detail: "Ta journée et tes limites sur ton téléphone.", first: true) {
                        Button("Ouvrir Téléphone") { leave { model.selectSection(.phone) } }.buttonStyle(HomeSecondaryButtonStyle())
                    }
                }
            }
        case .tools:
            SettingsSheetFrame(title: "CLI et diagnostics", width: 560, maxHeight: maxHeight, onClose: onClose) {
                SettingsSheetRows {
                    SettingsFoldRow(title: "Terminal et agents", detail: "Les commandes pour toi et pour tes agents.", first: true) {
                        Button("Ouvrir") { leave { model.selectSection(.cli) } }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-cli")
                    }
                    SettingsFoldRow(title: "Diagnostic et preuves", detail: "Les accès, l’enregistrement et la vérification de ton historique.") {
                        Button("Ouvrir") { leave { model.selectSection(.privacy) } }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-proofs")
                    }
                    SettingsFoldRow(title: "Fichier de configuration", detail: "Tes réglages, dans un fichier lisible.") {
                        Button("Ouvrir") { model.openConfiguration() }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("settings-config-file")
                    }
                }
                SupportDiagnosticsPanel()
                GoalongDeveloperSettings()
            }
        }
    }
}

/// The rows of a sheet, in one frame.
struct SettingsSheetRows<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }.padding(.horizontal, 16)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
    }
}

/// The cross of the new interface over a form that has its own frame.
struct SettingsSheetCross: ViewModifier {
    let onClose: () -> Void
    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            Button(action: onClose) { HomeIcon(path: HomeIcons.close, size: 14, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Fermer").accessibilityLabel("Fermer").accessibilityIdentifier("settings-sheet-close").padding(18)
        }
    }
}

/// The data for ChatGPT, on the tab a line asks for.
@MainActor private struct SettingsAnalysisSheet: View {
    let model: DashboardViewModel
    let tab: Int
    var body: some View { GoalongAnalysisSelectionSheet(model: model, selection: .load(), initialTab: tab) { _ in } }
}

// MARK: Pause

@MainActor struct SettingsPauseSheet: View {
    @ObservedObject var pause: SettingsPause
    @ObservedObject var runtimeStore: DashboardRuntimeState
    let onClose: () -> Void

    init(pause: SettingsPause, model: DashboardViewModel, onClose: @escaping () -> Void) {
        _pause = ObservedObject(wrappedValue: pause)
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        self.onClose = onClose
    }

    var body: some View {
        SettingsSheetFrame(title: "Suspendre l’enregistrement", onClose: onClose) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Rien n’est gardé pendant la pause. Les analyses, les envois et la surveillance s’arrêtent aussi. Tes règles restent actives.")
                    .homeText(13, HomeTheme.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                Button { if pause.pause(recordingWasPaused: runtimeStore.runtime.state == .paused) { onClose() } } label: {
                    Text("Jusqu’à ce que je le réactive").homeText(14, .medium, HomeTheme.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 17).frame(height: 50)
                }
                .buttonStyle(HomeRowButtonStyle(radius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1).allowsHitTesting(false))
                .accessibilityIdentifier("settings-pause-until-resumed")
                BlocageHelp("Pour arrêter seulement les rappels, décoche « Surveillance » dans la règle ou la séance : l’historique continue.")
                BlocageHelp("Apple et les autres apps gardent leur propre historique, que Goalong peut relire après la reprise. Un envoi déjà commencé peut aboutir.")
            }
        }
    }
}

// MARK: Sources

@MainActor struct SettingsSourcesForm: View {
    let model: DashboardViewModel
    let leave: (@escaping () -> Void) -> Void
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @StateObject private var system = GoalongSystemSourcesModel()
    @State private var projects = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            source(.appleScreenTime, "Temps d’écran Apple", "Les totaux de ce Mac et de tes autres appareils Apple.", first: true,
                   link: SettingsLink("Ouvrir →", id: "settings-open-screen-time") { leave { model.selectSection(.screenTime) } })
            source(.aiConversations, "Conversations avec tes agents", "Celles gardées sur ce Mac, dans les dossiers que tu choisis.",
                   link: SettingsLink("Voir les conversations et leurs dossiers →", id: "settings-open-conversations") { leave { model.selectSection(.agentActivity) } })
            source(.developerActivity, "Activité de développement", "Nombre de validations Git et de fichiers modifiés. Ni code, ni messages.",
                   link: consents.isEnabled(.developerActivity) ? SettingsLink("Choisir les projets…", id: "settings-developer-projects") { projects = true } : nil)
            source(.calendar, "Agenda et rappels", "Pour comparer le prévu et le fait. Rien n’est modifié.", warning: calendarWarning,
                   link: calendarWarning == nil ? nil : SettingsLink(denied ? "Ouvrir Réglages Système…" : "Autoriser l’accès…", id: "settings-calendar-access") {
                       if denied { GoalongCalendarSettings.open() } else { Task { await system.requestCalendarPermissions() } }
                   })
        }
        .padding(.top, -14)
        // macOS asks once, right after the choice; a refusal is then changed only in System Settings.
        .onChange(of: consents.isEnabled(.calendar)) { enabled in if enabled { Task { await system.requestCalendarPermissions() } } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in system.objectWillChange.send() }
        .sheet(isPresented: $projects) { GoalongDeveloperProjectsSheet().goalongControls().goalongDismissOnOutsideClick() }
    }

    private var permissions: [GoalongSystemSourceStatus] { [system.calendarPermission, system.remindersPermission] }
    private var denied: Bool { permissions.contains(.permissionDenied) }
    private var calendarWarning: String? {
        guard consents.isEnabled(.calendar), permissions.contains(where: { $0 != .ready }) else { return nil }
        return denied ? "macOS refuse l’accès à l’agenda ou aux rappels." : "macOS doit encore donner l’accès à l’agenda et aux rappels."
    }

    private func source(_ capability: GoalongCapability, _ title: String, _ detail: String, warning: String? = nil, first: Bool = false, link: SettingsLink?) -> some View {
        SettingsFoldLine(first: first) {
            SourceActivationToggle(capability: capability) { SettingsRowText(title: title, detail: detail, warning: warning, links: link.map { [$0] } ?? []) }
        }
    }
}

// MARK: Details and privacy

@MainActor struct SettingsDetailsForm: View {
    let model: DashboardViewModel
    @ObservedObject var settingsStore: DashboardSettingsState
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared

    init(model: DashboardViewModel) {
        self.model = model
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            GoalongRecordingCoverageNotice(model: model)
            RecordingChoicesView(draft: Binding(get: { settingsStore.appliedSettings }, set: { _ = model.applyRecordingChoice($0) }), columns: 1,
                                 locked: !consents.isEnabled(.localComputerHistory))
            VisibleContextControl().disabled(!consents.isEnabled(.localComputerHistory))
        }
    }
}

@MainActor struct SettingsPrivacyForm: View {
    let model: DashboardViewModel
    @ObservedObject var settingsStore: DashboardSettingsState
    @State private var includingPrivate = false
    @State private var keepingValues = false

    init(model: DashboardViewModel) {
        self.model = model
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
    }

    private func set(_ path: WritableKeyPath<DashboardSettingsDraft, Bool>, _ value: Bool) {
        var next = settingsStore.appliedSettings
        next[keyPath: path] = value
        _ = model.applyRecordingChoice(next)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsFoldRow(title: "Inclure les fenêtres privées détectées", detail: "La détection dépend du navigateur.", first: true) {
                SettingsSwitch("Inclure les fenêtres privées détectées", isOn: Binding(get: { settingsStore.appliedSettings.capturePrivateBrowsing },
                    set: { if $0 { includingPrivate = true } else { set(\.capturePrivateBrowsing, false) } }), id: "settings-private-windows")
            }
            SettingsFoldRow(title: "Masquer les valeurs dans les adresses", detail: "Ce qui suit le « ? » d’une adresse, comme une recherche.") {
                SettingsSwitch("Masquer les valeurs dans les adresses", isOn: Binding(get: { settingsStore.appliedSettings.redactAllURLQueryValues },
                    set: { if $0 { set(\.redactAllURLQueryValues, true) } else { keepingValues = true } }), id: "settings-redact-values")
            }
            HomeLine()
            BlocageHelp("Pendant un blocage, Goalong lit l’adresse en mémoire pour appliquer tes règles. Il ne l’enregistre jamais. Pour une activité sensible, mets l’enregistrement en pause.")
                .padding(.top, 14)
        }
        .padding(.top, -14)
        .alert("Inclure la navigation privée ?", isPresented: $includingPrivate) {
            Button("Annuler", role: .cancel) {}
            Button("Inclure") { set(\.capturePrivateBrowsing, true) }
        } message: { Text("Les fenêtres privées détectées pourront être enregistrées sur ce Mac. Aucun envoi n’est autorisé par ce choix.") }
        .alert("Conserver les paramètres des adresses ?", isPresented: $keepingValues) {
            Button("Annuler", role: .cancel) {}
            Button("Conserver les valeurs") { set(\.redactAllURLQueryValues, false) }
        } message: { Text("Les paramètres peuvent contenir des recherches ou des informations personnelles. Ils seront conservés sur ce Mac lorsque l’enregistrement des adresses est activé.") }
    }
}

// MARK: Tes consignes

@MainActor struct SettingsGuidanceSheet: View {
    let onClose: () -> Void
    @State private var text: String
    @State private var saved: String
    @State private var error: String?

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        let text = GoalongAnalysisSelection.load().outputGuidance ?? ""
        _text = State(initialValue: text)
        _saved = State(initialValue: text)
    }

    var body: some View {
        SettingsAskFrame(title: SettingsRow.guidance.title, isDirty: { text != saved }, onClose: onClose) {
            Text("Pour le bilan de ta journée, avec tes mots.").homeText(13, HomeTheme.soft)
            GoalongTextArea(text: Binding(get: { text }, set: { text = String($0.prefix(4000)) }), placeholder: "Par exemple : va droit au but, et ne parle pas de mes messages.", minHeight: 96)
                .accessibilityLabel(SettingsRow.guidance.title).accessibilityIdentifier("settings-guidance-text")
            if text.count > 3500 { BlocageHelp("\(text.count) sur 4 000 caractères") }
            if let error { BlocageHelp(error, error: true) }
        } footer: {
            Button("Annuler", action: onClose).buttonStyle(HomeLinkButtonStyle()).keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            Button("Enregistrer") { save() }.buttonStyle(HomeMainButtonStyle()).disabled(text == saved).accessibilityIdentifier("settings-guidance-save")
        }
    }

    /// The same as « Consignes » in the data for ChatGPT: an analysis that runs stops, the next one follows the new text.
    /// What may be sent does not change.
    private func save() {
        var next = GoalongAnalysisSelection.load()
        next.outputGuidance = text.trimmingCharacters(in: .whitespacesAndNewlines)
        next.revision = UUID().uuidString
        do {
            try next.save()
            let runtime = ChatGPTRecapRuntime.shared, automatic = runtime.automaticRecapsEnabled
            runtime.stop()
            NotificationCenter.default.post(name: .goalongAnalysisSelectionDidChange, object: nil)
            if automatic { runtime.start(checkPreviousDayImmediately: false) }
            onClose()
        } catch { self.error = tu(GoalongUserFacingError.message(error)) }
    }
}

// MARK: Export

@MainActor struct SettingsExportSheet: View {
    let onClose: () -> Void
    @State private var days = 28
    @State private var grouping = GoalongActivityUsageGrouping.sites
    @State private var working = false
    @State private var error: String?

    var body: some View {
        SettingsAskFrame(title: "Exporter l’activité en CSV", onClose: onClose) {
            Text("Un fichier pour tableur, avec tes durées de chaque jour. Ni titre de fenêtre, ni adresse complète, ni contenu.")
                .homeText(13, HomeTheme.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            line("Période") {
                SettingsSegments(title: "Période", options: [(7, "7 jours"), (28, "28 jours"), (90, "3 mois")], selection: days, id: "settings-export-days") { days = $0 }
            }
            line("Détail") {
                SettingsSegments(title: "Détail", options: GoalongActivityUsageGrouping.allCases.map { ($0, $0.title) }, selection: grouping, id: "settings-export-grouping") { grouping = $0 }
            }
            if let error { BlocageHelp(error, error: true) }
        } footer: {
            Button("Annuler", action: onClose).buttonStyle(HomeLinkButtonStyle()).keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            Button(working ? "Lecture…" : "Exporter…") { export() }.buttonStyle(HomeMainButtonStyle()).disabled(working).accessibilityIdentifier("settings-export-save")
        }
    }

    private func line<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack { Text(title).homeText(13, .medium, HomeTheme.ink); Spacer(minLength: 12); control() }.disabled(working)
    }

    private func export() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                let payload = try await GoalongAnalyticsReader.shared.read(ending: Calendar.current.startOfDay(for: GoalongToday.now), count: days, force: false, preview: false,
                                                                          verdicts: GoalongWorkStore.shared.verdicts)
                if let message = GoalongActivityExport.save(period: payload.current, grouping: grouping) { error = tu(message) } else { onClose() }
            } catch { self.error = tu(GoalongUserFacingError.message(error)) }
        }
    }
}

// MARK: Keeping less, erasing

@MainActor struct SettingsKeepSheet: View {
    let duration: SettingsRetention
    @ObservedObject var snapshotStore: DashboardSnapshotStore
    let onExport: () -> Void
    let onClose: () -> Void
    @StateObject private var edit: HistoryRetentionSettingsModel
    @State private var proofs = false
    @State private var showsAll = false

    init(duration: SettingsRetention, model: DashboardViewModel, legacyRetentionDays: Int, edit: HistoryRetentionSettingsModel? = nil, onExport: @escaping () -> Void, onClose: @escaping () -> Void) {
        (self.duration, self.onExport, self.onClose) = (duration, onExport, onClose)
        _snapshotStore = ObservedObject(wrappedValue: model.snapshotStore)
        _edit = StateObject(wrappedValue: {
            let edit = edit ?? HistoryRetentionSettingsModel(legacyRetentionDays: legacyRetentionDays)
            edit.draft = duration.applied(to: edit.draft)
            edit.automaticCleanup = true
            return edit
        }())
    }

    /// The days this choice erases now. Nil = nothing that old yet.
    static func older(than duration: SettingsRetention, earliest: Date?, now: Date, calendar: Calendar = .current) -> String? {
        guard let earliest, let limit = calendar.date(byAdding: .day, value: -duration.rawValue, to: calendar.startOfDay(for: now)), calendar.startOfDay(for: earliest) < limit else { return nil }
        return "Du \(GoalongUIFormat.day(earliest)) au \(GoalongUIFormat.day(calendar.date(byAdding: .day, value: -1, to: limit) ?? limit))."
    }

    var body: some View {
        let older = Self.older(than: duration, earliest: snapshotStore.snapshot.availableDays.min(), now: GoalongToday.now)
        SettingsAskFrame(title: "Garder seulement \(duration.title) ?", onClose: onClose) {
            VStack(alignment: .leading, spacing: 8) {
                Text(older ?? "Rien d’aussi ancien pour le moment.").homeText(13, .semibold, HomeTheme.body)
                Text("Le détail plus ancien s’efface maintenant, puis chaque jour. Tes règles et les totaux de chaque jour restent. C’est irréversible.")
                    .homeText(13, HomeTheme.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Button("L’exporter d’abord") { onExport() }.accessibilityIdentifier("settings-keep-export")
                    Button(showsAll ? "Masquer le détail" : "Voir par type de donnée") { showsAll.toggle() }.accessibilityIdentifier("settings-keep-details")
                }
                .buttonStyle(HomeLinkButtonStyle())
                if showsAll {
                    BlocageHelp(edit.draft.retentionDescription)
                    BlocageHelp("Les exports et les copies à distance ne sont pas concernés. « Régler par type… » change chaque durée.")
                }
            }
            if edit.draft.includesProofExpiry {
                Toggle("J’autorise aussi la suppression des preuves et reçus expirés. La vérification de ces périodes peut devenir impossible.", isOn: $proofs)
                    .toggleStyle(.goalongCheckbox).font(.system(size: 13)).accessibilityIdentifier("retention-confirm-proofs")
            }
            if let error = edit.error { BlocageHelp(tu(error), error: true) }
        } footer: {
            Button("Le garder", action: onClose).buttonStyle(HomeLinkButtonStyle()).keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            Button(older == nil ? "Garder \(duration.title)" : "Effacer le plus ancien") { if edit.apply(proofDeletionConfirmed: proofs) { onClose() } }
                .buttonStyle(HomeMainButtonStyle()).disabled(edit.draft.includesProofExpiry && !proofs).accessibilityIdentifier("settings-keep-apply")
        }
    }
}

@MainActor struct SettingsEraseSheet: View {
    let model: DashboardViewModel
    @ObservedObject var snapshotStore: DashboardSnapshotStore
    let onExport: () -> Void
    let onClose: () -> Void
    @State private var seconds = 600
    @State private var confirming = false

    init(model: DashboardViewModel, onExport: @escaping () -> Void, onClose: @escaping () -> Void) {
        (self.model, self.onExport, self.onClose) = (model, onExport, onClose)
        _snapshotStore = ObservedObject(wrappedValue: model.snapshotStore)
    }

    var body: some View {
        SettingsAskFrame(title: "Effacer l’historique", onClose: onClose) {
            VStack(alignment: .leading, spacing: 0) {
                choice(600, "Les dix dernières minutes")
                HomeLine()
                choice(3600, "La dernière heure")
                HomeLine()
                choice(0, "Tout l’historique de ce Mac", detail: all)
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1).allowsHitTesting(false))
            Text(GoalongDeletionSheet.what).homeText(12, HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Button("L’exporter d’abord") { onExport() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("settings-erase-export")
        } footer: {
            Button("Le garder", action: onClose).buttonStyle(HomeLinkButtonStyle()).keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            Button("Effacer…") { confirming = true }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("settings-erase-confirm")
        }
        .alert("Confirmer la suppression ?", isPresented: $confirming) {
            Button("Annuler", role: .cancel) {}
            Button("Effacer sur ce Mac", role: .destructive) {
                model.deleteDetails(since: seconds == 0 ? nil : Date().addingTimeInterval(-Double(seconds)))
                onClose()
            }
        } message: { Text(GoalongDeletionSheet.warning(everything: seconds == 0)) }
    }

    private var all: String? {
        let snapshot = snapshotStore.snapshot
        guard let first = snapshot.availableDays.min() else { return nil }
        return "Depuis le \(GoalongUIFormat.day(first)), \(GoalongUIFormat.bytes(snapshot.storageBytes))"
    }

    private func choice(_ value: Int, _ title: String, detail: String? = nil) -> some View {
        Button { seconds = value } label: {
            HStack(spacing: 12) {
                HomeIcon(path: HomeIcons.check, size: 14, stroke: 2).foregroundStyle(HomeTheme.ink).opacity(seconds == value ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).homeText(13.5, .medium, HomeTheme.ink)
                    if let detail { Text(detail).homeText(12, HomeTheme.muted) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 8)).accessibilityAddTraits(seconds == value ? .isSelected : []).accessibilityIdentifier("settings-erase-\(value)")
    }
}
#endif
