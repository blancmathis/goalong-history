// THESIS: Activity turns three evidence streams into one inspectable day, without hiding coverage or becoming a second history vault.
// OWN-WORLD: Goalong's restrained native macOS surfaces, green evidence accent, compact rounded controls, and horizontal data bars.
// STORY: Choose a day, inspect the measured shape of it, then read or regenerate the five-line assessment.
// FIRST VIEWPORT: Day controls lead into the score and five-line report; source-backed statistics follow immediately below.
// FORM: A precisely specified operational dashboard extension inside Goalong's existing visual system; no new identity.

#if os(macOS)
    import LocalHistoryCore
    import SwiftUI

    struct ChatGPTRecapPage: View {
        let model: DashboardViewModel
        @ObservedObject var deviceStore: DashboardDeviceState
        @ObservedObject var navigationStore: DashboardNavigation
        @ObservedObject private var recapRuntime: ChatGPTRecapRuntime
        @ObservedObject private var consents = GoalongCapabilityConsentStore.shared

        /// Gallery only: a runtime with its sources replaced, shown inside the real window (UI-13C, screen 34).
        nonisolated(unsafe) static var galleryRuntime: ChatGPTRecapRuntime?

        /// `runtime` is the app's own; the gallery passes one with its sources replaced.
        init(model: DashboardViewModel, runtime: ChatGPTRecapRuntime? = nil) {
            self.model = model
            _deviceStore = ObservedObject(wrappedValue: model.deviceStore)
            _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
            _recapRuntime = ObservedObject(wrappedValue: runtime ?? Self.galleryRuntime ?? .shared)
        }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header

                    if recapRuntime.isGenerating, !recapRuntime.isGeneratingSelectedDay,
                        let generatingDay = recapRuntime.generatingDay
                    {
                        Text("Analyse du \(GoalongUIFormat.day(generatingDay)) en cours")
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                    }

                    reportCard

                    if let proof = recapRuntime.recap?.proof {
                        proofCard(proof, report: recapRuntime.proofReport)
                    }

                    // A failed read of the sources comes before the ChatGPT card: it is what blocks the day (UI-17C, 34).
                    if readErrorLeads {
                        emptyDataCard
                    }

                    // One ChatGPT card, one action: the connection card replaces the data card until connected.
                    // The report is this page's focus, so it comes first (UI-13C, screen 34); the update button stays secondary.
                    if consents.isEnabled(.chatGPTAnalysis), !isConnected {
                        ChatGPTAccountConnectionCard(runtime: recapRuntime, updateIsPrimary: false)
                    } else {
                        analysisConsentCard
                    }

                    if consents.isEnabled(.chatGPTAnalysis), let overview = recapRuntime.dayOverview {
                        metricsBand(overview)
                        HStack(alignment: .top, spacing: 14) {
                            usagePanel(
                                title: "Applications de l’ordinateur",
                                subtitle: "Apps au premier plan",
                                symbol: "macbook",
                                values: overview.computerApplications,
                                emptyMessage: "Aucune activité d’application disponible."
                            )
                            usagePanel(
                                title: "Appareils Apple",
                                subtitle: "Les totaux Temps d’écran peuvent se chevaucher entre appareils.",
                                symbol: "macbook.and.iphone",
                                values: overview.screenTimeDevices,
                                emptyMessage: "Aucun appareil Temps d’écran disponible."
                            )
                        }
                        .frame(maxWidth: .infinity, alignment: .top)

                        agentCollaborationCard(overview)
                        coverageCard(overview)
                    } else if Self.showsSeparateLoadingCard(hasRecap: recapRuntime.recap != nil,
                                                            loadingOverview: recapRuntime.isLoadingDayOverview) {
                        loadingDataCard
                    } else if recapRuntime.isLoadingDayOverview {
                        // R-71: the report card already shows the read in progress, not « Aucun rapport » above a spinner.
                        EmptyView()
                    } else if recapRuntime.dayOverviewError != nil {
                        // Already shown above the ChatGPT card (readErrorLeads).
                        EmptyView()
                    } else if recapRuntime.recap != nil {
                        emptyDataCard
                    } else if consents.isEnabled(.chatGPTAnalysis) {
                        // The report's empty state already speaks for the day: one plain line, not a second empty state.
                        HStack(spacing: 12) {
                            Text("Aucune activité source pour ce jour.")
                                .font(.system(size: 12))
                                .foregroundStyle(LHTheme.secondaryText)
                            Button("Relire les sources") { recapRuntime.refreshDayOverview() }
                                .buttonStyle(LHQuietButtonStyle())
                                .font(.system(size: 12))
                        }
                    }
                    // Analysis off: the report's empty state is the one message (UI-13C, screen 34).

                    if consents.isEnabled(.chatGPTAnalysis), isConnected {
                        automaticCard
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 60)
            }
            .background(LHTheme.pageBackground)
            .onAppearWhenShown {
                recapRuntime.configure(deviceID: deviceStore.knownDeviceID ?? "")
                recapRuntime.selectDay(navigationStore.selectedDay)
                if consents.isEnabled(.chatGPTAnalysis) {
                    recapRuntime.activate()
                }
            }
            .onChange(of: navigationStore.selectedDay) { next in
                recapRuntime.selectDay(next)
            }
            .onChange(of: consents.document) { _ in
                if consents.isEnabled(.chatGPTAnalysis) {
                    recapRuntime.activate()
                } else {
                    recapRuntime.stop()
                }
            }
            .alert(item: $recapRuntime.alert) { item in
                Alert(
                    title: Text(item.title),
                    message: Text(item.message),
                    dismissButton: .default(Text("OK"))
                )
            }
        }

        private var analysisConsentCard: some View {
            GoalongPlainBlock {
                HStack(spacing: 14) {
                    Image(systemName: "sparkles").foregroundStyle(LHTheme.secondaryText)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Analyse avec ChatGPT").font(.system(size: 14, weight: .semibold))
                        Text("Les données autorisées sont envoyées à ChatGPT, pas au site Goalong.")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    }
                    Spacer()
                    // Analyses off: this is what unblocks « Analyser », so it carries the page's one primary (UI-68).
                    if consents.isEnabled(.chatGPTAnalysis) {
                        chooseDataButton.buttonStyle(LHSecondaryButtonStyle())
                    } else {
                        chooseDataButton.buttonStyle(LHPrimaryButtonStyle())
                    }
                }
            }
        }

        private var chooseDataButton: some View {
            Button("Choisir les données") { model.selectSection(.settings); navigationStore.settingsPane = .chatGPT }
        }

        private func proofCard(
            _ proof: AnalysisProofReference,
            report: AnalysisProofVerificationReport?
        ) -> some View {
            GoalongPlainBlock {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Preuve d’analyse", systemImage: "checkmark.shield")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button {
                            recapRuntime.exportProofPackage()
                        } label: {
                            Label("Exporter la preuve", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(LHSecondaryButtonStyle())
                        .controlSize(.small)
                        Text(String(proof.executionID.prefix(8)))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(LHTheme.secondaryText)
                    }
                    Text(
                        "Chaque vérification est indépendante. Une signature locale ne signifie pas que ChatGPT, Apple ou un serveur de vérification ont signé l’analyse."
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(LHTheme.secondaryText)

                    HStack(spacing: 8) {
                        proofPill(
                            "Signature du rapport",
                            state: report?.runSignature ?? proof.localSignatureStatus,
                            positive: (report?.runSignature ?? proof.localSignatureStatus) == "valid"
                        )
                        proofPill(
                            "Engagements des sources",
                            state: report?.sourceCommitments ?? proof.contextStatus,
                            positive: (report?.sourceCommitments ?? proof.contextStatus).contains("valid")
                        )
                        proofPill(
                            "Observation du fournisseur",
                            state: report?.providerObservation ?? proof.providerObservationStatus,
                            positive: true
                        )
                        proofPill(
                            "Reçu externe",
                            state: report?.externalReceipt ?? proof.externalReceiptStatus,
                            positive: (report?.externalReceipt ?? proof.externalReceiptStatus) != "not_present"
                        )
                        proofPill(
                            "App Attest",
                            state: report?.appAttest ?? proof.appAttestStatus,
                            positive: (report?.appAttest ?? proof.appAttestStatus).contains("valid")
                        )
                    }

                    Divider()
                    HStack(spacing: 8) {
                        Image(systemName: "lock.doc")
                            .foregroundStyle(LHTheme.success)
                        Text(
                            "Consigne : empreinte uniquement, conversations : stockage d’origine uniquement, bilan en cinq lignes : gardé sur ce Mac sans chiffrement, effacé avec l’historique détaillé du jour, réponse complète : copie chiffrée gardée 30 jours"
                        )
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LHTheme.secondaryText)
                        Spacer()
                    }
                }
            }
        }

        private func proofPill(_ title: String, state: String, positive: Bool) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LHTheme.secondaryText)
                Text(state.replacingOccurrences(of: "_", with: " "))
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
                    .foregroundStyle(positive ? LHTheme.success : LHTheme.warning)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill((positive ? LHTheme.success : LHTheme.warning).opacity(0.08))
            )
        }

        /// The page's date picker writes the dashboard day and the Bilan day together.
        @MainActor static func chooseDay(_ day: Date, model: DashboardViewModel, runtime: ChatGPTRecapRuntime) {
            model.selectDay(day)
            runtime.selectDay(day)
        }

        private var generateButton: some View {
            Button {
                recapRuntime.generateRecap()
            } label: {
                Label(
                    recapRuntime.isGeneratingSelectedDay ? "Analyse en cours…" : generationButtonTitle,
                    systemImage: "sparkles"
                )
            }
        }

        private var header: some View {
            PageHeader(
                title: "Bilan quotidien",
                subtitle:
                    "Comprendre le déroulé et les résultats d’une journée à partir de l’historique, du Temps d’écran et des conversations IA."
            ) {
                // The reason for a greyed « Générer » sits under the buttons inside the header layout,
                // so it takes its own line instead of running into the next card (UI-9 C).
                // The reason is a caption: left-aligned under the controls (DESIGN §7, UI-17C 34).
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        // The dashboard day is the page's day (T-045 H1-01): Historique and a return here keep the choice.
                        DateSelectionControl(date: recapRuntime.selectedDay, onChange: { day in
                            Self.chooseDay(day, model: model, runtime: recapRuntime)
                        })
                        Button {
                            recapRuntime.revealRecapFiles()
                        } label: {
                            Label("Fichiers de rapport", systemImage: "doc.text.magnifyingglass")
                        }
                        .buttonStyle(LHSecondaryButtonStyle())
                        .help(
                            recapRuntime.recap?.verifiesLocalAttestation == true
                                ? tu("Partagez le fichier JSON pour conserver sa signature. Le destinataire peut le vérifier hors ligne avec : goalong verify-recap CHEMIN")
                                : "Ouvrir les fichiers de rapport. Les anciens rapports n’ont pas de signature locale."
                        )
                        // Lime only when it can run. Blocked, the primary moves to what unblocks it: « Choisir les données »
                        // when analyses are off, « Connecter ChatGPT » or « Mettre Goalong à jour » in the connection card.
                        // A day without activity has nothing to unblock, so it has no primary (UI-68).
                        Group {
                            if canGenerate {
                                generateButton.buttonStyle(LHPrimaryButtonStyle())
                            } else {
                                generateButton.buttonStyle(LHSecondaryButtonStyle())
                            }
                        }
                        .disabled(!canGenerate || recapRuntime.isGenerating)
                        .help(generationBlockedReason ?? "")
                        .accessibilityHint(generationBlockedReason ?? "")
                        // R-71: the reason sits beside the greyed button it explains.
                        // Analyses off: the report's empty state already says it (one message, UI-13C).
                        // Not connected and no report: the report's empty state says it too, so it is said once (UI-17C, 34).
                        if let reason = generationBlockedReason, !recapRuntime.isGenerating, consents.isEnabled(.chatGPTAnalysis),
                           isConnected || recapRuntime.recap != nil {
                            Text(reason).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 180, alignment: .leading).accessibilityHidden(true)
                        }
                    }
                }
            }
        }

        private var reportCard: some View {
            GoalongPlainBlock {
                if recapRuntime.isGeneratingSelectedDay {
                    HStack(spacing: 16) {
                        ProgressView()
                            .controlSize(.regular)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("GPT-5.6 Luna analyse cette journée")
                                .font(.system(size: 14, weight: .semibold))
                            Text(
                                "Raisonnement élevé, fil Codex temporaire et isolé, aucune copie des conversations"
                            )
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 150, alignment: .center)
                } else if let recap = recapRuntime.recap,
                    let score = recap.productivityScore,
                    let confidence = recap.confidenceScore,
                    let lines = recap.summaryLines,
                    lines.count == ChatGPTDailyAssessment.requiredSummaryLineCount
                {
                    HStack(alignment: .top, spacing: 28) {
                        // The score is the share of the day spent on the user's work, as ChatGPT estimates it
                        // from the user's own definition (PRODUCT.md). Same value and attestation as before;
                        // shown at a secondary size so the report stays the focus (UI-9 C).
                        VStack(alignment: .leading, spacing: 9) {
                            Text(tu("Part de la journée sur votre travail"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(LHTheme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(GoalongUIFormat.percent(score))
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(LHTheme.text)
                            Text(tu("Estimé par ChatGPT d’après votre définition du travail."))
                                .font(.system(size: 12))
                                .foregroundStyle(LHTheme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            Label("Minutes confirmées : \(GoalongUIFormat.percent(confidence))", systemImage: "checkmark.shield")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(LHTheme.secondaryText)
                            Text(isToday ? "La journée est encore en cours" : "Bilan de la journée terminée")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(LHTheme.secondaryText)
                        }
                        // Wide enough for « Part de la journée sur votre travail » and the confidence on one line.
                        .frame(width: 220, alignment: .leading)

                        Divider()

                        VStack(alignment: .leading, spacing: 11) {
                            HStack {
                                Text("Rapport du jour en cinq lignes")
                                    .font(.system(size: 13, weight: .semibold))
                                Spacer()
                                if recap.verifiesLocalAttestation {
                                    StatusPill(
                                        title: "Signé localement",
                                        kind: .ready,
                                        symbol: "signature",
                                        tint: LHTheme.success
                                    )
                                    .help(
                                        "Le résultat, l’empreinte de la consigne, le décompte des sources, le modèle déclaré et le contexte correspondent à une signature de ce Mac. Ce n’est pas une preuve du fournisseur ni d’App Attest."
                                    )
                                } else {
                                    StatusPill(
                                        title: "Rapport non vérifié",
                                        kind: .attention,
                                        symbol: "clock.arrow.circlepath",
                                        tint: LHTheme.warning
                                    )
                                    .help(tu("Ce rapport est antérieur aux analyses signées. Régénérez-le pour détecter toute modification."))
                                }
                                Text("\(GoalongUIFormat.dayAbbreviated(recap.generatedAt)) à \(GoalongUIFormat.time(recap.generatedAt))")
                                    .font(.system(size: 12))
                                    .foregroundStyle(LHTheme.secondaryText)
                            }
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    // Ink, not lime: the lime stays for the next step (DESIGN §3, UI-13C).
                                    Text("\(index + 1)")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(LHTheme.text)
                                        .frame(width: 16)
                                    Text(line)
                                        .font(.system(size: 12))
                                        .lineSpacing(2)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                } else if let recap = recapRuntime.recap {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Ancien bilan quotidien")
                            .font(.system(size: 13, weight: .semibold))
                        Text(
                            tu("Ce rapport est antérieur au format en cinq lignes. Régénérez-le pour obtenir la part de la journée sur votre travail, un niveau de confiance et un résumé structuré.")
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                        Text(.init(recap.markdown))
                            .font(.system(size: 12))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                    }
                } else if recapRuntime.isLoadingDayOverview {
                    // R-71 (déc. 1): one state at a time; while the day is read, the report card says so.
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text("Lecture de la journée dans les sources locales…")
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                } else {
                    GoalongEmptyState(title: "Aucun rapport pour ce jour",
                                      kind: Self.emptyReportKind(analysesEnabled: consents.isEnabled(.chatGPTAnalysis), connected: isConnected, needsUpdate: needsUpdate),
                                      message: emptyReportMessage)
                }
            }
        }

        private func metricsBand(_ overview: ChatGPTRecapDayOverview) -> some View {
            // A source with nothing read is absent, not a zero (PRODUCT.md, UI-17C 34). R-266: « absent » when the
            // source is not allowed or was never read; a source read with nothing that day is a real zero.
            let screen = ChatGPTRecapMetricCopy.screenTime(enabled: consents.isEnabled(.appleScreenTime), read: overview.screenTimeRead,
                seconds: overview.screenTimeSeconds, devices: overview.screenTimeDevices.count, duration: duration)
            let ai = ChatGPTRecapMetricCopy.aiConversations(enabled: consents.isEnabled(.aiConversations), read: overview.agentActivityRead,
                sessions: overview.agentSessions, messages: overview.agentMessages)
            return GoalongPlainBlock {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        metric(
                            title: "Activité de l’ordinateur",
                            value: duration(overview.activeSeconds),
                            detail: "\(overview.focusBlockCount) bloc\(overview.focusBlockCount > 1 ? "s" : "") de concentration"
                        )
                        bandDivider
                        metric(
                            title: "Classé comme travail",
                            value: duration(overview.workSeconds),
                            detail: tu("D’après votre définition du travail")
                        )
                        bandDivider
                        metric(title: "Temps d’écran", value: screen.value, detail: screen.detail)
                        bandDivider
                        metric(title: "Conversations IA", value: ai.value, detail: ai.detail)
                    }
                    if screen.value == ChatGPTRecapMetricCopy.dash || ai.value == ChatGPTRecapMetricCopy.dash {
                        // O11 (R13b): one line says what « — » means; it is not a zero.
                        Text(ChatGPTRecapMetricCopy.dashHelp)
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .padding(.horizontal, 14).padding(.top, 8)
                    }
                }
            }
        }

        private var bandDivider: some View {
            Divider().frame(height: 48)
        }

        private func metric(title: String, value: String, detail: String) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LHTheme.secondaryText)
                Text(value)
                    .font(.system(size: 18, weight: .bold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(LHTheme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            // VoiceOver reads one sentence, never « tiret » for an unread source (R-266).
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ChatGPTRecapMetricCopy.spoken(title: title, value: value, detail: detail))
        }

        private func usagePanel(
            title: String,
            subtitle: String,
            symbol: String,
            values: [ChatGPTRecapDayOverview.Usage],
            emptyMessage: String
        ) -> some View {
            GoalongPlainBlock {
                VStack(alignment: .leading, spacing: 14) {
                    Label(title, systemImage: symbol)
                        .font(.system(size: 13, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                    if values.isEmpty {
                        Text(emptyMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        let maximum = max(values.map(\.seconds).max() ?? 1, 1)
                        VStack(spacing: 11) {
                            ForEach(values.prefix(8)) { item in
                                usageBar(item, maximum: maximum)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }

        private func usageBar(_ item: ChatGPTRecapDayOverview.Usage, maximum: Int) -> some View {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    if let detail = item.detail, detail != item.name {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(duration(item.seconds))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LHTheme.secondaryText)
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.06))
                        Capsule()
                            .fill(LHTheme.unclassifiedData)
                            .frame(
                                width: max(
                                    3,
                                    proxy.size.width * CGFloat(item.seconds) / CGFloat(maximum)
                                )
                            )
                    }
                }
                .frame(height: 6)
                .accessibilityLabel("\(item.name), \(duration(item.seconds))")
            }
        }

        private func agentCollaborationCard(_ overview: ChatGPTRecapDayOverview) -> some View {
            GoalongPlainBlock {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Collaboration avec l’IA", systemImage: "bubble.left.and.bubble.right")
                            .font(.system(size: 13, weight: .semibold))
                        Text(
                            "Les conversations sont lues ponctuellement dans Codex, Claude Code, OpenCode et les sources configurées. Seul le rapport en cinq lignes est conservé."
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 18)
                    collaborationMetric("Conversations", overview.agentSessions)
                    collaborationMetric("Demandes et réponses", overview.agentMessages)
                    collaborationMetric("Outils utilisés", overview.agentToolCalls)
                    collaborationMetric("Erreurs", overview.agentErrors)
                }
            }
        }

        private func collaborationMetric(_ title: String, _ value: Int) -> some View {
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(value)")
                    .font(.system(size: 16, weight: .bold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LHTheme.secondaryText)
            }
            .frame(minWidth: 54)
        }

        private func coverageCard(_ overview: ChatGPTRecapDayOverview) -> some View {
            GoalongPlainBlock {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(LHTheme.success)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Couverture des preuves")
                            .font(.system(size: 12, weight: .semibold))
                        Text(
                            "\(GoalongUIFormat.count(overview.sourceEventCount, "événement")), \(overview.privateMinutes) min privées ou masquées, \(overview.analyzedAgentSessions)/\(overview.agentSessions) session\(overview.agentSessions > 1 ? "s" : "") IA analysée\(overview.analyzedAgentSessions > 1 ? "s" : "")"
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                    }
                    Spacer()
                    Text("Des données manquantes baissent la confiance, pas le score")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LHTheme.secondaryText)
                }
            }
        }

        private var automaticCard: some View {
            HStack {
                Text("Fréquence et données : Réglages → Analyse ChatGPT").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                Spacer()
                Button("Configurer") { model.selectSection(.settings); navigationStore.settingsPane = .chatGPT }.buttonStyle(LHQuietButtonStyle())
            }
        }

        private var loadingDataCard: some View {
            GoalongPlainBlock {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("Lecture de la journée dans les sources locales…")
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                }
                .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
            }
        }

        private var emptyDataCard: some View {
            GoalongPlainBlock {
                // The thread placeholder, not a big icon in a tall box (UI-68).
                VStack(alignment: .leading, spacing: 9) {
                    if let error = recapRuntime.dayOverviewError {
                        // A read failure is not an empty day: it gets the warning tone (UI-9 C).
                        // UI-15C (34): what failed in one line, then the cause as the read gave it.
                        Label("Goalong n’a pas pu lire les sources de ce jour.", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LHTheme.text)
                            .symbolRenderingMode(.multicolor)
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        GoalongThreadPlaceholder().padding(.bottom, 2)
                        Text("Aucune activité source pour ce jour.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LHTheme.secondaryText)
                    }
                    Button("Relire les sources") {
                        recapRuntime.refreshDayOverview()
                    }
                    .buttonStyle(LHSecondaryButtonStyle())
                }
            }
        }

        /// The read of the day failed and no measures replace it: the error leads the page (UI-17C, 34).
        private var readErrorLeads: Bool {
            recapRuntime.dayOverviewError != nil && !recapRuntime.isLoadingDayOverview
                && !(consents.isEnabled(.chatGPTAnalysis) && recapRuntime.dayOverview != nil)
        }

        private var canGenerate: Bool { generationBlockedReason == nil }

        private var isConnected: Bool { recapRuntime.isAccountConnected }

        private var needsUpdate: Bool { recapRuntime.connectionState == .codexUnavailable }

        private var generationBlockedReason: String? {
            Self.generationBlockedReason(analysesEnabled: consents.isEnabled(.chatGPTAnalysis), connected: isConnected,
                                         needsUpdate: needsUpdate, hasMeaningfulData: recapRuntime.dayOverview?.hasMeaningfulData)
        }

        private var emptyReportMessage: String {
            Self.emptyReportMessage(analysesEnabled: consents.isEnabled(.chatGPTAnalysis), connected: isConnected, needsUpdate: needsUpdate)
        }

        /// The button is enabled only when this is nil, so it never contradicts the reason shown below it.
        static func generationBlockedReason(analysesEnabled: Bool, connected: Bool, needsUpdate: Bool, hasMeaningfulData: Bool?) -> String? {
            if !analysesEnabled { return tu("Activez d’abord l’analyse avec ChatGPT.") }
            if !connected { return needsUpdate ? tu("Mettez d’abord Goalong à jour.") : tu("Connectez d’abord ChatGPT.") }
            if hasMeaningfulData == false { return "Aucune activité à analyser ce jour." }
            return nil
        }

        /// R-71: the separate « Lecture… » card only shows under an existing report; without one, the report card holds it.
        static func showsSeparateLoadingCard(hasRecap: Bool, loadingOverview: Bool) -> Bool { loadingOverview && hasRecap }

        /// R4e-9: an app too old to connect is « indisponible »; a day with no report yet is simply empty.
        static func emptyReportKind(analysesEnabled: Bool, connected: Bool, needsUpdate: Bool) -> GoalongStateKind {
            analysesEnabled && !connected && needsUpdate ? .unavailable : .empty
        }

        static func emptyReportMessage(analysesEnabled: Bool, connected: Bool, needsUpdate: Bool) -> String {
            if !analysesEnabled {
                return tu("Les analyses sont désactivées. Choisissez les données ci-dessous pour générer le bilan en cinq lignes.")
            }
            if connected { return tu("Générez-le maintenant, ou laissez l’analyse automatique des journées terminées.") }
            return needsUpdate
                ? tu("Mettez Goalong à jour pour générer le bilan en cinq lignes.")
                : tu("Connectez ChatGPT ci-dessous pour générer le bilan en cinq lignes.")
        }

        private var generationButtonTitle: String {
            recapRuntime.recap == nil ? "Analyser la journée" : "Analyser à nouveau"
        }

        private var isToday: Bool {
            GoalongToday.isToday(recapRuntime.selectedDay)
        }

        private func duration(_ seconds: Int) -> String {
            DashboardFormatters.duration(seconds: TimeInterval(seconds))
        }
    }
/// The recap band's figures: « — » for a source not allowed or never read; a source read with nothing that day says 0.
enum ChatGPTRecapMetricCopy {
    struct Figure: Equatable { let value: String; let detail: String }
    static let dash = "—"
    /// Under the band when a figure shows « — »: the source is off or was never read (R13b, O11).
    static let dashHelp = "« — » : source non autorisée ou pas encore lue."

    static func screenTime(enabled: Bool, read: Bool = true, seconds: Int, devices: Int, duration: (Int) -> String) -> Figure {
        guard enabled, read else { return Figure(value: "—", detail: "Non lu") }
        return Figure(value: duration(seconds), detail: "\(devices) appareil\(devices > 1 ? "s" : "") Apple")
    }

    static func aiConversations(enabled: Bool, read: Bool = true, sessions: Int, messages: Int) -> Figure {
        guard enabled, read else { return Figure(value: "—", detail: "Non lues") }
        return Figure(value: "\(sessions)", detail: GoalongUIFormat.count(messages, "demande ou réponse", plural: "demandes et réponses"))
    }

    static func spoken(title: String, value: String, detail: String) -> String {
        value == "—" ? "\(title) : \(detail.lowercased())" : "\(title) : \(value), \(detail)"
    }
}
#endif
