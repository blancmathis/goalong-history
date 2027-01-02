#if os(macOS)
import AppleScreenTime
import Combine
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI

/// T-c1: the « Liaison téléphone » switch (off by default) and its listeners. On: Goalong listens on its Tailscale
/// address only, port 47731 (47732 for Goalong Dev, so both can run). Off: nothing listens.
/// 127.0.0.1 listens too in Goalong Dev and in tests, never in a release (review T-c1 D, 13): any local process,
/// any other macOS account and any browser of the Mac would reach `/v1/pair` there.
@MainActor final class PhoneLinkRuntime: ObservableObject {
    static let shared = PhoneLinkRuntime()
    static let enabledKey = "goalong.phoneLink.enabled"
    static let releasePort: UInt16 = 47731
    static let developmentPort: UInt16 = 47732
    /// T-c1 J: the HTTPS port of the web page in `tailscale serve` (443 and others may be the member's own).
    static let releaseHTTPSPort: UInt16 = 47733
    static let developmentHTTPSPort: UInt16 = 47734
    /// `<name>.ts.net:<port>` once the member chose HTTPS and `tailscale serve` said yes.
    static let httpsHostKey = "goalong.phoneLink.httpsHost"
    /// T-c1 P: « Par le Wi-Fi (sans Tailscale) », off by default; acts only while the link is on.
    static let wifiEnabledKey = "goalong.phoneLink.wifi.enabled"
    static let releaseWifiPort: UInt16 = 47735
    static let developmentWifiPort: UInt16 = 47736

    enum Status: Equatable {
        case off
        /// On: the Tailscale listener is starting.
        case starting
        /// On, but no Tailscale address on this Mac: nothing the phone can reach (in a release, nothing listens).
        case noTailscale
        case listening(address: String)
        case failed(String)
    }

    /// T-c1 P: the Wi-Fi listener (TLS, RFC 1918 address).
    enum WifiStatus: Equatable {
        case off
        case starting
        /// No private address on an `en` interface: the Mac is not on a local network.
        case noNetwork
        case listening(address: String)
        case failed(String)
    }

    @Published private(set) var status: Status = .off
    /// Bumped on every service change (device linked, removed or seen, code used): the page redraws.
    @Published private(set) var revision = 0
    /// The member's switch, read once from the preferences (the views never read them).
    @Published private(set) var isEnabled: Bool
    /// T-c1 J: `<name>.ts.net:<port>` of the HTTPS page, nil = plain address only.
    @Published private(set) var httpsHost: String?
    @Published private(set) var httpsBusy = false
    /// The last HTTPS step's result, for the page (nil = nothing to say).
    @Published private(set) var httpsMessage: String?
    /// T-c1 P: the member's Wi-Fi switch and its listener.
    @Published private(set) var isWifiEnabled: Bool
    @Published private(set) var wifiStatus: WifiStatus = .off
    /// SHA-256 of the Mac's certificate, once the Wi-Fi listener has it (the QR code carries it).
    @Published private(set) var wifiFingerprint: String?
    let wifiPort: UInt16
    private let tlsIdentity: () throws -> PhoneLinkTLSIdentity
    private var wifiServer: PhoneLinkServer?
    private var wifiState: PhoneLinkServer.State?

    /// v2: the member paused the recording (set by the app, which holds that state).
    var recordingPaused: (@MainActor () -> Bool)?

    let port: UInt16
    let httpsPort: UInt16
    private let tailscaleServe: PhoneLinkTailscaleServe
    /// Goalong Dev and tests only.
    let listensOnLoopback: Bool
    private let defaults: UserDefaults
    private let interfaces: () -> [PhoneLinkAddress.Interface]
    private let makeService: @MainActor () -> PhoneLinkService
    private var serviceStorage: PhoneLinkService?
    private var tailscaleServer: PhoneLinkServer?
    private var loopbackServer: PhoneLinkServer?
    private var addressTimer: Timer?
    private var saveRetryTimer: Timer?
    private var started = false
    /// Each listener's last state; `status` is derived from both.
    private var tailscaleState: PhoneLinkServer.State?
    private var loopbackState: PhoneLinkServer.State?

    init(defaults: UserDefaults = GoalongDefaults.standard, port: UInt16? = nil, loopback: Bool? = nil,
         interfaces: @escaping () -> [PhoneLinkAddress.Interface] = PhoneLinkAddress.interfaces,
         makeService: @escaping @MainActor () -> PhoneLinkService = { PhoneLinkService() },
         httpsPort: UInt16? = nil, tailscaleServe: PhoneLinkTailscaleServe = PhoneLinkTailscaleServe(),
         wifiPort: UInt16? = nil, tlsIdentity: (() throws -> PhoneLinkTLSIdentity)? = nil) {
        self.defaults = defaults
        self.wifiPort = wifiPort ?? (GoalongBuildChannel.current.isDevelopment ? Self.developmentWifiPort : Self.releaseWifiPort)
        // Made (keychain) only when the Wi-Fi listener first starts.
        let store = tlsIdentity == nil ? PhoneLinkTLSIdentityStore() : nil
        self.tlsIdentity = tlsIdentity ?? { try store!.identity() } // swiftlint:disable:this force_unwrapping
        isWifiEnabled = defaults.bool(forKey: Self.wifiEnabledKey)
        self.port = port ?? (GoalongBuildChannel.current.isDevelopment ? Self.developmentPort : Self.releasePort)
        self.httpsPort = httpsPort ?? (GoalongBuildChannel.current.isDevelopment ? Self.developmentHTTPSPort : Self.releaseHTTPSPort)
        self.tailscaleServe = tailscaleServe
        httpsHost = defaults.string(forKey: Self.httpsHostKey).flatMap { PhoneLinkTailscaleServe.isHostPort($0) ? $0 : nil }
        listensOnLoopback = loopback ?? GoalongBuildChannel.current.isDevelopment
        self.interfaces = interfaces
        self.makeService = makeService
        isEnabled = defaults.bool(forKey: Self.enabledKey)
    }

    var service: PhoneLinkService {
        if let serviceStorage { return serviceStorage }
        let value = makeService()
        value.onChange = { [weak self] in self?.revision += 1 }
        serviceStorage = value
        return value
    }

    /// The member's switch. Off stops both listeners and cancels a code still shown.
    func setEnabled(_ on: Bool) {
        defaults.set(on, forKey: Self.enabledKey)
        isEnabled = on
        if on { begin() } else { end() }
        revision += 1
    }

    /// At launch: listens only when the member switched the link on.
    /// T-c1 P: the Wi-Fi switch. Off stops the Wi-Fi listener only; the phones already linked by Wi-Fi stay linked
    /// (they are refused nothing, they just cannot reach the Mac until it is on again).
    func setWifiEnabled(_ on: Bool) {
        defaults.set(on, forKey: Self.wifiEnabledKey)
        isWifiEnabled = on
        syncWifi()
        revision += 1
    }

    func start() {
        started = true
        if isEnabled { begin() }
    }

    func shutdown() { end(); retrySave(); saveRetryTimer?.invalidate(); saveRetryTimer = nil; started = false }

    /// The addresses with a listener now (tests, diagnostics).
    var listenerHosts: [String] { [tailscaleServer, loopbackServer, wifiServer].compactMap { $0?.host } }

    /// The Tailscale address the phone should use, when there is one.
    var tailscaleAddress: String? { PhoneLinkAddress.tailscaleIPv4(interfaces()) }

    /// `goalong-link://pair?…` for the code shown now; nil without a code or without Tailscale.
    var pairingURL: String? {
        guard case .listening(let address) = status else { return nil }
        return service.pairingURL(host: address, port: port)
    }

    /// T-c1 P: the Wi-Fi pairing link, with the certificate's fingerprint; nil without a code or a Wi-Fi listener.
    var wifiPairingURL: String? {
        guard case .listening(let address) = wifiStatus, let wifiFingerprint else { return nil }
        return service.pairingURL(host: address, port: wifiPort, fingerprint: wifiFingerprint)
    }

    // MARK: HTTPS (T-c1 J)

    /// The target `tailscale serve` proxies to: this listener, on the Tailscale address.
    var httpsTarget: String? {
        guard case .listening(let address) = status else { return nil }
        return "http://\(address):\(port)"
    }

    /// « Activer l’adresse HTTPS »: `tailscale serve` on `httpsPort`, tailnet only. On success the plain address
    /// stops serving browsers, and the browsers linked over plain HTTP are removed (their token sits in the plain
    /// origin's storage, which another machine could read under the same address).
    func enableHTTPS() async {
        guard let target = httpsTarget, !httpsBusy else { return }
        httpsBusy = true; httpsMessage = nil
        defer { httpsBusy = false; revision += 1 }
        switch await tailscaleServe.enable(httpsPort: httpsPort, target: target) {
        case .success(let hostPort):
            setHTTPSHost(hostPort)
            let web = service.devices.filter { $0.platform == "web" }
            for device in web { service.removeDevice(device.id) }
            retryUnsavedRemoval()
            httpsMessage = web.isEmpty ? nil : Self.browsersRemoved(web.count)
        case .failure(let failure):
            httpsMessage = failure.message
        }
    }

    static func browsersRemoved(_ count: Int) -> String {
        if GoalongNewInterface.current {
            return count == 1 ? "L’adresse est chiffrée. Le navigateur relié avant a été retiré : relie-le de nouveau avec la nouvelle adresse."
                : "L’adresse est chiffrée. Les \(count) navigateurs reliés avant ont été retirés : relie-les de nouveau avec la nouvelle adresse."
        }
        return count == 1 ? "Le navigateur relié en HTTP a été retiré : reliez-le de nouveau à l’adresse HTTPS."
            : "\(count) navigateurs reliés en HTTP ont été retirés : reliez-les de nouveau à l’adresse HTTPS."
    }
    /// A listener that did not start.
    static func cannotListen(_ host: String, wifi: Bool = false) -> String {
        guard GoalongNewInterface.current else { return "Écoute impossible sur \(host)." }
        return wifi ? "Le Wi-Fi ne répond pas sur \(host). Éteins « Par le Wi-Fi de la maison », puis rallume-le."
            : "La liaison ne démarre pas sur \(host). Éteins-la, puis rallume-la."
    }

    /// « Retirer l’adresse HTTPS »: removes Goalong's entry only; the plain address serves browsers again.
    func disableHTTPS() async {
        guard let hostPort = httpsHost, !httpsBusy else { return }
        httpsBusy = true; httpsMessage = nil
        defer { httpsBusy = false; revision += 1 }
        let target = httpsTarget ?? tailscaleAddress.map { "http://\($0):\(port)" } ?? ""
        switch await tailscaleServe.disable(httpsPort: httpsPort, hostPort: hostPort, target: target) {
        case .success: setHTTPSHost(nil)
        case .failure(let failure): httpsMessage = failure.message
        }
    }

    private func setHTTPSHost(_ value: String?) {
        if let value { defaults.set(value, forKey: Self.httpsHostKey) } else { defaults.removeObject(forKey: Self.httpsHostKey) }
        httpsHost = value
        tailscaleServer?.httpsHost = value
        loopbackServer?.httpsHost = value
    }

    // MARK: Page

    /// « Relier un téléphone »: a new single-use code, valid 10 min. `sharing`: what the member just read and chose; nil = v1 only.
    func startPairing(sharing: PhoneLinkSharing?) { service.startPairing(sharing: sharing) }
    func cancelPairing() { service.cancelPairing() }
    /// « Retirer ». Not written (disk full ?): the device is refused at once anyway, the page says the removal is not
    /// saved yet, and the write is tried again every 30 s and when Goalong quits.
    func remove(_ id: String) {
        service.removeDevice(id)
        retryUnsavedRemoval()
    }
    /// « Autoriser l’app complète » and its switches (v2); nil = stop sharing. Called by the two phone screens only
    /// (`PhoneLinkShareScreenTests`). False: not written, nothing more leaves.
    @discardableResult
    func setSharing(_ sharing: PhoneLinkSharing?, for id: String) -> Bool {
        defer { retryUnsavedRemoval() }
        return service.setSharing(sharing, for: id)
    }
    /// Also after a phone removed itself (`POST /v1/unpair`).
    private func retryUnsavedRemoval() {
        guard removalNotSaved, saveRetryTimer == nil else { return }
        saveRetryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.retrySave() }
        }
    }
    var removalNotSaved: Bool { serviceStorage?.unsavedRemoval ?? false }
    func retrySave() {
        guard serviceStorage?.retrySave() ?? true else { return }
        saveRetryTimer?.invalidate(); saveRetryTimer = nil
        revision += 1
    }
    var currentPairing: PhoneLinkPairingCode? { service.currentPairing }
    /// The most recently seen first.
    var devices: [PhoneLinkDevice] {
        service.devices.sorted { ($0.lastSeen ?? $0.pairedAt) > ($1.lastSeen ?? $1.pairedAt) }
    }
    /// Each linked device's screen time on `day` (`YYYY-MM-DD`), from its last upload.
    func screenSeconds(on day: String) -> [String: Int] {
        Dictionary(GoalongDeviceUsageStore.days(on: day, root: service.environment.usageRoot)
            .map { ($0.device.id, Int($0.screenOnSeconds.rounded())) }, uniquingKeysWith: max)
    }

    #if DEBUG
    /// Gallery only: a ready link without any listener (a picture never opens the network), then back to normal.
    /// `address` nil: the link is on, without Tailscale.
    func showForGallery(address: String?, service: PhoneLinkService) {
        service.onChange = { [weak self] in self?.revision += 1 }
        serviceStorage = service
        isEnabled = true
        status = address.map { .listening(address: $0) } ?? .noTailscale
        revision += 1
    }
    func resetAfterGallery() {
        serviceStorage = nil
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        status = .off
        revision += 1
    }
    #endif

    // MARK: Listeners

    private func begin() {
        syncTailscale()
        if addressTimer == nil {
            // Tailscale can come up (or change address) after launch: looked at again every 30 s.
            addressTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncTailscale() }
            }
        }
    }

    private func end() {
        addressTimer?.invalidate(); addressTimer = nil
        tailscaleServer?.stop(); tailscaleServer = nil
        loopbackServer?.stop(); loopbackServer = nil
        tailscaleState = nil; loopbackState = nil
        stopWifi()
        serviceStorage?.cancelPairing()
        status = .off
    }

    /// Every 30 s: a listener that failed (address not ready yet at boot, port taken) is tried again, and a new or
    /// changed Tailscale address gets its own listener.
    private func syncTailscale() {
        guard isEnabled else { return }
        if listensOnLoopback, loopbackServer == nil {
            loopbackState = nil
            loopbackServer = makeServer(host: "127.0.0.1", tailscale: false)
        }
        let address = tailscaleAddress
        if tailscaleServer == nil || tailscaleServer?.host != address {
            tailscaleServer?.stop(); tailscaleServer = nil; tailscaleState = nil
            if let address { tailscaleServer = makeServer(host: address, tailscale: true) }
        }
        updateStatus()
        syncWifi()
    }

    // MARK: Wi-Fi (T-c1 P)

    /// Same rhythm as Tailscale: a failed listener or a new address gets a new listener at the next look (30 s).
    private func syncWifi() {
        guard isEnabled, isWifiEnabled else { stopWifi(); return }
        let address = PhoneLinkAddress.wifiIPv4(interfaces())
        if wifiServer == nil || wifiServer?.host != address {
            wifiServer?.stop(); wifiServer = nil; wifiState = nil
            if let address { wifiServer = makeWifiServer(host: address) }
        }
        updateWifiStatus()
    }

    private func stopWifi() {
        wifiServer?.stop(); wifiServer = nil; wifiState = nil
        wifiStatus = .off
    }

    private func updateWifiStatus() {
        let address = wifiServer?.host ?? (wifiState == nil ? nil : PhoneLinkAddress.wifiIPv4(interfaces()))
        wifiStatus = Self.wifiStatus(enabled: isEnabled && isWifiEnabled, address: address, state: wifiState)
    }

    static func wifiStatus(enabled: Bool, address: String?, state: PhoneLinkServer.State?) -> WifiStatus {
        guard enabled else { return .off }
        if case .failed(let message) = state { return .failed(message) }
        guard let address else { return .noNetwork }
        switch state {
        case .ready: return .listening(address: address)
        case .waiting(let message): return .failed(message)
        case .starting, .failed, nil: return .starting
        }
    }

    private func makeWifiServer(host: String) -> PhoneLinkServer? {
        let identity: PhoneLinkTLSIdentity
        do { identity = try tlsIdentity() } catch {
            wifiState = .failed((error as? PhoneLinkTLSError)?.message ?? PhoneLinkTLSError.unavailable)
            return nil
        }
        wifiFingerprint = identity.fingerprint
        let server = PhoneLinkServer(host: host, port: wifiPort, tls: identity.identity) { [weak self] request, _ in
            guard let self else { return .error(.disabled, "Liaison coupée.") }
            return await self.answer(request)
        }
        server.onState = { [weak self, weak server] state in
            Task { @MainActor in
                guard let self, let server else { return }
                self.serverState(state, from: server)
            }
        }
        do { try server.start() } catch {
            wifiState = .failed(Self.cannotListen(host, wifi: true))
            return nil
        }
        return server
    }

    private func updateStatus() {
        status = Self.status(enabled: isEnabled, address: tailscaleServer?.host ?? (tailscaleState == nil ? nil : tailscaleAddress),
                             tailscale: tailscaleState, loopback: loopbackState)
    }

    /// The page's state from both listeners: Tailscale first (it is what the phone uses), then loopback's failure.
    static func status(enabled: Bool, address: String?, tailscale: PhoneLinkServer.State?, loopback: PhoneLinkServer.State?) -> Status {
        guard enabled else { return .off }
        if let address {
            switch tailscale {
            case .ready: return .listening(address: address)
            case .failed(let message), .waiting(let message): return .failed(message)
            case .starting, nil: return .starting
            }
        }
        if case .failed(let message) = loopback { return .failed(message) }
        return .noTailscale
    }

    private func makeServer(host: String, tailscale: Bool) -> PhoneLinkServer? {
        let server = PhoneLinkServer(host: host, port: port) { [weak self] request, _ in
            guard let self else { return .error(.disabled, "Liaison coupée.") }
            return await self.answer(request)
        }
        server.httpsHost = httpsHost
        server.onState = { [weak self, weak server] state in
            Task { @MainActor in
                guard let self, let server else { return }
                self.serverState(state, from: server)
            }
        }
        do { try server.start() } catch {
            if tailscale { tailscaleState = .failed(Self.cannotListen(host)) } else { loopbackState = .failed(Self.cannotListen(host)) }
            updateStatus()
            return nil
        }
        return server
    }

    /// Only the listener in place speaks: a late `.failed` of one stopped a moment ago (off then on, or an older
    /// address) must not stop the new one.
    func serverState(_ state: PhoneLinkServer.State, from server: PhoneLinkServer) {
        guard isEnabled else { return }
        if server === tailscaleServer {
            tailscaleState = state
            // Over: dropped, so the next look (30 s) starts a new one.
            if case .failed = state { server.stop(); tailscaleServer = nil }
        } else if server === loopbackServer {
            loopbackState = state
            if case .failed = state { server.stop(); loopbackServer = nil }
        } else if server === wifiServer {
            wifiState = state
            if case .failed = state { server.stop(); wifiServer = nil }
            updateWifiStatus()
            return
        } else {
            return
        }
        updateStatus()
    }

    /// T-c1 J: with HTTPS chosen, the page asked at the plain address (`Host` other than the HTTPS name) is the
    /// moved page; its files and every `/v1/` route stay (the app, and `refusal` already turned browsers away).
    static func movedPage(_ request: PhoneLinkRequest, https: String?) -> PhoneLinkResponse? {
        guard let https, request.method == "GET", request.path == "/", request.headers["host"]?.lowercased() != https.lowercased() else {
            return nil
        }
        return PhoneLinkWeb.movedResponse(to: https.lowercased())
    }

    private func answer(_ request: PhoneLinkRequest) async -> PhoneLinkResponse {
        guard isEnabled else { return .error(.disabled, GoalongNewInterface.current ? "La liaison est éteinte sur le Mac. Rallume-la dans Goalong : Réglages, puis Téléphone." : "La liaison téléphone est coupée sur le Mac.") }
        if let moved = Self.movedPage(request, https: httpsHost) { return moved }
        let response = await service.handle(request)
        retryUnsavedRemoval()
        return response
    }
}
#endif
