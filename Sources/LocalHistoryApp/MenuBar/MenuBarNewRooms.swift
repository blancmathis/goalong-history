#if os(macOS)
import Ambiance
import SwiftUI

/// The head of a room: back, and its name in the middle.
private struct MenuBarRoomHead: View {
    let title: String
    let back: () -> Void
    var body: some View {
        ZStack {
            Text(title).homeText(15, .semibold, HomeTheme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
            HStack {
                Button(action: back) { HomeIcon(path: MenuBarIcons.back, size: 17) }
                    .buttonStyle(MenuBarRoundButtonStyle()).help("Retour").accessibilityLabel("Retour").accessibilityIdentifier("menubar-back")
                Spacer(minLength: 0)
            }
        }
        .frame(height: 32).padding(.horizontal, -8).padding(.top, -8)
    }
}

/// 50 pt, 15 pt text, what it is worth on the right.
private struct MenuBarRow<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            Text(title).homeText(15, HomeTheme.ink).lineLimit(1)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 50)
    }
}
private struct MenuBarRule: View {
    var body: some View { Rectangle().fill(HomeTheme.ink.opacity(0.07)).frame(height: 1).accessibilityHidden(true) }
}
private struct MenuBarPart: View {
    let title: String
    var body: some View {
        Text(title).homeText(13, .medium, HomeTheme.soft).padding(.top, 26).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Séance

struct MenuBarSessionRoom: View {
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject var store: PreparedSessionStore

    private var canChoose: Bool { model.focusRun == nil && model.concentrationEnabled && model.dayAction?.isRoutine != true }
    private var hasPrepared: Bool { store.document.last != nil || !store.document.sessions.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuBarRoomHead(title: canChoose ? "Séance" : "Séances préparées") { model.show(.main) }
            if canChoose { choose }
            if hasPrepared { prepared }
        }
        .padding(MenuBarNewPanel.margin)
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 10) {
            GoalongSegmentedControl("Type de séance", selection: $model.focusKind, options: [.free, .pomodoro], fills: true) {
                $0 == .pomodoro ? "Pomodoro" : "Libre"
            }
            if model.focusKind == .pomodoro {
                GoalongSegmentedControl("Durée", selection: $model.focusMinutes, options: model.focusMinuteChoices, fills: true) {
                    BlockingFormat.duration(minutes: $0)
                }
            }
            Button("Se concentrer") {
                model.startFocus()
                if model.focusRun != nil { model.show(.main) }
            }
            .buttonStyle(MenuBarBigButtonStyle()).keyboardShortcut(.defaultAction).disabled(model.focusStartBlocked).padding(.top, 14)
            .accessibilityIdentifier("menubar-session-start")
            if let reason = model.focusBlockedReason {
                Text(tu(reason)).homeText(13, HomeTheme.soft).frame(maxWidth: .infinity).padding(.top, 6)
            }
        }
        .padding(.top, 22)
    }

    private var prepared: some View {
        VStack(alignment: .leading, spacing: 0) {
            if canChoose { MenuBarPart(title: "Séances préparées") } else { Color.clear.frame(height: 14) }
            if let last = store.document.last {
                MenuBarRow(title: "Dernière séance") {
                    if store.document.shortcut != .none {
                        Text(store.document.shortcut.title).homeText(13, HomeTheme.faint).accessibilityLabel("Raccourci : \(store.document.shortcut.title)")
                    }
                    Button("Relancer") { launch(last) }.buttonStyle(MenuBarSoftButtonStyle(height: 32)).accessibilityLabel("Relancer la dernière séance").accessibilityIdentifier("menubar-relaunch")
                }
            }
            ForEach(Array(store.document.sessions.prefix(4).enumerated()), id: \.element.id) { index, session in
                if index > 0 || store.document.last != nil { MenuBarRule() }
                MenuBarRow(title: session.name) {
                    Button("Lancer") { launch(session) }.buttonStyle(MenuBarSoftButtonStyle(height: 32)).accessibilityLabel("Lancer \(session.name)")
                }
            }
        }
    }

    private func launch(_ session: PreparedSession) {
        model.launchPrepared(session)
        model.show(.main)
    }
}

// MARK: - Sons

struct MenuBarSoundsRoom: View {
    @ObservedObject var model: MenuBarPanelModel
    @State private var tab: AmbianceSource.Kind?

    private static let kinds: [AmbianceSource.Kind] = [.focus, .relax, .texture, .ownFile]
    private var tabs: [AmbianceSource.Kind] { Self.kinds.filter { kind in model.ambianceSources.contains { $0.kind == kind } } }
    private var shown: AmbianceSource.Kind { tab ?? model.ambianceCurrent?.kind ?? tabs.first ?? .focus }

    var body: some View {
        let source = model.ambianceCurrent
        VStack(spacing: 0) {
            MenuBarRoomHead(title: GoalongPageName.sounds) { model.show(.main) }
            if let source {
                SoundWaveLine(id: source.id, playing: model.ambiancePlaying, tone: SoundsCatalog.tone(source.kind))
                    .frame(height: 104).padding(.horizontal, -MenuBarNewPanel.margin).padding(.top, 14)
            }
            Text(source.map { SoundsCatalog.name(of: $0) } ?? "Choisir un son").homeText(25, .semibold, tracking: -0.1, HomeTheme.ink).lineLimit(1)
                .padding(.top, source == nil ? 26 : 14)
            if source != nil { Text(MenuBarSoundWords.kind(model)).homeText(14, HomeTheme.soft).padding(.top, 4) }
            MenuBarSoundError(model: model).padding(.top, model.ambianceError == nil ? 0 : 10)
            keys.padding(.top, 18)
            HStack(spacing: 12) {
                HomeIcon(path: MenuBarIcons.quiet, size: 16).foregroundStyle(HomeTheme.soft)
                HomeSlider(value: $model.ambianceVolume, label: "Volume", spoken: GoalongUIFormat.percent(model.ambianceVolume * 100), id: "menubar-volume")
            }
            .frame(width: 216).padding(.top, 24)
            shelf.padding(.top, 28)
        }
        .frame(maxWidth: .infinity).padding(MenuBarNewPanel.margin)
    }

    private var keys: some View {
        HStack(spacing: 26) {
            side(MenuBarIcons.previous, "Précédent", action: model.playPrevious)
            Button { if model.ambianceCurrent == nil { model.openSounds() } else { model.togglePlay() } } label: {
                SoundGlyph(pause: model.ambiancePlaying).frame(width: 25, height: 25).foregroundStyle(HomeTheme.onInk)
            }
            .buttonStyle(SoundRoundButtonStyle(size: 72, ground: HomeTheme.ink, hover: HomeTheme.inkHover))
            .help(MenuBarSoundWords.play(model)).accessibilityLabel(MenuBarSoundWords.play(model)).accessibilityIdentifier("menubar-player-play")
            side(MenuBarIcons.skip, "Suivant", action: model.playNext)
        }
    }

    private func side(_ path: Path, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { MenuBarSolid(path: path, size: 22).foregroundStyle(model.canSkipSound ? HomeTheme.ink : HomeTheme.faint) }
            .buttonStyle(MenuBarRoundButtonStyle(size: 46)).disabled(!model.canSkipSound).help(label).accessibilityLabel(label)
    }

    private var shelf: some View {
        VStack(spacing: 16) {
            if tabs.count > 1 {
                GoalongSegmentedControl("Type de son", selection: Binding(get: { shown }, set: { tab = $0 }), options: tabs) { SoundsCatalog.kindName($0) }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(model.ambianceSources.filter { $0.kind == shown }) { source in
                        MenuBarCover(source: source, playing: model.ambiancePlaying && source.id == model.ambianceCurrent?.id) {
                            source.isAvailable ? model.play(source) : model.openSounds()
                        }
                    }
                }
                .padding(.horizontal, MenuBarNewPanel.margin)
            }
            .id(shown).padding(.horizontal, -MenuBarNewPanel.margin)
        }
    }
}

/// A sound: its tone, its wave, its name. One that is not on this Mac opens the page that gets it.
private struct MenuBarCover: View {
    let source: AmbianceSource
    let playing: Bool
    let action: () -> Void

    var body: some View {
        let tone = SoundsCatalog.tone(source.kind), name = SoundsCatalog.name(of: source), shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                SoundWaveStill(id: source.id, kind: source.kind).foregroundStyle(playing ? HomeTheme.onBrand : HomeTheme.ink.opacity(0.55))
                    .padding(.horizontal, 24).frame(width: 118, height: 118).background(shape.fill(tone.opacity(playing ? 1 : 0.3)))
                Text(name).homeText(13, .medium, source.isAvailable ? HomeTheme.ink : HomeTheme.muted).lineLimit(1).truncationMode(.tail)
                    .frame(width: 118, alignment: .leading)
            }
            .opacity(source.isAvailable ? 1 : 0.55)
        }
        .buttonStyle(MenuBarLineButtonStyle())
        .help(source.isAvailable ? name : "\(name) : à télécharger dans \(GoalongPageName.sounds)")
        .accessibilityLabel(source.isAvailable ? name : "\(name), à télécharger dans \(GoalongPageName.sounds)")
        .accessibilityAddTraits(playing ? .isSelected : [])
    }
}

// MARK: - Lumière

struct MenuBarLightRoom: View {
    @ObservedObject var model: MenuBarPanelModel

    var body: some View {
        VStack(spacing: 0) {
            MenuBarRoomHead(title: "Lumière") { model.show(.main) }
            HStack(alignment: .top, spacing: 14) {
                if let lamps = model.lamps {
                    lamp(.screen, "Écran", MenuBarIcons.light, lamps.screen, spoken: "Limite de luminosité de l’écran")
                    lamp(.keys, "Clavier", MenuBarIcons.keys, lamps.keys, spoken: "Limite du rétroéclairage")
                }
                if model.hasRedScreen { lamp(.red, "Lumière rouge", MenuBarIcons.glow, red, spoken: "Lumière rouge, intensité") }
            }
            .padding(.top, 22)
            if let notice = model.redScreen.notice {
                Text(tu(notice)).homeText(13, HomeTheme.soft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 16)
            } else if model.redScreen.isProtected {
                Text("Plage protégée en cours").homeText(13, HomeTheme.soft).padding(.top, 16)
            }
            if model.redScreen.on {
                HStack(spacing: 12) {
                    Text("Luminosité du filtre").homeText(13, HomeTheme.soft).lineLimit(1).fixedSize()
                    HomeSlider(value: Binding(get: { model.redScreen.filterBrightness }, set: { model.setRedScreenFilterBrightness($0) }),
                               range: RedScreenState.filterBrightnessRange, label: "Luminosité du filtre",
                               spoken: GoalongUIFormat.percent(model.redScreen.filterBrightness * 100), id: "menubar-red-screen-brightness")
                    Text(GoalongUIFormat.percent(model.redScreen.filterBrightness * 100)).homeText(13, HomeTheme.soft).monospacedDigit().lineLimit(1)
                        .frame(minWidth: 40, alignment: .trailing).fixedSize().accessibilityHidden(true)
                }
                .padding(.top, 22)
            }
            Button(model.lightIsChanged ? "Revenir à la normale" : "Lumière du soir", action: model.toggleEveningLight)
                .buttonStyle(MenuBarBigButtonStyle(soft: true)).padding(.top, 26).accessibilityIdentifier("menubar-evening-light")
            Button("Règles…", action: model.openRedScreenSettings).buttonStyle(MenuBarHushButtonStyle()).padding(.top, 12)
                .help("Ouvrir \(GoalongPageName.screen)").accessibilityIdentifier("menubar-red-screen-ranges")
        }
        .frame(maxWidth: .infinity).padding(MenuBarNewPanel.margin)
        .onAppearWhenShown { model.refreshLight() }
    }

    private var red: MenuBarLamp {
        MenuBarLamp(level: model.redScreen.on ? model.redScreen.intensity : 0,
                    shown: model.redScreen.on ? GoalongUIFormat.percent(model.redScreen.intensity * 100) : "Désactivé", limited: model.redScreen.on)
    }

    private func lamp(_ kind: MenuBarLampKind, _ name: String, _ icon: Path, _ value: MenuBarLamp, spoken: String) -> some View {
        MenuBarLampView(name: name, icon: icon, lamp: value, fill: kind == .red ? HomeTheme.error : HomeTheme.lime,
                        onFill: kind == .red ? HomeTheme.onInk : HomeTheme.onBrand, spoken: spoken, id: "menubar-lamp-\(kind.rawValue)") { model.setLamp(kind, $0) }
    }
}

/// A lamp fills from the bottom: drag it, click it, or use the arrow keys.
private struct MenuBarLampView: View {
    let name: String
    let icon: Path
    let lamp: MenuBarLamp
    let fill: Color
    let onFill: Color
    let spoken: String
    let id: String
    let set: (Double) -> Void
    @FocusState private var focused: Bool
    private static let height: CGFloat = 212

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous), level = min(1, max(0, lamp.level))
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Rectangle().fill(HomeTheme.ink.opacity(0.09))
                Rectangle().fill(fill).frame(height: Self.height * level)
                HomeIcon(path: icon, size: 26).foregroundStyle(level < 0.22 ? HomeTheme.soft : onFill).padding(.bottom, 20)
            }
            .frame(height: Self.height).clipShape(shape).contentShape(shape)
            .overlay(shape.strokeBorder(focused ? LHTheme.accent : .clear, lineWidth: 2))
            .gesture(DragGesture(minimumDistance: 0).onChanged { move in
                guard lamp.enabled else { return }
                // One hundredth at a time: a drag never writes the same level twice.
                let wanted = (Double(min(1, max(0, 1 - move.location.y / Self.height))) * 100).rounded() / 100
                if abs(wanted - level) >= 0.005 { set(wanted) }
            })
            .opacity(lamp.enabled ? 1 : 0.45)
            .focusable(lamp.enabled).focused($focused)
            .onMoveCommand { direction in
                switch direction {
                case .left, .down: move(-0.05)
                case .right, .up: move(0.05)
                @unknown default: break
                }
            }
            .accessibilityElement().accessibilityLabel(spoken).accessibilityValue(lamp.shown)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(0.05)
                case .decrement: move(-0.05)
                @unknown default: break
                }
            }
            .accessibilityIdentifier(id)
            Text(name).homeText(14, .semibold, HomeTheme.ink).lineLimit(1).minimumScaleFactor(0.85).padding(.top, 12)
            Text(lamp.shown).homeText(13, HomeTheme.soft).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85).padding(.top, 2).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private func move(_ step: Double) {
        guard lamp.enabled else { return }
        set(min(1, max(0, ((lamp.level + step) * 20).rounded() / 20)))
    }
}

// MARK: - Aujourd’hui

struct MenuBarTodayRoom: View {
    @ObservedObject var model: MenuBarPanelModel

    private var recording: Bool { if case .active = model.tracking { return true }; return false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuBarRoomHead(title: "Aujourd’hui") { model.show(.main) }
            VStack(alignment: .leading, spacing: 0) { day }.padding(.top, 14)
            MenuBarRule()
            if model.dayPlanSummary != nil || model.dayAction != nil {
                door("Plan du jour", planLine, id: "menubar-day-plan", action: model.openDayPlan)
                MenuBarRule()
            }
            if model.dayPlanEvening, model.dayPlanSummary != nil {
                door("Bilan", "", id: "menubar-recap", action: model.openRecap)
                MenuBarRule()
            }
            door("Voir la journée", "", id: "menubar-day", action: model.openDay)
            if !model.live.isEmpty {
                MenuBarPart(title: "En cours")
                ForEach(Array(model.live.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { MenuBarRule() }
                    MenuBarLiveRow(item: item, model: model)
                }
            }
        }
        .padding(EdgeInsets(top: MenuBarNewPanel.margin, leading: MenuBarNewPanel.margin, bottom: 20, trailing: MenuBarNewPanel.margin))
    }

    @ViewBuilder private var day: some View {
        if model.dayUnavailable, !model.workKnown {
            DayUnavailableNote(recording: recording, retry: model.retryDay).padding(.vertical, 14)
        } else {
            MenuBarRow(title: "Travail") {
                Text(model.workKnown ? durationText(model.workSeconds) : "À classer").homeText(13, HomeTheme.soft).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            if model.otherSeconds >= 60 {
                MenuBarRule()
                MenuBarRow(title: "Hors travail") { Text(durationText(model.otherSeconds)).homeText(13, HomeTheme.soft).monospacedDigit() }
                    .accessibilityElement(children: .combine)
            }
            MiniDayThread(segments: model.segments, now: model.nowFraction).padding(.top, 6).padding(.bottom, 16)
        }
    }

    /// « 14:00, Préparer la démo », else how much is done.
    private var planLine: String {
        guard let plan = model.dayPlanSummary else { return "" }
        if let time = plan.nextTime, let title = plan.nextTitle { return "\(time), \(title)" }
        return plan.progressText
    }

    private func door(_ title: String, _ detail: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            MenuBarRow(title: title) {
                if !detail.isEmpty { Text(detail).homeText(13, HomeTheme.soft).monospacedDigit().lineLimit(1) }
                MenuBarChevron()
            }
        }
        .buttonStyle(MenuBarLineButtonStyle()).accessibilityElement(children: .combine).accessibilityIdentifier(id)
    }
}

/// One rule or block that runs now, with the same stop, pause and « + 15 min » as before: « Verrouillé » shows no stop.
private struct MenuBarLiveRow: View {
    let item: MenuBarPanelModel.LiveItem
    @ObservedObject var model: MenuBarPanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: item.jevWatch == nil ? item.lock.symbol : "eye").font(.system(size: 12)).foregroundStyle(HomeTheme.soft)
                    .frame(width: 15).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).homeText(15, HomeTheme.ink).lineLimit(2)
                    if let watch = item.jevWatch { Text(watch).homeText(13, HomeTheme.soft).lineLimit(2) }
                    Text(item.detail).homeText(13, HomeTheme.soft).lineLimit(1)
                    if let pauses = item.pauses { Text(tu(pauses)).homeText(13, HomeTheme.soft).monospacedDigit().lineLimit(1) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.title). \(item.detail). Sécurité : \(tu(item.lock.title))\(item.pauses.map { ". \($0)" } ?? "")")
            if item.pauseMinutes != nil || item.extendable || item.stop != .none {
                HStack(spacing: 8) {
                    if let minutes = item.pauseMinutes {
                        Button("Pause") { model.takeLivePause(item.id) }
                            .help(item.pauseListName.map { "Pause de \(minutes) min : \($0) seulement" } ?? "Pause de \(minutes) min")
                            .accessibilityLabel(item.pauseListName.map { "Pause de \(minutes) min : \($0) seulement, pas les autres listes de « \(item.title) »" }
                                ?? "Pause de \(minutes) min : \(item.title)")
                            .accessibilityIdentifier("menubar-live-pause")
                    }
                    if item.extendable {
                        Button("+ 15 min") { model.extendLive(item.id) }.help("Prolonger cette séance de 15 minutes").accessibilityIdentifier("menubar-live-extend")
                    }
                    switch item.stop {
                    case .now: Button("Arrêter") { model.stopLive(item.id) }.help("Arrêter cette règle").accessibilityLabel("Arrêter : \(item.title)")
                    case .page:
                        Button("Arrêter…") { model.stopLive(item.id) }
                            .help("L’arrêt se demande dans \(GoalongPageName.blocking) (\(tu(item.lock.title)))").accessibilityLabel("Demander l’arrêt : \(item.title)")
                    case .none: EmptyView()
                    }
                }
                .buttonStyle(MenuBarSoftButtonStyle(height: 30)).padding(.leading, 24)
            }
        }
        .padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading)
        .help(item.stop == .none ? "Verrouillé : s’arrête à la fin prévue" : "")
    }
}
#endif
