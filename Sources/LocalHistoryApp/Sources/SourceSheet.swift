#if os(macOS)
import AgentActivity
import AppKit
import LocalHistoryCore
import LocalHistoryQueryCLI
import SwiftUI

/// The sheet of a source or of a device: its picture, its name, its state, then lines in a frame, and « Fait ».
struct SourceSheetFrame<Icon: View, Content: View, Footer: View>: View {
    let title: String
    let state: String
    var width: CGFloat = 480
    let onClose: () -> Void
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                icon()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).homeText(16, .semibold, tracking: -0.2, HomeTheme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Text(state).homeText(12, HomeTheme.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            content()
            HStack(spacing: 8) { footer() }.padding(.top, 2)
        }
        .padding(24).frame(width: width).fixedSize(horizontal: false, vertical: true)
        .background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .onExitCommand(perform: onClose).goalongDismissOnOutsideClick(onCancel: onClose)
    }
}

/// Lines of 42 points in one frame.
struct SourceLines<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) { content() }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1).allowsHitTesting(false))
    }
}
struct SourceLineText: View {
    let title: String
    let value: String
    var body: some View {
        HStack(spacing: 12) {
            Text(title).homeText(13, HomeTheme.soft)
            Spacer(minLength: 12)
            Text(value).homeText(13, .medium, HomeTheme.ink).monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, 14).frame(height: 42).accessibilityElement(children: .combine)
    }
}
/// A line that goes somewhere.
struct SourceLineLink: View {
    let title: String
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title).homeText(13, .medium, HomeTheme.ink)
                Spacer(minLength: 12)
                HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 1.6).foregroundStyle(HomeTheme.faint)
            }
            .padding(.horizontal, 14).frame(height: 42)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 0)).accessibilityIdentifier(id)
    }
}
/// « Ce que lit Goalong »: how many things, and the list on demand.
struct SourceReads: View {
    let reads: [String]
    @State var open = false
    @Environment(\.goalongReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { open.toggle() } } label: {
                HStack(spacing: 10) {
                    Text("Ce que lit Goalong").homeText(13, HomeTheme.soft)
                    Spacer(minLength: 12)
                    Text(FrenchCount.count(reads.count, "chose", "choses")).homeText(13, .medium, HomeTheme.ink)
                    HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 1.6).foregroundStyle(HomeTheme.faint).rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.horizontal, 14).frame(height: 42)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 0)).accessibilityValue(open ? "Déplié" : "Replié").accessibilityIdentifier("source-reads")
            if open {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(reads, id: \.self) { Text($0).homeText(12.5, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 13)
            }
        }
    }
}

// MARK: A source

@MainActor struct SourceSheet: View {
    let kind: SourceKind
    @ObservedObject var sources: SourcesModel
    let isLocked: Bool
    let onConnect: () -> Void
    let onRepair: (SourceStop) -> Void
    /// Its page, its projects or its import.
    let onOpen: () -> Void
    let onClose: () -> Void

    private var state: SourceState { sources.facts.state(kind) }
    private var stop: SourceStop? { if case .stopped(let stop) = state { return stop }; return nil }
    private var reminders: SourceStop? { kind == .calendar ? sources.facts.remindersNotice : nil }
    private var week: String? { sources.week.text(kind, lastHealthDay: sources.lastHealthDate) }

    var body: some View {
        SourceSheetFrame(title: kind.name, state: line, onClose: onClose) {
            SourcePicture(kind: kind, tools: sources.week.tools.map(\.provider))
        } content: {
            if let stop {
                Text("\(stop.cause). Ce qui précède est intact.").homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
            }
            if let reminders {
                Text("\(reminders.cause). Ton agenda est bien lu.").homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("source-reminders")
            }
            SourceLines {
                if let reminders { SourceLineLink(title: reminders.action, id: "source-reminders-repair") { onRepair(reminders) }; HomeLine() }
                if state == .connected {
                    if let week { SourceLineText(title: kind == .projects ? "Suivis" : kind == .health && sources.week.sleep.isEmpty ? "Import" : "Cette semaine", value: week); HomeLine() }
                    if kind == .conversations {
                        ForEach(sources.week.tools, id: \.provider) { tool in
                            SourceLineText(title: tool.provider.frenchName, value: String(tool.count)); HomeLine()
                        }
                    }
                }
                SourceReads(reads: kind.reads, open: !state.isLinked)
                if let way, state.isLinked { HomeLine(); SourceLineLink(title: way, id: "source-open", action: onOpen) }
            }
            if let problem = sources.problem { Text(problem).homeText(12, HomeTheme.error) }
            if isLocked, kind != .health { Text(tu("Ces choix restent verrouillés tant que le fichier de réglages est illisible.")).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
        } footer: {
            if state.isLinked, kind != .health {
                Button("Retirer") {
                    if sources.disconnect(kind) { onClose() } else { sources.problem = "La source est toujours connectée. Réessaie." }
                }
                .buttonStyle(HomeLinkButtonStyle()).disabled(isLocked).help("Goalong ne la lit plus. Rien n’est effacé.").accessibilityIdentifier("source-remove")
            }
            Spacer(minLength: 0)
            if let stop {
                Button("Plus tard", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true))
                Button(stop.action) { onRepair(stop) }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("source-repair")
            } else if state.isLinked {
                Button("Fait", action: onClose).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("source-done")
            } else {
                Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true))
                Button(sources.connecting == kind ? "Vérification…" : "Connecter", action: onConnect).buttonStyle(HomeMainButtonStyle())
                    .keyboardShortcut(.defaultAction).disabled(isLocked || sources.connecting != nil).accessibilityIdentifier("source-connect")
            }
        }
        .accessibilityIdentifier("source-sheet-\(kind.rawValue)")
    }

    private var line: String {
        switch state {
        case .off: return kind.detail
        case .stopped: return "À l’arrêt"
        case .connected:
            if sources.facts.isPaused, kind != .health { return "En pause avec Goalong" }
            return kind == .health ? "Depuis le fichier que tu importes" : "Connecté · lu sur ce Mac"
        }
    }
    private var way: String? { Self.way(kind, stop: stop) }
    /// The line that leads on from a linked source, by its name.
    static func way(_ kind: SourceKind, stop: SourceStop?) -> String? {
        switch kind {
        case .calendar: return "Voir le calendrier"
        case .health: return "Importer un autre fichier, revoir les journées gardées"
        case .conversations: return "Voir les conversations et leurs dossiers"
        case .screenTime:
            guard let stop else { return "Voir le temps d’écran" }
            // The page shows no time then, only how to give the access; without a setting to open, it says nothing more.
            if case .access(.unavailable) = stop.repair { return nil }
            return stop.repair == .access(.screenTimeSetup) ? "Comment l’allumer" : "Comment donner l’accès"
        case .projects: return "Choisir les projets"
        }
    }
}

// MARK: This Mac

@MainActor struct SourceMacSheet: View {
    @ObservedObject var settingsStore: DashboardSettingsState
    let state: SourceMacState
    let onChoose: () -> Void
    let onPause: () -> Void
    let onResume: () -> Void
    /// The page of macOS where the missing access is given back.
    var onAccess: () -> Void = {}
    let onClose: () -> Void

    /// « Lu : apps et temps, clics »: each thing by its name.
    static func named(_ settings: DashboardSettingsDraft) -> String {
        "Lu : " + (["apps et temps"] + RecordingSignal.allCases.filter { settings[keyPath: $0.keyPath] }.map { $0.title.lowercased() }).joined(separator: ", ")
    }
    private var line: String {
        if state.isOff { return "Rien n’est enregistré sur ce Mac" }
        if state.isPaused { return "En pause : rien de nouveau n’est enregistré" }
        return state.needsAccess ? "À l’arrêt : macOS ne donne plus l’accès" : "En direct"
    }

    var body: some View {
        SourceSheetFrame(title: "Mac", state: line, onClose: onClose) { SourceGlyph(path: SourceIcons.laptop) } content: {
            SourceLines {
                if state.isOff || state.needsAccess {
                    SourceLineLink(title: "Voir les réglages de l’enregistrement", id: "source-mac-choose", action: onChoose)
                } else {
                    Button(action: onChoose) {
                        HStack(spacing: 12) {
                            Text(Self.named(settingsStore.appliedSettings)).homeText(13, HomeTheme.body).lineSpacing(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 12)
                            Text("Choisir…").homeText(13, .medium, HomeTheme.ink).fixedSize()
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 42)
                    }
                    .buttonStyle(HomeRowButtonStyle(radius: 0)).accessibilityHint("Choisir ce qui est lu").accessibilityIdentifier("source-mac-choose")
                }
            }
        } footer: {
            if !state.isOff {
                if state.isPaused { Button("Reprendre la lecture", action: onResume).buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("source-mac-resume") }
                else { Button("Suspendre la lecture", action: onPause).buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("source-mac-pause") }
            }
            Spacer(minLength: 0)
            if state.needsAccess, !state.isOff, !state.isPaused {
                Button("Fait", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("source-done")
                Button("Ouvrir Réglages Système…", action: onAccess).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("source-mac-access")
            } else {
                Button("Fait", action: onClose).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("source-done")
            }
        }
        .accessibilityIdentifier("source-sheet-mac")
    }
}

// MARK: A linked phone

@MainActor struct SourceDeviceSheet: View {
    @ObservedObject var phones: PhoneLinkRuntime
    let id: String
    let onMore: () -> Void
    let onClose: () -> Void
    @State private var removing = false

    var body: some View {
        if let device = phones.devices.first(where: { $0.id == id }) {
            let now = GoalongToday.now
            let seconds = phones.screenSeconds(on: GoalongDeviceUsageFile.dayString(now))[id] ?? 0
            SourceSheetFrame(title: device.name, state: PhoneLinkPage.deviceDetail(device, screenSeconds: nil, now: now), onClose: onClose) {
                SourceGlyph(path: device.platform == "web" ? SourceIcons.web : SourceIcons.phone)
            } content: {
                if removing {
                    Text("Il ne pourra plus lire tes données ni demander de pause. Tu pourras le connecter de nouveau.").homeText(13, HomeTheme.body)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    SourceLines {
                        if seconds >= 60 { SourceLineText(title: "Écran aujourd’hui", value: DashboardFormatters.duration(minutes: seconds / 60)); HomeLine() }
                        SourceLineLink(title: "Ce que le téléphone voit et peut faire", id: "source-device-more", action: onMore)
                    }
                    SourcePhoneShare(phones: phones, device: device)
                }
            } footer: {
                if removing {
                    Spacer(minLength: 0)
                    Button("Annuler") { removing = false }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                    Button("Déconnecter") { phones.remove(id); onClose() }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("source-device-remove-confirm")
                } else {
                    Button("Déconnecter…") { removing = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("source-device-remove")
                    Spacer(minLength: 0)
                    Button("Fait", action: onClose).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("source-done")
                }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("source-sheet-device")
        } else {
            Color.clear.frame(width: 480, height: 120).onAppearWhenShown { onClose() } // the phone left while its sheet was open
        }
    }
}

// MARK: Connect a phone

/// First what will leave, with its switches; the code after the click (T-mobile D5).
/// The code and the drawing are those of Réglages › Téléphone (`PhoneLinkRuntime`): ten minutes, once.
@MainActor struct SourcePairSheet: View {
    enum Device: String, CaseIterable { case iphone = "iPhone", ipad = "iPad", android = "Téléphone Android" }
    @ObservedObject var phones: PhoneLinkRuntime
    let onMore: () -> Void
    let onClose: () -> Void
    @State private var device: Device
    @State private var byWifi = false
    @State private var known: Set<String>
    @State private var asked: Bool
    @State private var sharing = PhoneLinkSharing(allowedAt: GoalongToday.now)

    /// `asked`: the gallery opens the sheet on its code.
    init(phones: PhoneLinkRuntime, device: Device = .iphone, asked: Bool = false, onMore: @escaping () -> Void, onClose: @escaping () -> Void) {
        _phones = ObservedObject(wrappedValue: phones)
        self.onMore = onMore; self.onClose = onClose
        _device = State(initialValue: device)
        _asked = State(initialValue: asked)
        _known = State(initialValue: Set(phones.devices.map(\.id)))
    }

    private var linked: PhoneLinkDevice? { phones.devices.first { !known.contains($0.id) } }
    private var address: String? { PhoneLinkPage.webAddress(phones.status, port: phones.port, https: phones.httpsHost) }
    /// What the drawing says, and whether it goes by the Wi-Fi.
    private var way: (link: String, wifi: Bool)? {
        guard device == .android else { return address.map { ($0, false) } }
        if let wifi = phones.wifiPairingURL, byWifi || phones.pairingURL == nil { return (wifi, true) }
        return phones.pairingURL.map { ($0, false) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: "Connecter un appareil", onClose: onClose).padding(.bottom, 16)
            if let linked { done(linked) } else {
                SettingsSegments(title: "Appareil", options: Device.allCases.map { ($0, $0.rawValue) }, selection: device, id: "source-pair", onSelect: choose)
                Group { if phones.isEnabled { TimelineView(.everyMinute) { _ in pairing } } else { off } }.padding(.top, 20)
            }
        }
        .padding(24).frame(width: 440).fixedSize(horizontal: false, vertical: true).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .onExitCommand(perform: onClose).goalongDismissOnOutsideClick(onCancel: onClose)
        .onDisappear { if asked { phones.cancelPairing() } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("source-sheet-pair")
    }

    /// The code carries what this screen just said: the app's choices, or nothing of the full app for a browser.
    private func ask() {
        asked = true
        phones.startPairing(sharing: device == .android ? PhoneLinkSharing(allowedAt: GoalongToday.now, journal: sharing.journal, checkins: sharing.checkins, health: sharing.health) : nil)
    }
    /// From a browser to the app or back, other things leave: the code shown goes, and they are said again.
    private func choose(_ value: Device) {
        if asked, (value == .android) != (device == .android) { phones.cancelPairing(); asked = false }
        device = value
    }

    private var off: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("La liaison est éteinte : rien n’écoute sur ce Mac. Allume-la pour connecter un téléphone. Goalong répond seulement aux appareils que tu connectes.")
                .homeText(13, HomeTheme.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Allumer la liaison") { phones.setEnabled(true) }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("source-pair-enable") }
        }
    }

    @ViewBuilder private var pairing: some View {
        if !asked { choice } else if let code = phones.currentPairing {
            if let way { card(code, way) } else { noWay }
        } else {
            VStack(spacing: 14) {
                Text("Ce code a expiré.").homeText(14, .medium, HomeTheme.ink)
                Button("Nouveau code", action: ask).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("source-pair-new-code")
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    private var choice: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(device == .android ? "Ce qui partira vers le téléphone" : "Ce qui partira vers l’\(device.rawValue)").homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            if device == .android {
                SourceShareLines(sharing: $sharing, id: "source-pair-share")
                SourceShareActs()
            } else {
                Text(tu(PhoneLinkShare.simple)).homeText(13, HomeTheme.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                Text(PhoneLinkShare.browser).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
            }
            SourceShareNever()
            HStack { Spacer(); Button("Afficher le code", action: ask).buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("source-pair-show-code") }
        }
    }

    private func card(_ code: PhoneLinkPairingCode, _ way: (link: String, wifi: Bool)) -> some View {
        VStack(spacing: 14) {
            if let image = PhoneLinkQRCode.image(way.link) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 176, height: 176).padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
                    .accessibilityLabel("Code QR")
            }
            VStack(spacing: 5) {
                Text("Scanne ce code").homeText(14, .semibold, HomeTheme.ink)
                Text(help(way)).homeText(13, HomeTheme.muted).multilineTextAlignment(.center).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Text(code.display).font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(HomeTheme.ink).textSelection(.enabled)
                .accessibilityLabel("Code \(code.display)").accessibilityIdentifier("source-pair-code")
            Text("Une seule fois, jusqu’à \(BlockingFormat.time(code.expires)).").homeText(12, HomeTheme.muted)
            if device == .android, phones.pairingURL != nil, phones.wifiPairingURL != nil {
                SettingsSegments(title: "Chemin", options: [(false, "Tailscale"), (true, "Wi-Fi")], selection: byWifi, id: "source-pair-path") { byWifi = $0 }
            }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(device == .android ? "En attente du téléphone…" : "En attente de l’\(device.rawValue)…").homeText(12, HomeTheme.muted)
            }
        }
        .frame(maxWidth: .infinity)
    }
    private func help(_ way: (link: String, wifi: Bool)) -> String {
        if way.wifi { return "Avec l’app Goalong, sur le même Wi-Fi que ce Mac. Ici, il faut scanner : le code seul ne suffit pas." }
        if device == .android { return "Avec l’app Goalong du téléphone. Pas d’appareil photo ? Tape ce code :" }
        return "Avec l’appareil photo de l’\(device.rawValue) : \(way.link) s’ouvre dans Safari. Tape-y ce code :"
    }

    /// Nothing the phone can reach yet: said with its way out.
    private var noWay: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(problem).homeText(13, HomeTheme.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Réglages du téléphone", action: onMore).buttonStyle(HomeSecondaryButtonStyle(tall: true))
                Spacer(minLength: 0)
                if device == .android, !phones.isWifiEnabled {
                    Button("Passer par le Wi-Fi") { phones.setWifiEnabled(true); byWifi = true }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("source-pair-wifi")
                }
            }
        }
    }
    private var problem: String {
        switch phones.status {
        case .starting: return "La liaison démarre…"
        case .failed(let message): return tu(message)
        default:
            if device == .android { return phones.isWifiEnabled ? "Ce Mac n’est ni sur Tailscale, ni sur un Wi-Fi. Connecte l’un des deux." : "Le téléphone passe par Tailscale, ou par le même Wi-Fi que ce Mac. Tailscale n’est pas ouvert sur ce Mac." }
            return "L’\(device.rawValue) passe par Tailscale. Ouvre Tailscale sur ce Mac, puis reviens ici."
        }
    }

    private func done(_ device: PhoneLinkDevice) -> some View {
        VStack(spacing: 12) {
            ZStack { Circle().fill(HomeTheme.lime); HomeIcon(path: HomeIcons.check, size: 22, stroke: 2.4).foregroundStyle(HomeTheme.onBrand) }.frame(width: 44, height: 44)
            Text("\(device.name) connecté").homeText(16, .semibold, HomeTheme.ink)
            Button("Fait", action: onClose).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).padding(.top, 6).accessibilityIdentifier("source-done")
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }
}
#endif
