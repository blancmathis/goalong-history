#if os(macOS)
    import LocalHistoryCore
    import SwiftUI

    struct UsageRulesList: View {
        /// Wide enough for « Catégorie seulement » without truncation.
        static let ruleColumnWidth: CGFloat = 176
        /// Height of SharePage's export bar under the list.
        static let exportBarHeight: CGFloat = 56
        let model: DashboardViewModel
        @ObservedObject var settingsStore: DashboardSettingsState
        @ObservedObject var snapshotStore: DashboardSnapshotStore

        init(model: DashboardViewModel, showsDefaultRule: Bool = false, websiteSummaries: [ActivitySiteSummary] = [],
             richContextEnabled: Bool = false, recordingEnabled: Bool = true, isNarrow: Bool = false) {
            self.model = model
            _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
            _snapshotStore = ObservedObject(wrappedValue: model.snapshotStore)
            self.showsDefaultRule = showsDefaultRule
            self.websiteSummaries = websiteSummaries
            self.richContextEnabled = richContextEnabled
            self.recordingEnabled = recordingEnabled
            self.isNarrow = isNarrow
        }
        var showsDefaultRule = false
        var websiteSummaries: [ActivitySiteSummary] = []
        var richContextEnabled = false
        /// When recording is off, an empty list says so instead of « laissez Goalong actif ».
        var recordingEnabled = true
        /// New interface only: the count of gestures goes under the pointer when the page is narrow.
        var isNarrow = false

        @State private var expandedWebsiteIDs = Set<String>()
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var filteredItems: [TrackedUsageItem] {
            let query = settingsStore.usageSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !query.isEmpty else { return snapshotStore.snapshot.trackedUsage }
            return snapshotStore.snapshot.trackedUsage.filter { item in
                if item.searchableText.contains(query) { return true }
                guard item.kind == .website,
                    let summary = websiteSummariesBySubjectID[item.id]
                else { return false }
                let detailText = [
                    summary.host,
                    summary.sourceApplications.joined(separator: " "),
                    summary.pages.map { [$0.title, $0.URL ?? ""].joined(separator: " ") }.joined(separator: " "),
                    summary.interactions.map(\.label).joined(separator: " "),
                    summary.rememberedContext.joined(separator: " "),
                ].joined(separator: " ").lowercased()
                return detailText.contains(query)
            }
        }

        private var applications: [TrackedUsageItem] {
            filteredItems.filter { $0.kind == .application }
        }

        private var websites: [TrackedUsageItem] {
            filteredItems.filter { $0.kind == .website }
        }

        private var websiteSummariesBySubjectID: [String: ActivitySiteSummary] {
            Self.summariesBySubjectID(websiteSummaries)
        }

        /// Two hosts can normalise to the same subject key; the first summary wins instead of trapping.
        static func summariesBySubjectID(_ summaries: [ActivitySiteSummary]) -> [String: ActivitySiteSummary] {
            Dictionary(
                summaries.map { (SharingSubjectKey.website(host: $0.host), $0) },
                uniquingKeysWith: { first, _ in first }
            )
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                // R-87 (R9C-50): no search or default rule over a list that has nothing to filter.
                if !snapshotStore.snapshot.trackedUsage.isEmpty {
                    controls
                }
                if filteredItems.isEmpty {
                    // Read-only state on the page, not in a card; the sentence adds to the title (UI-13B). The thread
                    // alone, on the leading edge like every other empty state (R7, UI-17A, 55: no dashed square).
                    GoalongEmptyState(
                        title: snapshotStore.snapshot.trackedUsage.isEmpty ? "Aucune app ni aucun site observé" : "Aucun résultat",
                        kind: .empty,
                        message: snapshotStore.snapshot.trackedUsage.isEmpty
                            ? (recordingEnabled
                                ? tu("Laissez Goalong actif : les apps et sites apparaîtront au fil de votre activité.")
                                : tu("Activez l’enregistrement pour régler ici ce que chaque partage montre."))
                            : tu("Essayez une autre app, un autre site ou une autre catégorie.")
                    ) { EmptyView() }
                    .padding(.top, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            subjectSection(title: "Sites web", symbol: "globe", items: websites)
                            subjectSection(title: "Applications", symbol: "square.grid.2x2", items: applications)
                        }
                        // The export bar sits under the list, not over it: a small margin is enough (UI-15B, 32/55).
                        .padding(.bottom, 12)
                    }
                    // CUT-55 (55): the export bar cuts the last row; a soft fade says « more below ».
                    // (No `.scrollIndicators(.visible)`: with the overlay scroller style it shows nothing.)
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [LHTheme.pageBackground.opacity(0), LHTheme.pageBackground], startPoint: .top, endPoint: .bottom)
                            .frame(height: 16).allowsHitTesting(false)
                    }
                }
            }
        }

        private var controls: some View {
            HStack(spacing: 12) {
                GoalongSearchField(GoalongNewInterface.current ? "Chercher une app, un site ou une catégorie" : "Rechercher des apps, sites, pages ou catégories", text: $settingsStore.usageSearch)

                if showsDefaultRule {
                    Text("Par défaut")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LHTheme.secondaryText)
                    GoalongMenuPicker(
                        "Règle de partage par défaut",
                        selection: Binding(
                            get: { settingsStore.defaultSharingVisibility },
                            set: model.setDefaultSharingVisibility
                        ),
                        options: SharingVisibility.allCases.map { ($0, $0.title) }
                    )
                    .frame(width: UsageRulesList.ruleColumnWidth, alignment: .leading)
                }

                Text(FrenchCount.count(filteredItems.count, "élément", "éléments"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LHTheme.secondaryText)
                    .frame(minWidth: 58, alignment: .trailing)
            }
        }

        @ViewBuilder
        private func subjectSection(title: String, symbol: String, items: [TrackedUsageItem]) -> some View {
            if !items.isEmpty, GoalongNewInterface.current {
                plainSection(title: title, items: items)
            } else if !items.isEmpty {
                LHCard(padding: 0) {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Label(title, systemImage: symbol)
                                .font(.system(size: 13, weight: .semibold))
                            GoalongRuleCount(items.count)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                            Spacer()
                            Text("Temps observé")
                                .help("Temps au premier plan estimé d’après les observations. Les périodes non observées ne sont jamais comblées au-delà de 75 secondes.")
                                .frame(width: 96, alignment: .trailing)
                            // A count of minutes, not a duration: it may pass the time observed.
                            Text("Minutes avec un geste")
                                .help(tu("Nombre de minutes où vous avez cliqué, tapé ou fait défiler. Une minute compte dès le premier geste : ce nombre peut dépasser le temps observé."))
                                .frame(width: 152, alignment: .trailing)
                            Text("Règle de partage")
                                .frame(width: UsageRulesList.ruleColumnWidth, alignment: .trailing)
                            // Same trailing column in both sections so the rule pickers line up.
                            Text(title == "Sites web" && !websiteSummaries.isEmpty ? "Détails" : "")
                                .frame(width: 46, alignment: .trailing)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(0.35)
                        .foregroundStyle(LHTheme.secondaryText)
                        .padding(.horizontal, 14)
                        .frame(height: 40)

                        Divider()

                        // UI-15B (32/55): what all the sites share is said once here, not on every row.
                        let sharedApp = title == "Sites web" ? Self.sharedAppName(items, summaries: websiteSummariesBySubjectID) : nil
                        if title == "Sites web", let note = Self.websiteNote(items, sharedApp: sharedApp) {
                            Text(note)
                                .font(.system(size: 12))
                                .foregroundStyle(LHTheme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                            Divider()
                        }

                        rows(items, sharedApp: sharedApp)
                    }
                }
            }
        }

        @ViewBuilder private func rows(_ items: [TrackedUsageItem], sharedApp: String?) -> some View {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            let isExpanded = expandedWebsiteIDs.contains(item.id)
                            UsageSubjectRow(
                                model: model,
                                item: item,
                                websiteSummary: websiteSummariesBySubjectID[item.id],
                                expanded: isExpanded,
                                richContextEnabled: richContextEnabled,
                                onToggleExpanded: {
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                        if isExpanded {
                                            expandedWebsiteIDs.remove(item.id)
                                        } else {
                                            expandedWebsiteIDs.insert(item.id)
                                        }
                                    }
                                },
                                sharedAppName: sharedApp,
                                showsGestures: !isNarrow
                            )
                            if index < items.count - 1 {
                                if GoalongNewInterface.current { HomeLine().padding(.leading, 58) } else { Divider().padding(.leading, 58) }
                            }
                        }
        }

        /// The new interface: the title above the frame, then the names of the columns and the rows.
        private func plainSection(title: String, items: [TrackedUsageItem]) -> some View {
            let sites = title == "Sites web"
            let sharedApp = sites ? Self.sharedAppName(items, summaries: websiteSummariesBySubjectID) : nil
            return VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(title).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                    Text("\(items.count)").homeText(12, HomeTheme.muted).monospacedDigit()
                    // Said once here, not on every row. The limit of the older entries is behind the « i » of the page.
                    if let sharedApp { Text("Vus dans \(sharedApp)").homeText(12, HomeTheme.muted).lineLimit(1) }
                }
                SourceLines {
                    HStack(spacing: 12) {
                        Spacer(minLength: 0)
                        Text("Temps").frame(width: 96, alignment: .trailing)
                            .help("Temps au premier plan, estimé. Goalong ne remplit pas les moments qu’il n’a pas vus.")
                        if !isNarrow {
                            Text("Minutes avec un geste").frame(width: 152, alignment: .trailing)
                                .help("Minutes où tu as cliqué, tapé ou fait défiler. Une minute compte dès le premier geste : ce nombre peut dépasser le temps.")
                        }
                        Text("Dans le fichier").frame(width: UsageRulesList.ruleColumnWidth, alignment: .leading)
                        Color.clear.frame(width: 46, height: 1)
                    }
                    .homeText(12, HomeTheme.muted).padding(.horizontal, 14).frame(height: 36)
                    HomeLine()
                    rows(items, sharedApp: sharedApp)
                }
                .background(HomeTheme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }

        /// The app every site without details was seen in, when there is one for all of them.
        static func sharedAppName(_ items: [TrackedUsageItem], summaries: [String: ActivitySiteSummary]) -> String? {
            let plain = items.filter { summaries[$0.id] == nil }
            guard plain.count > 1, plain.count == items.count else { return nil }
            let names = Set(plain.map(\.appName))
            guard names.count == 1, let name = names.first ?? nil else { return nil }
            return name
        }

        /// One sentence for the sites section: where they were seen, and the older entries' limit.
        static func websiteNote(_ items: [TrackedUsageItem], sharedApp: String?) -> String? {
            var sentences: [String] = []
            if let sharedApp { sentences.append("Sites vus dans \(sharedApp).") }
            let older = items.filter { !$0.identityProofAvailable }.count
            if older == items.count, older > 0 {
                sentences.append("Pour ces sites, les entrées plus anciennes n’indiquent que la catégorie.")
            } else if older > 0 {
                sentences.append("Pour certains sites, les entrées plus anciennes n’indiquent que la catégorie.")
            }
            return sentences.isEmpty ? nil : sentences.joined(separator: " ")
        }
    }

    private struct UsageSubjectRow: View {
        let model: DashboardViewModel
        @ObservedObject var settingsStore: DashboardSettingsState

        init(model: DashboardViewModel, item: TrackedUsageItem, websiteSummary: ActivitySiteSummary?, expanded: Bool,
            richContextEnabled: Bool, onToggleExpanded: @escaping () -> Void, sharedAppName: String? = nil, showsGestures: Bool = true) {
            self.model = model
            _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
            self.item = item
            self.websiteSummary = websiteSummary
            self.expanded = expanded
            self.richContextEnabled = richContextEnabled
            self.onToggleExpanded = onToggleExpanded
            self.sharedAppName = sharedAppName
            self.showsGestures = showsGestures
        }
        let item: TrackedUsageItem
        let websiteSummary: ActivitySiteSummary?
        let expanded: Bool
        let richContextEnabled: Bool
        let onToggleExpanded: () -> Void
        /// Set when the section already says which app showed every site.
        var sharedAppName: String? = nil
        var showsGestures = true

        var body: some View {
            VStack(spacing: 0) {
                summaryRow
                if item.kind == .website, expanded, websiteSummary != nil {
                    Divider().padding(.leading, 58)
                    websiteDetail
                        .padding(.leading, 58)
                        .padding(.trailing, 14)
                        .padding(.bottom, 14)
                }
            }
        }

        private var summaryRow: some View {
            HStack(spacing: 12) {
                if item.kind == .application {
                    AppIconView(bundleIdentifier: item.bundleIdentifier, appName: item.name, size: 32)
                } else {
                    WebsiteIconView(host: item.host ?? item.name, size: 32).accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(item.name)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        CategoryBadge(category: item.category)
                        if let host = item.host, settingsStore.isDomainExcludedFromCapture(host) {
                            StatusPill(
                                title: "Détails futurs exclus",
                                kind: .unavailable,
                                symbol: "eye.slash.fill",
                                tint: LHTheme.privateTint
                            )
                            .scaleEffect(0.82, anchor: .leading)
                        }
                    }
                    if !secondaryLabel.isEmpty {
                        Text(secondaryLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(DashboardFormatters.duration(seconds: item.foregroundSeconds))
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 96, alignment: .trailing)

                if showsGestures {
                    Text(item.activeMinutes == 0 ? "—" : GoalongUIFormat.number(item.activeMinutes))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LHTheme.secondaryText)
                        .frame(width: 152, alignment: .trailing)
                        .accessibilityLabel(item.activeMinutes == 0 ? "Aucun geste" : "\(FrenchCount.count(item.activeMinutes, "minute", "minutes")) avec un geste")
                }

                // Same Goalong menu as « Par défaut », in both themes (UI-13B).
                GoalongMenuPicker(
                    "Visibilité de \(item.name)",
                    selection: Binding(
                        get: { settingsStore.sharingVisibility(for: item.id) },
                        set: { model.setSharingVisibility($0, for: item.id) }
                    ),
                    options: SharingVisibility.allCases.map { ($0, $0.title) }
                )
                .frame(width: UsageRulesList.ruleColumnWidth)

                if item.kind == .website {
                    HStack(spacing: 5) {
                        siteActionsMenu
                        // Without an analysis summary there is nothing to show, so no expand control.
                        if websiteSummary != nil {
                            Button(action: onToggleExpanded) {
                                Image(systemName: "chevron.right").rotationEffect(.degrees(expanded ? 90 : 0))
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .help(expanded ? "Masquer les détails du site" : "Afficher chaque page et interaction observée")
                            .accessibilityLabel(expanded ? "Masquer les détails" : "Afficher les détails")
                        }
                    }
                    .frame(width: 46, alignment: .trailing)
                } else {
                    Color.clear.frame(width: 46, height: 1)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
            .help(identityHelp)
        }

        private var siteActionsMenu: some View {
            Menu {
                if let host = item.host {
                    Button("Masquer dans tous les partages") {
                        model.hideWebsiteInEveryShare(host)
                    }
                    Button("Partager seulement la catégorie") {
                        model.setSharingVisibility(.categoryOnly, for: item.id)
                    }
                    Button("Afficher le nom du site dans les partages") {
                        model.setSharingVisibility(.identity, for: item.id)
                    }
                    Divider()
                    if let parent = settingsStore.excludingParentDomain(for: host) {
                        Button("Exclu par la règle « \(parent) » (Réglages)") {}
                            .disabled(true)
                    } else if settingsStore.isDomainExcludedFromCapture(host) {
                        Button("Autoriser de nouveau les détails") {
                            model.setDomainCaptureEnabled(true, host: host)
                        }
                    } else {
                        Button("Exclure tous les détails futurs", role: .destructive) {
                            model.setDomainCaptureEnabled(false, host: host)
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 19, height: 22)
            }
            .menuStyle(.borderlessButton)
            // A repeated side action: secondary ink, no lime and no extra chevron (UI-13B).
            .menuIndicator(.hidden)
            .tint(LHTheme.secondaryText)
            .foregroundStyle(LHTheme.secondaryText)
            .fixedSize()
            .help("Règles permanentes du site")
            .accessibilityLabel("Règles du site")
        }

        @ViewBuilder
        private var websiteDetail: some View {
            if let detail = websiteSummary {
                VStack(alignment: .leading, spacing: 14) {
                    websiteControls(detail)
                    metrics(detail)
                    pagesSection(detail)
                    clicksSection(detail)
                    otherActionsSection(detail)
                    rememberedContextSection(detail)
                }
                .padding(.top, 13)
            } else {
                HStack(spacing: 9) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(LHTheme.secondaryText)
                    Text("Les pages et interactions détaillées proviennent de l’analyse de la journée.")
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                    Spacer()
                }
                .padding(.top, 12)
            }
        }

        private func websiteControls(_ detail: ActivitySiteSummary) -> some View {
            HStack(spacing: 14) {
                if let host = item.host {
                    let parent = settingsStore.excludingParentDomain(for: host)
                    Toggle(
                        isOn: Binding(
                            get: { !settingsStore.isDomainExcludedFromCapture(host) },
                            set: { model.setDomainCaptureEnabled($0, host: host) }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mémoriser les détails futurs du site")
                                .font(.system(size: 12, weight: .semibold))
                            Text(parent.map { name in tu(name) { "Exclu par la règle « \($0) » : modifiez-la dans Réglages." } }
                                ?? tu("Désactivez pour ne garder désormais qu’une période privée pour ce domaine."))
                                .font(.system(size: 12))
                                .foregroundStyle(LHTheme.secondaryText)
                        }
                    }
                    .toggleStyle(.goalongSwitch)
                    .disabled(parent != nil)
                }

                Spacer()

                if richContextEnabled {
                    Label(
                        "\(detail.semanticSnapshotCount) instantané\(detail.semanticSnapshotCount > 1 ? "s" : "") de texte visible",
                        systemImage: "text.badge.checkmark"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(detail.semanticSnapshotCount > 0 ? LHTheme.success : Color.secondary)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }

        private func metrics(_ detail: ActivitySiteSummary) -> some View {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 125), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                websiteMetric("Pages", value: "\(detail.pageCount)", symbol: "doc.on.doc")
                websiteMetric("Clics", value: "\(detail.clickCount)", symbol: "cursorarrow.click")
                websiteMetric("Séquences de frappe", value: "\(detail.typingBurstCount)", symbol: "keyboard")
                websiteMetric("Défilements", value: "\(detail.scrollBurstCount)", symbol: "scroll")
                websiteMetric("Mémorisés", value: "\(detail.rememberedContext.count)", symbol: "brain.head.profile")
                websiteMetric(
                    "Observé dans",
                    value: detail.sourceApplications.isEmpty
                        ? "Conteneur web"
                        : detail.sourceApplications.joined(separator: ", "),
                    symbol: "macwindow"
                )
            }
        }

        private func websiteMetric(_ title: String, value: String, symbol: String) -> some View {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LHTheme.secondaryText)
                    .frame(width: 18, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(value)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(2)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color.primary.opacity(0.027), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }

        private func pagesSection(_ detail: ActivitySiteSummary) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                detailHeading(
                    "Toutes les pages observées",
                    subtitle: detail.pagesTruncated
                        ? "Le cache d’analyse est tronqué ; les événements d’origine restent disponibles."
                        : "Les visites répétées d’une même adresse sont regroupées."
                )
                if detail.pages.isEmpty {
                    compactDetailEmpty("Aucune adresse de page n’a été fournie par ce contenu web.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(detail.pages) { page in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(LHTheme.teal)
                                    .frame(width: 22, height: 22)
                                    .background(LHTheme.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(page.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let URL = page.URL {
                                        Text(URL)
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundStyle(LHTheme.secondaryText)
                                            .lineLimit(2)
                                            .textSelection(.enabled)
                                    }
                                    HStack(spacing: 8) {
                                        Text(DashboardFormatters.duration(seconds: TimeInterval(page.activeSeconds)))
                                        Text("\(page.clickCount) click\(page.clickCount == 1 ? "" : "s")")
                                        Text("\(page.semanticSnapshotCount) memory snapshot\(page.semanticSnapshotCount == 1 ? "" : "s")")
                                        Text(
                                            "\(GoalongUIFormat.time(page.firstSeen))–\(GoalongUIFormat.time(page.lastSeen))"
                                        )
                                    }
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                }
                                Spacer()
                            }
                            .padding(9)
                            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
            }
        }

        private func clicksSection(_ detail: ActivitySiteSummary) -> some View {
            let clicks = detail.interactions.filter { $0.kind == .click }
            return VStack(alignment: .leading, spacing: 8) {
                detailHeading(
                    "Tous les clics",
                    subtitle:
                        "Les clics identiques sur une même page sont regroupés avec leur nombre ; les clics sans libellé gardent leur position."
                )
                if clicks.isEmpty {
                    compactDetailEmpty("Aucun clic observé sur ce site ce jour-là.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(clicks) { interaction in
                            WebsiteInteractionRow(interaction: interaction)
                        }
                    }
                    if detail.interactionsTruncated {
                        Label(
                            "L’analyse compacte a atteint sa limite ; les événements scellés contiennent les autres clics.",
                            systemImage: "ellipsis.circle"
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                    }
                }
            }
        }


        private func otherActionsSection(_ detail: ActivitySiteSummary) -> some View {
            let actions = detail.interactions.filter { $0.kind != .click }
            return VStack(alignment: .leading, spacing: 8) {
                detailHeading(
                    "Autres activités web observées",
                    subtitle:
                        "La saisie n’est représentée que par des nombres et des durées ; les caractères ne sont jamais reconstitués."
                )
                if actions.isEmpty {
                    compactDetailEmpty("Aucune frappe, aucun défilement ni raccourci observé sur ce site.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(actions) { interaction in
                            WebsiteInteractionRow(interaction: interaction)
                        }
                    }
                }
            }
        }

        private func rememberedContextSection(_ detail: ActivitySiteSummary) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                detailHeading(
                    "Contexte visible mémorisé",
                    subtitle:
                        "Avec le texte affiché activé, le texte des pages et les discussions sont conservés localement, masqués si besoin, dédoublonnés et scellés."
                )
                if !richContextEnabled {
                    compactDetailEmpty("Texte affiché désactivé : adresses, titres et clics restent disponibles, mais les discussions visibles ne sont pas mémorisées.")
                } else if detail.rememberedContext.isEmpty {
                    compactDetailEmpty("Aucun texte visible n’a encore été lu pour ce site.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(detail.rememberedContext.enumerated()), id: \.offset) { _, text in
                            Text(text)
                                .font(.system(size: 12))
                                .foregroundStyle(LHTheme.secondaryText)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(9)
                                .background(
                                    LHTheme.privateTint.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                        }
                    }
                    if detail.rememberedContextTruncated {
                        Label(
                            "Les événements scellés contiennent plus de contexte que ce résumé.",
                            systemImage: "ellipsis.circle"
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                    }
                }
            }
        }

        private func detailHeading(_ title: String, subtitle: String) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        private func compactDetailEmpty(_ message: String) -> some View {
            HStack(spacing: 8) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.tertiary)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(LHTheme.secondaryText)
                Spacer()
            }
            .padding(9)
            .background(Color.primary.opacity(0.022), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }

        private var secondaryLabel: String {
            if item.kind == .website {
                var parts: [String] = []
                if let detail = websiteSummary {
                    parts.append("\(detail.pageCount) page\(detail.pageCount > 1 ? "s" : "")")
                    parts.append("\(detail.clickCount) clic\(detail.clickCount > 1 ? "s" : "")")
                    if detail.semanticSnapshotCount > 0 {
                        parts.append("\(detail.semanticSnapshotCount) instantané\(detail.semanticSnapshotCount > 1 ? "s" : "") mémorisé\(detail.semanticSnapshotCount > 1 ? "s" : "")")
                    }
                    if !detail.sourceApplications.isEmpty {
                        parts.append("via \(detail.sourceApplications.joined(separator: ", "))")
                    }
                } else if let appName = item.appName {
                    if sharedAppName == nil { parts.append("Vu dans \(appName)") }
                } else {
                    parts.append("Contexte web observé")
                }
                // The older entries' limit is said once, at the head of the section (UI-15B, 32/55).
                return parts.joined(separator: ", ")
            }
            // R-87 (R9C-48): the same « Application observée sur ce Mac » on every row was noise; the section
            // title already says « Applications ». No bundle identifier either (UI-11C, screen 55).
            return ""
        }

        private var identityHelp: String {
            if item.kind == .website, !item.identityProofAvailable {
                return "Certaines entrées sont antérieures aux preuves par site : elles ne partagent que la catégorie plutôt que l’adresse complète."
            }
            return settingsStore.sharingVisibility(for: item.id).subtitle
        }
    }

    private struct WebsiteInteractionRow: View {
        let interaction: ActivityWebInteractionSummary

        private var symbol: String {
            switch interaction.kind {
            case .click: return "cursorarrow.click"
            case .typing: return "keyboard"
            case .scroll: return "scroll"
            case .shortcut: return "command"
            }
        }

        private var tint: Color {
            switch interaction.kind {
            case .click: return LHTheme.warning
            case .typing: return LHTheme.accent
            case .scroll: return LHTheme.teal
            case .shortcut: return LHTheme.privateTint
            }
        }

        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22, height: 22)
                    .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(interaction.label)
                            .font(.system(size: 12, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if interaction.count > 1 {
                            Text("×\(interaction.count)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(tint.opacity(0.1), in: Capsule())
                        }
                    }
                    if let pageTitle = interaction.pageTitle {
                        Text(pageTitle)
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                            .lineLimit(2)
                    }
                    HStack(spacing: 8) {
                        Text(GoalongUIFormat.time(interaction.firstSeen))
                        if interaction.lastSeen > interaction.firstSeen {
                            Text("dernière fois à \(GoalongUIFormat.time(interaction.lastSeen))")
                        }
                        if let role = interaction.role { Text(role) }
                        if let detail = interaction.detail { Text(detail) }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .padding(9)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }
#endif
