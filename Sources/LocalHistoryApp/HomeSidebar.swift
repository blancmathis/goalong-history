#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The dashboard's two columns in the new interface: the menu, 240 wide (64, icons only, in a window of 900 or less),
/// and the page. Read from the window's width in the same layout pass, so no frame shows the wrong menu.
struct HomeShellLayout: Layout {
    static let wide: CGFloat = 240, narrow: CGFloat = 64, narrowWindow: CGFloat = 900

    static func menuWidth(window: CGFloat) -> CGFloat { window <= narrowWindow ? narrow : wide }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1_240, height: 790))
        return CGSize(width: size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let menu = Self.menuWidth(window: bounds.width)
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: menu, height: bounds.height))
        guard subviews.count > 1 else { return }
        subviews.last?.place(at: CGPoint(x: bounds.minX + menu, y: bounds.minY),
                             proposal: ProposedViewSize(width: max(0, bounds.width - menu), height: bounds.height))
    }
}

/// The menu of the new interface. Its own list and its own look; what the old sidebar does stays: recording state, update
/// button, shortcuts, the Ambiance download, the lit entry of a secondary page.
struct HomeSidebar: View {
    let model: DashboardViewModel
    @ObservedObject var navigationStore: DashboardNavigation
    @ObservedObject var runtimeStore: DashboardRuntimeState
    @ObservedObject private var updates = SoftwareUpdateManager.shared
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var modules = GoalongModuleStore.shared
    @ObservedObject private var ambianceDownload = AmbianceDownloadSignal.shared
    @ObservedObject private var sounds = SoundsDeck.shared
    @ObservedObject private var pages = ExtraPageStore.shared
    @AppStorage(GoalongNewInterface.key) private var stored: Bool?
    /// Why the new interface stays on, after a click that was refused.
    @State private var oldInterfaceRefusal: String?
    @State private var globalPause = GoalongGlobalPause.load()
    /// Entries wait under the bottom of a low window.
    @State private var hasMoreBelow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: DashboardViewModel) {
        self.model = model
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
    }

    private var selection: DashboardSection {
        DashboardSection.homeMenuSelection(selected: navigationStore.selectedSection, highlighted: navigationStore.highlightedSidebarSection)
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 100
            VStack(alignment: .leading, spacing: 0) {
                // A low window scrolls the entries alone; the bottom stays. One copy of the entries: `ViewThatFits` built
                // them twice at each click. The scroll view goes to the edges, so it does not cut the shadow of the lit entry.
                GeometryReader { area in
                    ScrollViewReader { scroll in
                        ScrollView(.vertical, showsIndicators: false) {
                            entries(compact: compact).padding(.horizontal, 14)
                                .background(GeometryReader { list in
                                    // What lies under the bottom: it changes with a scroll, and with the window too.
                                    Color.clear.preference(key: HomeMenuBottom.self, value: list.frame(in: .named("home-menu")).maxY - area.size.height)
                                })
                        }
                        .homeMenuBounce()
                        .coordinateSpace(name: "home-menu")
                        .onPreferenceChange(HomeMenuBottom.self) { below in
                            // Half an entry at least: the rounding of the layout is not « more below ».
                            let more = below > 12
                            if more != hasMoreBelow { hasMoreBelow = more }
                        }
                        .onAppear { scroll.scrollTo(selection) } // own layout
                        .onChange(of: selection) { value in withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scroll.scrollTo(value) } }
                    }
                }
                .overlay(alignment: .bottom) { if hasMoreBelow { moreBelow } }
                .padding(.horizontal, -14)
                .padding(.bottom, 12)
                if let now = sounds.now, modules.isEnabled(.ambiance), selection != .ambiance {
                    SoundsMiniPlayer(now: now, compact: compact, toggle: { sounds.toggle() }, open: { model.selectSection(.ambiance) })
                        .padding(.bottom, 12)
                }
                foot(compact: compact)
            }
            .padding(.top, 20).padding(.bottom, 18).padding(.horizontal, 14)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .background(HomeTheme.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(HomeTheme.border).frame(width: 1) }
        .onAppearWhenShown { updates.refreshAvailableUpdate() }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in globalPause = .load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-menu")
    }

    /// The entries fade out and a small arrow says that the menu goes on (D41).
    private var moreBelow: some View {
        LinearGradient(colors: [HomeTheme.sidebar.opacity(0), HomeTheme.sidebar], startPoint: .top, endPoint: .bottom).frame(height: 40)
            .overlay(alignment: .bottom) {
                HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).rotationEffect(.degrees(90)).foregroundStyle(HomeTheme.muted)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func entries(compact: Bool) -> some View {
        let groups = DashboardSection.homeMenuGroups(modules: modules.enabled, choices: pages.choices, showing: navigationStore.selectedSection)
        return VStack(alignment: .leading, spacing: 0) {
            brand(compact: compact)
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                if index > 0 {
                    Rectangle().fill(HomeTheme.border).frame(height: 1)
                        .padding(.vertical, 14).padding(.horizontal, compact ? 0 : 8)
                }
                VStack(spacing: 4) { ForEach(group) { entry($0, compact: compact).id($0) } }
            }
        }
    }

    private func brand(compact: Bool) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.brand)
                .frame(width: 32, height: 32)
                .overlay(HomeOtto(width: 22).foregroundStyle(HomeTheme.onBrand))
            if !compact { Text("Goalong").homeText(15, .semibold, tracking: -0.3, HomeTheme.ink) }
        }
        .frame(maxWidth: compact ? .infinity : nil, alignment: compact ? .center : .leading)
        .padding(.top, 4).padding(.bottom, 20).padding(.horizontal, compact ? 0 : 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Goalong")
    }

    private func entry(_ section: DashboardSection, compact: Bool) -> some View {
        let selected = selection == section
        let pill = section.sidebarPill(ambianceDownloading: ambianceDownload.downloading && modules.enabled.contains(.ambiance))
        return Button {
            // « Objectifs » while a goal is open: back to the list.
            if section == .goals, navigationStore.selectedSection == .goals { GoalsCenter.current.open(nil) }
            model.selectSection(section)
        } label: {
            HStack(spacing: 10) {
                HomeIcon(path: section.homeMenuIcon)
                if !compact {
                    Text(section.simpleTitle).lineLimit(1)
                    if let pill { Text(pill).font(.system(size: 11)).foregroundStyle(HomeTheme.muted).lineLimit(1) }
                    Spacer(minLength: 0)
                }
            }
        }
        .buttonStyle(HomeMenuButtonStyle(selected: selected, compact: compact))
        .help(section.homeMenuTooltip)
        .modifier(TrainingMenuMark(section: section, compact: compact))
        .accessibilityIdentifier("home-menu-\(section.rawValue)")
        .accessibilityLabel([section.simpleTitle, pill].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Bottom

    private func foot(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let version = updates.availableVersion { update(version: version, compact: compact) }
            status(compact: compact)
            Rectangle().fill(HomeTheme.border).frame(height: 1).padding(.top, 4).padding(.bottom, 8)
            entry(.settings, compact: compact)
            Button {
                oldInterfaceRefusal = GoalongNewInterface.offRefusal
                guard oldInterfaceRefusal == nil else { return }
                GoalongNewInterface.follow(false)
                stored = false
                // Accueil exists only in the new interface: its place is Activité.
                if navigationStore.selectedSection.isNewInterfaceOnly { model.selectSection(.overview) }
            } label: {
                if compact {
                    HomeIcon(path: HomeIcons.back, size: 14).foregroundStyle(HomeTheme.muted)
                } else {
                    HStack(spacing: 0) {
                        Text("Revenir à l’ancienne interface").font(.system(size: 12)).foregroundStyle(HomeTheme.muted).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }
            .buttonStyle(HomeMenuButtonStyle(selected: false, compact: compact, height: 28))
            .help("Revenir à l’ancienne interface (Réglages › Agent et confort)")
            .accessibilityLabel("Revenir à l’ancienne interface")
            .accessibilityIdentifier("home-menu-old-interface")
            .alert("La nouvelle interface reste allumée", isPresented: Binding(get: { oldInterfaceRefusal != nil }, set: { if !$0 { oldInterfaceRefusal = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(oldInterfaceRefusal ?? "")
            }
        }
    }

    /// What the state row leads to: the same places as the old sidebar.
    private var statusTarget: (help: String, open: () -> Void) {
        if !consents.isEnabled(.localComputerHistory) { return ("Ouvrir les réglages d’enregistrement", { model.openRecordingSettings() }) }
        let runtime = runtimeStore.runtime
        if runtime.state == .permissionsMissing || runtime.state == .inputTapUnavailable {
            return ("Ouvrir Réglages › Ce Mac", { model.openSettingsPane(.permissions) })
        }
        if runtime.storageFailure != nil { return ("Ouvrir Réglages › Ce Mac", { model.openSettingsPane(.storage) }) }
        return ("Ouvrir \(GoalongPageName.trends)", { model.selectSection(.overview) })
    }

    private func status(compact: Bool) -> some View {
        let recording = consents.isEnabled(.localComputerHistory), target = statusTarget
        let storageNamed = GoalongAttentionBanner.currentStorageSlot(runtime: runtimeStore, localEnabled: recording,
            globallyPaused: globalPause.blocksActivity, section: navigationStore.selectedSection) == .storage
        let named = runtimeStore.runtime.sidebarTitle(recordingEnabled: recording, globallyPaused: globalPause.blocksActivity,
                                                      storageNamedByBanner: storageNamed)
        // The same words as Accueil.
        let title = named == "Enregistrement suspendu" ? "Enregistrement en pause" : named
        return Button(action: target.open) {
            HStack(spacing: 10) {
                Circle().fill(recording && !globalPause.blocksActivity ? runtimeStore.runtime.displayTint : HomeTheme.faint)
                    .frame(width: 7, height: 7).frame(width: 16)
                if !compact {
                    Text(title).font(.system(size: 12)).foregroundStyle(HomeTheme.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if runtimeStore.runtime.needsAttention {
                        HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 1.8).foregroundStyle(HomeTheme.faint)
                    }
                }
            }
        }
        .buttonStyle(HomeMenuButtonStyle(selected: false, compact: compact, height: 30))
        .help(compact ? "\(title). \(target.help)" : target.help)
        .accessibilityLabel(title)
        .accessibilityHint(target.help)
        .accessibilityIdentifier("home-menu-status")
    }

    private func update(version: String, compact: Bool) -> some View {
        Button { updates.showAvailableUpdate() } label: {
            HStack(spacing: 10) {
                if updates.isPreparingAvailableUpdate {
                    ProgressView().controlSize(.small).frame(width: 16)
                } else {
                    Image(systemName: "arrow.down.circle").font(.system(size: 14)).frame(width: 16).accessibilityHidden(true)
                }
                if !compact {
                    Text(updates.isPreparingAvailableUpdate ? "Préparation…" : "Mise à jour \(version)").lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
            }
        }
        .buttonStyle(HomeMenuButtonStyle(selected: true, compact: compact))
        .disabled(updates.isPreparingAvailableUpdate)
        .help("Installer la version \(version)")
        .accessibilityLabel("Mise à jour disponible : installer la version \(version)")
    }
}

private struct HomeMenuBottom: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private extension View {
    /// Entries that fit do not move under the fingers.
    @ViewBuilder func homeMenuBounce() -> some View {
        if #available(macOS 13.3, *) { scrollBounceBehavior(.basedOnSize) } else { self }
    }
}

extension DashboardSection {
    /// The drawing of a menu entry of the new interface.
    var homeMenuIcon: Path {
        switch self {
        case .home: return HomeIcons.home
        case .habits: return HomeIcons.habits
        case .goals: return HomeIcons.goals
        case .calendar: return HomeIcons.calendar
        case .sources: return HomeIcons.sources
        case .history: return HomeIcons.history
        case .blocking: return HomeIcons.blocking
        case .ambiance: return HomeIcons.sounds
        case .braise: return HomeIcons.screen
        case .practices: return HomeIcons.practices
        case .training: return HomeIcons.training
        case .breathe: return HomeIcons.breathe
        case .food: return HomeIcons.food
        case .settings: return HomeIcons.settings
        default: return HomeIcons.activity
        }
    }
}

/// A menu row: 34 high, radius 6. The selected one is a white tab with a light shadow.
private struct HomeMenuButtonStyle: ButtonStyle {
    let selected: Bool
    let compact: Bool
    var height: CGFloat = 34

    func makeBody(configuration: Configuration) -> some View { Row(style: self, configuration: configuration) }

    private struct Row: View {
        let style: HomeMenuButtonStyle
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .font(.system(size: 13, weight: style.selected ? .medium : .regular))
                .foregroundStyle(style.selected ? HomeTheme.active : hovered ? HomeTheme.strong : HomeTheme.body)
                .padding(.horizontal, style.compact ? 0 : 10)
                .frame(maxWidth: .infinity, minHeight: style.height, alignment: style.compact ? .center : .leading)
                .background {
                    if style.selected {
                        shape.fill(HomeTheme.navOn).shadow(color: HomeTheme.navShadow, radius: 1, y: 1)
                    } else if hovered || configuration.isPressed {
                        shape.fill(HomeTheme.navHover)
                    }
                }
                .contentShape(shape)
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.15), value: hovered)
        }
    }
}
#endif
