#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// One calm line at the top of every page when something needs the user: nothing is
/// being recorded, the disk is nearly full, or an update just finished. Each state
/// says what happens next and offers the single most useful action.
struct GoalongAttentionBanner: View {
    let model: DashboardViewModel
    @ObservedObject var navigationStore: DashboardNavigation
    @ObservedObject var runtimeStore: DashboardRuntimeState
    @ObservedObject private var updates = SoftwareUpdateManager.shared
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    /// The global pause banner already says nothing is recorded: storage alerts wait for the resume.
    @State private var globalPause = GoalongGlobalPause.load()

    enum Notice: Equatable {
        /// The cause that stops all recording, shown in place of a storage alert (HL-45).
        case recordingCause
        case storage(CaptureStorageFailureKind)
        case lowSpace(Int64)
        case updated(from: String, to: String)
    }

    /// Tests show one notice without the slot rules (the slot reads the shared consent store).
    private let forcedNotice: Notice?

    init(model: DashboardViewModel, showing forcedNotice: Notice? = nil) {
        self.model = model
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        self.forcedNotice = forcedNotice
    }

    private var notice: Notice? {
        if let forcedNotice { return forcedNotice }
        return Self.notice(runtime: runtimeStore, localEnabled: consents.isEnabled(.localComputerHistory),
            globallyPaused: globalPause.blocksActivity, section: navigationStore.selectedSection,
            updatedFrom: updates.updatedFromVersion, currentVersion: updates.currentVersion)
    }

    /// The one notice the banner shows, read by the window's banner stack too (T-052 lot 3b, point 17).
    static func notice(runtime runtimeStore: DashboardRuntimeState, localEnabled: Bool, globallyPaused: Bool,
                       section: DashboardSection, updatedFrom: String?, currentVersion: String) -> Notice? {
        let slot = currentStorageSlot(runtime: runtimeStore, localEnabled: localEnabled,
            globallyPaused: globallyPaused, section: section)
        let storageProblem = runtimeStore.runtime.storageFailure != nil || runtimeStore.freeDiskBytes.map(StorageHealth.isLow) == true
        if storageProblem, slot == .recordingCause { return .recordingCause }
        let namedByJournal = section == .history && GoalongNewInterface.current
        if slot == .storage, let kind = runtimeStore.runtime.storageFailure, !namedByJournal { return .storage(kind) }
        if slot == .storage, let free = runtimeStore.freeDiskBytes, StorageHealth.isLow(free),
           !(namedByJournal && runtimeStore.runtime.storageFailure != nil), !(section == .settings && GoalongNewInterface.current) { return .lowSpace(free) }
        if let updatedFrom { return .updated(from: updatedFrom, to: currentVersion) }
        return nil
    }

    /// Activité (also the landing page) shows its own recording notice (GoalongAnalyticsPage).
    /// The Journal of the new interface too, for the recording and for the storage (JournalDayPage), and Réglages, for the
    /// recording and for the disk (SettingsNewPage).
    static var pagesWithRecordingNotice: Set<DashboardSection> {
        GoalongNewInterface.current ? [.overview, .analytics, .history, .settings] : [.overview, .analytics]
    }

    enum StorageSlot: Equatable { case storage, recordingCause, none }

    /// HL-45 (écran 45): never zero banner, only one. A cause that stops all recording (off, paused, permission)
    /// comes first: nothing is written then, the storage failure may be old. The global pause has its own banner;
    /// on Activité the recording notice of the page is that one banner. Otherwise the storage alert shows.
    static func storageSlot(globallyPaused: Bool, recording: GoalongRecordingStateNotice.Kind?,
                            recordingNoticeOnPage: Bool) -> StorageSlot {
        if globallyPaused { return .none }
        switch recording {
        case .off?, .paused?, .permissions?: return recordingNoticeOnPage ? .none : .recordingCause
        case .input?, nil: return .storage
        }
    }

    /// The one reading of the slot, for the banner and for the pages that must not repeat it (R8-6).
    static func currentStorageSlot(runtime runtimeStore: DashboardRuntimeState, localEnabled: Bool,
                                   globallyPaused: Bool, section: DashboardSection) -> StorageSlot {
        storageSlot(globallyPaused: globallyPaused,
            recording: GoalongRecordingStateNotice.kind(localEnabled: localEnabled, globallyPaused: globallyPaused,
                dashboardVisible: runtimeStore.recordingStatusIsLive, runtime: runtimeStore.runtime.state,
                captureHealth: runtimeStore.runtime.captureHealth?.state),
            recordingNoticeOnPage: pagesWithRecordingNotice.contains(section))
    }

    var body: some View {
        Group { content }
            .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in globalPause = .load() }
    }

    @ViewBuilder private var content: some View {
        if notice == .recordingCause {
            VStack(spacing: 0) {
                GoalongRecordingStateNotice(model: model)
                    .padding(.horizontal, LHTheme.pageInset).padding(.vertical, 12)
                Divider()
            }
        } else if let notice {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: symbol(notice)).font(.system(size: 16, weight: .semibold)).foregroundStyle(tint(notice))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title(notice)).font(.system(size: 13, weight: .semibold))
                        // Short details fit one line at the window's width: the three banners keep one height (UI-13C, 45).
                        Text(detail(notice)).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    actions(notice)
                }
                .padding(.horizontal, LHTheme.pageInset).padding(.vertical, 12)
                .goalongAlertSurface(tint: tint(notice), corner: nil)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("attention-banner")
                Divider()
            }
        }
    }

    private func symbol(_ notice: Notice) -> String {
        switch notice {
        case .storage(let kind): return Self.storageSymbol(kind)
        // The internal disk, not an external drive (read as a car at 16 pt).
        case .lowSpace: return "internaldrive"
        case .recordingCause: return "record.circle"
        case .updated: return "checkmark.seal.fill"
        }
    }

    /// R-90 (R9C-41): a refused write is an access problem, so a padlock, not a disk.
    static func storageSymbol(_ kind: CaptureStorageFailureKind) -> String {
        kind == .permissionDenied ? "lock.fill" : "internaldrive"
    }

    /// R-90: the folder refuses the write (EACCES, EPERM, read-only volume). Full Disk Access fixes none of these
    /// for an app that is not sandboxed, so the way out is the folder's own permissions, opened in the Finder.
    static let storageRefusedTitle = "Enregistrement interrompu : le dossier refuse l’écriture"
    static let storageRefusedDetail = "macOS refuse à Goalong l’écriture dans son dossier d’historique : ses droits ont changé, ou le disque est en lecture seule. Dans le Finder, sélectionnez ce dossier, choisissez Fichier › Lire les informations › Partage et permissions, donnez « Lecture et écriture » à votre compte, puis actualisez."
    static let storageRefusedOpenTitle = "Afficher le dossier dans le Finder"
    static let storageRefusedRefreshTitle = "Actualiser"

    /// One alert style in the whole app (T-043 R-7): every problem is yellow; only the update confirmation is green.
    private func tint(_ notice: Notice) -> Color {
        switch notice {
        case .storage: return LHTheme.warning
        case .recordingCause: return LHTheme.warning
        case .lowSpace: return LHTheme.warning
        case .updated: return LHTheme.success
        }
    }

    private func title(_ notice: Notice) -> String {
        switch notice {
        case .recordingCause: return ""
        case .storage(.diskFull): return "Enregistrement interrompu : le disque est plein"
        case .storage(.permissionDenied): return Self.storageRefusedTitle
        case .storage: return "Enregistrement interrompu"
        case .lowSpace: return "Espace disque presque plein"
        case .updated(_, let version): return "Goalong est à jour, version \(version)"
        }
    }

    private func detail(_ notice: Notice) -> String {
        switch notice {
        case .recordingCause: return ""
        case .storage(.diskFull):
            return "Libérez de l’espace : l’enregistrement reprendra seul, l’interruption restera visible."
        // UI-15A (40, 45): the refused write says its cause and how to repair it; UI-16C: and where.
        case .storage(.permissionDenied):
            return Self.storageRefusedDetail
        case .storage:
            return "Goalong réessaie seul. Si cela dure, signalez-le : le rapport contient la cause, pas votre activité."
        case .lowSpace(let free):
            return "Il reste \(StorageHealth.formatted(free)). macOS peut bientôt empêcher Goalong d’enregistrer."
        case .updated(let previous, _):
            return "La mise à jour depuis la version \(previous) s’est bien déroulée. Vos réglages et votre historique sont conservés."
        }
    }

    // UI-13C (45): one action per storage banner, same place; the report only when the disk refused a write.
    @ViewBuilder private func actions(_ notice: Notice) -> some View {
        switch notice {
        case .recordingCause: EmptyView()
        case .storage(.diskFull):
            manageStorageButton(primary: true)
        case .storage(.permissionDenied):
            HStack(spacing: 8) {
                Button(Self.storageRefusedOpenTitle) {
                    NSWorkspace.shared.activateFileViewerSelecting([AppPaths.applicationSupportDirectory])
                }
                .buttonStyle(LHSecondaryButtonStyle())
                Button(Self.storageRefusedRefreshTitle) { model.refreshEverything() }
                    .buttonStyle(LHQuietButtonStyle())
            }
        case .storage:
            Button("Signaler le problème…") { SupportRequestController.shared.present() }
                .buttonStyle(LHSecondaryButtonStyle())
        case .lowSpace:
            manageStorageButton(primary: false)
        case .updated:
            HStack(spacing: 8) {
                Button("Nouveautés") { updates.openRollingReleasePage() }.buttonStyle(LHSecondaryButtonStyle())
                Button { updates.acknowledgeUpdateConfirmation() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
                }
                .buttonStyle(LHQuietButtonStyle())
                .accessibilityLabel("Masquer")
                .help("Masquer")
            }
        }
    }

    @ViewBuilder private func manageStorageButton(primary: Bool) -> some View {
        let button = Button("Gérer le stockage…") {
            GoalongWorkspaceOpenPolicy.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!, purpose: .systemSettings)
        }
        if primary { button.buttonStyle(LHPrimaryButtonStyle()) } else { button.buttonStyle(LHSecondaryButtonStyle()) }
    }
}
#endif
