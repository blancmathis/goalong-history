#if os(macOS)
import AppKit
import AppleScreenTime
import LocalHistoryCore
import SwiftUI

/// The pause of Réglages: the full stop (`GoalongGlobalPause`) and the pause of the recording alone, in one line and one
/// card. The stops of a protected surveillance ask first, as everywhere (`JevStopGate`).
@MainActor final class SettingsPause: ObservableObject {
    @Published private(set) var state = GoalongGlobalPause.load()
    /// The recording alone is paused (menu bar).
    @Published var recordingPaused = false
    /// The end of the pause of the recording alone; the full stop has its own.
    @Published var recordingPauseEnd: Date?
    @Published var error: String?
    @Published var confirmingRepair = false
    private let model: DashboardViewModel

    init(model: DashboardViewModel) { self.model = model }

    /// Nil = nothing is paused.
    var title: String? {
        let now = GoalongToday.now
        return state.invalid ? "Réglage de pause abîmé" : state.blocksActivity ? RecordingPauseWindow.title("Suspendu", end: state.endsAt, now: now)
            : recordingPaused ? RecordingPauseWindow.title("Enregistrement en pause", end: recordingPauseEnd, now: now) : nil
    }
    var detail: String {
        if state.invalid { return "Rien n’est enregistré, par sécurité. Goalong peut réparer le réglage." }
        return state.blocksActivity ? "Rien n’est enregistré. Tes règles restent actives." : "Ton historique reste là. Rien de nouveau n’est enregistré."
    }

    func reload() { state = .load() }
    func mayPause() -> Bool { JevStopGate.confirm(action: "Tout suspendre") }
    /// After the sheet that says what stops.
    @discardableResult func pause(_ length: RecordingPauseLength, recordingWasPaused: Bool) -> Bool {
        change(true, recordingWasPaused, end: length.end(from: GoalongToday.now))
    }
    func resume(recordingWasPaused: Bool) {
        if state.invalid { confirmingRepair = true }
        else if state.blocksActivity { change(false, recordingWasPaused) }
        else { model.togglePause() }
    }
    func repair() {
        do { state = try GoalongGlobalPause.repairAndResume() } catch { self.error = GoalongUserFacingError.message(error) }
    }
    @discardableResult private func change(_ paused: Bool, _ recordingWasPaused: Bool, end: Date? = nil) -> Bool {
        do {
            state = try GoalongGlobalPause.setPaused(paused, recordingWasPaused: recordingWasPaused, endsAt: end)
            return true
        } catch { self.error = GoalongUserFacingError.message(error); return false }
    }
}

/// Réglages of the new interface (T-portage, lot C1): the title and the search on one line, « Apparence », eight parts that
/// open, « Téléphone ». Every setting of the former panes is on a line or in the sheet of a line (`SettingsRow`).
@MainActor struct SettingsNewPage: View {
    let model: DashboardViewModel
    @ObservedObject var navigationStore: DashboardNavigation
    @ObservedObject var settingsStore: DashboardSettingsState
    @ObservedObject var runtimeStore: DashboardRuntimeState
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @StateObject private var pause: SettingsPause
    @State private var opened: Set<SettingsFold>
    @State private var sheet: SettingsSheet?
    @State private var search: String
    @State private var failure: String?
    /// The part an address asks to show, once.
    @State private var target: SettingsFold?
    @FocusState private var searching: Bool
    @Environment(\.goalongDefaults) private var defaults
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system.rawValue

    /// What the gallery and the tests open the page on.
    struct Start { var opened: Set<SettingsFold> = []; var search = "" }
    static var start = Start()

    private func followPause() {
        pause.recordingPaused = access == .paused
        pause.recordingPauseEnd = runtimeStore.runtime.manualPause.end
    }
    private func resume() { pause.resume(recordingWasPaused: runtimeStore.runtime.state == .paused) }

    init(model: DashboardViewModel) {
        self.model = model
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        _pause = StateObject(wrappedValue: SettingsPause(model: model))
        _opened = State(initialValue: Self.start.opened)
        _search = State(initialValue: Self.start.search)
    }

    private var filter: SettingsFilter { SettingsFilter(found: SettingsRow.search(search, in: SettingsRow.offered(newInterface: GoalongNewInterface.isOffered(in: defaults)))) }
    private var access: GoalongRecordingStateNotice.Kind? {
        GoalongRecordingStateNotice.kind(localEnabled: consents.isEnabled(.localComputerHistory), globallyPaused: pause.state.blocksActivity,
                                         dashboardVisible: runtimeStore.recordingStatusIsLive, runtime: runtimeStore.runtime.state,
                                         captureHealth: runtimeStore.runtime.captureHealth?.state)
    }

    var body: some View {
        GeometryReader { area in
            let layout = HomeLayout(width: area.size.width), narrow = layout.isNarrow
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        head.padding(.bottom, narrow ? 18 : 20)
                        content
                    }
                    .frame(maxWidth: HomeLayout.column).padding(.horizontal, layout.margin).padding(.top, layout.top).padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: target) { fold in
                    guard let fold else { return }
                    target = nil
                    // The part opens in this update: scroll once it has its height.
                    DispatchQueue.main.async { proxy.scrollTo(fold, anchor: .top) }
                }
            }
            .sheet(item: $sheet) { value in
                SettingsSheetView(sheet: value, model: model, pause: pause, maxHeight: max(420, area.size.height - 160), open: { sheet = $0 }) { sheet = nil }
            }
        }
        .background(HomeTheme.canvas).foregroundStyle(HomeTheme.ink)
        .background(Button("") { searching = true }.keyboardShortcut("f", modifiers: .command)
            .opacity(0).accessibilityHidden(true).allowsHitTesting(false))
        .accessibilityIdentifier("settings-page")
        .onAppearWhenShown { pause.reload(); followPause(); follow() }
        .onChange(of: access) { _ in followPause() }
        .onChange(of: runtimeStore.runtime.manualPause) { _ in followPause() }
        .onChange(of: navigationStore.settingsPane) { _ in DispatchQueue.main.async { follow() } }
        .onReceive(navigationStore.sectionRequests) { section in
            // A sheet belongs to this page: it goes with it.
            if section == .settings { DispatchQueue.main.async { follow() } } else { sheet = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in pause.reload() }
        .alert(GoalongGlobalPauseText.repairTitle, isPresented: $pause.confirmingRepair) {
            Button("Annuler", role: .cancel) {}
            Button(GoalongGlobalPauseText.repair) { pause.repair() }
        } message: { Text(GoalongGlobalPauseText.repairMessage) }
        .alert(GoalongGlobalPauseText.failureTitle, isPresented: Binding(get: { pause.error != nil }, set: { if !$0 { pause.error = nil } })) {
            Button("Fermer", role: .cancel) {}
        } message: { Text(pause.error ?? "") }
        .alert("Réglage non modifié", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("Fermer", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    // MARK: Title and search

    private var head: some View {
        HStack(spacing: 20) {
            Text("Réglages").homeText(26, .medium, tracking: -0.6, HomeTheme.strong).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            HStack(spacing: 9) {
                HomeIcon(path: HomeIcons.search, size: 14, stroke: 1.8).foregroundStyle(HomeTheme.muted)
                TextField("", text: $search).textFieldStyle(.plain).homeText(13, HomeTheme.ink).focused($searching)
                    .overlay(alignment: .leading) {
                        if search.isEmpty {
                            Text("Chercher un réglage ou une action").homeText(13, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel("Chercher un réglage ou une action").accessibilityIdentifier("settings-search")
                    .onExitCommand { search = ""; searching = false }
                if !search.isEmpty {
                    Button { search = "" } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                        .buttonStyle(HomeIconButtonStyle()).accessibilityLabel("Effacer la recherche").padding(.trailing, -6)
                }
            }
            .padding(.horizontal, 11).frame(width: 280, height: 34)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(searching ? HomeTheme.lineStrong : HomeTheme.border, lineWidth: 1))
        }
    }

    // MARK: The cards

    @ViewBuilder private var content: some View {
        let filter = self.filter
        VStack(alignment: .leading, spacing: 12) {
            if !filter.searching { states }
            if filter.shows(.appearance) {
                HStack {
                    Text(SettingsRow.appearance.title).homeText(15, .semibold, tracking: -0.2, HomeTheme.strong)
                    Spacer(minLength: 12)
                    SettingsSegments(title: SettingsRow.appearance.title, options: AppAppearance.allCases.map { ($0, $0.title) },
                                     selection: AppAppearance(rawValue: appearance) ?? .system, id: "settings-appearance") {
                        appearance = $0.rawValue
                        AppAppearance.apply()
                    }
                }
                .padding(.horizontal, 24).frame(height: 57).homeCard(shadow: true)
            }
            ForEach(SettingsFold.allCases.filter(filter.shows)) { fold in self.fold(fold, filter: filter).id(fold) }
            if filter.found?.isEmpty == true {
                Text(SettingsRow.note(search) ?? "Aucun réglage pour « \(search.trimmingCharacters(in: .whitespacesAndNewlines)) ».").homeText(13, HomeTheme.muted)
                    .frame(maxWidth: .infinity).frame(height: 82).homeCard(shadow: true).accessibilityIdentifier("settings-search-empty")
            }
            if filter.shows(.phone) {
                Button { model.selectSection(.phone) } label: {
                    HStack(spacing: 12) {
                        Text(SettingsRow.phone.title).homeText(15, .semibold, tracking: -0.2, HomeTheme.strong)
                        Spacer(minLength: 12)
                        Text("Voir ta journée sur ton téléphone").homeText(12, HomeTheme.muted).lineLimit(1)
                        HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 1.6).foregroundStyle(HomeTheme.faint)
                    }
                    .padding(.horizontal, 24).frame(height: 55)
                }
                .buttonStyle(HomeRowButtonStyle(radius: HomeTheme.cardRadius)).homeCard(shadow: true).accessibilityIdentifier("settings-phone")
            }
        }
    }

    /// While searching, a part shows the lines found: open, whatever the member left.
    private func isOpen(_ fold: SettingsFold, _ filter: SettingsFilter) -> Binding<Bool> {
        Binding(get: { filter.searching || opened.contains(fold) }, set: { open in
            guard !filter.searching else { return }
            if open { opened.insert(fold) } else { opened.remove(fold) }
        })
    }

    @ViewBuilder private func fold(_ fold: SettingsFold, filter: SettingsFilter) -> some View {
        let context = SettingsFoldContext(model: model, filter: filter, locked: settingsStore.configLocked, accessLost: access == .permissions || access == .input,
                                          missingAccess: access == .input ? "Surveillance de l’entrée" : "Accessibilité",
                                          open: { isOpen($0, filter) }, sheet: { sheet = $0 }, fail: { failure = $0 })
        switch fold {
        case .extras: SettingsExtrasFold(context: context)
        case .records: SettingsRecordsFold(context: context, pause: pause, resume: resume)
        case .leaves: SettingsLeavesFold(context: context)
        case .work, .blocking:
            SettingsWorkFold(half: fold, context: context, onOpen: { sheet = .work($0) }, onDefinition: { sheet = .definition },
                             onModules: { sheet = .modules }, onBlocking: { model.selectSection(.blocking) })
        case .comfort: SettingsComfortFold(context: context)
        case .data: SettingsDataFold(context: context)
        case .mac: SettingsMacFold(context: context)
        }
    }

    @ViewBuilder private var states: some View {
        SettingsConfigCard(model: model)
        if let title = pause.title {
            SettingsStateCard(icon: HomeIcons.pause, title: title, detail: pause.detail, id: "settings-state-pause") {
                Button(pause.state.invalid ? "Réparer…" : "Reprendre") { resume() }.buttonStyle(HomeMainButtonStyle(small: true))
                    .accessibilityIdentifier("goalong-global-pause")
            }
            .padding(.bottom, 8)
        } else if access == .permissions || access == .input {
            let missing = JournalText.missingAccess(titles: JournalText.missesTitles(runtimeStore.runtime))
            SettingsStateCard(icon: HomeIcons.eyeOff, title: access == .input ? "Goalong ne reçoit plus tes frappes ni tes clics" : missing.title,
                              detail: access == .input ? "Une partie de ton activité peut manquer." : missing.text, id: "settings-state-access") {
                Button(access == .input ? "Vérifier l’accès" : "Rétablir l’accès") { sheet = .access }.buttonStyle(HomeMainButtonStyle(small: true))
            }
            .padding(.bottom, 8)
        }
        if StorageHealth.isLow(runtimeStore.freeDiskBytes), let free = runtimeStore.freeDiskBytes {
            SettingsStateCard(icon: HomeIcons.disk, title: "Ce Mac est presque plein",
                              detail: "\(StorageHealth.formatted(free)) libres. Sous \(StorageHealth.lowSpaceThresholdText) environ, macOS peut empêcher l’enregistrement.", id: "settings-state-disk") {
                Button("Libérer de la place") { reveal(.mac) }.buttonStyle(HomeSecondaryButtonStyle())
            }
            .padding(.bottom, 8)
        }
        SettingsNoticeCards()
    }

    // MARK: Addresses

    private func reveal(_ fold: SettingsFold) { search = ""; opened.insert(fold); target = fold }

    /// A link from another page: the part it names, then its sheet. Taken once, whether this page was already kept or not.
    private func follow() {
        if let request = navigationStore.workRequest {
            navigationStore.workRequest = nil
            reveal(request.part?.fold ?? .work)
            sheet = request.part.map(SettingsSheet.work)
        }
        guard let address = SettingsAddress(navigationStore.settingsPane) else { return }
        navigationStore.settingsPane = .home
        reveal(address.fold)
        sheet = address.sheet
    }
}

/// config.json cannot be read: what is applied, and the only ways out. Nothing is written over it until the member chooses.
@MainActor struct SettingsConfigCard: View {
    let model: DashboardViewModel
    @ObservedObject var settingsStore: DashboardSettingsState
    @State private var confirmingReset = false

    init(model: DashboardViewModel) {
        self.model = model
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
    }

    var body: some View {
        if let notice = settingsStore.configNotice {
            SettingsStateCard(icon: HomeIcons.alert, title: settingsStore.configLocked ? "Tes réglages sont illisibles" : "Tes réglages ont changé", detail: tu(notice), id: "settings-config-unreadable") {
                Button("Ouvrir le fichier") { model.openConfiguration() }.buttonStyle(HomeLinkButtonStyle())
                if settingsStore.configLocked { Button("Réinitialiser…") { confirmingReset = true }.buttonStyle(HomeLinkButtonStyle()).padding(.leading, 8) }
                Button("Recharger") { model.reloadConfigurationFromSettings() }.buttonStyle(HomeSecondaryButtonStyle()).padding(.leading, 8)
            }
            .padding(.bottom, 8)
            .alert("Réinitialiser les réglages ?", isPresented: $confirmingReset) {
                Button("Annuler", role: .cancel) {}
                Button("Réinitialiser", role: .destructive) { model.resetConfigurationFromSettings() }
            } message: {
                Text("Le fichier illisible est conservé à côté sous le nom config.damaged-<date>.json. Les réglages par défaut le remplacent.")
            }
        } else if let backup = settingsStore.configBackupName {
            Text("Ancien fichier conservé : \(backup)").homeText(12, HomeTheme.muted).accessibilityIdentifier("settings-config-backup")
        }
    }
}

/// A version is ready, or the last session stopped badly.
@MainActor private struct SettingsNoticeCards: View {
    @ObservedObject private var updates = SoftwareUpdateManager.shared
    @ObservedObject private var continuity = BackgroundContinuityController.shared

    var body: some View {
        if let version = updates.availableVersion {
            SettingsStateCard(icon: HomeIcons.replan, title: "La version \(version) est prête", detail: "Tes réglages et ton historique restent.", id: "settings-state-update") {
                Button("Installer…") { updates.showAvailableUpdate() }.buttonStyle(HomeMainButtonStyle(small: true)).disabled(updates.isPreparingAvailableUpdate)
            }
            .padding(.bottom, 8)
        }
        if let notice = continuity.interruptionNotice {
            SettingsStateCard(icon: HomeIcons.alert, title: "Goalong s’est arrêté sans prévenir", detail: tu(notice), id: "settings-state-interruption") {
                Button("Compris") { continuity.dismissInterruptionNotice() }.buttonStyle(HomeSecondaryButtonStyle())
            }
            .padding(.bottom, 8)
        }
    }
}
#endif
