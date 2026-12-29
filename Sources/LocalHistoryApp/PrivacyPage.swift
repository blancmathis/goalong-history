#if os(macOS)
    import LocalHistoryCore
    import SwiftUI

    struct PrivacyPage: View {
        let model: DashboardViewModel
        @ObservedObject var deviceStore: DashboardDeviceState
        @ObservedObject var settingsStore: DashboardSettingsState
        @ObservedObject var runtimeStore: DashboardRuntimeState
        @ObservedObject var snapshotStore: DashboardSnapshotStore

        init(model: DashboardViewModel) {
            self.model = model
            _deviceStore = ObservedObject(wrappedValue: model.deviceStore)
            _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
            _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
            _snapshotStore = ObservedObject(wrappedValue: model.snapshotStore)
        }
        @State private var deletionScope: DeletionScope?
        @State private var sessionPendingDeletion: ActivitySession?

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageHeader(
                        title: "Confidentialité et sécurité",
                        subtitle: "Voyez exactement ce qui est enregistré, ce qui est masqué et ce qui peut quitter votre Mac."
                    ) {
                        HStack(spacing: 10) {
                            Button("Ouvrir le dossier des données") {
                                model.openDataFolder()
                            }
                            .buttonStyle(LHSecondaryButtonStyle())
                            // UI-54: the action says its name, not an icon alone.
                            Button {
                                model.refreshEverything()
                            } label: {
                                Label("Actualiser", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(LHSecondaryButtonStyle())
                            .disabled(snapshotStore.isRefreshing)
                        }
                    }

                    PrivacyChoicesOverview(model: model)
                    VisibleContextControl()
                    GoalongDisclosureGroup("Version et vérification") {
                        VStack(spacing: 14) { buildSecurityCard; dataFlowCard }.padding(.top, 12)
                    }
                    permissionsCard
                    protectionGrid

                    HStack(alignment: .top, spacing: 14) {
                        storageCard
                            .frame(maxWidth: .infinity)
                        identityCard
                            .frame(maxWidth: .infinity)
                    }

                    deletionCard
                }
                .frame(maxWidth: LHTheme.readableWidth, alignment: .leading)
                .padding(.horizontal, LHTheme.pageInset)
                .padding(.top, 28)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(LHTheme.pageBackground)
            .alert(item: $deletionScope) { scope in
                Alert(
                    title: Text(scope.title),
                    message: Text(scope.message),
                    primaryButton: .destructive(Text("Supprimer")) {
                        model.deleteDetails(since: scope.cutoff)
                    },
                    secondaryButton: .cancel()
                )
            }
        }

        private var buildSecurityCard: some View {
            let capabilities = GoalongBuildCapabilities.self
            return LHCard {
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(
                        title: "Cette version précise",
                        subtitle: "Les capacités sont fixées à la compilation, pas cachées derrière un réglage."
                    )

                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(LHTheme.success)
                            .frame(width: 44, height: 44)
                            .background(
                                LHTheme.success.opacity(0.1),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Goalong, une seule app publique")
                                .font(.system(size: 13, weight: .semibold))
                            Text(capabilities.summary)
                                .font(.system(size: 12))
                                .foregroundStyle(LHTheme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        StatusPill(
                            title: capabilities.edition.displayName,
                            kind: .ready,
                            symbol: "internaldrive.fill",
                            tint: LHTheme.success
                        )
                    }

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 170), spacing: 10)],
                        alignment: .leading,
                        spacing: 10
                    ) {
                        capabilityRow(
                            "Envoi au site après vérification",
                            present: capabilities.permitsFirstPartyNetworking
                        )
                        capabilityRow(
                            "Module de mise à jour automatique",
                            present: capabilities.permitsAutomaticUpdates
                        )
                        capabilityRow(
                            "Passerelle d’analyse ChatGPT",
                            present: capabilities.permitsRemoteAnalysis
                        )
                        capabilityRow("Lecteurs directs des sources locales", present: true)
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .foregroundStyle(LHTheme.warning)
                        Text(
                            "L’accès complet au disque reste une autorisation macOS large. Les lecteurs sont en lecture seule et audités, mais s’exécutent dans l’app principale ; un service de lecture isolé n’est pas encore livré."
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(11)
                    .background(
                        LHTheme.warning.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
            }
        }

        private func capabilityRow(_ title: String, present: Bool) -> some View {
            HStack(spacing: 8) {
                Image(systemName: present ? "checkmark.circle.fill" : "minus.circle.fill")
                    .foregroundStyle(present ? LHTheme.accent : LHTheme.success)
                Text("\(title) : \(present ? "présent" : "absent")")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(LHTheme.secondaryText)
            }
        }

        private var dataFlowCard: some View {
            LHCard {
                VStack(alignment: .leading, spacing: 18) {
                    SectionTitle(
                        title: "Ce que deviennent vos données",
                        subtitle: GoalongBuildCapabilities.permitsRemoteVerification
                            ? "L’enregistrement détaillé et la preuve cryptographique suivent des chemins séparés"
                            : "Enregistrements détaillés et preuves d’intégrité restent séparés et locaux"
                    )

                    HStack(alignment: .center, spacing: 12) {
                        flowNode(
                            symbol: "macwindow",
                            title: "1. Observé",
                            message: "Apps, fenêtres, clics et activité de saisie sans contenu"
                        )
                        flowArrow
                        flowNode(
                            symbol: "internaldrive.fill",
                            title: "2. Conservé localement",
                            message: "Événements détaillés (JSONL) et clés de preuve privées"
                        )
                        flowArrow
                        flowNode(
                            symbol: "number.square.fill",
                            title: "3. Preuve enregistrée",
                            message: GoalongBuildCapabilities.permitsRemoteVerification
                                ? (runtimeStore.runtime.verificationEnabled
                                    ? "Uniquement des preuves signées, sans contenu"
                                    : "Preuves conservées localement tant que la vérification n’est pas activée")
                                : "Les preuves locales ne quittent jamais cette version"
                        )
                        flowArrow
                        flowNode(
                            symbol: "eye.slash.fill",
                            title: "4. Partage sélectif",
                            message: "Uniquement les champs que vous révélez, avec leurs preuves"
                        )
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(LHTheme.accent)
                        Text(
                            GoalongBuildCapabilities.permitsRemoteVerification
                                ? "Une preuve signée ne contient ni l’application, ni l’adresse, ni le titre de fenêtre, ni les clics, ni la catégorie. Lorsque l’envoi des preuves est activé, votre serveur voit nécessairement des métadonnées de connexion comme l’heure d’arrivée et l’adresse IP."
                                : "Les preuves locales vérifient l’intégrité sans exposer l’enregistrement détaillé ni contacter de serveur. Cette version ne transmet aucune preuve."
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(11)
                    .background(
                        LHTheme.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }

        private var permissionsCard: some View {
            LHCard {
                VStack(alignment: .leading, spacing: 15) {
                    SectionTitle(
                        title: "Autorisations macOS",
                        subtitle: "Aucun accès n’est nécessaire pour les sources désactivées. L’autorisation macOS et votre choix d’activer une source sont distincts."
                    )

                    GoalongDisclosureGroup("Diagnostic de l’enregistrement") { captureHealthPanel.padding(.top, 12) }

                    VStack(spacing: 16) {
                        permissionRow(
                            title: "Accessibilité",
                            message: "Lit le contexte au premier plan pour l’historique. Goalong n’ouvre Réglages Système qu’à votre demande et ne modifie jamais les autorisations à votre place.",
                            granted: runtimeStore.runtime.accessibilityGranted,
                            grantedLabel: "Accordé",
                            buttonTitle: "Configuration guidée",
                            action: model.openAccessibilitySettings
                        )
                        permissionRow(
                            title: "Surveillance de l’entrée",
                            message: "Indique l’état de la surveillance de l’entrée. Un vrai événement reste nécessaire avant de considérer l’enregistrement comme fonctionnel.",
                            granted: runtimeStore.runtime.inputMonitoringGranted,
                            grantedLabel: "Disponible",
                            buttonTitle: "Configuration guidée",
                            action: model.openInputMonitoringSettings
                        )
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Accès complet au disque").font(.system(size: 13, weight: .semibold))
                        Text("Le Temps d’écran est lu directement dans les fichiers d’Apple. L’accès complet au disque est une autorisation large, pas limitée à un dossier ; vous pouvez laisser cette source désactivée. Si Goalong manque dans la liste, ajoutez Goalong History depuis Applications avec +, puis revenez vérifier l’accès.")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Ouvrir les réglages d’accès complet au disque") {
                            SourceAccessService.openAccess(.fullDiskAccess)
                        }.buttonStyle(LHSecondaryButtonStyle())
                    }

                    if let health = runtimeStore.runtime.captureHealth,
                        [.permissionRequired, .permissionAppearsEnabledButStaleForBuild,
                         .accessibilityContextUnavailable].contains(health.state)
                    {
                        HStack {
                            Label(health.state.frenchDetail, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(LHTheme.warning)
                            Spacer()
                            Button("Ouvrir la configuration guidée") { model.requestPermissions() }
                                .buttonStyle(LHPrimaryButtonStyle())
                        }
                    } else if let health = runtimeStore.runtime.captureHealth, health.state == .inputTapUnavailable {
                        HStack {
                            Label(health.state.frenchDetail, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(LHTheme.warning)
                            Spacer()
                            Button("Ouvrir la Surveillance de l’entrée") { model.openInputMonitoringSettings() }
                                .buttonStyle(LHPrimaryButtonStyle())
                        }
                    } else if let health = runtimeStore.runtime.captureHealth, [.paused, .storageUnavailable].contains(health.state) {
                        Label(health.state.frenchDetail, systemImage: health.state == .paused ? "pause.circle" : "externaldrive.badge.exclamationmark")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LHTheme.warning)
                    } else if runtimeStore.runtime.captureHealth?.captureProven != true {
                        HStack {
                            Label(
                                "Les autorisations semblent présentes, mais aucun vrai événement de saisie n’a encore été reçu.",
                                systemImage: "waveform.path.ecg"
                            )
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LHTheme.warning)
                            Spacer()
                            Button("Vérifier la saisie") { model.beginCaptureValidation() }
                                .buttonStyle(LHPrimaryButtonStyle())
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(LHTheme.success)
                            Text("Un vrai événement de saisie et le contexte d’accessibilité ont été observés.")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(LHTheme.secondaryText)
                        }
                    }
                }
            }
        }

        /// Only this open panel refreshes the live timestamps; the rest of the window stays still.
        private var captureHealthPanel: some View {
            TimelineView(.periodic(from: Date(), by: 5)) { _ in
                captureHealthDetails(snapshot: model.liveCaptureHealthSnapshot())
            }
        }

        private func captureHealthDetails(snapshot: CaptureHealthSnapshot?) -> some View {
            let assessment = runtimeStore.runtime.captureHealth
            return VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: assessment?.captureProven == true ? "checkmark.shield.fill" : "waveform.path.ecg")
                        .foregroundStyle(assessment?.captureProven == true ? LHTheme.success : LHTheme.warning)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(assessment?.state.frenchTitle ?? "État de l’enregistrement indisponible")
                            .font(.system(size: 12, weight: .semibold))
                        Text(assessment?.state.frenchDetail ?? "Aucun indicateur d’état d’enregistrement n’est encore disponible.")
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Vérifier la saisie maintenant") { model.beginCaptureValidation() }
                        .buttonStyle(LHSecondaryButtonStyle())
                        .controlSize(.small)
                }
                if let snapshot {
                    Text(
                        "Dernière saisie : \(snapshot.lastInputEventAt.map { GoalongUIFormat.time($0) } ?? "jamais"), clic : \(snapshot.lastClickAt.map { GoalongUIFormat.time($0) } ?? "jamais"), frappe : \(snapshot.lastTypingBurstAt.map { GoalongUIFormat.time($0) } ?? "jamais"), défilement : \(snapshot.lastScrollAt.map { GoalongUIFormat.time($0) } ?? "jamais"), raccourci : \(snapshot.lastShortcutAt.map { GoalongUIFormat.time($0) } ?? "jamais")"
                    )
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(LHTheme.secondaryText)
                    .textSelection(.enabled)
                    Text(
                        "Accessibilité : \(snapshot.lastAXContextSuccessAt.map { GoalongUIFormat.time($0) } ?? "jamais"), URL : \(snapshot.lastURLDetectedAt.map { GoalongUIFormat.time($0) } ?? "jamais"), masquage : \(snapshot.lastSuppressionReason?.frenchLabel ?? "aucun") à \(snapshot.lastSuppressionAt.map { GoalongUIFormat.time($0) } ?? "jamais")"
                    )
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(LHTheme.secondaryText)
                    .textSelection(.enabled)
                    Text(
                        "Autorisations : interrupteur Accessibilité \(snapshot.permissions.accessibilityPreflight ? "activé" : "désactivé"), test Accessibilité \(snapshot.permissions.accessibilityFunctionalProbe ? "réussi" : "échoué"), Surveillance de l’entrée \(snapshot.permissions.inputMonitoringPreflight ? "activée" : "désactivée"), capture \(snapshot.eventTapLifecycle.frenchLabel)"
                    )
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(LHTheme.secondaryText)
                    .textSelection(.enabled)
                    Text(
                        "Version : \(snapshot.build.signatureKind.frenchLabel), \(snapshot.build.codeDirectoryHash.map { String($0.prefix(14)) } ?? "sans empreinte de code"), saisies sur 5 min : \(snapshot.recentCounters.inputEventCount)"
                    )
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(LHTheme.secondaryText)
                    .textSelection(.enabled)
                    if snapshot.build.signatureKind == .adHoc {
                        Text("Une mise à jour non signée par Apple peut changer l’identité reconnue par macOS et redemander une autorisation. L’historique existant reste lisible.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LHTheme.warning)
                    }
                }
            }
            .padding(13)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        private var protectionGrid: some View {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 210), spacing: 12)],
                alignment: .leading,
                spacing: 12
            ) {
                protectionCard(
                    symbol: "person.fill.questionmark",
                    title: "Navigation privée",
                    message:
                        "Votre choix pour les fenêtres privées est indiqué ci-dessus. La détection dépend du navigateur ; utilisez la pause pour une activité sensible. Pendant un blocage, Goalong lit l’adresse en mémoire pour appliquer vos listes ; il ne l’enregistre jamais.",
                    tint: LHTheme.privateTint
                )
                protectionCard(
                    symbol: "key.fill",
                    title: "Mots de passe et champs sécurisés",
                    message: "La saisie sécurisée masque l’activité clavier. Vérifiez les exclusions des gestionnaires de mots de passe dans Réglages › \(SettingsPane.applications.title).",
                    tint: LHTheme.success
                )
                protectionCard(
                    symbol: "keyboard.badge.ellipsis",
                    title: "Aucun texte tapé",
                    message: "\(ProductIdentity.displayName) conserve le nombre de frappes, leur durée et l’usage générique des raccourcis, jamais les caractères ni les touches exactes.",
                    tint: LHTheme.teal
                )
                protectionCard(
                    symbol: "link.badge.plus",
                    title: "Adresses nettoyées",
                    message: settingsStore.appliedSettings.redactAllURLQueryValues
                        ? "Les paramètres et fragments d’adresse sont retirés avant l’enregistrement."
                        : "Les paramètres sensibles sont masqués ; le masquage complet est désactivé.",
                    tint: LHTheme.accent
                )
            }
        }

        private var storageCard: some View {
            LHCard {
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(
                        title: "Stockage local",
                        subtitle: "Fichiers lisibles, protégés par votre compte macOS"
                    )

                    infoRow(
                        symbol: "externaldrive.fill",
                        title: "Taille actuelle",
                        value: DashboardFormatters.byteCount.string(fromByteCount: snapshotStore.snapshot.storageBytes)
                    )
                    infoRow(
                        symbol: "calendar",
                        title: "Conservation",
                        value: "Réglages › Stockage"
                    )
                    infoRow(
                        symbol: "doc.text",
                        title: "Jours disponibles",
                        value: "\(snapshotStore.snapshot.availableDays.count)"
                    )
                    infoRow(
                        symbol: "lock.fill",
                        title: "Permissions des fichiers",
                        value: "Accès réservé à votre compte macOS"
                    )

                    HStack {
                        Button("Ouvrir le dossier") { model.openDataFolder() }
                            .buttonStyle(LHSecondaryButtonStyle())
                        Button("Ouvrir le fichier d’activité") { model.openTodayJSON() }
                            .buttonStyle(LHSecondaryButtonStyle())
                        Button("Diagnostics") { model.openDiagnostics() }
                            .buttonStyle(LHSecondaryButtonStyle())
                    }
                }
            }
        }

        private var identityCard: some View {
            LHCard {
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(
                        title: "Identité de vérification",
                        subtitle: "Sert à signer les preuves minute par minute sans exposer l’activité"
                    )

                    HStack(spacing: 13) {
                        let suspended = deviceStore.deviceTrustTier == "unavailable"
                        let tint = suspended ? LHTheme.warning : LHTheme.success
                        Image(systemName: suspended ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(tint)
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(deviceStore.deviceProtectionTitle)
                                .font(.system(size: 13, weight: .semibold))
                            Text(deviceStore.deviceAlgorithm)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(LHTheme.secondaryText)
                        }
                    }

                    ForEach(deviceStore.trustNotices, id: \.self) { notice in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(LHTheme.warning)
                                Text(notice)
                                    .font(.system(size: 12, weight: .medium))
                                Spacer()
                                if notice == DeviceTrustState.shared.sealingSuspendedNotice {
                                    Button("Réessayer") { model.onRetryKeychain() }
                                        .disabled(DeviceTrustState.shared.isRetryInFlight)
                                } else {
                                    Button("Compris") { DeviceTrustState.acknowledgeRotation() }
                                }
                            }
                            if notice == DeviceTrustState.shared.sealingSuspendedNotice,
                                let feedback = DeviceTrustState.shared.retryFeedback
                            {
                                Text(feedback)
                                    .font(.system(size: 12))
                                    .foregroundStyle(LHTheme.secondaryText)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Identifiant de l’appareil")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LHTheme.secondaryText)
                        Text(deviceStore.knownDeviceID ?? "Indisponible (Trousseau inaccessible)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(LHTheme.secondaryText)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                    .padding(11)
                    .background(
                        Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    HStack {
                        StatusPill(
                            title: runtimeStore.runtime.verificationEnabled ? "Vérification activée" : "Aucune vérification externe",
                            kind: runtimeStore.runtime.verificationEnabled ? .ready : .unavailable,
                            symbol: runtimeStore.runtime.verificationEnabled ? "checkmark.seal.fill" : "internaldrive",
                            tint: runtimeStore.runtime.verificationEnabled ? LHTheme.accent : Color.secondary
                        )
                        Spacer()
                    }
                }
            }
        }

        private var deletionCard: some View {
            LHCard {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Supprimer l’activité locale et les souvenirs dérivés")
                            .font(.system(size: 14, weight: .semibold))
                        Text(
                            "Supprimer l’activité retire aussi son contexte, ses analyses et ses vues dérivées, ainsi que les appels et l’activité de développement des jours concernés (journée entière). Un texte vu pendant la période part aussi des autres moments du même jour où il apparaît. La note du jour n’est effacée qu’avec toute l’activité. L’index des conversations IA, le Temps d’écran, les engagements et les reçus sont conservés."
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 20)
                    Menu {
                        if let recent = snapshotStore.mostRecentActivitySession {
                            Button("Dernière session d’application", role: .destructive) {
                                sessionPendingDeletion = recent
                            }
                            Divider()
                        }
                        Button("10 dernières minutes", role: .destructive) {
                            deletionScope = .lastTenMinutes
                        }
                        Button("Dernière heure", role: .destructive) {
                            deletionScope = .lastHour
                        }
                        Divider()
                        Button("Toute l’activité locale et les souvenirs", role: .destructive) {
                            deletionScope = .all
                        }
                    } label: {
                        Label("Supprimer les détails…", systemImage: "trash")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .alert(item: $sessionPendingDeletion) { session in
                Alert(
                    title: Text("Supprimer la dernière session d’application ?"),
                    message: Text(
                        "Goalong supprimera les événements locaux de \(session.appName) entre \(GoalongUIFormat.time(session.start)) et \(GoalongUIFormat.time(session.end)) et les instantanés liés. Les analyses, les appels et l’activité de développement de ce jour sont aussi effacés. La note du jour, les sceaux, les reçus, le Temps d’écran et les conversations IA sont conservés."
                    ),
                    primaryButton: .destructive(Text("Supprimer la session")) {
                        model.deleteActivitySession(session)
                    },
                    secondaryButton: .cancel()
                )
            }
        }

        private func flowNode(symbol: String, title: String, message: String) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(LHTheme.accent)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        private var flowArrow: some View {
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.tertiary)
        }

        private func permissionRow(
            title: String,
            message: String,
            granted: Bool,
            grantedLabel: String,
            buttonTitle: String,
            action: @escaping () -> Void
        ) -> some View {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(granted ? LHTheme.success : LHTheme.warning)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if granted {
                    Text(grantedLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LHTheme.success)
                } else {
                    Button(buttonTitle, action: action)
                        .buttonStyle(LHSecondaryButtonStyle())
                        .controlSize(.small)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        private func protectionCard(symbol: String, title: String, message: String, tint: Color) -> some View {
            LHCard(padding: 15) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        private func infoRow(symbol: String, title: String, value: String) -> some View {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LHTheme.accent)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(LHTheme.secondaryText)
                Spacer()
                Text(value)
                    .font(.system(size: 12, weight: .semibold))
            }
        }
    }

    private enum DeletionScope: Identifiable {
        case lastTenMinutes
        case lastHour
        case all

        var id: String {
            switch self {
            case .lastTenMinutes: return "ten"
            case .lastHour: return "hour"
            case .all: return "all"
            }
        }

        var cutoff: Date? {
            switch self {
            case .lastTenMinutes: return Date().addingTimeInterval(-10 * 60)
            case .lastHour: return Date().addingTimeInterval(-60 * 60)
            case .all: return nil
            }
        }

        var title: String {
            switch self {
            case .lastTenMinutes: return "Supprimer les 10 dernières minutes ?"
            case .lastHour: return "Supprimer la dernière heure ?"
            case .all: return "Supprimer toute l’activité locale et les souvenirs dérivés ?"
            }
        }

        var message: String {
            (self == .all ? "Les verdicts et corrections du classement du travail sont aussi effacés. " : "")
                + "Les événements détaillés de la période, leur contexte et toutes les analyses qui en dérivent seront définitivement supprimés de ce Mac, ainsi que les appels et l’activité de développement des jours concernés (journée entière). Un texte vu pendant la période part aussi des autres moments du même jour où il apparaît. La note du jour n’est effacée qu’avec toute l’activité. L’index des conversations IA, le Temps d’écran, les sceaux cryptographiques et les reçus sont conservés."
        }
    }
#endif
