#if os(macOS)
import AgentActivity
import AppKit
import LocalHistoryCore
import SwiftUI

/// The one sheet of the page, never one over another.
enum SourcesSheet: Identifiable, Equatable {
    case mac, pause, pair, device(String), source(SourceKind), activate(SourceKind, SourceAccessStatus?), health, projects
    var id: String {
        switch self {
        case .mac: return "mac"
        case .pause: return "pause"
        case .pair: return "pair"
        case .device(let id): return "device-\(id)"
        case .source(let kind): return "source-\(kind.rawValue)"
        case .activate(let kind, _): return "activate-\(kind.rawValue)"
        case .health: return "health"
        case .projects: return "projects"
        }
    }
}

/// « Sources » of the new interface: this Mac, the linked phones, and what Goalong reads. Nothing here opens a new way
/// to give or take an access: the page calls the functions that already do.
struct SourcesPage: View {
    let model: DashboardViewModel
    var links = SourcesLinks()
    @ObservedObject private var runtimeStore: DashboardRuntimeState
    @ObservedObject private var settingsStore: DashboardSettingsState
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var phones = PhoneLinkRuntime.shared
    @ObservedObject private var goals: GoalsCenter
    @ObservedObject private var time: GoalTimeCenter
    @ObservedObject private var work = GoalongWorkStore.shared
    @StateObject private var sources = SourcesModel()
    @StateObject private var pause: SettingsPause
    @StateObject private var system = GoalongSystemSourcesModel()
    @StateObject private var developer = GoalongDeveloperModel()
    @State private var sheet: SourcesSheet?
    @State private var revision = 0
    /// The week was read again, or an answer changed: what serves a goal is counted again.
    @State private var usesRevision = 0
    @State private var resuming = false
    @AppStorage("goalong.sources.gitIdeaDismissed") private var ideaDismissed = false
    @Environment(\.sourceAccessCheck) private var checkAccess

    /// What the gallery opens the page on.
    static var start: SourcesSheet?

    init(model: DashboardViewModel, links: SourcesLinks = SourcesLinks()) {
        self.model = model
        self.links = links
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        _settingsStore = ObservedObject(wrappedValue: model.settingsStore)
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        let goals = GoalsCenter.current
        _goals = ObservedObject(wrappedValue: goals)
        _time = ObservedObject(wrappedValue: goals.time)
        _pause = StateObject(wrappedValue: SettingsPause(model: model))
        _sheet = State(initialValue: Self.start)
    }

    private struct Request: Equatable { let revision: Int; let visible: Bool }
    private struct UsesRequest: Equatable { let revision: Int; let visible: Bool; let goals: [Goal] }
    private var facts: SourceFacts { sources.facts }
    /// Nil links: no tag and no bar. A source at a stop says only that.
    private var served: [SourceKind: SourceServed] {
        guard links.openGoal != nil else { return [:] }
        return sources.uses.filter { facts.state($0.key) == .connected }.compactMapValues { SourceServed($0, rules: goals.rules) }
    }

    var body: some View {
        GeometryReader { area in
            let layout = HomeLayout(width: area.size.width)
            ScrollView { content(layout) }
        }
        .background(HomeTheme.canvas)
        .accessibilityIdentifier("sources-page")
        .sheet(item: $sheet, onDismiss: { sources.cancelConnect(); reread() }) { sheetView($0) }
        .onAppearWhenShown { resumeSetup(); reread() }
        .taskWhenShown(id: Request(revision: revision, visible: runtimeStore.dashboardIsVisible)) {
            guard runtimeStore.dashboardIsVisible else { return }
            await sources.load()
            usesRevision += 1
            if !ideaDismissed { await sources.lookForProjects(developer) }
            if !Task.isCancelled { GoalongSwitchTiming.end(DashboardSection.sources.rawValue, stage: "data", last: true) }
        }
        .taskWhenShown(id: UsesRequest(revision: usesRevision, visible: runtimeStore.dashboardIsVisible, goals: goals.book.goals)) { await loadUses() }
        .onChange(of: work.verdicts) { _ in usesRevision += 1 }
        .onChange(of: time.rules) { _ in usesRevision += 1 }
        .onChange(of: consents.document) { _ in reread() }
        .onChange(of: phones.revision) { _ in sources.refreshChoices(devices: phones.devices.count) }
        .onReceive(navigationStore.sectionRequests) { section in if section != .sources { sheet = nil; sources.forgetRemoved() } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in
            if navigationStore.selectedSection == .sources { reread() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in pause.reload(); reread() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if runtimeStore.dashboardIsVisible { reread() }
        }
        .alert(GoalongGlobalPauseText.repairTitle, isPresented: $pause.confirmingRepair) {
            Button("Annuler", role: .cancel) {}
            Button(GoalongGlobalPauseText.repair) { pause.repair() }
        } message: { Text(GoalongGlobalPauseText.repairMessage) }
        .alert(GoalongGlobalPauseText.failureTitle, isPresented: Binding(get: { pause.error != nil }, set: { if !$0 { pause.error = nil } })) {
            Button("Fermer", role: .cancel) {}
        } message: { Text(pause.error ?? "") }
    }

    /// Never before the first week is read.
    private func loadUses() async {
        guard usesRevision > 0, runtimeStore.dashboardIsVisible, links.openGoal != nil else { return }
        goals.refresh()
        await sources.loadUses(GoalTimeReader(analytics: model.analyticsReader), goals: goals.rules, time: time.rules, verdicts: work.verdicts)
    }
    /// The choices and the permissions again, then the week.
    private func reread() {
        pause.reload()
        sources.refreshChoices(devices: phones.devices.count)
        sources.checkAccess(checkAccess)
        revision += 1
    }
    /// macOS restarted Goalong for an access asked here: the setup goes on.
    private func resumeSetup() {
        for kind in SourceKind.allCases {
            if let capability = kind.capability, PermissionRecovery.takeSetupReturn(for: capability) { resuming = true; sheet = .activate(kind, nil); return }
        }
    }

    // MARK: Page

    private func content(_ layout: HomeLayout) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            if let kind = sources.removed, facts.state(kind) == .off { removedRow(kind) }
            if sources.suggestsProjects, !ideaDismissed { idea }
            block("Appareils", note: phones.devices.isEmpty ? nil : "Mêmes règles, séances et limites sur tous") {
                SourceDevices(devices: phones.devices, mac: macState, seen: isRecent, open: { sheet = $0 })
                if phones.removalNotSaved {
                    HStack(spacing: 12) {
                        Text(tu(PhoneLinkPage.removalNotSavedText)).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Réessayer") { phones.retrySave() }.buttonStyle(HomeSecondaryButtonStyle())
                    }
                }
            }
            let shown = self.served
            block("Connecté", legend: facts.linked.compactMap { shown[$0] }) { connected(layout, shown) }
            if !facts.ready.isEmpty { block("Prêtes à connecter") { tiles(layout) } }
            SourcesSoon()
        }
        .frame(maxWidth: 1_024)
        .padding(.horizontal, layout.margin).padding(.top, layout.top).padding(.bottom, 56)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        HStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Sources").homeText(26, .medium, tracking: -0.6, HomeTheme.strong).accessibilityAddTraits(.isHeader)
                Text(facts.count(macIsStopped: macState.short != nil && !macState.isPaused)).homeText(13, HomeTheme.muted).accessibilityIdentifier("sources-count")
            }
            Spacer(minLength: 8)
            if !facts.ready.isEmpty {
                // The tiles are often on screen already: the button opens the choice itself.
                Menu {
                    ForEach(facts.ready) { kind in Button(kind.name) { choose(kind) } }
                } label: { Text("+ Ajouter une source") }
                .menuStyle(.button).buttonStyle(HomeSecondaryButtonStyle()).menuIndicator(.hidden).fixedSize().disabled(settingsStore.configLocked)
                .accessibilityLabel("Ajouter une source").accessibilityIdentifier("sources-add")
            }
        }
        .frame(height: HomeLayout.titleHeight)
    }

    private func choose(_ kind: SourceKind) { sheet = kind == .health ? .health : .source(kind) }

    /// « Retirer » asks nothing: it is taken back here.
    private func removedRow(_ kind: SourceKind) -> some View {
        HStack(spacing: 12) {
            Text(sources.problem ?? "\(kind.name) : retiré. Rien n’est effacé.").homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Annuler") { putBack(kind) }.buttonStyle(HomeSecondaryButtonStyle()).disabled(sources.connecting != nil || settingsStore.configLocked)
                .accessibilityLabel("Annuler, remettre \(kind.name)").accessibilityIdentifier("sources-undo-remove")
            Button { sources.forgetRemoved() } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Fermer").accessibilityLabel("Fermer")
        }
        .padding(.leading, 24).padding(.trailing, 16).padding(.vertical, 12).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("sources-removed")
    }
    /// The same road as « Connecter »: the access is checked again. No sheet when it is still there.
    private func putBack(_ kind: SourceKind) {
        sources.connect(kind, check: checkAccess, needsAccess: { sheet = .activate(kind, $0) }, done: { connected(kind) })
    }

    private var idea: some View {
        HStack(spacing: 12) {
            Text("Si tu connectes tes projets Git, je verrai tes commits, pas seulement ton temps de travail.").homeText(13, HomeTheme.body)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Connecter") { sheet = .source(.projects) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityLabel("Connecter les projets Git")
            Button { ideaDismissed = true } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Ne plus proposer").accessibilityLabel("Ne plus proposer")
        }
        .padding(.leading, 24).padding(.trailing, 16).padding(.vertical, 12).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("sources-idea")
    }

    private func block<Content: View>(_ title: String, note: String? = nil, legend: [SourceServed] = [], @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(title).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let note { Text(note).homeText(12, HomeTheme.muted) }
                if !legend.isEmpty { SourceLegend(served: legend) }
            }
            content()
        }
        .padding(.top, 8)
    }

    @ViewBuilder private func connected(_ layout: HomeLayout, _ served: [SourceKind: SourceServed]) -> some View {
        let linked = facts.linked
        if linked.isEmpty {
            Text("Rien pour l’instant. Choisis une source plus bas : tu verras ce qu’elle lit avant d’accepter.").homeText(13, HomeTheme.muted)
                .frame(maxWidth: .infinity, minHeight: 78).padding(.horizontal, 24).homeCard(shadow: true).accessibilityIdentifier("sources-none")
        } else {
            VStack(spacing: 0) {
                ForEach(linked) { kind in
                    if kind != linked.first { HomeLine() }
                    SourceRow(kind: kind, state: facts.state(kind), missing: kind == .calendar ? facts.remindersNotice?.cause : nil, week: sources.week.text(kind, lastHealthDay: sources.lastHealthDate),
                              tools: sources.week.tools.map(\.provider), isNarrow: layout.isNarrow, served: served[kind], hasTags: !layout.isNarrow && !served.isEmpty,
                              openGoal: links.openGoal) { sheet = .source(kind) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous)).homeCard(shadow: true)
        }
    }

    private func tiles(_ layout: HomeLayout) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: layout.isNarrow ? 1 : 3)
        return LazyVGrid(columns: columns, spacing: layout.isNarrow ? 12 : 14) {
            ForEach(facts.ready) { kind in
                SourceTile(kind: kind, isNarrow: layout.isNarrow, isLocked: settingsStore.configLocked) { choose(kind) }
            }
        }
    }

    // MARK: State

    private func isRecent(_ device: PhoneLinkDevice) -> Bool {
        guard phones.isEnabled, let seen = device.lastSeen else { return false }
        return abs(GoalongToday.now.timeIntervalSince(seen)) < 10 * 60 // both ways: the clock may move back
    }
    private var macState: SourceMacState {
        SourceMacState(notice: GoalongRecordingStateNotice.kind(localEnabled: consents.isEnabled(.localComputerHistory), globallyPaused: pause.state.blocksActivity,
            dashboardVisible: runtimeStore.recordingStatusIsLive, runtime: runtimeStore.runtime.state, captureHealth: runtimeStore.runtime.captureHealth?.state),
            isOff: !consents.isEnabled(.localComputerHistory), isPaused: pause.state.blocksActivity || pause.state.invalid || runtimeStore.runtime.state == .paused)
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ value: SourcesSheet) -> some View {
        let close = { sheet = nil }
        switch value {
        case .mac:
            SourceMacSheet(settingsStore: settingsStore, state: macState, onChoose: { close(); model.openRecordingSettings() },
                           onPause: { if pause.mayPause() { sheet = .pause } },
                           onResume: { pause.resume(recordingWasPaused: runtimeStore.runtime.state == .paused); close() },
                           onAccess: { if runtimeStore.runtime.accessibilityGranted { model.openInputMonitoringSettings() } else { model.openAccessibilitySettings() } }, onClose: close).goalongControls()
        case .pause: SettingsPauseSheet(pause: pause, model: model, onClose: close)
        case .pair: SourcePairSheet(phones: phones, onMore: { close(); model.selectSection(.phone) }, onClose: close)
        case .device(let id):
            SourceDeviceSheet(phones: phones, id: id, onMore: { close(); model.selectSection(.phone) }, onClose: close)
        case .source(let kind):
            SourceSheet(kind: kind, sources: sources, isLocked: settingsStore.configLocked, onConnect: { connect(kind) }, onRepair: repair,
                        onOpen: { open(kind) }, onClose: close)
        case .activate(let kind, let status):
            if let capability = kind.capability {
                SourceActivationSheet(capability: capability, surface: .settings, prepare: {}, check: checkAccess, initialStatus: status, resumingAfterRestart: resuming)
                    .goalongControls().onDisappear { resuming = false; if consents.isEnabled(capability) { connected(kind) } }
            }
        case .health: GoalongHealthImportSheet().goalongControls()
        case .projects: GoalongDeveloperProjectsSheet().goalongControls().goalongDismissOnOutsideClick()
        }
    }

    private func connect(_ kind: SourceKind) {
        sources.connect(kind, check: checkAccess, needsAccess: { sheet = .activate(kind, $0) }, done: { sheet = kind == .projects ? .projects : nil; connected(kind) })
    }
    /// macOS asks for the agenda once, right after the choice.
    private func connected(_ kind: SourceKind) {
        guard kind == .calendar else { return }
        Task { await system.requestCalendarPermissions(); reread() }
    }
    private func repair(_ stop: SourceStop) {
        switch stop.repair {
        case .calendarSettings: GoalongCalendarSettings.open()
        case .remindersSettings: GoalongCalendarSettings.open(pane: "Privacy_Reminders")
        case .askCalendar: Task { await system.requestCalendarPermissions(); reread() }
        case .folders: sheet = nil; model.selectSection(.agentActivity)
        case .access(let status):
            if status.hasSettingsAction { SourceAccessService.openAccess(status) } else { reread() }
        }
    }
    /// The way on from a source: its page, its projects, its import.
    private func open(_ kind: SourceKind) {
        switch kind {
        case .calendar: sheet = nil; model.selectSection(.calendar)
        case .health: sheet = .health
        case .conversations: sheet = nil; model.selectSection(.agentActivity)
        case .screenTime: sheet = nil; model.selectSection(.screenTime)
        case .projects: sheet = .projects
        }
    }
}

/// This Mac as a device.
struct SourceMacState: Equatable {
    var notice: GoalongRecordingStateNotice.Kind?
    var isOff = false
    var isPaused = false
    /// Under the name, only when something is not as usual.
    var short: String? { isOff ? "Rien n’est enregistré" : isPaused ? "En pause" : needsAccess ? "À l’arrêt" : nil }
    var needsAccess: Bool { notice == .permissions || notice == .input }
}

// MARK: Pieces

/// Three tiles on a line, joined by a thin line; the green point says that the phone spoke in the last ten minutes.
private struct SourceDevices: View {
    let devices: [PhoneLinkDevice]
    let mac: SourceMacState
    let seen: (PhoneLinkDevice) -> Bool
    let open: (SourcesSheet) -> Void

    private enum Cell: Identifiable {
        case mac, device(PhoneLinkDevice), add
        var id: String { switch self { case .mac: return "mac"; case .device(let value): return value.id; case .add: return "add" } }
    }
    private var rows: [[Cell]] {
        let all = [.mac] + devices.map(Cell.device) + (devices.count < PhoneLinkState.maximumDevices ? [.add] : [])
        return stride(from: 0, to: all.count, by: 3).map { Array(all[$0..<min($0 + 3, all.count)]) }
    }

    var body: some View {
        VStack(spacing: 14) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { index in
                        if index > 0 { joint(index < row.count ? row[index] : nil) }
                        if index < row.count { tile(row[index]) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1).accessibilityHidden(true) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func joint(_ cell: Cell?) -> some View {
        ZStack {
            switch cell {
            case .device(let device)?:
                SourceLine().stroke(HomeTheme.lineStrong, lineWidth: 1)
                if seen(device) { Circle().fill(HomeTheme.lime).frame(width: 7, height: 7).padding(4).background(HomeTheme.canvas) }
            case .add?: SourceLine().stroke(HomeTheme.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            default: Color.clear
            }
        }
        .frame(width: 28, height: 12).accessibilityHidden(true)
    }

    @ViewBuilder private func tile(_ cell: Cell) -> some View {
        switch cell {
        case .mac: device("Mac", detail: mac.short, icon: SourceIcons.laptop, id: "mac") { open(.mac) }
        case .device(let value):
            device(value.name, detail: nil, icon: value.platform == "web" ? SourceIcons.web : SourceIcons.phone, id: value.id,
                   status: seen(value) ? "vu à l’instant" : nil) { open(.device(value.id)) }
        case .add:
            Button { open(.pair) } label: {
                Text("+ Connecter un appareil").homeText(13, .medium, HomeTheme.muted).lineLimit(1).frame(maxWidth: .infinity).frame(height: 71)
            }
            .buttonStyle(HomeRowButtonStyle(radius: HomeTheme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous)
                .strokeBorder(HomeTheme.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 4])).allowsHitTesting(false))
            .accessibilityLabel("Connecter un appareil").accessibilityIdentifier("sources-add-device")
        }
    }

    private func device(_ name: String, detail: String?, icon: Path, id: String, status: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                SourceGlyph(path: icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).homeText(14, .semibold, HomeTheme.ink).lineLimit(1)
                    if let detail { Text(detail).homeText(12, HomeTheme.muted).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).frame(maxWidth: .infinity).frame(height: 71)
        }
        .buttonStyle(HomeRowButtonStyle(radius: HomeTheme.cardRadius)).homeCard()
        .accessibilityLabel([name, detail, status].compactMap { $0 }.joined(separator: ", ")).accessibilityIdentifier("sources-device-\(id)")
    }
}
private struct SourceLine: Shape {
    func path(in rect: CGRect) -> Path { Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) } }
}

/// The drawings of this page, in the hand of the menu.
enum SourceIcons {
    static let laptop = HomePathData.path("M2.5 19h19M5 5.5h14v10H5z")
    static let phone = HomePathData.path("M8.5 3h7a1.5 1.5 0 0 1 1.5 1.5v15a1.5 1.5 0 0 1-1.5 1.5h-7A1.5 1.5 0 0 1 7 19.5v-15A1.5 1.5 0 0 1 8.5 3zM11 18h2")
    static let web = HomePathData.path("M12 3.5a8.5 8.5 0 1 0 0 17a8.5 8.5 0 1 0 0-17zM3.5 12h17M12 3.5c3 2.6 3.8 5.4 3.8 8.5c0 3.1 -0.8 5.9 -3.8 8.5c-3 -2.6 -3.8 -5.4 -3.8 -8.5c0 -3.1 0.8 -5.9 3.8 -8.5z")
    static let branch = HomePathData.path("M7 8.5v7M17 10.5c0 3.5 -4 3.5 -6.5 4M7 3.5a2.5 2.5 0 1 0 0 5a2.5 2.5 0 1 0 0 -5zM7 15.5a2.5 2.5 0 1 0 0 5a2.5 2.5 0 1 0 0 -5zM17 5.5a2.5 2.5 0 1 0 0 5a2.5 2.5 0 1 0 0 -5z")
}

/// A line drawing on a quiet ground.
struct SourceGlyph: View {
    let path: Path
    var size: CGFloat = 36
    var body: some View {
        HomeIcon(path: path, size: size * 0.5, stroke: 1.7).foregroundStyle(HomeTheme.ink).frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).fill(HomeTheme.chip))
    }
}

/// The picture of a source: the app's own when this Mac has it, else a drawing.
struct SourcePicture: View {
    let kind: SourceKind
    var tools: [AgentProvider] = []
    var size: CGFloat = 36

    var body: some View {
        Group {
            switch kind {
            case .calendar:
                if let image = Self.calendarApp { SiteLogoTile(image: image, size: size) } else { SourceGlyph(path: HomeIcons.calendar, size: size) }
            case .health:
                tile(HomeTone(0xFFFFFF, 0xF4F4F4).color) {
                    Image(systemName: "heart.fill").font(.system(size: size * 0.42))
                        .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.36, blue: 0.62), Color(red: 1, green: 0.12, blue: 0.25)], startPoint: .top, endPoint: .bottom))
                        .offset(x: size * 0.13, y: -size * 0.12)
                }
            case .conversations: conversations
            case .screenTime:
                tile(LinearGradient(colors: [Color(red: 0.42, green: 0.40, blue: 0.93), Color(red: 0.33, green: 0.28, blue: 0.80)], startPoint: .top, endPoint: .bottom)) {
                    Image(systemName: "hourglass").font(.system(size: size * 0.46, weight: .medium)).foregroundStyle(.white)
                }
            case .projects: SourceGlyph(path: SourceIcons.branch, size: size)
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }

    private func tile<Ground: ShapeStyle, Content: View>(_ ground: Ground, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        return shape.fill(ground).overlay(content()).overlay(shape.strokeBorder(HomeTheme.ink.opacity(0.11), lineWidth: 1))
    }
    /// The two tools read the most, one over the other; Claude Code and Codex before the first reading.
    private var conversations: some View {
        let names = (tools.isEmpty ? [.claudeCode, .codex] : tools).compactMap(Self.logo).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let images = names.prefix(2).compactMap(SiteLogos.image(named:))
        return ZStack {
            if images.count == 2 {
                SiteLogoTile(image: images[0], size: size * 0.66).offset(x: -size * 0.17, y: -size * 0.17)
                SiteLogoTile(image: images[1], size: size * 0.66).offset(x: size * 0.17, y: size * 0.17)
            } else if let image = images.first { SiteLogoTile(image: image, size: size) }
        }
    }
    private static func logo(_ provider: AgentProvider) -> String? {
        switch provider {
        case .claudeCode: return "claude"
        case .codex: return "chatgpt"
        case .cursor: return "cursor"
        default: return nil
        }
    }
    private static let calendarApp: NSImage? = {
        let path = "/System/Applications/Calendar.app"
        return FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
    }()
}

private struct SourceRow: View {
    let kind: SourceKind
    let state: SourceState
    /// The source works, but a part of it does not.
    let missing: String?
    let week: String?
    let tools: [AgentProvider]
    let isNarrow: Bool
    /// The goal it serves and the part of its time, when both are known.
    var served: SourceServed?
    /// A source of the list has a tag: every row keeps its column. Never in a narrow window, where the bar and VoiceOver say it.
    var hasTags = false
    var openGoal: ((UUID) -> Void)?
    let action: () -> Void

    private static let tagWidth: CGFloat = 190
    private var weekWidth: CGFloat { isNarrow ? 180 : 210 }
    private var stop: SourceStop? { if case .stopped(let stop) = state { return stop }; return nil }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 20) {
                HStack(spacing: 14) {
                    SourcePicture(kind: kind, tools: tools)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.name).homeText(14, .semibold, HomeTheme.ink).lineLimit(1)
                        Text(stop?.cause ?? missing ?? kind.detail).homeText(13, HomeTheme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if hasTags { Color.clear.frame(width: Self.tagWidth, height: 1) }
                VStack(alignment: .leading, spacing: 6) {
                    Group {
                        if stop != nil { Text("À l’arrêt").homeText(13, .medium, HomeTheme.error) } else { Text(week ?? "").homeText(13, .medium, HomeTheme.ink).monospacedDigit() }
                    }
                    .lineLimit(1).minimumScaleFactor(0.9)
                    if let served { SourceBar(served: served).help("\(served.spoken). \(SourceServed.measure(kind)).") }
                }
                .frame(width: weekWidth, alignment: .leading)
                HomeIcon(path: HomeIcons.chevron, size: 16, stroke: 1.6).foregroundStyle(HomeTheme.faint)
            }
            .padding(.horizontal, 24).frame(height: 78)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 0))
        .accessibilityLabel([kind.name, stop.map { "À l’arrêt. \($0.cause)" } ?? week, missing, served?.spoken].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("source-row-\(kind.rawValue)")
        // Over the row, not in it: a button inside a button gets no click.
        .overlay(alignment: .trailing) {
            if hasTags, let served, let openGoal {
                GoalTag(name: served.name, more: served.more, maximumWidth: nil) { openGoal(served.goal) }
                    .frame(width: Self.tagWidth, alignment: .leading).padding(.trailing, 24 + 16 + 20 + weekWidth + 20)
                    .accessibilityIdentifier("source-goal-\(kind.rawValue)")
            }
        }
    }
}

private struct SourceTile: View {
    let kind: SourceKind
    let isNarrow: Bool
    let isLocked: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SourcePicture(kind: kind, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.name).homeText(13, .semibold, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                Text(kind.detail).homeText(12, HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Connecter", action: action).buttonStyle(HomeSecondaryButtonStyle()).disabled(isLocked && kind != .health)
                .accessibilityLabel("Connecter \(kind.name)").accessibilityIdentifier("source-connect-\(kind.rawValue)")
        }
        .padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: .infinity, minHeight: isNarrow ? 61 : 98, maxHeight: .infinity).homeCard()
        .accessibilityElement(children: .contain)
    }
}

/// Named, never a button: nothing in Goalong reads them.
private struct SourcesSoon: View {
    private let names = [("GitHub", "github"), ("Linear", "linear"), ("Strava", "strava"), ("Oura", nil), ("Notion", "notion"), ("Spotify", "spotify"), ("Whoop", nil)]

    var body: some View {
        HStack(spacing: 14) {
            Text("Prochainement").homeText(12, .medium, HomeTheme.muted).fixedSize()
            ViewThatFits(in: .horizontal) {
                chips(names)
                VStack(alignment: .leading, spacing: 8) { chips(Array(names.prefix(4))); chips(Array(names.dropFirst(4))) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24).padding(.vertical, 12).frame(minHeight: 50).homeCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Prochainement : \(names.map(\.0).joined(separator: ", "))").accessibilityIdentifier("sources-soon")
    }
    private func chips(_ names: [(String, String?)]) -> some View {
        HStack(spacing: 10) {
            ForEach(names, id: \.0) { name, logo in
                HStack(spacing: 6) {
                    if let image = logo.flatMap(SiteLogos.image(named:)) { SiteLogoTile(image: image, size: 16) } else { SiteLetterTile(letter: String(name.prefix(1)), size: 16) }
                    Text(name).homeText(12, .medium, HomeTheme.muted).lineLimit(1).fixedSize()
                }
                .padding(.horizontal, 9).frame(height: 24).background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.chip))
            }
        }
    }
}
#endif
