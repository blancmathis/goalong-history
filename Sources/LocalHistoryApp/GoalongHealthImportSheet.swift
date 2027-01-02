#if os(macOS)
import AppKit
import LocalHistoryCore
import LocalHistoryQueryCLI
import SwiftUI
import UniformTypeIdentifiers

/// A heading inside the sheet: the size of the other sheets in the new interface.
private struct HealthHeading: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if GoalongNewInterface.current { content.homeText(14, .semibold, tracking: -0.1, HomeTheme.ink) } else { content.font(.headline) }
    }
}

/// The buttons of the sheet: one main at a time, in the look of the interface.
private struct HealthAction: ViewModifier {
    var primary = false
    @ViewBuilder func body(content: Content) -> some View {
        if !GoalongNewInterface.current { content.modifier(GoalongMainActionStyle(primary: primary)) }
        else if primary { content.buttonStyle(HomeMainButtonStyle()) } else { content.buttonStyle(HomeSecondaryButtonStyle(tall: true)) }
    }
}

struct GoalongHealthImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var host = GoalongWebsiteWindowHost()
    @State private var file: URL?
    @State private var from = GoalongHealthImportSheet.defaultRange().from
    @State private var through = GoalongHealthImportSheet.defaultRange().through
    @State private var selected = Set(GoalongHealthGroup.allCases)
    @State private var preferred: [GoalongHealthGroup: String] = [:]
    @State private var result: GoalongHealthImportResult?
    @State private var payload: Data?
    @State private var previewPrivacyRevision: String?
    @State private var days: [[String: Any]] = []
    @State private var previewDate = ""
    @State private var savedDates: [String] = []
    @State private var savedDate = ""
    @State private var message: String?
    @State private var error: String?
    /// The export itself could not be read: only then does the sheet send the member back to « Choisir export.xml… ».
    @State private var fileRefused = false
    @State private var busy = false
    @State private var readTask: Task<GoalongHealthImportResult, Error>?
    @State private var sourceChoices: [GoalongHealthGroup: [String]] = [:]
    @State private var exactData = false
    @State private var consent = false
    @State private var savedLocally = false
    @State private var confirmsForget = false
    @AppStorage("goalong.website.origin") private var origin = ""
    @AppStorage("goalong.website.tokenFilePath") private var tokenFilePath = ""

    /// The dates the sheet proposes: the last 7 days, today included. An export always holds today's readings, and the
    /// day the page shows must sit inside the range (it ended the day before « today » and left today's day out).
    static func defaultRange(now: Date = GoalongToday.now, calendar: Calendar = .current) -> (from: Date, through: Date) {
        (calendar.date(byAdding: .day, value: -6, to: now) ?? now, now)
    }

    init() {}
    /// Gallery only: the sheet as a step leaves it, without a real file, task or panel.
    enum GalleryStage { case reading, imported(GoalongHealthImportResult, message: String?), failed(String) }
    init(gallery stage: GalleryStage) {
        _file = State(initialValue: URL(fileURLWithPath: "/Users/lea/Downloads/apple_health_export/export.xml"))
        switch stage {
        case .reading:
            _busy = State(initialValue: true)
            _readTask = State(initialValue: Task { try await Task.sleep(nanoseconds: 3_600_000_000_000); throw CancellationError() })
        case let .imported(result, message):
            let object = (try? JSONSerialization.jsonObject(with: result.payload)) as? [String: Any]
            let rows = object?["days"] as? [[String: Any]] ?? []
            _result = State(initialValue: result); _sourceChoices = State(initialValue: result.sources)
            _payload = State(initialValue: result.payload); _days = State(initialValue: rows)
            _previewDate = State(initialValue: rows.last?["date"] as? String ?? ""); _message = State(initialValue: message)
            // The gallery's message says the days were kept: the state is « after Conserver ».
            _savedLocally = State(initialValue: true)
        case let .failed(text):
            _error = State(initialValue: text); _fileRefused = State(initialValue: true)
        }
    }

    /// R11-O8: the note on values sits in the header, so the four states (empty, reading, done, error) all carry it.
    nonisolated static var subtitle: String { tu("Sommeil, récupération et activité. Les valeurs sont reprises d’Apple Santé telles quelles. Rien n’est envoyé sans votre accord.") }

    private var isNew: Bool { GoalongNewInterface.current }
    /// The head of the other sheets of Sources: picture, name, one line.
    private var newHeader: some View {
        HStack(spacing: 14) {
            SourcePicture(kind: .health, tools: [])
            VStack(alignment: .leading, spacing: 2) {
                Text(SourceKind.health.name).homeText(16, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Text("Sommeil, cœur et activité, comme dans Santé. Rien ne part sans ton accord.").homeText(12, HomeTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isNew { newHeader } else { HStack(alignment: .top) {
                Image(systemName: "heart.text.clipboard").font(.title).foregroundStyle(LHTheme.secondaryText).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Apple Santé").font(LHTheme.sheetTitleFont).tracking(-0.4).accessibilityAddTraits(.isHeader)
                    Text(Self.subtitle)
                        .font(.subheadline).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                // One closing button per state: « Terminé » (footer) replaces it once the import is finished.
                if !(finished && !busy) {
                    Button("Fermer") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                        .help(busy ? "Disponible quand la lecture est finie" : "")
                }
            }.padding(24) }
            if isNew { HomeLine() } else { Divider() }
            ScrollView {
                if isNew { newBody } else { VStack(alignment: .leading, spacing: 22) {
                    inputSection
                    if !savedDates.isEmpty {
                        HStack {
                            Text("Déjà sur ce Mac").font(.system(size: 13))
                            GoalongMenuPicker("Déjà sur ce Mac", selection: $savedDate,
                                              options: [("", "Choisir une journée")] + savedDates.map { ($0, GoalongUIFormat.day(key: $0)) })
                                .fixedSize()
                            Button("Afficher") { readSaved() }.disabled(savedDate.isEmpty)
                            Button("Mettre à la corbeille") { trashSavedDay() }.disabled(savedDate.isEmpty)
                        }
                    }
                    if file != nil { selectionSection }
                    if !days.isEmpty { previewSection }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading) }
            }.disabled(busy)
            // The visible scroller says « more below » when the footer covers the selection (R7, UI-17A, 14).
            .scrollIndicators(.visible)
            GoalongSheetFooter {
                if busy {
                    ProgressView().controlSize(.small)
                    // Never truncated: the reading can take minutes, the line must stay whole (UI-59).
                    Text(readTask != nil ? "Lecture locale de l’export…" : "Opération en cours…").font(.system(size: 12))
                        .lineLimit(1).fixedSize().layoutPriority(1)
                    if readTask != nil {
                        if isNew { Button("Annuler la lecture") { readTask?.cancel() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)) }
                        else { Button("Annuler la lecture") { readTask?.cancel() } }
                    }
                // The outcome stays in sight in the footer: the buttons that cause it sit far down the scroll.
                } else if let message, isNew {
                    HStack(spacing: 8) {
                        HomeIcon(path: HomeIcons.check, size: 14, stroke: 2).foregroundStyle(HomeTheme.ink).accessibilityHidden(true)
                        Text(message).homeText(13, HomeTheme.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                } else if let message {
                    Label(message, systemImage: "checkmark.circle").foregroundStyle(LHTheme.success).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if isNew, !(finished && !busy) {
                    Button("Fermer") { dismiss() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction).disabled(busy)
                        .help(busy ? "Disponible quand la lecture est finie" : "")
                }
                // Once an outcome is in, closing is the next step: the lime moves here, unless sending is chosen.
                if !busy, message != nil, finished {
                    Button("Terminé") { dismiss() }.modifier(HealthAction(primary: true)).keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(minWidth: 690, idealWidth: 800, maxWidth: 950, minHeight: 550, idealHeight: 720)
        .onExitCommand { if !busy { dismiss() } }  // Escape still closes when « Fermer » is hidden.
        .background(GoalongWebsiteWindowReader(host: host))
        .onAppearWhenShown { savedDates = (try? GoalongHealthArchive.dates(root: AppPaths.applicationSupportDirectory)) ?? [] }
        .onChange(of: from) { _ in invalidate() }
        .onChange(of: through) { _ in invalidate() }
        .onChange(of: selected) { _ in invalidate() }
        .onChange(of: preferred) { _ in invalidate() }
        .onChange(of: origin) { _ in consent = false }
        .onChange(of: tokenFilePath) { _ in consent = false }
    }

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tu("Importer depuis votre iPhone")).modifier(HealthHeading())
            // UI-14: one sentence on the sheet, the rest in « En savoir plus » (DESIGN §12).
            GoalongHelpText(lead: tu("Dans Santé : Résumé → votre profil → Exporter toutes les données de santé."),
                            more: tu("Envoyez le fichier au Mac par AirDrop, décompressez-le puis sélectionnez export.xml."),
                            font: .system(size: 13))
            HStack {
                // Lime marks the current step only: choose, then prepare, then send (UI-59).
                // A refused file sends the member back to this step (R33 F1); a send or save failure does not (UI-14).
                if file == nil || fileRefused { Button("Choisir export.xml…", action: chooseFile).buttonStyle(LHPrimaryButtonStyle()) }
                else { Button("Choisir un autre fichier…", action: chooseFile).buttonStyle(LHSecondaryButtonStyle()) }
                if let file { Text(file.lastPathComponent).font(.system(size: 12)); Button("Oublier ce fichier") { self.file = nil; sourceChoices = [:]; preferred = [:]; invalidate() } }
            }
            // The error sits under the file it concerns, not in the footer far from it.
            if let error {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(LHTheme.danger)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-import-error")
            }
            // Plain text: one « En savoir plus » per section at most (UI-14, écran 14).
            Text("Le fichier complet est lu sur ce Mac. Dossiers médicaux, médicaments, trajets GPS et données non proposées ici sont exclus.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var selectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text("Choisir les dates et les données").modifier(HealthHeading())
            HStack {
                // The app's day control and date format, as in Activité (UI-12B).
                Text("Du").font(.system(size: 13))
                DateSelectionControl(date: from, onChange: { from = $0 }, previousLabel: "Début : jour précédent", nextLabel: "Début : jour suivant", showsToday: false)
                Text("au").font(.system(size: 13))
                DateSelectionControl(date: through, onChange: { through = $0 }, previousLabel: "Fin : jour précédent", nextLabel: "Fin : jour suivant", showsToday: false)
            }
            ForEach(GoalongHealthGroup.allCases) { group in
                VStack(alignment: .leading, spacing: 5) {
                    Toggle(group.title, isOn: Binding(get: { selected.contains(group) }, set: { if $0 { selected.insert(group) } else { selected.remove(group) } }))
                    if selected.contains(group), let choices = sourceChoices[group], choices.count > 1 {
                        Picker("Source", selection: Binding(get: { preferred[group] ?? "" }, set: { preferred[group] = $0.isEmpty ? nil : $0 })) {
                            Text("Automatique : une source par jour").tag("")
                            ForEach(choices, id: \.self) { Text($0).tag($0) }
                        }.font(.system(size: 12)).padding(.leading, 20)
                    }
                }
            }
            GoalongHelpText(lead: "Les durées de sommeil sont coupées à minuit, heure de ce Mac.",
                            more: "Une nuit peut donc apparaître sur deux journées. Une valeur absente reste inconnue.")
            if payload == nil && error == nil { Button("Préparer l’aperçu local", action: prepare).buttonStyle(LHPrimaryButtonStyle()).disabled(selected.isEmpty) }
            // After a refused file, preparing again would read the same file: change it, or the dates or data (UI-14, écran 14).
            else { Button("Préparer l’aperçu local", action: prepare).buttonStyle(LHSecondaryButtonStyle()).disabled(selected.isEmpty || fileRefused) }
        }
    }
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()
            HStack { Text(tu("Votre sélection")).modifier(HealthHeading()); Spacer(); Text(FrenchCount.count(days.count, "journée", "journées")).font(.subheadline).foregroundStyle(LHTheme.secondaryText) }
            if let result {
                ForEach(result.warnings, id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText) }
            }
            GoalongHelpText(lead: "Les moyennes cardiaques décrivent les échantillons disponibles.",
                            more: "Les entraînements et l’activité quotidienne peuvent se recouper : leurs durées et calories ne s’additionnent pas.")
            HStack(spacing: 8) {
                Text("Journée").font(.system(size: 13))
                GoalongMenuPicker("Journée", selection: $previewDate,
                                  options: days.compactMap { $0["date"] as? String }.map { ($0, GoalongUIFormat.day(key: $0)) })
                    .fixedSize()
            }
            ForEach(Array(days.filter { $0["date"] as? String == previewDate }.enumerated()), id: \.offset) { _, day in
                VStack(alignment: .leading, spacing: 8) {
                    Text((day["date"] as? String).map { GoalongUIFormat.day(key: $0) } ?? "Journée").modifier(HealthHeading())
                    let health = day["health"] as? [String: Any] ?? [:]
                    let metrics = health["metrics"] as? [[String: Any]] ?? []
                    ForEach(Array(metrics.enumerated()), id: \.offset) { _, metric in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Self.metricNames[metric["key"] as? String ?? ""] ?? "Mesure").font(.subheadline)
                                Text(metric["source"] as? String ?? "").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            }
                            Spacer()
                            Text(Self.formatted(metric)).font(.subheadline.monospacedDigit())
                        }
                    }
                    let workouts = health["workouts"] as? [[String: Any]] ?? []
                    ForEach(Array(workouts.enumerated()), id: \.offset) { _, workout in
                        HStack {
                            Image(systemName: "figure.run").foregroundStyle(LHTheme.secondaryText)
                            Text(Self.sport(workout["sport"] as? String ?? ""))
                            Spacer()
                            Text(Self.duration(workout["durationSeconds"] as? Double ?? 0))
                            if let distance = workout["distanceMeters"] as? Double { Text(Self.kilometres(distance)) }
                        }.font(.subheadline)
                    }
                }.padding(14).background(LHTheme.pageBackground, in: RoundedRectangle(cornerRadius: 10))
            }
            if let payload {
                GoalongDisclosureGroup("Voir les données exactes", isExpanded: $exactData) {
                    ScrollView([.vertical, .horizontal]) { Text(String(decoding: payload, as: UTF8.self)).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).padding(10) }.frame(height: 220)
                }
                // One rule for lime: it sits on the next step only. After the preview, keeping on this Mac;
                // once kept, or once the sending is allowed, « Envoyer » (UI-12B).
                HStack {
                    if result != nil {
                        if keepIsNextStep { Button("Conserver sur ce Mac", action: saveLocally).buttonStyle(LHPrimaryButtonStyle()) }
                        else { Button("Conserver sur ce Mac", action: saveLocally).buttonStyle(LHSecondaryButtonStyle()) }
                    }
                    Button("Exporter pour Goalong…", action: exportFile)
                }
                Text("Conserver remplace uniquement les journées Santé de cette sélection. L’historique d’écran reste conservé.")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                Divider()
                Text("Envoyer au site Goalong").modifier(HealthHeading())
                TextField("Adresse du site Goalong (https://…)", text: $origin).textFieldStyle(GoalongFieldStyle())
                HStack {
                    Button("Choisir mon fichier de connexion…", action: chooseToken)
                    if !tokenFilePath.isEmpty { Text(URL(fileURLWithPath: tokenFilePath).lastPathComponent).font(.system(size: 12)); Button("Oublier") { confirmsForget = true }
                        .help(GoalongWebsiteConnectionCard.disconnectMessage(tokenPath: tokenFilePath))
                        .alert("Déconnecter ce compte ?", isPresented: $confirmsForget) {
                            Button("Annuler", role: .cancel) {}
                            Button("Déconnecter") { GoalongWebsitePairingCoordinator.forgetStoredToken(path: tokenFilePath); tokenFilePath = "" }
                        } message: { Text(GoalongWebsiteConnectionCard.disconnectMessage(tokenPath: tokenFilePath)) } }
                }
                GoalongHelpText(lead: tu("Créez cet accès depuis Sources et connexions sur le site."),
                                more: tu("Seules les mesures de cet aperçu seront transmises ; vos autorisations Santé explicites sur le site détermineront leur visibilité."))
                Toggle("J’autorise l’envoi de ces données Santé au site indiqué.", isOn: $consent)
                sendButton
            }
        }
    }
    /// One caller of the send action (scripts/audit_site_submission.py): the style varies, not the button.
    private var sendButton: some View {
        Button("Envoyer les données relues", action: sendReviewedHealth)
            .modifier(HealthAction(primary: !keepIsNextStep && !finished))
            .disabled(!consent || origin.isEmpty || tokenFilePath.isEmpty)
    }

    // MARK: The new interface: same steps, same actions, its fields and its buttons

    private var newBody: some View {
        VStack(alignment: .leading, spacing: 22) {
            newInput
            if !savedDates.isEmpty { newSaved }
            if file != nil { HomeLine(); newSelection }
            if !days.isEmpty { HomeLine(); newPreview }
        }
        .padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func newHeading(_ text: String) -> some View {
        Text(text).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
    }
    private func newNote(_ text: String) -> some View {
        Text(text).homeText(12, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }
    private func newLine<Control: View>(_ title: String, _ detail: String = "", @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).homeText(13, .medium, HomeTheme.ink)
                if !detail.isEmpty { Text(detail).homeText(12, HomeTheme.muted).lineLimit(1) }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 42)
    }

    private var newInput: some View {
        VStack(alignment: .leading, spacing: 12) {
            newHeading("Importer depuis ton iPhone")
            Text("Sur l’iPhone, dans Santé : Résumé, ton profil, puis « Exporter toutes les données de santé ». Envoie le fichier à ce Mac par AirDrop, décompresse-le, puis choisis export.xml ici.")
                .homeText(13, HomeTheme.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                let first = file == nil || fileRefused
                Button(first ? "Choisir export.xml…" : "Choisir un autre fichier…", action: chooseFile).modifier(HealthAction(primary: first))
                if let file {
                    Text(file.lastPathComponent).homeText(13, HomeTheme.soft).lineLimit(1).truncationMode(.middle).padding(.leading, 4)
                    Button("Oublier ce fichier") { self.file = nil; sourceChoices = [:]; preferred = [:]; invalidate() }.buttonStyle(HomeLinkButtonStyle())
                }
            }
            if let error {
                Text(error).homeText(13, HomeTheme.error).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("health-import-error")
            }
            newNote("Le fichier complet est lu sur ce Mac. Dossiers médicaux, médicaments, trajets GPS et données non proposées ici sont exclus.")
        }
    }

    private var newSaved: some View {
        SourceLines {
            newLine("Déjà sur ce Mac") {
                HStack(spacing: 8) {
                    BlocageMenu(title: savedDate.isEmpty ? "Choisir une journée" : GoalongUIFormat.day(key: savedDate), label: "Déjà sur ce Mac", placeholder: savedDate.isEmpty) {
                        ForEach(savedDates, id: \.self) { day in Button(GoalongUIFormat.day(key: day)) { savedDate = day } }
                    }
                    Button("Afficher") { readSaved() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).disabled(savedDate.isEmpty)
                    Button("Mettre à la corbeille") { trashSavedDay() }.buttonStyle(HomeLinkButtonStyle()).disabled(savedDate.isEmpty)
                }
            }
        }
    }

    private var newSelection: some View {
        VStack(alignment: .leading, spacing: 12) {
            newHeading("Choisir les dates et les données")
            HStack(spacing: 8) {
                Text("Du").homeText(13, HomeTheme.soft)
                DateSelectionControl(date: from, onChange: { from = $0 }, previousLabel: "Début : jour précédent", nextLabel: "Début : jour suivant", showsToday: false)
                Text("au").homeText(13, HomeTheme.soft)
                DateSelectionControl(date: through, onChange: { through = $0 }, previousLabel: "Fin : jour précédent", nextLabel: "Fin : jour suivant", showsToday: false)
            }
            SourceLines {
                ForEach(GoalongHealthGroup.allCases) { group in
                    if group != GoalongHealthGroup.allCases.first { HomeLine() }
                    newLine(group.title) {
                        HStack(spacing: 10) {
                            if selected.contains(group), let choices = sourceChoices[group], choices.count > 1 {
                                BlocageMenu(title: preferred[group] ?? "Une source par jour", label: "Source pour \(group.title)") {
                                    Button("Automatique : une source par jour") { preferred[group] = nil }
                                    ForEach(choices, id: \.self) { choice in Button(choice) { preferred[group] = choice } }
                                }
                            }
                            SettingsSwitch(group.title, isOn: Binding(get: { selected.contains(group) }, set: { if $0 { selected.insert(group) } else { selected.remove(group) } }),
                                           id: "health-group-\(group.rawValue)")
                        }
                    }
                }
            }
            newNote("Le sommeil est coupé à minuit, heure de ce Mac : une nuit peut apparaître sur deux jours. Une valeur absente reste inconnue.")
            Button("Préparer l’aperçu", action: prepare).modifier(HealthAction(primary: payload == nil && error == nil))
                .disabled(selected.isEmpty || fileRefused).accessibilityIdentifier("health-prepare")
            if selected.isEmpty { newNote("Choisis au moins une sorte de données.") }
        }
    }

    private var newPreview: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                newHeading("Ta sélection")
                Text(FrenchCount.count(days.count, "journée", "journées")).homeText(12, HomeTheme.muted)
                Spacer(minLength: 12)
                BlocageMenu(title: previewDate.isEmpty ? "Journée" : GoalongUIFormat.day(key: previewDate), label: "Journée") {
                    ForEach(days.compactMap { $0["date"] as? String }, id: \.self) { day in Button(GoalongUIFormat.day(key: day)) { previewDate = day } }
                }
            }
            if let result { ForEach(result.warnings, id: \.self) { newNote($0) } }
            ForEach(Array(days.filter { $0["date"] as? String == previewDate }.enumerated()), id: \.offset) { _, day in
                let health = day["health"] as? [String: Any] ?? [:]
                let metrics = health["metrics"] as? [[String: Any]] ?? []
                let workouts = health["workouts"] as? [[String: Any]] ?? []
                if metrics.isEmpty, workouts.isEmpty { newNote("Rien à montrer ce jour-là.") } else {
                    SourceLines {
                        ForEach(Array(metrics.enumerated()), id: \.offset) { index, metric in
                            if index > 0 { HomeLine() }
                            newLine(Self.metricNames[metric["key"] as? String ?? ""] ?? "Mesure", metric["source"] as? String ?? "") {
                                Text(Self.formatted(metric)).homeText(13, .medium, HomeTheme.ink).monospacedDigit()
                            }
                            .accessibilityElement(children: .combine)
                        }
                        ForEach(Array(workouts.enumerated()), id: \.offset) { index, workout in
                            if index > 0 || !metrics.isEmpty { HomeLine() }
                            newLine(Self.sport(workout["sport"] as? String ?? ""), "Séance") {
                                Text(([Self.duration(workout["durationSeconds"] as? Double ?? 0)] + ((workout["distanceMeters"] as? Double).map { [Self.kilometres($0)] } ?? [])).joined(separator: " · "))
                                    .homeText(13, .medium, HomeTheme.ink).monospacedDigit()
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            newNote("Les moyennes du cœur portent sur les mesures disponibles. Une séance compte aussi dans l’activité du jour : n’additionne pas les deux.")
            if let payload {
                GoalongDisclosureGroup("Voir les données exactes", isExpanded: $exactData) {
                    ScrollView([.vertical, .horizontal]) {
                        Text(String(decoding: payload, as: UTF8.self)).font(.system(size: 12, design: .monospaced)).foregroundStyle(HomeTheme.body).textSelection(.enabled).padding(10)
                    }
                    .frame(height: 220).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.well))
                }
                HStack(spacing: 8) {
                    if result != nil { Button("Conserver sur ce Mac", action: saveLocally).modifier(HealthAction(primary: keepIsNextStep)) }
                    Button("Exporter pour Goalong…", action: exportFile).modifier(HealthAction())
                }
                newNote("Conserver remplace seulement les journées Santé de cette sélection. L’historique d’écran ne change pas.")
                HomeLine()
                newSend
            }
        }
    }

    /// Nothing leaves without the address, the access file and the consent, on the preview above.
    private var newSend: some View {
        VStack(alignment: .leading, spacing: 12) {
            newHeading("Envoyer au site Goalong")
            BlocageField(label: "Adresse du site Goalong", placeholder: "Adresse du site Goalong (https://…)", text: $origin)
            HStack(spacing: 8) {
                Button("Choisir mon fichier de connexion…", action: chooseToken).modifier(HealthAction())
                if !tokenFilePath.isEmpty {
                    Text(URL(fileURLWithPath: tokenFilePath).lastPathComponent).homeText(13, HomeTheme.soft).lineLimit(1).truncationMode(.middle).padding(.leading, 4)
                    Button("Oublier") { confirmsForget = true }.buttonStyle(HomeLinkButtonStyle())
                        .help(GoalongWebsiteConnectionCard.disconnectMessage(tokenPath: tokenFilePath))
                        .alert("Déconnecter ce compte ?", isPresented: $confirmsForget) {
                            Button("Annuler", role: .cancel) {}
                            Button("Déconnecter") { GoalongWebsitePairingCoordinator.forgetStoredToken(path: tokenFilePath); tokenFilePath = "" }
                        } message: { Text(GoalongWebsiteConnectionCard.disconnectMessage(tokenPath: tokenFilePath)) }
                }
            }
            newNote("Crée ce fichier sur le site, dans Sources et connexions. Seules les mesures de cet aperçu partent. Sur le site, tes autorisations Santé décident qui les voit.")
            SourceLines {
                newLine("J’autorise l’envoi de ces données Santé au site indiqué") {
                    SettingsSwitch("J’autorise l’envoi de ces données Santé au site indiqué", isOn: $consent, id: "health-send-consent")
                }
            }
            sendButton
        }
    }

    private var keepIsNextStep: Bool { result != nil && !savedLocally && !consent }
    /// Closing is the next step only when nothing else is: no preview left to keep, no send chosen,
    /// and a preview still there (after « Mettre à la corbeille », preparing or choosing again leads).
    private var finished: Bool { message != nil && !consent && !keepIsNextStep && payload != nil }
    private func invalidate() { savedLocally = false; payload = nil; previewPrivacyRevision = nil; result = nil; days = []; consent = false; message = nil; error = nil; fileRefused = false }
    private func setPayload(_ data: Data) throws {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard object?["source"] as? String == "apple-health", let rows = object?["days"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
        days = rows; payload = data; consent = false; previewDate = rows.last?["date"] as? String ?? ""
    }
    private func chooseFile() {
        guard let window = host.window else { return }
        let panel = NSOpenPanel(); panel.title = "Choisir l’export Apple Santé"
        panel.allowedContentTypes = [.xml]; panel.allowsOtherFileTypes = false
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false; panel.resolvesAliases = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            file = url; preferred = [:]; sourceChoices = [:]; invalidate()
        }
    }
    private func prepare() {
        guard let file else { return }
        let options = GoalongHealthImportOptions(from: from, through: through, groups: selected, preferredSources: preferred)
        invalidate(); busy = true
        let privacyRoot = AppPaths.applicationSupportDirectory
        let before = GoalongPrivacyPolicy.load(in: privacyRoot)
        let task = Task.detached(priority: .userInitiated) { try GoalongHealthImport.read(file: file, options: options) }
        readTask = task
        Task { @MainActor in
            defer { busy = false; readTask = nil }
            do {
                let value: GoalongHealthImportResult
                do { value = try await task.value } catch {
                    if !(error is CancellationError) { fileRefused = true }
                    throw error
                }
                let after = GoalongPrivacyPolicy.load(in: privacyRoot)
                guard !before.blocked else { throw GoalongSiteExportError.invalid(tu("Les exclusions sont illisibles. Vérifiez-les dans les réglages, puis préparez un nouvel aperçu.")) }
                guard after.revision == before.revision else { throw GoalongSiteExportError.invalid(tu("Les exclusions ont changé pendant la préparation. Préparez un nouvel aperçu.")) }
                result = value; sourceChoices = value.sources; try setPayload(value.payload)
                previewPrivacyRevision = before.revision
            } catch { self.error = goalongUserMessage(error) }
        }
    }
    private func saveLocally() {
        guard let result else { return }
        do {
            try GoalongHealthArchive.save(result, root: AppPaths.applicationSupportDirectory)
            savedDates = try GoalongHealthArchive.dates(root: AppPaths.applicationSupportDirectory)
            savedLocally = true
            message = "\(FrenchCount.count(result.dayCount, "journée", "journées")) Santé \(FrenchCount.word(result.dayCount, "conservée", "conservées")) sur ce Mac. Aucun envoi effectué."
        } catch { self.error = goalongUserMessage(error) }
    }
    private func readSaved() {
        invalidate(); file = nil
        let policy = GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory)
        do {
            guard !policy.blocked else { throw GoalongSiteExportError.invalid(tu("Les exclusions sont illisibles. Vérifiez-les dans les réglages, puis préparez un nouvel aperçu.")) }
            try setPayload(GoalongHealthArchive.read(day: savedDate, root: AppPaths.applicationSupportDirectory))
            previewPrivacyRevision = policy.revision
        } catch { self.error = goalongUserMessage(error) }
    }
    private func trashSavedDay() {
        guard let window = host.window, !savedDate.isEmpty else { return }
        let date = savedDate
        do { _ = try GoalongHealthArchive.read(day: date, root: AppPaths.applicationSupportDirectory) }
        catch { self.error = goalongUserMessage(error); return }
        let confirmation = NSAlert()
        confirmation.messageText = Self.trashTitle(day: date)
        confirmation.informativeText = tu("Le fichier compact de cette journée sera déplacé dans la corbeille. L’export Apple original, le temps d’écran et les données déjà envoyées au site seront conservés. Vous gérez les données du site séparément dans votre compte.")
        confirmation.addButton(withTitle: "Mettre à la corbeille"); confirmation.addButton(withTitle: "Annuler")
        confirmation.beginSheetModal(for: window) { choice in
            guard choice == .alertFirstButtonReturn else { return }
            let url = AppPaths.applicationSupportDirectory.appendingPathComponent("health").appendingPathComponent(date + ".json")
            busy = true
            NSWorkspace.shared.recycle([url]) { _, failure in
                DispatchQueue.main.async {
                    busy = false
                    if failure != nil { error = "Cette journée Santé n’a pas pu être déplacée dans la corbeille." }
                    else {
                        invalidate(); savedDate = ""
                        savedDates = (try? GoalongHealthArchive.dates(root: AppPaths.applicationSupportDirectory)) ?? []
                        message = "Journée Santé retirée de ce Mac. Le fichier reste récupérable dans la corbeille."
                    }
                }
            }
        }
    }
    private func exportFile() {
        guard let payload, let window = host.window else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "goalong-sante.json"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do { try GoalongSiteAnalysisExportWriter.write(payload, to: url); message = tu("Sélection exportée. Le fichier complet Apple Santé reste sur votre Mac.") }
            catch { self.error = "Le fichier n’a pas pu être enregistré. Choisis un autre dossier." }
        }
    }
    private func chooseToken() {
        guard let window = host.window else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.resolvesAliases = false; panel.allowedContentTypes = []; panel.allowsOtherFileTypes = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let review = try GoalongSiteSubmission.reviewTokenFile(file: url)
                if review.requiresProtection {
                    let alert = NSAlert(); alert.messageText = "Protéger ce fichier d’accès ?"
                    alert.informativeText = tu("Seul votre compte macOS pourra lire ce fichier.")
                    alert.addButton(withTitle: "Protéger ce fichier"); alert.addButton(withTitle: "Annuler")
                    alert.beginSheetModal(for: window) { choice in
                        guard choice == .alertFirstButtonReturn else { return }
                        do { try GoalongSiteSubmission.protectTokenFile(file: url, reviewed: review); replaceTokenFile(with: url, in: window) }
                        catch { self.error = goalongUserMessage(error) }
                    }
                } else { _ = try GoalongSiteSubmission.readToken(file: url); replaceTokenFile(with: url, in: window) }
            } catch { self.error = goalongUserMessage(error) }
        }
    }
    /// Selecting another file replaces the paired credential: confirm, then drop the old managed token file.
    private func replaceTokenFile(with url: URL, in window: NSWindow) {
        let previous = tokenFilePath
        GoalongWebsitePairingCoordinator.replaceToken(previous: previous, with: url.path,
            confirm: { GoalongWebsitePairingCoordinator.confirmDisconnect(of: $0, in: window, answer: $1) },
            forget: { GoalongWebsitePairingCoordinator.forgetStoredToken(path: $0) },
            apply: { tokenFilePath = url.path })
    }
    private func sendReviewedHealth() {
        guard let payload, consent else { return }
        let privacyRevision = previewPrivacyRevision
        let privacyRoot = AppPaths.applicationSupportDirectory
        let target = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = URL(fileURLWithPath: tokenFilePath)
        busy = true; error = nil; message = nil; consent = false
        Task { @MainActor in
            defer { busy = false }
            do {
                _ = try await Task.detached { try GoalongSiteSubmission.send(payload: payload, origin: target, tokenFile: token, privacyRoot: privacyRoot, expectedPrivacyRevision: privacyRevision) }.value
                message = tu("Données reçues par Goalong. Vous pouvez maintenant les consulter et choisir leurs partages sur le site.")
            } catch { self.error = goalongUserMessage(error) }
        }
    }
    /// Confirmation title for removing one stored Santé day.
    static func trashTitle(day key: String) -> String {
        "Retirer les données Santé du \(GoalongUIFormat.day(key: key)) de ce Mac ?"
    }
    static let metricNames = ["steps": "Pas", "walkingRunningMeters": "Distance à pied / course", "cyclingMeters": "Distance à vélo",
        "activeEnergyKcal": "Énergie active", "exerciseSeconds": "Exercice", "standSeconds": "Temps debout", "flights": "Étages montés",
        "sleepSeconds": "Sommeil", "inBedSeconds": "Au lit", "awakeSeconds": "Éveillé", "sleepUnspecifiedSeconds": "Sommeil sans phase",
        "sleepCoreSeconds": "Sommeil essentiel", "sleepDeepSeconds": "Sommeil profond", "sleepREMSeconds": "Sommeil paradoxal",
        "heartRateBPM": "Fréquence cardiaque moyenne", "heartRateMinBPM": "Fréquence minimale observée", "heartRateMaxBPM": "Fréquence maximale observée",
        "restingHeartRateBPM": "Fréquence au repos", "walkingHeartRateBPM": "Fréquence moyenne à la marche", "heartRateVariabilityMS": "Variabilité cardiaque (SDNN)",
        "respiratoryRate": "Fréquence respiratoire", "oxygenPercent": "Oxygène sanguin", "vo2Max": "VO₂ max estimée"]
    /// « 5,25 km »: French decimal comma, always two decimals.
    static func kilometres(_ meters: Double) -> String {
        let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "fr_FR")
        formatter.minimumFractionDigits = 2; formatter.maximumFractionDigits = 2
        return (formatter.string(from: NSNumber(value: meters / 1000)) ?? "—") + " km"
    }
    static func formatted(_ metric: [String: Any]) -> String {
        guard let value = metric["value"] as? Double, let unit = metric["unit"] as? String else { return "Non disponible" }
        if unit == "s" { return duration(value) }
        if unit == "m" { return kilometres(value) }
        let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "fr_FR"); formatter.numberStyle = .decimal; formatter.maximumFractionDigits = 1
        // French units, bound to the number by a no-break space: « 16 resp./min », « 97 % ».
        let shown = unit == "count/min" ? "resp./min" : unit
        return (formatter.string(from: NSNumber(value: value)) ?? "—") + (unit == "count" ? "" : "\u{00A0}\(shown)")
    }
    static func duration(_ seconds: Double) -> String {
        DashboardFormatters.duration(seconds: seconds)
    }
    static let sportNames = ["Running": "Course", "Walking": "Marche", "Cycling": "Vélo", "Swimming": "Natation", "Hiking": "Randonnée", "Yoga": "Yoga",
        "TraditionalStrengthTraining": "Musculation", "FunctionalStrengthTraining": "Renforcement", "Other": "Entraînement",
        "HighIntensityIntervalTraining": "Fractionné (HIIT)", "CoreTraining": "Gainage", "CrossTraining": "Entraînement croisé",
        "Elliptical": "Elliptique", "Rowing": "Aviron", "Dance": "Danse", "SocialDance": "Danse", "Soccer": "Football", "Tennis": "Tennis",
        "Basketball": "Basket", "Pilates": "Pilates", "StairClimbing": "Escaliers", "Stairs": "Escaliers", "Golf": "Golf", "Boxing": "Boxe",
        "Climbing": "Escalade", "Skiing": "Ski", "DownhillSkiing": "Ski alpin", "CrossCountrySkiing": "Ski de fond", "Surfing": "Surf",
        "Badminton": "Badminton", "TableTennis": "Tennis de table", "Volleyball": "Volley-ball", "Cooldown": "Retour au calme",
        "MindAndBody": "Corps et esprit", "Flexibility": "Souplesse", "JumpRope": "Corde à sauter", "Rugby": "Rugby", "Handball": "Handball",
        "MixedCardio": "Cardio mixte", "CardioDance": "Danse cardio", "Barre": "Barre au sol", "Kickboxing": "Kick-boxing",
        "MartialArts": "Arts martiaux", "Snowboarding": "Snowboard", "PaddleSports": "Sports de pagaie", "WaterFitness": "Aquagym",
        "Squash": "Squash", "Gymnastics": "Gymnastique", "SkatingSports": "Patinage", "Hockey": "Hockey"]
    /// A sport the table does not know is named « Entraînement »: the English Apple identifier is never shown.
    static func sport(_ raw: String) -> String {
        sportNames[raw.replacingOccurrences(of: "HKWorkoutActivityType", with: "")] ?? "Entraînement"
    }
}
#endif
