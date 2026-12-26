#if os(macOS)
    import Foundation
    import LocalHistoryCore

    /// R14b: what the rules being edited exclude, read by the views that observe the settings.
    extension DashboardSettingsState {
        func isDomainExcludedFromCapture(_ host: String) -> Bool {
            URLRedactor.domain(host, matches: configuredExcludedDomains)
                || (!configuredIncludedDomains.isEmpty
                    && !URLRedactor.domain(host, matches: configuredIncludedDomains))
        }

        func excludingParentDomain(for host: String) -> String? {
            DashboardViewModel.excludingParentDomain(for: host, excluded: configuredExcludedDomains)
        }

        func isApplicationExcludedFromCapture(_ bundleIdentifier: String) -> Bool {
            let normalized = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty else { return false }
            if ProductIdentity.isGoalong(normalized) {
                return true
            }
            return configuredExcludedApplications.contains {
                $0.caseInsensitiveCompare(normalized) == .orderedSame
            } || (!configuredIncludedApplications.isEmpty
                && !configuredIncludedApplications.contains {
                    $0.caseInsensitiveCompare(normalized) == .orderedSame
                })
        }

        fileprivate var configuredExcludedDomains: [String] {
            settingsDraft.excludedDomainsText
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        fileprivate var configuredExcludedApplications: [String] {
            settingsDraft.excludedApplicationsText
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        fileprivate var configuredIncludedDomains: [String] {
            settingsDraft.includedDomainsText
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        fileprivate var configuredIncludedApplications: [String] {
            settingsDraft.includedApplicationsText
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
    }

    extension DashboardViewModel {
        /// The configured exclusion that covers `host` through a parent domain (suffix match), if any.
        /// An entry equal to the host itself is not a parent: the switch can remove that one.
        static func excludingParentDomain(for host: String, excluded: [String]) -> String? {
            let normalized = SharingSubjectKey.normalizedHost(host)
            return excluded.first {
                SharingSubjectKey.normalizedHost($0) != normalized
                    && URLRedactor.domain(host, matches: [$0])
            }
        }

        /// Updates the recorder's persistent excluded-domain list from the Activity screen.
        /// Existing sealed history is not rewritten; disabling capture affects future events.
        func setDomainCaptureEnabled(_ enabled: Bool, host: String) {
            let normalized = SharingSubjectKey.normalizedHost(host)
            guard !normalized.isEmpty else { return }
            guard canEditMonitoringRules() else { return }

            var domains = settingsStore.configuredExcludedDomains
            if enabled {
                // A parent rule covers every subdomain. Never widen capture silently, never no-op silently.
                if let parent = Self.excludingParentDomain(for: host, excluded: domains) {
                    alertStore.alert = DashboardAlert(
                        kind: .information,
                        title: "Ce site est exclu par une règle plus large",
                        message:
                            tu("La règle « \(parent) » couvre aussi \(normalized). Modifiez-la dans Réglages pour réautoriser ce site.")
                    )
                    return
                }
                domains.removeAll {
                    SharingSubjectKey.normalizedHost($0) == normalized
                }
                if !settingsStore.configuredIncludedDomains.isEmpty {
                    var included = settingsStore.configuredIncludedDomains
                    if !included.contains(where: {
                        SharingSubjectKey.normalizedHost($0) == normalized
                    }) {
                        included.append(normalized)
                    }
                    settingsStore.settingsDraft.includedDomainsText = included.sorted().joined(separator: "\n")
                }
            } else if !domains.contains(where: {
                SharingSubjectKey.normalizedHost($0) == normalized
            }) {
                if !settingsStore.configuredIncludedDomains.isEmpty {
                    let included = settingsStore.configuredIncludedDomains.filter {
                        SharingSubjectKey.normalizedHost($0) != normalized
                    }
                    // Keep the allow-list: an exclusion overrides it, including its last item.
                    _ = included
                    domains.append(normalized)
                } else {
                    domains.append(normalized)
                }
            }

            settingsStore.settingsDraft.excludedDomainsText = domains.sorted().joined(separator: "\n")
            if !applyRecordingChoice(settingsStore.settingsDraft) { discardSettingsChanges() }
        }

        /// Updates the recorder's persistent excluded-application list from the Activity screen.
        /// Goalong's own bundle is permanently excluded and cannot be enabled.
        func setApplicationCaptureEnabled(_ enabled: Bool, bundleIdentifier: String?) {
            guard let bundleIdentifier else { return }
            let normalized = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty else { return }
            guard !ProductIdentity.isGoalong(normalized) else {
                return
            }
            guard canEditMonitoringRules() else { return }

            var applications = settingsStore.configuredExcludedApplications
            if enabled {
                applications.removeAll {
                    $0.caseInsensitiveCompare(normalized) == .orderedSame
                }
                if !settingsStore.configuredIncludedApplications.isEmpty {
                    var included = settingsStore.configuredIncludedApplications
                    if !included.contains(where: {
                        $0.caseInsensitiveCompare(normalized) == .orderedSame
                    }) {
                        included.append(normalized)
                    }
                    settingsStore.settingsDraft.includedApplicationsText = included
                        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                        .joined(separator: "\n")
                }
            } else if !applications.contains(where: {
                $0.caseInsensitiveCompare(normalized) == .orderedSame
            }) {
                if !settingsStore.configuredIncludedApplications.isEmpty {
                    let included = settingsStore.configuredIncludedApplications.filter {
                        $0.caseInsensitiveCompare(normalized) != .orderedSame
                    }
                    _ = included
                    applications.append(normalized)
                } else {
                    applications.append(normalized)
                }
            }

            settingsStore.settingsDraft.excludedApplicationsText = applications
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                .joined(separator: "\n")
            if !applyRecordingChoice(settingsStore.settingsDraft) { discardSettingsChanges() }
        }

        func hideWebsiteInEveryShare(_ host: String) {
            let normalized = SharingSubjectKey.normalizedHost(host)
            guard !normalized.isEmpty else { return }
            setSharingVisibility(.hidden, for: SharingSubjectKey.website(host: normalized))
        }

        private func canEditMonitoringRules() -> Bool {
            guard !settingsStore.settingsHaveChanges else {
                alertStore.alert = DashboardAlert(
                    kind: .information,
                    title: tu("Enregistrez ou abandonnez d’abord vos modifications"),
                    message:
                        "Une règle ne peut pas être modifiée tant que les Réglages contiennent d’autres modifications non enregistrées."
                )
                return false
            }
            return true
        }
    }
#endif
