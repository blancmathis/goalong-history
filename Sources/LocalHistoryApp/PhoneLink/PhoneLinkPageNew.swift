#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What the page « Téléphone » puts first. One main button at most in each.
enum PhoneLinkStep: Equatable {
    /// The link is off: « Allumer la liaison ».
    case off
    /// On, and the phone has no way to this Mac yet: the way out.
    case noWay
    /// Nothing linked, or one more asked for: what will leave, then « Relier un téléphone ».
    case choose
    /// The code is shown: the next gesture is on the phone.
    case code
    /// A phone is linked: nothing to do.
    case linked

    static func of(enabled: Bool, code: Bool, linked: Bool, adding: Bool, reachable: Bool) -> PhoneLinkStep {
        if !enabled { return .off }
        if code { return .code }
        if linked, !adding { return .linked }
        return reachable ? .choose : .noWay
    }
}

/// Réglages › Téléphone in the new interface. Same runtime and same rights as `PhoneLinkPage`, which the old interface keeps.
struct PhoneLinkPageNew: View {
    @ObservedObject private var runtime = PhoneLinkRuntime.shared
    @State private var removing: PhoneLinkDevice?
    @State private var adding = false
    @State private var byWifi = false

    private var wifiListening: Bool { if case .listening = runtime.wifiStatus { return true }; return false }
    private var reachable: Bool { if case .listening = runtime.status { return true }; return wifiListening }

    var body: some View {
        GeometryReader { area in
            let layout = HomeLayout(width: area.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Téléphone").homeText(26, .medium, tracking: -0.6, HomeTheme.strong).accessibilityAddTraits(.isHeader)
                        Text(tu(PhoneLinkPage.subtitle)).homeText(13, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    // The code lasts 10 min: looked at again every minute, so an expired code leaves the page by itself.
                    TimelineView(.everyMinute) { _ in first }
                    if runtime.removalNotSaved { removalNotSaved }
                    if !runtime.devices.isEmpty { devices }
                    if runtime.isEnabled { link; web }
                    rights
                }
                .frame(maxWidth: HomeLayout.column, alignment: .leading)
                .padding(.horizontal, layout.margin).padding(.top, layout.top).padding(.bottom, 50)
                .frame(maxWidth: .infinity)
            }
        }
        .background(HomeTheme.canvas).foregroundStyle(HomeTheme.body)
        .onChange(of: runtime.devices.count) { _ in adding = false }
        .confirmationDialog(removing.map { "Retirer « \($0.name) » ?" } ?? "", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Retirer", role: .destructive) { if let device = removing { runtime.remove(device.id) }; removing = nil }
            Button("Annuler", role: .cancel) { removing = nil }
        } message: {
            Text("Il ne pourra plus lire tes données ni demander de pause. Tu pourras le relier de nouveau.")
        }
        .accessibilityIdentifier("phone-link-page")
    }

    // MARK: The next gesture

    @ViewBuilder private var first: some View {
        let pairing = runtime.currentPairing
        switch PhoneLinkStep.of(enabled: runtime.isEnabled, code: pairing != nil, linked: !runtime.devices.isEmpty, adding: adding, reachable: reachable) {
        case .off:
            SettingsStateCard(icon: SourceIcons.phone, title: "La liaison est éteinte", detail: PhoneLinkPage.plainLink, id: "phone-link-off") {
                Button("Allumer la liaison") { runtime.setEnabled(true) }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("phone-link-enable")
            }
        case .noWay:
            SettingsStateCard(icon: HomeIcons.alert, title: runtime.status == .starting ? "La liaison démarre…" : "Le téléphone ne peut pas encore joindre ce Mac",
                              detail: Self.wayOut(runtime.status, wifi: runtime.wifiStatus), id: "phone-link-no-way") {
                if adding { Button("Annuler") { adding = false }.buttonStyle(HomeSecondaryButtonStyle(tall: true)) }
                if !runtime.isWifiEnabled, runtime.status != .starting {
                    Button("Passer par le Wi-Fi") { runtime.setWifiEnabled(true); byWifi = true }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("phone-link-use-wifi")
                }
            }
        case .choose:
            card("Relier un téléphone") {
                Text("Sur le téléphone, ouvre l’app Goalong et touche « Relier ce téléphone ». Ici, Goalong montre un QR code et un code, valables une seule fois.")
                    .homeText(13, HomeTheme.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                SourcePairChoice(phones: runtime, onCancel: adding ? { adding = false } : nil)
            }
        case .code:
            if let pairing { code(pairing) }
        case .linked:
            EmptyView()
        }
    }

    /// What to do when neither way listens.
    static func wayOut(_ status: PhoneLinkRuntime.Status, wifi: PhoneLinkRuntime.WifiStatus) -> String {
        switch status {
        case .starting: return "Encore quelques secondes."
        case .failed(let message): return message
        default: break
        }
        switch wifi {
        case .off: return "Ouvre Tailscale sur ce Mac et connecte-toi. Avec un téléphone Android, le Wi-Fi de la maison suffit."
        case .starting: return "Le Wi-Fi démarre. Encore quelques secondes."
        case .failed(let message): return message
        case .noNetwork, .listening: return "Ce Mac n’est ni sur Tailscale, ni sur un Wi-Fi. Connecte l’un des deux."
        }
    }

    /// The QR code shown: Tailscale's, or the Wi-Fi's (with the certificate's fingerprint).
    private var shownPairing: (link: String, wifi: Bool)? {
        let tailscale = runtime.pairingURL
        if let wifi = runtime.wifiPairingURL, byWifi || tailscale == nil { return (wifi, true) }
        return tailscale.map { ($0, false) }
    }

    private func code(_ pairing: PhoneLinkPairingCode) -> some View {
        let shown = shownPairing
        return card("Scanne ce code avec le téléphone") {
            HStack(alignment: .top, spacing: 24) {
                if let link = shown?.link, let image = PhoneLinkQRCode.image(link) {
                    Image(nsImage: image).interpolation(.none).resizable().frame(width: 176, height: 176).padding(10)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
                        .accessibilityLabel("QR code de liaison")
                }
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pairing.display).font(.system(size: 28, weight: .semibold, design: .monospaced)).foregroundStyle(HomeTheme.ink)
                            .textSelection(.enabled).accessibilityLabel("Code \(pairing.display)").accessibilityIdentifier("phone-link-code")
                        Text("Une seule fois, jusqu’à \(BlockingFormat.time(pairing.expires)).").homeText(12, HomeTheme.muted)
                    }
                    if runtime.pairingURL != nil, runtime.wifiPairingURL != nil {
                        SettingsSegments(title: "Chemin", options: [(false, "Tailscale"), (true, "Wi-Fi")], selection: shown?.wifi, id: "phone-link-pair-path") { byWifi = $0 }
                    }
                    if let shown {
                        Text(shown.wifi ? "Avec l’app Goalong pour Android, sur le même Wi-Fi que ce Mac. Ici, il faut scanner : le code seul ne suffit pas."
                             : "Avec l’app Goalong du téléphone. Pas d’appareil photo ? Tape le code.")
                            .homeText(13, HomeTheme.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(shown.wifi ? "phone-link-wifi-pairing" : "phone-link-app-pairing")
                    } else {
                        Text("Le QR code apparaît dès que le téléphone peut joindre ce Mac. " + Self.wayOut(runtime.status, wifi: runtime.wifiStatus))
                            .homeText(13, HomeTheme.error).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                    if shown?.wifi != true, let address = PhoneLinkPage.webAddress(runtime.status, port: runtime.port, https: runtime.httpsHost) {
                        Text("Sur iPhone : ouvre \(address) dans Safari, puis tape le code.").homeText(13, HomeTheme.body).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityIdentifier("phone-link-web-address")
                    }
                    Button("Annuler") { runtime.cancelPairing(); adding = false }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Linked devices

    private var devices: some View {
        let now = GoalongToday.now
        let seconds = runtime.screenSeconds(on: GoalongDeviceUsageFile.dayString(now))
        return card("Appareils reliés") {
            ForEach(runtime.devices) { device in
                if device.id != runtime.devices.first?.id { HomeLine() }
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        SourceGlyph(path: device.platform == "web" ? SourceIcons.web : SourceIcons.phone)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name).homeText(14, .medium, HomeTheme.ink).lineLimit(1)
                            Text(PhoneLinkPage.deviceDetail(device, screenSeconds: seconds[device.id], now: now)).homeText(12, HomeTheme.muted).lineLimit(2)
                        }
                        Spacer(minLength: 12)
                        Button("Retirer…") { removing = device }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityLabel("Retirer \(device.name)")
                    }
                    SourcePhoneShare(phones: runtime, device: device)
                }
            }
            if runtime.isEnabled, runtime.currentPairing == nil, !adding {
                HomeLine()
                Button("Relier un autre téléphone") { adding = true }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("phone-link-add")
            }
        }
    }

    private var removalNotSaved: some View {
        SettingsStateCard(icon: HomeIcons.alert, title: "Le retrait n’est pas encore enregistré", detail: PhoneLinkPage.plainRemovalNotSaved, id: "phone-link-removal-not-saved") {
            Button("Réessayer") { runtime.retrySave() }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
        }
    }

    // MARK: The two ways

    private var link: some View {
        let status = PhoneLinkPage.shownStatus(runtime.status, port: runtime.port, wifiListening: wifiListening)
        let warns = PhoneLinkPage.isWarning(runtime.status, wifiListening: wifiListening)
        let wifi = Self.wifiStatus(runtime.wifiStatus), wifiWarns = PhoneLinkPage.isWifiWarning(runtime.wifiStatus)
        return card("Liaison", spacing: 0) {
            SettingsFoldRow(title: "Liaison avec le téléphone", detail: warns ? PhoneLinkPage.plainLink : status + "\n" + PhoneLinkPage.plainLink, warning: warns ? status : nil, first: true) {
                SettingsSwitch("Liaison avec le téléphone", isOn: Binding(get: { runtime.isEnabled }, set: { runtime.setEnabled($0) }), id: "phone-link-switch")
            }
            SettingsFoldRow(title: "Par le Wi-Fi de la maison", detail: wifiWarns ? PhoneLinkPage.plainWifi : wifi + "\n" + PhoneLinkPage.plainWifi, warning: wifiWarns ? wifi : nil) {
                SettingsSwitch("Par le Wi-Fi de la maison", isOn: Binding(get: { runtime.isWifiEnabled }, set: { runtime.setWifiEnabled($0) }), id: "phone-link-wifi-switch")
            }
        }
    }

    static func wifiStatus(_ status: PhoneLinkRuntime.WifiStatus) -> String {
        switch status {
        case .off: return "Éteint."
        case .starting: return "Démarrage…"
        case .noNetwork: return "Ce Mac n’est pas sur un Wi-Fi. Connecte-le, puis reviens ici."
        case .listening(let address): return "Prêt. Adresse de ce Mac : \(address)."
        case .failed(let message): return message
        }
    }

    // MARK: The page for an iPhone

    private var web: some View {
        card("Page pour iPhone") {
            if runtime.isWifiEnabled {
                note("Cette page passe toujours par Tailscale, même quand le Wi-Fi est allumé.")
            }
            if let https = runtime.httpsHost {
                Text("Ouvre \(PhoneLinkWeb.httpsOrigin(https)) dans Safari.").homeText(13, .medium, HomeTheme.ink).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("phone-link-https-address")
                note(PhoneLinkPage.plainHTTPSOn)
                Button("Retirer l’adresse chiffrée") { Task { await runtime.disableHTTPS() } }
                    .buttonStyle(HomeSecondaryButtonStyle(tall: true)).disabled(runtime.httpsBusy).accessibilityIdentifier("phone-link-https-off")
            } else {
                Text(PhoneLinkPage.plainHTTPSOff).homeText(13, HomeTheme.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                if let target = runtime.httpsTarget {
                    note("Goalong lancera : \(PhoneLinkPage.httpsCommand(httpsPort: runtime.httpsPort, target: target)). La page reste entre tes appareils, jamais sur Internet. Tes autres réglages Tailscale ne changent pas. Les navigateurs déjà reliés devront se relier de nouveau.")
                        .textSelection(.enabled)
                } else {
                    note("Pour chiffrer l’adresse, ouvre d’abord Tailscale sur ce Mac.")
                }
                Button("Chiffrer l’adresse") { Task { await runtime.enableHTTPS() } }
                    .buttonStyle(HomeSecondaryButtonStyle(tall: true)).disabled(runtime.httpsBusy || runtime.httpsTarget == nil).accessibilityIdentifier("phone-link-https-on")
            }
            if runtime.httpsBusy { note("Tailscale répond…") }
            if let message = runtime.httpsMessage {
                Text(message).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("phone-link-https-message")
            }
        }
    }

    // MARK: Rights

    private var rights: some View {
        card("Ce que le téléphone voit et peut faire") {
            ForEach(PhoneLinkPage.plainRights, id: \.self) { right in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: right.symbol).font(.system(size: 13)).foregroundStyle(HomeTheme.muted).frame(width: 20).accessibilityHidden(true)
                    Text(right.text).homeText(13, HomeTheme.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Pieces

    private func card<Content: View>(_ title: String, spacing: CGFloat = 14, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(title).homeText(15, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.vertical, 20).homeCard(shadow: true)
    }

    private func note(_ text: String) -> some View {
        Text(text).homeText(12, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }
}
#endif
