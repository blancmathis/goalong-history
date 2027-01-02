#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Private copies of the reports the user prepared, so Mail, Messages or AirDrop can
/// attach a real file. Only the five most recent reports are kept.
enum SupportReportStore {
    static var directory: URL { AppPaths.applicationSupportDirectory.appendingPathComponent("SupportReports", isDirectory: true) }
    static let retainedReports = 5

    static func save(_ data: Data, createdAt: Date = Date(), in directory: URL = SupportReportStore.directory) throws -> URL {
        try SupportDiagnostics.preparePrivateDirectory(directory)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let url = directory.appendingPathComponent("Goalong-diagnostic-\(formatter.string(from: createdAt)).json")
        try SupportReportWriter.write(data, to: url)
        prune(in: directory)
        return url
    }

    static func prune(in directory: URL = SupportReportStore.directory) {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasPrefix("Goalong-diagnostic-") && $0.hasSuffix(".json") }
            .sorted(by: >)
        for name in names.dropFirst(retainedReports) {
            _ = unlink(directory.appendingPathComponent(name).path)
        }
    }
}

/// One entry point for every "something is wrong" path: Help menu, menu bar,
/// settings, permission recovery and startup failure. It prepares the report,
/// explains in plain French what was detected and what the file contains, then lets
/// the user send it with the tools they already use. Nothing is sent automatically.
@MainActor final class SupportRequestController: ObservableObject {
    static let shared = SupportRequestController()

    enum Phase: Equatable {
        case idle, preparing
        case ready(URL, [SupportFinding], byteCount: Int, eventCount: Int)
        case failed(String)
    }

    /// Driven by this controller; internal so isolated renders can show each state.
    @Published var phase: Phase = .idle
    @Published var feedback: String?
    @Published var feedbackKind: FeedbackKind = .success
    /// No mail app could take the report: the e-mail button stays off and « Partager… » takes the lead (UI-9 C).
    @Published var emailUnavailable = false

    /// Whether a feedback line reports something that worked or something that did not.
    enum FeedbackKind: Equatable {
        case success, problem

        var symbol: String { self == .success ? "checkmark.circle" : "exclamationmark.triangle.fill" }
        /// R-81 (R9B-45): a success reads as one, with a green glyph; the sentence keeps the text colour.
        var tint: Color { self == .success ? LHTheme.success : LHTheme.warning }
    }

    private func report(_ message: String, _ kind: FeedbackKind) {
        feedback = message; feedbackKind = kind
    }
    private var window: NSWindow?
    private var onClose: (() -> Void)?
    private var closeObserver: NSObjectProtocol?

    var isPreparing: Bool { phase == .preparing }

    func present(onClose: (() -> Void)? = nil) {
        if let onClose { self.onClose = onClose }
        if let window {
            NSApplication.shared.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: SupportRequestView(controller: self).goalongControls())
        let window = NSWindow(contentViewController: host)
        window.title = ProductIdentity.windowTitle("Signaler un problème")
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 580, height: 660))
        window.center()
        window.identifier = NSUserInterfaceItemIdentifier("goalong-support-request")
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                               object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.windowDidClose() }
        }
        self.window = window
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        prepare()
    }

    /// R4d-3: a rebuild asked while one is running (the journal was just switched on) runs once the first one ends.
    private(set) var rebuildPending = false
    /// Reports built so far; a test reads it to see that the queued rebuild really ran.
    private(set) var buildCount = 0
    /// Where the report file goes; a test points it at a throwaway folder.
    var reportDirectory: URL = SupportReportStore.directory

    func prepare(keepingFeedback: Bool = false) {
        guard phase != .preparing else { rebuildPending = true; return }
        phase = .preparing; if !keepingFeedback { feedback = nil }; emailUnavailable = false; buildCount += 1
        let live = SupportDiagnosticsRuntime.shared.snapshot()
        let previousBuild = SupportDiagnosticsRuntime.shared.previousWorkingBuildProvider?()
        let directory = reportDirectory
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<(URL, SupportReport, Int), Error> in
                Result {
                    let report = SupportReport.build(live: live, previousWorkingBuild: previousBuild)
                    let data = try report.data()
                    return (try SupportReportStore.save(data, createdAt: report.createdAt, in: directory), report, data.count)
                }
            }.value
            switch result {
            case .success(let (url, report, bytes)):
                SupportDiagnostics.shared.record(.reportExported, component: .support, values: [.byteCount: .count(bytes)])
                phase = .ready(url, report.summary, byteCount: bytes, eventCount: report.timeline.count)
            case .failure(let error):
                SupportDiagnostics.shared.failure(error, component: .support)
                phase = .failed("Le rapport n’a pas pu être préparé (\(StorageHealth.failureKind(for: error) == .diskFull ? "disque plein" : "erreur d’écriture")). Rien n’a été envoyé.")
            }
            if rebuildPending { rebuildPending = false; prepare(keepingFeedback: true) }
        }
    }

    /// Opens a new message in the user's mail app with the report attached and a
    /// short, editable description template.
    func sendByEmail() {
        guard case .ready(let url, let findings, _, _) = phase else { return }
        let body = Self.messageBody(findings: findings, fileName: url.lastPathComponent)
        guard let service = NSSharingService(named: .composeEmail),
              service.canPerform(withItems: [body, url]) else {
            emailUnavailable = true
            report(tu("Aucune app de messagerie n’est configurée. Utilisez « Partager » ou « Enregistrer une copie »."), .problem)
            return
        }
        service.subject = "Goalong History \(SoftwareUpdateManager.shared.currentVersion) — rapport de diagnostic"
        service.perform(withItems: [body, url])
        report(tu("Un message avec le rapport en pièce jointe a été préparé. Décrivez le problème, puis envoyez-le."), .success)
    }

    func saveCopy() {
        guard case .ready(let url, _, _, _) = phase else { return }
        let panel = NSSavePanel()
        panel.title = "Enregistrer une copie du diagnostic"
        panel.nameFieldStringValue = url.lastPathComponent
        panel.allowedContentTypes = [.json]; panel.canCreateDirectories = true
        guard panel.runInSight() == .OK, let destination = panel.url else { return }
        let data: Data
        do {
            data = try SupportDiagnostics.readPrivateFile(url, maximum: Self.maximumReportBytes)
        } catch {
            SupportDiagnostics.shared.failure(error, component: .support)
            report(tu("Le rapport n’est plus disponible. Actualisez le rapport, puis réessayez."), .problem)
            return
        }
        do {
            try SupportReportWriter.write(data, to: destination)
            report("Copie enregistrée.", .success)
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        } catch {
            SupportDiagnostics.shared.failure(error, component: .support)
            report(tu("La copie n’a pas pu être enregistrée. Essayez un autre dossier."), .problem)
        }
    }

    private nonisolated static let maximumReportBytes = 16 * 1_024 * 1_024

    func revealReport() {
        guard case .ready(let url, _, _, _) = phase else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func markIssue(journal: SupportDiagnostics = .shared) {
        guard journal.isEnabled else {
            // R9B-43: the finding row already says the journal is off and carries the switch; do not repeat it here.
            report(Self.journalOffFeedback, .problem)
            return
        }
        journal.record(.userMarkedIssue, component: .support)
        report(tu("Repère ajouté à \(GoalongUIFormat.time(Date())). Reproduisez le problème, puis actualisez le rapport."), .success)
    }

    nonisolated static var journalOffFeedback: String { tu("Repère non ajouté. Activez d’abord le journal technique, ci-dessous.") }

    /// R9B-43: the « Journal technique désactivé » finding is fixed in place, then the report is rebuilt.
    func enableJournal(_ journal: SupportDiagnostics = .shared) {
        journal.setEnabled(true)
        prepare()  // clears the old answer, so the new one comes after
        report("Journal technique activé. Les prochains événements seront inclus.", .success)
    }

    func close() { window?.close() }

    /// Escape and ⌘W, as the red button.
    func closeWindow() { window?.performClose(nil) }

    private func windowDidClose() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        window = nil
        phase = .idle
        feedback = nil
        let callback = onClose; onClose = nil
        callback?()
    }

    static func messageBody(findings: [SupportFinding], fileName: String) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let detected = findings.map { "• \($0.title) — \($0.detail)" }.joined(separator: "\n")
        return """
        Bonjour,

        \(tu("[Décrivez en quelques mots ce que vous faisiez, ce qui s’est passé et ce que vous attendiez.]"))

        — Ce que Goalong a détecté —
        \(detected)

        Goalong History \(SoftwareUpdateManager.shared.currentVersion) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)
        Rapport joint : \(fileName) (aucun contenu d’activité, aucune adresse web, aucun texte saisi)
        """
    }
}

struct SupportRequestView: View {
    @ObservedObject var controller: SupportRequestController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    // The answer to the last action sits under the header, in view without scrolling (R-81).
                    if let feedback = controller.feedback {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: controller.feedbackKind.symbol).foregroundStyle(controller.feedbackKind.tint)
                            Text(feedback).foregroundStyle(LHTheme.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 12))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("support-feedback")
                    }
                    detected
                    contents
                }
                .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 20)
            }
            Divider()
            actions.padding(.horizontal, 28).padding(.vertical, 16)
        }
        .frame(minWidth: 540, minHeight: 600)
        .background(LHTheme.pageBackground)
        .foregroundStyle(LHTheme.text)
        .tint(LHTheme.accent)
        .goalongDismissOnOutsideClick(onCancel: { controller.closeWindow() })
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "stethoscope")
                .font(.system(size: 22, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                .frame(width: 28, height: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Signaler un problème").font(LHTheme.sheetTitleFont)
                Text(tu("Goalong prépare un rapport technique pour comprendre ce qui s’est passé. Vous le relisez et choisissez à qui l’envoyer : rien ne part automatiquement."))
                    .font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var reportFailed: Bool {
        if case .failed = controller.phase { return true } else { return false }
    }

    @ViewBuilder private var detected: some View {
        VStack(alignment: .leading, spacing: 10) {
            // A report that could not be prepared is not a finding about the Mac: it gets its own title (UI-13C, 26).
            Text(reportFailed ? "Rapport non préparé" : "Ce que Goalong a détecté")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
            LHCard(padding: 16) {
                VStack(alignment: .leading, spacing: 0) {
                switch controller.phase {
                case .idle, .preparing:
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).progressViewStyle(GoalongSpinnerStyle())
                        Text("Analyse des journaux techniques…").font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                case .failed(let message):
                    VStack(alignment: .leading, spacing: 10) {
                        // Only the glyph carries the danger colour; the sentence stays readable (UI-9 C).
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(LHTheme.danger)
                            Text(message).foregroundStyle(LHTheme.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 13))
                        Button("Réessayer") { controller.prepare() }.buttonStyle(LHSecondaryButtonStyle())
                    }
                case .ready(_, let findings, _, _):
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(Self.shownFindings(findings).enumerated()), id: \.offset) { _, finding in
                            SupportFindingRow(finding: finding, enableJournal: { controller.enableJournal() })
                        }
                    }
                    .accessibilityIdentifier("support-findings")
                }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ce que contient le rapport").font(.system(size: 13, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
            LHCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    contentLine("checkmark.circle.fill", LHTheme.success,
                                "Version de Goalong et de macOS, états des sources et des autorisations, erreurs et leurs codes, mises à jour, espace disque, indices de plantage — sur les 7 derniers jours.")
                    contentLine("minus.circle", LHTheme.secondaryText,
                                tu("Jamais : votre historique, les apps ou sites visités, titres, textes, conversations, captures d’écran, e-mails, mots de passe ou clés."))
                    if case .ready(_, _, let bytes, let events) = controller.phase {
                        HStack(spacing: 12) {
                            Text("\(GoalongUIFormat.count(events, "événement")) technique\(events > 1 ? "s" : ""), \(GoalongUIFormat.bytes(Int64(bytes)))")
                                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            Spacer()
                            // R-81 (R9B-45): refreshing is a direct action, not hidden in « Autres options ».
                            Button("Actualiser le rapport") { controller.prepare() }
                                .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12))
                                .accessibilityIdentifier("support-refresh")
                            Button("Afficher le fichier") { controller.revealReport() }
                                .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12))
                                .accessibilityIdentifier("support-reveal")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func contentLine(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(tint).font(.system(size: 12))
            Text(text).font(.system(size: 12.5)).foregroundStyle(LHTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// « Aucun problème détecté » never sits next to a real finding.
    static func shownFindings(_ findings: [SupportFinding]) -> [SupportFinding] {
        findings.count > 1 ? findings.filter { $0.code != .noProblemDetected } : findings
    }

    /// Why the e-mail button is disabled: the report is still being prepared, it failed, or no mail app can send it.
    var emailHint: String {
        if case .failed = controller.phase { return tu("Réessayez d’abord de préparer le rapport.") }
        if controller.emailUnavailable { return tu("Aucune app de messagerie : utilisez « Partager… ».") }
        return "Disponible quand le rapport est prêt."
    }

    private var actions: some View {
        let ready: URL? = { if case .ready(let url, _, _, _) = controller.phase { return url }; return nil }()
        let canEmail = ready != nil && !controller.emailUnavailable
        // The hint sits under the buttons, full width; no mail app is already said once in the message above.
        return VStack(alignment: .trailing, spacing: 8) {
            actionButtons(ready: ready, canEmail: canEmail)
            if !canEmail && !controller.emailUnavailable {
                Text(emailHint).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityIdentifier("support-email-hint")
            }
        }
    }

    private func actionButtons(ready: URL?, canEmail: Bool) -> some View {
        HStack(spacing: 10) {
            Menu {
                Button("Noter l’heure du problème") { controller.markIssue() }
                    .disabled(!SupportDiagnostics.shared.isEnabled)
                Button("Actualiser le rapport") { controller.prepare() }
                    .disabled(controller.isPreparing)
                Divider()
                Button("Enregistrer une copie…") { controller.saveCopy() }.disabled(ready == nil)
            } label: { Text("Autres options") }
            .menuStyle(.borderlessButton).fixedSize()
            .tint(LHTheme.text) // Lime stays on the main action.
            .accessibilityIdentifier("support-more")
            Spacer()
            // R-81 (R9B-41): the bar keeps the same buttons in every state; held back rather than removed.
            Group {
                if let ready {
                    let share = ShareLink(item: ready, subject: Text("Goalong History — rapport de diagnostic")) {
                        Label("Partager…", systemImage: "square.and.arrow.up")
                    }
                    if controller.emailUnavailable {
                        share.buttonStyle(LHPrimaryButtonStyle())
                    } else {
                        share.buttonStyle(LHSecondaryButtonStyle())
                    }
                } else {
                    Button {} label: { Label("Partager…", systemImage: "square.and.arrow.up") }
                        .buttonStyle(LHSecondaryButtonStyle())
                        .disabled(true)
                }
            }
            .fixedSize()
            .accessibilityIdentifier("support-share")
            if controller.emailUnavailable {
                // R-81 (R9B-44): with no mail app, the copy the message points to takes the e-mail button's place.
                Button("Enregistrer une copie…") { controller.saveCopy() }
                    .buttonStyle(LHSecondaryButtonStyle())
                    .fixedSize()
                    .disabled(ready == nil)
                    .accessibilityIdentifier("support-save-copy")
            } else {
                Group {
                    if canEmail {
                        emailButton.buttonStyle(LHPrimaryButtonStyle())
                    } else {
                        emailButton.buttonStyle(LHSecondaryButtonStyle())
                    }
                }
                .fixedSize()
                .disabled(!canEmail)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("support-email")
            }
        }
    }

    private var emailButton: some View {
        Button {
            controller.sendByEmail()
        } label: {
            Label("Envoyer par e-mail…", systemImage: "envelope")
        }
    }
}

struct SupportFindingRow: View {
    let finding: SupportFinding
    var enableJournal: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).font(.system(size: 14)).frame(width: 18)
                .accessibilityLabel(severityLabel)
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.title).font(.system(size: 13, weight: .semibold))
                Text(finding.detail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                // R-81 (R9B-37): a finding the user can fix leads to the place that fixes it.
                if let action = Self.action(for: finding.code) {
                    Button(action.title) { _ = GoalongWorkspaceOpenPolicy.open(action.url, purpose: .systemSettings) }
                        .buttonStyle(LHSecondaryButtonStyle()).font(.system(size: 12))
                        .padding(.top, 4)
                        .accessibilityIdentifier("support-finding-action-\(finding.code.rawValue)")
                } else if finding.code == .diagnosticsDisabled, let enableJournal {
                    Button(Self.enableJournalTitle, action: enableJournal)
                        .buttonStyle(LHSecondaryButtonStyle()).font(.system(size: 12))
                        .padding(.top, 4)
                        .accessibilityIdentifier("support-finding-action-\(finding.code.rawValue)")
                }
            }
            Spacer(minLength: 0)
        }
    }

    static let enableJournalTitle = "Activer le journal technique"

    struct Action: Equatable {
        let title: String
        let url: URL
    }

    static func action(for code: SupportFinding.Code) -> Action? {
        switch code {
        case .permissionMissing:
            return Action(title: "Ouvrir Réglages Système…",
                          url: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        case .lowDiskSpace:
            return Action(title: "Gérer le stockage…", url: URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
        default:
            return nil
        }
    }

    private var symbol: String {
        switch finding.severity {
        case .error: return "exclamationmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return finding.code == .noProblemDetected ? "checkmark.seal.fill" : "info.circle.fill"
        }
    }
    private var tint: Color {
        switch finding.severity {
        case .error: return LHTheme.danger
        case .warning: return LHTheme.warning
        case .info: return finding.code == .noProblemDetected ? LHTheme.success : LHTheme.secondaryText
        }
    }
    private var severityLabel: String {
        switch finding.severity {
        case .error: return "Problème"
        case .warning: return "Avertissement"
        case .info: return "Information"
        }
    }
}
#endif
