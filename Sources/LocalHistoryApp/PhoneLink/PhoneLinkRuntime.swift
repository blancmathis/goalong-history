#if os(macOS)
import AppleScreenTime
import Combine
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI

/// T-c1: the « Liaison téléphone » switch (off by default) and its listeners. On: Goalong listens on its Tailscale
/// address and on 127.0.0.1, port 47731 (47732 for Goalong Dev, so both can run). Off: nothing listens.
@MainActor final class PhoneLinkRuntime: ObservableObject {
    static let shared = PhoneLinkRuntime()
    static let enabledKey = "goalong.phoneLink.enabled"
    static let releasePort: UInt16 = 47731
    static let developmentPort: UInt16 = 47732

    enum Status: Equatable {
        case off
        /// On, but no Tailscale address on this Mac: only 127.0.0.1 listens.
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
    private let defaults: UserDefaults
    private let interfaces: () -> [PhoneLinkAddress.Interface]
    private let makeService: @MainActor () -> PhoneLinkService
    private var serviceStorage: PhoneLinkService?
    private var tailscaleServer: PhoneLinkServer?
    private var loopbackServer: PhoneLinkServer?
    private var addressTimer: Timer?
    private var started = false

    init(defaults: UserDefaults = GoalongDefaults.standard, port: UInt16? = nil,
         interfaces: @escaping () -> [PhoneLinkAddress.Interface] = PhoneLinkAddress.interfaces,
         makeService: @escaping @MainActor () -> PhoneLinkService = { PhoneLinkService() }) {
        self.defaults = defaults
        self.port = port ?? (GoalongBuildChannel.current.isDevelopment ? Self.developmentPort : Self.releasePort)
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

    func shutdown() { end(); started = false }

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
    func remove(_ id: String) { service.removeDevice(id) }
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
        if loopbackServer == nil {
            loopbackServer = makeServer(host: "127.0.0.1", tailscale: false)
        }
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
        serviceStorage?.cancelPairing()
        status = .off
    }

    private func syncTailscale() {
        guard isEnabled else { return }
        let address = tailscaleAddress
        if tailscaleServer?.host == address, tailscaleServer != nil { return }
        tailscaleServer?.stop(); tailscaleServer = nil
        guard let address else {
            if case .failed = status { return }
            status = .noTailscale
            return
        }
        tailscaleServer = makeServer(host: address, tailscale: true)
    }

    private func makeServer(host: String, tailscale: Bool) -> PhoneLinkServer? {
        let server = PhoneLinkServer(host: host, port: port) { [weak self] request, _ in
            guard let self else { return .error(.disabled, "Liaison coupée.") }
            return await self.answer(request)
        }
        server.onState = { [weak self] state in
            Task { @MainActor in self?.serverState(state, host: host, tailscale: tailscale) }
        }
        do { try server.start() } catch {
            status = .failed("Écoute impossible sur \(host).")
            return nil
        }
        return server
    }

    private func serverState(_ state: PhoneLinkServer.State, host: String, tailscale: Bool) {
        guard isEnabled else { return }
        switch state {
        case .starting: break
        case .ready: if tailscale { status = .listening(address: host) } else if tailscaleServer == nil { status = .noTailscale }
        case .failed(let message): status = .failed(message)
        }
    }

    private func answer(_ request: PhoneLinkRequest) async -> PhoneLinkResponse {
        guard isEnabled else { return .error(.disabled, "La liaison téléphone est coupée sur le Mac.") }
        return await service.handle(request)
    }
}
#endif
