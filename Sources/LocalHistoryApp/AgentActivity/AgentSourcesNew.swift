#if os(macOS)
import AgentActivity
import LocalHistoryCore
import SwiftUI

/// « Conversations » of the new interface, opened from Sources: what is read, the folders, the day's conversations.
/// Same actions as the page before it (`classicContent`), fewer words.
extension AgentActivityPage {
    private var isOn: Bool { consents.isEnabled(.aiConversations) }

    func sourcesContent(_ layout: HomeLayout) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            sourcesHeader
            sourcesSwitch
            if isOn {
                sourcesDay
                sourcesSignals
                sourcesFolders
                sourcesList
                sourcesStorage
            } else {
                Text("Rien n’est lu. Ce que Goalong a déjà noté reste sur ce Mac.").homeText(13, HomeTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: HomeLayout.column, alignment: .leading)
        .padding(.horizontal, layout.margin).padding(.top, layout.top).padding(.bottom, 50)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("conversations-source-page")
    }

    private var sourcesHeader: some View {
        HStack(spacing: 10) {
            Text("Conversations IA").homeText(26, .medium, tracking: -0.6, HomeTheme.strong).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if isOn {
                DateSelectionControl(date: agents.selectedDay, onChange: selectDay)
                Button(agents.isScanning ? "Lecture…" : "Relire maintenant") { agents.scanNow(forceFullDiscovery: true, analyzeSelectedDay: true) }
                    .buttonStyle(HomeSecondaryButtonStyle()).disabled(agents.isScanning)
            }
        }
        .frame(height: HomeLayout.titleHeight)
    }

    private var sourcesSwitch: some View {
        card {
            SourceActivationToggle(capability: .aiConversations) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Lire mes conversations avec les IA").homeText(13, .medium, HomeTheme.ink)
                    Text("Goalong les lit là où elles sont. Il ne les copie jamais.").homeText(12, HomeTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    /// A frame of lines, on the ground of a card.
    private func card<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        SourceLines(content: content).background(HomeTheme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func part<Content: View, Actions: View>(_ title: String, note: String? = nil, @ViewBuilder actions: () -> Actions,
                                                    @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                    if let note { Text(note).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                actions()
            }
            content()
        }
        .padding(.top, 8)
    }

    // MARK: The day

    /// « Vendredi 23 octobre : 5 conversations, 49 demandes et réponses. » Only what there is.
    private var daySentence: String {
        let name = DashboardFormatters.dayTitle.string(from: agents.selectedDay), day = name.prefix(1).uppercased() + name.dropFirst()
        let seen = agents.overview
        guard seen.sessionCount > 0 else { return day }
        var parts = [GoalongUIFormat.count(Int(seen.sessionCount), "conversation")]
        if seen.messageCount > 0 { parts.append(GoalongUIFormat.count(Int(seen.messageCount), "demande ou réponse", plural: "demandes et réponses")) }
        if seen.toolCallCount > 0 { parts.append(GoalongUIFormat.count(Int(seen.toolCallCount), "outil utilisé", plural: "outils utilisés")) }
        return "\(day) : \(parts.joined(separator: ", "))."
    }

    /// The reading is not wrong, but it is not whole yet.
    private var partialReading: String? {
        switch sourceHealth {
        case .analysisPending: return "Goalong n’a pas encore tout lu. « Relire maintenant » continue la lecture."
        case .capacityLimited: return "Un dossier est très gros. Goalong lit d’abord les conversations récentes."
        case .ready, .gone, .invalidIndex, .readFailures: return nil
        }
    }

    /// The hour on the day shown; the date when the file changed another day.
    private func moment(_ date: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: agents.selectedDay) ? GoalongUIFormat.time(date) : DashboardFormatters.fullTimestamp.string(from: date)
    }

    private var sourcesDay: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(daySentence).homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
                if agents.isScanning { ProgressView().controlSize(.small) }
            }
            if sourceHealth.hasReadFailure, !agents.isScanning {
                // Never « aucune conversation » alone when a folder could not be read.
                VStack(alignment: .leading, spacing: 3) {
                    Text("Goalong n’a pas pu tout lire. Essaie « Relire maintenant », ou vérifie ces dossiers. Tes conversations n’ont pas changé.")
                        .homeText(12, .medium, HomeTheme.error)
                    ForEach(Array(Self.failedSourceLines(AgentConversationSourceHealth.problems(agents.lastScanResult.failures)).enumerated()), id: \.offset) { _, line in
                        Text(line).homeText(12, HomeTheme.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("conversations-source-problem")
            } else if let partial = partialReading, !agents.isScanning {
                Text(partial).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if agents.overview.errorCount > 0 {
                Text(GoalongUIFormat.count(Int(agents.overview.errorCount), "action de l’IA a échoué", plural: "actions de l’IA ont échoué") + ".")
                    .homeText(12, HomeTheme.muted)
            }
            if agents.lastScanResult.capacityLimitedFolderCount > 0 {
                Text("Un dossier est très grand : Goalong en garde seulement le plus récent.").homeText(12, HomeTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Told at once

    private var sourcesSignals: some View {
        part("Prévenir Goalong tout de suite", note: "Facultatif. Sans cela, Goalong regarde tes dossiers de temps en temps.") {
            Button("Voir les fichiers") { agents.openSignalsFolder() }.buttonStyle(HomeSecondaryButtonStyle())
                .help("Ouvrir le dossier des signaux reçus")
        } content: {
            card {
                ForEach(Array(AgentIntegrationKind.allCases.enumerated()), id: \.offset) { index, kind in
                    if index > 0 { HomeLine() }
                    signalRow(kind)
                }
            }
        }
    }

    private func signalRow(_ kind: AgentIntegrationKind) -> some View {
        let status = agents.status(for: kind), isElsewhere = !status.isInstalled && status.otherExecutablePath != nil
        return HStack(spacing: 12) {
            providerIcon(kind.provider)
            VStack(alignment: .leading, spacing: 3) {
                Text(kind.frenchName).homeText(13, .medium, HomeTheme.ink).help(configurationPathLabel(status.configurationPath))
                Text(status.isInstalled ? "Prévient Goalong tout de suite"
                     : !isElsewhere ? "Regardé de temps en temps"
                     : status.otherExecutableExists ? "Réglé pour une autre copie de Goalong" : "Ne marche plus : l’autre copie de Goalong a disparu")
                    .homeText(12, isElsewhere ? HomeTheme.error : HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
                    .help(status.otherExecutablePath ?? "")
                if kind.provider == .codex {
                    let folders = agents.configuration.watchedFolders.filter { $0.provider == .codex && !$0.isManaged }
                    Text(AgentActivityCodexFolder.label(found: !folders.isEmpty, enabled: folders.contains { $0.isEnabled }))
                        .homeText(12, HomeTheme.muted)
                }
            }
            Spacer(minLength: 12)
            if status.isInstalled {
                Button("Arrêter") { agents.uninstallIntegration(kind) }.buttonStyle(HomeSecondaryButtonStyle())
                    .accessibilityLabel("\(kind.frenchName) : ne plus prévenir Goalong")
            } else if isElsewhere {
                Button("Retirer") { agents.uninstallIntegration(kind) }.buttonStyle(HomeSecondaryButtonStyle())
                    .accessibilityLabel("Retirer \(kind.frenchName)")
                Button("Régler ici") { agents.installIntegration(kind) }.buttonStyle(HomeSecondaryButtonStyle())
                    .help("Régler pour cette copie de Goalong").accessibilityLabel("Régler \(kind.frenchName) pour cette copie de Goalong")
            } else {
                Button("Activer") { agents.installIntegration(kind) }.buttonStyle(HomeSecondaryButtonStyle())
                    .accessibilityLabel("\(kind.frenchName) : prévenir Goalong tout de suite")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        // Goalong Dev: the hooks are shared with the installed Goalong (read-only here).
        .disabled(!agents.allowsHookChanges)
    }

    // MARK: Folders

    private var sourcesFolders: some View {
        part("Dossiers", note: "Codex, Claude Code et OpenCode sont déjà lus. Ajoute un dossier pour un autre outil.") {
            Button("Chercher") { agents.detectCommonSources() }.buttonStyle(HomeSecondaryButtonStyle())
                .help("Chercher les dossiers habituels des outils")
            Button("+ Ajouter un dossier") { agents.chooseFolder() }.buttonStyle(HomeSecondaryButtonStyle())
        } content: {
            if !agents.userWatchedFolders.isEmpty {
                card {
                    ForEach(Array(agents.userWatchedFolders.enumerated()), id: \.element.id) { index, folder in
                        if index > 0 { HomeLine() }
                        folderLine(folder)
                    }
                }
            }
        }
    }

    private func folderLine(_ folder: AgentWatchedFolder) -> some View {
        HStack(spacing: 12) {
            providerIcon(folder.provider)
            VStack(alignment: .leading, spacing: 3) {
                Text(folder.displayName).homeText(13, .medium, HomeTheme.ink).lineLimit(1)
                Text(configurationPathLabel(folder.path)).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.middle)
                    .help("\(folder.path)\n\(folder.captureMode.frenchName)")
            }
            Spacer(minLength: 12)
            Toggle("Lire ce dossier", isOn: Binding(get: { folder.isEnabled }, set: { agents.setFolderEnabled($0, id: folder.id) }))
                .toggleStyle(.goalongSwitchInline).controlSize(.small).labelsHidden()
                .accessibilityLabel("Lire le dossier \(folder.displayName)")
            Menu {
                Button("Ouvrir le dossier") { agents.openFolder(folder) }
                Button("Modifier…") { editingFolder = folder }
                Divider()
                Button("Retirer de Goalong", role: .destructive) { agents.removeFolder(id: folder.id) }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(HomeIconButtonStyle()).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Actions pour \(folder.displayName)")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: The conversations of the day

    private var sourcesList: some View {
        let captures = filteredCaptures, filtered = !search.isEmpty || providerFilter != nil
        return part("Ce jour-là") {
            if availableProviders.count > 1 {
                GoalongMenuPicker("Outil", selection: $providerFilter, options: providerOptions).fixedSize()
            }
        } content: {
            if !agents.overview.captures.isEmpty { GoalongSearchField("Chercher une conversation, un fichier, un outil", text: $search) }
            if captures.isEmpty {
                HStack(spacing: 10) {
                    Text(agents.isScanning ? "Lecture des conversations…" : filtered ? "Aucune conversation trouvée."
                         : sourceHealth.hasReadFailure ? "Aucune conversation lue ce jour-là." : "Aucune conversation ce jour-là.")
                        .homeText(13, HomeTheme.muted)
                    if filtered, !agents.isScanning {
                        Button("Tout afficher") { search = ""; providerFilter = nil }.buttonStyle(HomeLinkButtonStyle())
                    }
                }
            } else {
                card {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(captures.prefix(120).enumerated()), id: \.element.id) { index, record in
                            if index > 0 { HomeLine() }
                            conversationLine(record)
                        }
                    }
                }
                if captures.count > 120 { Text("Les 120 plus récentes sont affichées.").homeText(12, HomeTheme.muted) }
            }
        }
    }

    private func conversationLine(_ record: AgentCaptureRecord) -> some View {
        let tools = Int(record.summary.toolCallCount), title = record.summary.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // « 0 outil » and « Disponible » say nothing: only what is there, or wrong.
        let facts = [record.provider.frenchName, GoalongUIFormat.count(Int(record.summary.messageCount), "message"),
                     tools > 0 ? GoalongUIFormat.count(tools, "outil") : nil, formatBytes(record.byteCount),
                     record.availability == .available ? nil : record.availability.frenchName].compactMap { $0 }
        let details = [record.summary.excerpt ?? "", "\(record.watchedFolderName), \(record.relativePath)"].filter { !$0.isEmpty }
        return HStack(spacing: 12) {
            providerIcon(record.provider)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.isEmpty ? URL(fileURLWithPath: record.relativePath).lastPathComponent : title)
                    .homeText(13, .medium, HomeTheme.ink).lineLimit(1)
                Text(facts.joined(separator: " · ")).homeText(12, HomeTheme.muted).lineLimit(1)
            }
            .help(details.joined(separator: "\n"))
            Spacer(minLength: 12)
            Text(moment(record.sourceModifiedAt ?? record.capturedAt))
                .homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize()
            Menu {
                Button("Voir le fichier") { agents.openOriginal(record) }
                Button("Vérifier que le fichier n’a pas changé") { agents.verify(record) }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(HomeIconButtonStyle()).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Plus d’actions")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: What is kept

    private var sourcesStorage: some View {
        part("Ce que Goalong garde", note: "Une courte fiche par conversation, jamais son contenu.") {
            Button("Ouvrir le dossier") { agents.openRootFolder() }.buttonStyle(HomeSecondaryButtonStyle())
        } content: {
            card {
                SourceLineText(title: "Place prise sur ce Mac", value: formatBytes(agents.storageBytes))
                HomeLine()
                SourceLineText(title: "Dont la liste des fiches", value: formatBytes(agents.overview.indexBytes))
                HomeLine()
                SourceLineText(title: "Taille des conversations de ce jour", value: formatBytes(agents.overview.sourceBytes))
            }
            GoalongDisclosureGroup("En savoir plus") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Self.kept, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                    ForEach(AgentIntegrationKind.allCases) { kind in
                        Text("\(kind.frenchName) : \(configurationPathLabel(agents.status(for: kind).configurationPath))").textSelection(.enabled)
                    }
                }
                .homeText(12, HomeTheme.muted).padding(.top, 8)
            }
            .font(.system(size: 12))
        }
    }

    private static let kept = [
        "Une fiche garde l’outil, l’endroit du fichier, les heures, la taille et une empreinte du fichier.",
        "Quand une conversation change, sa fiche est remplacée.",
        "Un fichier disparu ou illisible reste noté comme tel.",
        "Un outil qui prévient Goalong envoie un signal, jamais le contenu.",
        "Goalong cherche partout de temps en temps. Entre-temps, il suit les fichiers qu’il connaît.",
        "Codex est lu dans ~/.codex. « Prévenir Goalong tout de suite » change seulement ces fichiers de réglages :",
    ]
}
#endif
