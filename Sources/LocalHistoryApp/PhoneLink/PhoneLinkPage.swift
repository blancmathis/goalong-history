#if os(macOS)
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LocalHistoryCore
import LocalHistoryQueryCLI
import SwiftUI

/// T-c1: the page « Téléphone » (Réglages › Téléphone). The switch and its state, « Relier un téléphone » (QR code and
/// code), the linked devices (seen at, today's screen time, « Retirer ») and what the phone sees and may do.
struct PhoneLinkPage: View {
    @ObservedObject private var runtime = PhoneLinkRuntime.shared
    @State private var removing: PhoneLinkDevice?
    @State private var usage: (day: String, seconds: [String: Int])?
    /// T-c1 P: which QR code when both ways listen (Tailscale first: it works away from home too).
    @State private var pairByWifi = false

    static let subtitle = "Voyez votre journée, vos limites et votre plan sur votre téléphone, et demandez une pause avec votre mot de passe."

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeader(title: "Téléphone", subtitle: Self.subtitle)
                linkGroup
                if runtime.isEnabled {
                    pairingGroup
                    webGroup
                }
                TimelineView(.everyMinute) { tick in
                    devicesGroup(now: GoalongToday.timeline(tick.date))
                }
                if runtime.removalNotSaved { removalNotSaved }
                rightsGroup
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, LHTheme.pageInset)
            .padding(.top, 28)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(LHTheme.pageBackground)
        .confirmationDialog(removing.map { "Retirer « \($0.name) » ?" } ?? "", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Retirer", role: .destructive) { if let device = removing { runtime.remove(device.id) }; removing = nil }
            Button("Annuler", role: .cancel) { removing = nil }
        } message: {
            Text("Il ne pourra plus lire vos données ni demander de pause. Vous pourrez le relier de nouveau.")
        }
    }

    // MARK: Link

    private var linkGroup: some View {
        GoalongSettingsGroup(title: "Liaison") {
            Toggle(isOn: Binding(get: { runtime.isEnabled }, set: { runtime.setEnabled($0) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Liaison téléphone").font(.system(size: 13, weight: .medium))
                    Label(Self.statusText(runtime.status, port: runtime.port, wifiListening: wifiListening),
                          systemImage: Self.statusSymbol(runtime.status, wifiListening: wifiListening))
                        .font(.system(size: 12))
                        .foregroundStyle(Self.isWarning(runtime.status, wifiListening: wifiListening) ? LHTheme.warning : LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.goalongSwitch)
            .accessibilityIdentifier("phone-link-switch")
            Text("Par Tailscale : le téléphone et ce Mac doivent être sur le même réseau Tailscale. Goalong n’envoie rien de lui-même : il répond seulement aux téléphones que vous avez reliés.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if runtime.isEnabled { wifiSwitch }
        }
    }

    private var wifiListening: Bool {
        if case .listening = runtime.wifiStatus { return true }
        return false
    }

    /// T-c1 P: « Par le Wi-Fi (sans Tailscale) », its own switch, off by default.
    private var wifiSwitch: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { runtime.isWifiEnabled }, set: { runtime.setWifiEnabled($0) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Par le Wi-Fi (sans Tailscale)").font(.system(size: 13, weight: .medium))
                    Label(Self.wifiStatusText(runtime.wifiStatus, port: runtime.wifiPort), systemImage: Self.wifiStatusSymbol(runtime.wifiStatus))
                        .font(.system(size: 12))
                        .foregroundStyle(Self.isWifiWarning(runtime.wifiStatus) ? LHTheme.warning : LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.goalongSwitch)
            .accessibilityIdentifier("phone-link-wifi-switch")
            Text(Self.wifiText).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
    }

    static let wifiText = "Pour un téléphone sans Tailscale, sur le même Wi-Fi que ce Mac. Chiffré : l’app vérifie le certificat de ce Mac grâce au QR code. App Android seulement ; la page web (iPhone) reste par Tailscale. Si le routeur change l’adresse du Mac, reliez de nouveau le téléphone (ou réservez l’adresse du Mac dans le routeur)."

    static func wifiStatusText(_ status: PhoneLinkRuntime.WifiStatus, port: UInt16) -> String {
        switch status {
        case .off: return "Coupé."
        case .starting: return "Démarrage…"
        case .noNetwork: return "Ce Mac n’est pas sur un Wi-Fi ou un réseau local."
        case .listening(let address): return "Prête sur \(address), port \(port) (Wi-Fi, chiffré)."
        case .failed(let message): return message
        }
    }

    static func wifiStatusSymbol(_ status: PhoneLinkRuntime.WifiStatus) -> String {
        switch status {
        case .off: return "circle"
        case .starting: return "clock"
        case .listening: return "lock.circle"
        case .noNetwork, .failed: return "exclamationmark.triangle"
        }
    }

    static func isWifiWarning(_ status: PhoneLinkRuntime.WifiStatus) -> Bool {
        switch status { case .noNetwork, .failed: return true; default: return false }
    }

    /// `wifiListening`: without Tailscale the phone may still come by Wi-Fi, so its absence is no warning then.
    static func statusText(_ status: PhoneLinkRuntime.Status, port: UInt16, wifiListening: Bool = false) -> String {
        switch status {
        case .off: return "Coupée : rien n’écoute."
        case .starting: return "Démarrage…"
        case .noTailscale where wifiListening: return "Pas de Tailscale sur ce Mac : le téléphone passe par le Wi-Fi."
        case .noTailscale: return "Tailscale introuvable sur ce Mac : ouvrez Tailscale et connectez-vous."
        case .listening(let address): return "Prête sur \(address), port \(port) (Tailscale)."
        case .failed(let message): return message
        }
    }

    static func statusSymbol(_ status: PhoneLinkRuntime.Status, wifiListening: Bool = false) -> String {
        switch status {
        case .off: return "circle"
        case .starting: return "clock"
        case .listening: return "checkmark.circle"
        case .noTailscale where wifiListening: return "wifi"
        case .noTailscale, .failed: return "exclamationmark.triangle"
        }
    }

    static func isWarning(_ status: PhoneLinkRuntime.Status, wifiListening: Bool = false) -> Bool {
        switch status { case .noTailscale: return !wifiListening; case .failed: return true; default: return false }
    }

    // MARK: Pairing

    private var pairingGroup: some View {
        GoalongSettingsGroup(title: "Relier un téléphone") {
            // Invalidate at expiry, including when a code was issued just after the minute tick.
            let dates = [Date.distantPast] + (runtime.currentPairing.map { [$0.expires] } ?? [])
            TimelineView(.explicit(dates)) { _ in
                if let pairing = runtime.currentPairing {
                    pairingCard(pairing)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Sur le téléphone, ouvrez l’app Goalong et touchez « Relier ce téléphone ». Goalong vous montre ici un QR code et un code à usage unique.")
                            .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        Button("Relier un téléphone") { runtime.startPairing() }
                            .buttonStyle(LHPrimaryButtonStyle())
                            .accessibilityIdentifier("phone-link-pair")
                    }
                }
            }
        }
    }

    /// T-c1 P: the QR code shown: Tailscale's, or the Wi-Fi's (with the certificate's fingerprint).
    private var shownPairing: (link: String, wifi: Bool)? {
        let tailscale = runtime.pairingURL, wifi = runtime.wifiPairingURL
        if let wifi, pairByWifi || tailscale == nil { return (wifi, true) }
        return tailscale.map { ($0, false) }
    }

    private func pairingCard(_ pairing: PhoneLinkPairingCode) -> some View {
        let shown = shownPairing
        return HStack(alignment: .top, spacing: 20) {
            if let link = shown?.link, let image = PhoneLinkQRCode.image(link) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 168, height: 168)
                    .padding(8).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityLabel("QR code de liaison")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Code").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                Text(pairing.display).font(.system(size: 28, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled).accessibilityIdentifier("phone-link-code")
                Text("Une seule fois, jusqu’à \(BlockingFormat.time(pairing.expires)).")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                if runtime.pairingURL != nil, runtime.wifiPairingURL != nil {
                    Picker("Chemin", selection: $pairByWifi) {
                        Text("Tailscale").tag(false)
                        Text("Wi-Fi").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .accessibilityIdentifier("phone-link-pair-path")
                }
                if shown == nil {
                    Text(runtime.isWifiEnabled ? "Le QR code apparaît quand Tailscale est connecté sur ce Mac, ou quand ce Mac est sur un Wi-Fi."
                         : "Le QR code apparaît quand Tailscale est connecté sur ce Mac.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.warning).fixedSize(horizontal: false, vertical: true)
                }
                if shown?.wifi == true {
                    Text("Wi-Fi : scannez le QR code avec l’app Goalong Android. Le code seul ne suffit pas : le QR code porte aussi le certificat de ce Mac.")
                        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("phone-link-wifi-pairing")
                } else {
                    Text("Scannez le QR code avec l’app Goalong du téléphone, ou tapez le code.")
                        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
                if shown?.wifi != true, let address = Self.webAddress(runtime.status, port: runtime.port, https: runtime.httpsHost) {
                    Text("iPhone ou autre navigateur : ouvrez \(address) dans Safari, puis tapez le code.")
                        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled).accessibilityIdentifier("phone-link-web-address")
                }
                Button("Annuler") { runtime.cancelPairing() }.buttonStyle(LHSecondaryButtonStyle())
            }
        }
    }

    // MARK: Devices

    private func devicesGroup(now: Date) -> some View {
        let devices = runtime.devices
        let day = GoalongDeviceUsageFile.dayString(now)
        let seconds = usage?.day == day ? usage?.seconds : nil
        return GoalongSettingsList(title: "Appareils reliés") {
            if devices.isEmpty {
                Text("Aucun appareil relié.").font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(LHTheme.cardInset)
            }
            ForEach(devices) { device in
                HStack(spacing: 12) {
                    Image(systemName: device.platform == "web" ? "globe" : "iphone")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(LHTheme.secondaryText).frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name).font(.system(size: 13, weight: .medium))
                        Text(Self.deviceDetail(device, screenSeconds: seconds?[device.id], now: now))
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Button("Retirer") { removing = device }.buttonStyle(LHSecondaryButtonStyle())
                        .accessibilityLabel("Retirer \(device.name)")
                }
                .padding(.horizontal, LHTheme.cardInset).frame(minHeight: 56)
                if device.id != devices.last?.id { GoalongRowDivider() }
            }
        }
        .taskWhenShown(id: "\(day)|\(runtime.revision)") {
            guard !devices.isEmpty else { usage = nil; return }
            let latest = await runtime.screenSeconds(on: day)
            guard !Task.isCancelled else { return }
            usage = (day, latest)
        }
    }

    static let removalNotSavedText = "Retrait pas encore enregistré sur le disque (disque plein ?). L’appareil est déjà refusé ; Goalong réessaie toutes les 30 s. Si Goalong quitte avant, l’appareil sera de nouveau relié."

    private var removalNotSaved: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Label(Self.removalNotSavedText, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12)).foregroundStyle(LHTheme.warning).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button("Réessayer") { runtime.retrySave() }.buttonStyle(LHSecondaryButtonStyle())
        }
        .accessibilityIdentifier("phone-link-removal-not-saved")
    }

    /// « Android · vu aujourd’hui à 14:05 · écran aujourd’hui : 2 h 10 ».
    static func deviceDetail(_ device: PhoneLinkDevice, screenSeconds: Int?, now: Date) -> String {
        var parts = [platformName(device.platform)]
        if let seen = device.lastSeen { parts.append("vu " + BlockingFormat.moment(seen, now: now)) }
        if let screenSeconds, screenSeconds >= 0 {
            parts.append("écran aujourd’hui : \(DashboardFormatters.duration(seconds: Double(screenSeconds)))")
        }
        return parts.joined(separator: " · ")
    }

    /// The address of the web page (T-c1 H), when the link listens. The address itself, never a name: the listener
    /// refuses any other `Host`.
    /// T-c1 J: the HTTPS address once chosen (the plain one no longer serves browsers).
    static func webAddress(_ status: PhoneLinkRuntime.Status, port: UInt16, https: String? = nil) -> String? {
        guard case .listening(let address) = status else { return nil }
        if let https { return PhoneLinkWeb.httpsOrigin(https) }
        return PhoneLinkWeb.origin(host: address, port: port)
    }

    // MARK: Web page (T-c1 J)

    /// T-c1 P: a browser cannot check the Mac's certificate on the Wi-Fi.
    static let webTailscaleOnlyText = "La page web passe par Tailscale seulement : un navigateur ne peut pas vérifier le certificat de ce Mac sur le Wi-Fi."

    static let httpsOnText = "Adresse HTTPS par Tailscale : visible seulement de votre réseau Tailscale, jamais d’Internet (pas de Funnel). Si Tailscale est coupé sur le téléphone, la page ne s’ouvre pas : rien ne part vers un autre appareil."
    static let httpsOffText = "Sans HTTPS, la page s’ouvre à l’adresse http. Utilisez-la seulement avec Tailscale connecté sur le téléphone : sinon, un autre appareil du réseau mobile pourrait recevoir votre mot de passe."

    /// What « Activer l’adresse HTTPS » runs, shown before the click.
    static func httpsCommand(httpsPort: UInt16, target: String) -> String {
        "tailscale " + PhoneLinkTailscaleServe.enableArguments(httpsPort: httpsPort, target: target).joined(separator: " ")
    }

    private var webGroup: some View {
        GoalongSettingsGroup(title: "Page web (iPhone)") {
            VStack(alignment: .leading, spacing: 10) {
                if runtime.isWifiEnabled {
                    Text(Self.webTailscaleOnlyText).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let https = runtime.httpsHost {
                    Text("Ouvrez \(PhoneLinkWeb.httpsOrigin(https)) dans Safari.")
                        .font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("phone-link-https-address")
                    Text(Self.httpsOnText).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Retirer l’adresse HTTPS") { Task { await runtime.disableHTTPS() } }
                        .buttonStyle(LHSecondaryButtonStyle()).disabled(runtime.httpsBusy)
                        .accessibilityIdentifier("phone-link-https-off")
                } else {
                    Label(Self.httpsOffText, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.warning).fixedSize(horizontal: false, vertical: true)
                    if let target = runtime.httpsTarget {
                        Text("Goalong lancera : \(Self.httpsCommand(httpsPort: runtime.httpsPort, target: target)). Réseau Tailscale seulement, jamais Funnel ; vos autres réglages Tailscale ne changent pas. Les navigateurs déjà reliés devront se relier de nouveau.")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Activer l’adresse HTTPS") { Task { await runtime.enableHTTPS() } }
                        .buttonStyle(LHSecondaryButtonStyle()).disabled(runtime.httpsBusy || runtime.httpsTarget == nil)
                        .accessibilityIdentifier("phone-link-https-on")
                }
                if runtime.httpsBusy {
                    Text("Tailscale…").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                }
                if let message = runtime.httpsMessage {
                    Text(message).font(.system(size: 12)).foregroundStyle(LHTheme.warning)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("phone-link-https-message")
                }
            }
        }
    }

    static func platformName(_ platform: String) -> String {
        switch platform { case "android": return "Android"; case "ios": return "iPhone"; default: return "Navigateur" }
    }

    // MARK: Rights

    struct Right: Hashable { var symbol: String; var text: String }
    static let rights: [Right] = [
        Right(symbol: "sun.max", text: "Votre journée : temps d’écran des appareils, listes en cours, quotas restants et pauses."),
        Right(symbol: "list.bullet", text: "Vos listes et leurs plages, en lecture seule : il ne peut pas les modifier."),
        Right(symbol: "checklist", text: "Votre plan du jour : choses à faire, agenda et processus en cours."),
        Right(symbol: "pause.circle", text: "Une pause de 5 ou 15 min, ou « Arrêter cette fois », sur une plage « Mot de passe » : avec votre mot de passe, mêmes essais et mêmes attentes que l’écran de blocage. Jamais sur une plage « Verrouillé »."),
        Right(symbol: "arrow.up.circle", text: "Il envoie son temps d’écran du jour, qui compte dans les quotas communs."),
    ]

    private var rightsGroup: some View {
        GoalongSettingsGroup(title: "Ce que le téléphone voit et peut faire") {
            ForEach(Self.rights, id: \.self) { right in
                Label { Text(right.text).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: right.symbol).foregroundStyle(LHTheme.secondaryText)
                }
                .font(.system(size: 13))
            }
        }
    }
}

/// The pairing link as a QR code (Core Image, drawn here: no network, no file).
enum PhoneLinkQRCode {
    static func image(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}
#endif
