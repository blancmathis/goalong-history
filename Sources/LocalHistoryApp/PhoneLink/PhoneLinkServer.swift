#if os(macOS)
import Foundation
import Network

/// T-c1: the phone link's TCP listeners. One per exact address (the Tailscale IPv4; 127.0.0.1 in Goalong Dev and
/// tests only, see PhoneLinkRuntime), never a wildcard.
/// A connection carries one request: read until complete (10 s at most), answer, close. A complete request still
/// waiting for the handler at 10 s is answered `timedOut`; one the handler has begun gets its real answer (10 s more
/// at most).
/// Only peers in 100.64.0.0/10 are served (loopback peers on the loopback listener only); others are closed without a word.
/// T-c1 P: the Wi-Fi listener (an RFC 1918 address, TLS with Goalong's own certificate) serves RFC 1918 peers only.
final class PhoneLinkServer: @unchecked Sendable {
    typealias Handler = @Sendable (PhoneLinkRequest, String) async -> PhoneLinkResponse
    /// `waiting`: Network will retry by itself (no network yet); `failed`: this listener is over.
    enum State: Equatable { case starting, ready(port: UInt16), waiting(String), failed(String) }

    static let maximumConnections = 16
    /// One address holds at most this many: a stuck or hostile machine of the tailnet never takes all 16.
    static let maximumConnectionsPerPeer = 4
    static let readTimeout: TimeInterval = 10
    /// Tests shorten it.
    var readTimeout: TimeInterval = PhoneLinkServer.readTimeout
    /// Requests per peer address per minute before `throttled`.
    static let maximumRequestsPerMinute = 120

    let host: String
    private let requestedPort: UInt16
    private let handler: Handler
    private let queue: DispatchQueue
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: (connection: NWConnection, peer: String, fate: PhoneLinkRequestFate?)] = [:]
    private var admission = PhoneLinkAdmission()
    /// The port in use once ready (the asked one, or the system's pick for port 0).
    private var boundPort: UInt16?
    var onState: (@Sendable (State) -> Void)?
    /// T-c1 J: `<name>.ts.net:<port>` when the member chose HTTPS (`tailscale serve`), else nil. Set from the main
    /// thread, read on the server's queue.
    var httpsHost: String? {
        get { httpsLock.lock(); defer { httpsLock.unlock() }; return httpsStorage }
        set { httpsLock.lock(); httpsStorage = newValue?.lowercased(); httpsLock.unlock() }
    }
    private let httpsLock = NSLock()
    private var httpsStorage: String?

    /// T-c1 P: the certificate of the Wi-Fi listener; nil = plain TCP (Tailscale, loopback).
    private let tls: SecIdentity?

    init(host: String, port: UInt16, tls: SecIdentity? = nil, handler: @escaping Handler) {
        self.host = host; self.requestedPort = port; self.tls = tls; self.handler = handler
        queue = DispatchQueue(label: "ai.goalong.phone-link.\(host)")
    }

    /// Binds `host:port` (port 0 = any, for tests). The state arrives through `onState`.
    func start() throws {
        let parameters: NWParameters
        if let tls {
            let options = NWProtocolTLS.Options()
            guard let identity = sec_identity_create(tls) else { throw PhoneLinkStoreError.unavailable("Certificat invalide.") }
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, identity)
            sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
            parameters = NWParameters(tls: options, tcp: NWProtocolTCP.Options())
        } else {
            parameters = .tcp
        }
        parameters.allowLocalEndpointReuse = true
        parameters.acceptLocalOnly = false
        guard let port = NWEndpoint.Port(rawValue: requestedPort) else { throw PhoneLinkStoreError.unavailable("Port invalide.") }
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: port)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self else { return }
            switch state {
            case .ready:
                let port = listener?.port?.rawValue ?? self.requestedPort
                self.boundPort = port
                self.onState?(.ready(port: port))
            case .failed(let error): self.onState?(.failed(Self.describe(error))); listener?.cancel()
            case .waiting(let error): self.onState?(.waiting(Self.describe(error)))
            default: break
            }
        }
        self.listener = listener
        onState?(.starting)
        listener.start(queue: queue)
    }

    func stop() {
        queue.sync {
            listener?.cancel(); listener = nil
            connections.values.forEach { $0.connection.cancel() }; connections.removeAll()
        }
    }

    static func describe(_ error: NWError) -> String {
        if GoalongNewInterface.current {
            if case .posix(.EADDRINUSE) = error { return "Une autre app, ou une autre Goalong, occupe déjà cette liaison. Ferme-la, puis éteins et rallume la liaison." }
            if case .posix(.EADDRNOTAVAIL) = error { return "Ce Mac a changé d’adresse. Vérifie sa connexion, puis éteins et rallume la liaison." }
            return "La liaison ne démarre pas (\(error.localizedDescription)). Éteins-la, puis rallume-la."
        }
        if case .posix(let code) = error, code == .EADDRINUSE { return "Port déjà utilisé (une autre Goalong ?)." }
        if case .posix(let code) = error, code == .EADDRNOTAVAIL { return "Adresse indisponible." }
        return "Écoute impossible (\(error.localizedDescription))."
    }

    /// Tailscale peers on every listener; a loopback peer only on the loopback listener (Goalong Dev, tests).
    /// T-c1 P: on the Wi-Fi listener, RFC 1918 peers only.
    static func serves(peer: String, host: String) -> Bool {
        if PhoneLinkAddress.isPrivateLAN(host) { return PhoneLinkAddress.isPrivateLAN(peer) }
        return PhoneLinkAddress.isTailscale(peer) || (PhoneLinkAddress.isLoopback(host) && PhoneLinkAddress.isLoopback(peer))
    }

    /// Room for one more connection of `peer`, given the peers of the open ones.
    /// `proxy`: the peer is this Mac's own Tailscale address, i.e. `tailscale serve` (T-c1 J) carrying every
    /// browser of the HTTPS page: it may hold all the connections.
    static func mayAccept(peer: String, open: [String], proxy: Bool = false) -> Bool {
        open.count < maximumConnections && (proxy || open.filter { $0 == peer }.count < maximumConnectionsPerPeer)
    }

    /// Review T-c1 D, 4: a web page open on the Mac or in the tailnet must never reach the link (5 fake codes from a
    /// page cancelled the pairing code). A browser adds `Origin` to every cross-site POST, cannot send
    /// `application/json` without a preflight (never granted: no CORS header here), and after a DNS rebinding names
    /// its own host. The phone's app names `<ip>:<port>` from the QR code and sends JSON. Nil = served.
    /// T-c1 H: one page may speak, the one this listener serves itself (`PhoneLinkWeb`). Its `Origin` is exactly
    /// `http://<host>:<port>` of this listener; any other `Origin` (another site, another port of the Mac, « null »,
    /// https, a name instead of the address) stays refused. Where the browser says how the request was made
    /// (`Sec-Fetch-Site`), a `/v1/` request that is not `same-origin` is refused too.
    /// T-c1 J: with `https` (`<name>.ts.net:<port>`, the member chose HTTPS), `tailscale serve` brings the page's
    /// requests with that `Host` (kept by the proxy) and the `Origin` `https://<name>.ts.net:<port>`; the plain
    /// page's `Origin` is then refused (no browser speaks over plain HTTP any more). The app sends no `Origin` and
    /// keeps the address of the QR code.
    /// T-c1 P: the Wi-Fi listener serves the Android app only (a browser cannot pin the certificate): any `Origin`
    /// is refused there, and the web page's files are not found.
    static func refusal(_ request: PhoneLinkRequest, host: String, port: UInt16, https: String? = nil) -> PhoneLinkResponse? {
        let plain = "\(host):\(port)"
        let wifi = PhoneLinkAddress.isPrivateLAN(host)
        if wifi, request.headers["origin"] != nil {
            return .error(.badRequest, "Requête venue d’une page web : refusée (Wi-Fi : app Android seulement).")
        }
        let named = request.headers["host"]?.lowercased()
        let viaHTTPS = https != nil && named == https?.lowercased()
        let pageOrigin = viaHTTPS ? https.map { PhoneLinkWeb.httpsOrigin($0.lowercased()) }
            : (https == nil ? PhoneLinkWeb.origin(host: host, port: port) : nil)
        if let origin = request.headers["origin"], origin != pageOrigin {
            return .error(.badRequest, "Requête venue d’une autre page web : refusée.")
        }
        guard request.headers["host"] == plain || viaHTTPS else {
            return .error(.badRequest, "En-tête Host inattendu : utilisez l’adresse et le port du QR code.")
        }
        let isAPI = request.path.hasPrefix("/v1/") || request.path.hasPrefix("/v2/")
        if wifi, !isAPI {
            return .error(.notFound, "Page web par Tailscale seulement.")
        }
        if isAPI, let site = request.headers["sec-fetch-site"], site != "same-origin" {
            return .error(.badRequest, "Requête venue d’une autre page web : refusée.")
        }
        if request.method == "POST" {
            let type = (request.headers["content-type"] ?? "").split(separator: ";").first
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard type == "application/json" else { return .error(.badRequest, "Content-Type: application/json attendu.") }
        }
        return nil
    }

    /// The peer's IPv4, or nil.
    static func peerAddress(_ endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let address): return address.debugDescription.split(separator: "%").first.map(String.init)
        case .ipv6(let address):
            // An IPv4-mapped peer (::ffff:a.b.c.d).
            let text = address.debugDescription
            return text.hasPrefix("::ffff:") ? String(text.dropFirst(7)) : nil
        default: return nil
        }
    }

    private func accept(_ connection: NWConnection) {
        guard let peer = Self.peerAddress(connection.endpoint), Self.serves(peer: peer, host: host),
              Self.mayAccept(peer: peer, open: connections.values.map(\.peer), proxy: httpsHost != nil && peer == host && PhoneLinkAddress.isTailscale(host)) else {
            connection.cancel(); return
        }
        let key = ObjectIdentifier(connection)
        connections[key] = (connection, peer, nil)
        let timeout = readTimeout
        let deadline = ContinuousClock.now + .seconds(timeout)
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.connections[key] = nil
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) { [weak self, weak connection] in
            guard let self, let connection else { return }
            guard let fate = self.connections[key]?.fate else { connection.cancel(); return }
            // Still waiting for the handler: it will do nothing, the phone is told so.
            if fate.expire() { self.send(.timedOut, on: connection); return }
            // Begun: the phone gets the real answer, not a cut that hides whether a pause was applied.
            self.queue.asyncAfter(deadline: .now() + timeout) { [weak connection] in connection?.cancel() }
        }
        receive(connection, peer: peer, buffer: Data(), deadline: deadline)
    }

    private func receive(_ connection: NWConnection, peer: String, buffer: Data, deadline: ContinuousClock.Instant) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch PhoneLinkHTTPParser.parse(buffer) {
            case .incomplete:
                if complete || error != nil { connection.cancel() } else { self.receive(connection, peer: peer, buffer: buffer, deadline: deadline) }
            case .invalid(let response):
                self.send(response, on: connection)
            case .request(var request):
                let arrived = Date() // wall: a one-minute request window, never shown
                guard self.admission.admit(peer, now: arrived) else {
                    self.send(.error(.throttled, "Trop de requêtes : réessayez dans une minute.", retryAfter: 60), on: connection)
                    return
                }
                if let refusal = Self.refusal(request, host: self.host, port: self.boundPort ?? self.requestedPort, https: self.httpsHost) {
                    self.send(refusal, on: connection)
                    return
                }
                // The connection is cut at `deadline`: the handler does nothing for a request that waited past it.
                request.deadline = deadline
                let fate = PhoneLinkRequestFate()
                request.fate = fate
                self.connections[ObjectIdentifier(connection)]?.fate = fate
                let handler = self.handler
                Task {
                    let response = await handler(request, peer)
                    self.queue.async { self.send(response, on: connection) }
                }
            }
        }
    }

    private func send(_ response: PhoneLinkResponse, on connection: NWConnection) {
        connection.send(content: response.serialized(), contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}
/// 120 complete requests a minute per peer address, then `throttled`. Pure: the server gives the time.
struct PhoneLinkAdmission {
    private(set) var recent: [String: [Date]] = [:]

    mutating func admit(_ peer: String, now: Date, maximum: Int = PhoneLinkServer.maximumRequestsPerMinute) -> Bool {
        var times = (recent[peer] ?? []).filter { now.throttleElapsed(since: $0) < 60 }
        guard times.count < maximum else { recent[peer] = times; return false }
        times.append(now)
        recent[peer] = times
        if recent.count > 64 { recent = recent.filter { !$0.value.isEmpty && now.throttleElapsed(since: $0.value.last!) < 60 } }
        return true
    }
}
#endif
