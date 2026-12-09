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

    enum Status: Equatable {
        case off
        /// On: the Tailscale listener is starting.
        case starting
        /// On, but no Tailscale address on this Mac: nothing the phone can reach (in a release, nothing listens).
        case noTailscale
        case listening(address: String)
        case failed(String)
    }

    @Published private(set) var status: Status = .off
    /// Bumped on every service change (device linked, removed or seen, code used): the page redraws.
    @Published private(set) var revision = 0
    /// The member's switch, read once from the preferences (the views never read them).
    @Published private(set) var isEnabled: Bool

    let port: UInt16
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
         makeService: @escaping @MainActor () -> PhoneLinkService = { PhoneLinkService() }) {
        self.defaults = defaults
        self.port = port ?? (GoalongBuildChannel.current.isDevelopment ? Self.developmentPort : Self.releasePort)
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
    func start() {
        started = true
        if isEnabled { begin() }
    }

    func shutdown() { end(); retrySave(); saveRetryTimer?.invalidate(); saveRetryTimer = nil; started = false }

    /// The addresses with a listener now (tests, diagnostics).
    var listenerHosts: [String] { [tailscaleServer, loopbackServer].compactMap { $0?.host } }

    /// The Tailscale address the phone should use, when there is one.
    var tailscaleAddress: String? { PhoneLinkAddress.tailscaleIPv4(interfaces()) }

    /// `goalong-link://pair?…` for the code shown now; nil without a code or without Tailscale.
    var pairingURL: String? {
        guard case .listening(let address) = status else { return nil }
        return service.pairingURL(host: address, port: port)
    }

    // MARK: Page

    /// « Relier un téléphone »: a new single-use code, valid 10 min.
    func startPairing() { service.startPairing() }
    func cancelPairing() { service.cancelPairing() }
    /// « Retirer ». Not written (disk full ?): the device is refused at once anyway, the page says the removal is not
    /// saved yet, and the write is tried again every 30 s and when Goalong quits.
    func remove(_ id: String) {
        service.removeDevice(id)
        retryUnsavedRemoval()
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
    func showForGallery(address: String, service: PhoneLinkService) {
        service.onChange = { [weak self] in self?.revision += 1 }
        serviceStorage = service
        isEnabled = true
        status = .listening(address: address)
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
        server.onState = { [weak self, weak server] state in
            Task { @MainActor in
                guard let self, let server else { return }
                self.serverState(state, from: server)
            }
        }
        do { try server.start() } catch {
            if tailscale { tailscaleState = .failed("Écoute impossible sur \(host).") } else { loopbackState = .failed("Écoute impossible sur \(host).") }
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
        } else {
            return
        }
        updateStatus()
    }

    private func answer(_ request: PhoneLinkRequest) async -> PhoneLinkResponse {
        guard isEnabled else { return .error(.disabled, "La liaison téléphone est coupée sur le Mac.") }
        let response = await service.handle(request)
        retryUnsavedRemoval()
        return response
    }
}
#endif
