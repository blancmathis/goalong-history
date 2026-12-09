#if os(macOS)
import Foundation
import Network

/// T-c1: the phone link's TCP listeners. One per exact address (the Tailscale IPv4; 127.0.0.1 in Goalong Dev and
/// tests only, see PhoneLinkRuntime), never a wildcard.
/// A connection carries one request: read until complete (10 s at most), answer, close.
/// Only peers in 100.64.0.0/10 are served (loopback peers on the loopback listener only); others are closed without a word.
final class PhoneLinkServer: @unchecked Sendable {
    typealias Handler = @Sendable (PhoneLinkRequest, String) async -> PhoneLinkResponse
    /// `waiting`: Network will retry by itself (no network yet); `failed`: this listener is over.
    enum State: Equatable { case starting, ready(port: UInt16), waiting(String), failed(String) }

    static let maximumConnections = 16
    static let readTimeout: TimeInterval = 10
    /// Requests per peer address per minute before `throttled`.
    static let maximumRequestsPerMinute = 120

    let host: String
    private let requestedPort: UInt16
    private let handler: Handler
    private let queue: DispatchQueue
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var recent: [String: [Date]] = [:]
    var onState: (@Sendable (State) -> Void)?

    init(host: String, port: UInt16, handler: @escaping Handler) {
        self.host = host; self.requestedPort = port; self.handler = handler
        queue = DispatchQueue(label: "ai.goalong.phone-link.\(host)")
    }

    /// Binds `host:port` (port 0 = any, for tests). The state arrives through `onState`.
    func start() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.acceptLocalOnly = false
        guard let port = NWEndpoint.Port(rawValue: requestedPort) else { throw PhoneLinkStoreError.unavailable("Port invalide.") }
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: port)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self else { return }
            switch state {
            case .ready: self.onState?(.ready(port: listener?.port?.rawValue ?? self.requestedPort))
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
            connections.values.forEach { $0.cancel() }; connections.removeAll()
        }
    }

    static func describe(_ error: NWError) -> String {
        if case .posix(let code) = error, code == .EADDRINUSE { return "Port déjà utilisé (une autre Goalong ?)." }
        if case .posix(let code) = error, code == .EADDRNOTAVAIL { return "Adresse indisponible." }
        return "Écoute impossible (\(error.localizedDescription))."
    }

    /// Tailscale peers on every listener; a loopback peer only on the loopback listener (Goalong Dev, tests).
    static func serves(peer: String, host: String) -> Bool {
        PhoneLinkAddress.isTailscale(peer) || (PhoneLinkAddress.isLoopback(host) && PhoneLinkAddress.isLoopback(peer))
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
        guard connections.count < Self.maximumConnections,
              let peer = Self.peerAddress(connection.endpoint),
              Self.serves(peer: peer, host: host) else {
            connection.cancel(); return
        }
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.connections[key] = nil
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.readTimeout) { [weak connection] in connection?.cancel() }
        receive(connection, peer: peer, buffer: Data())
    }

    private func receive(_ connection: NWConnection, peer: String, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch PhoneLinkHTTPParser.parse(buffer) {
            case .incomplete:
                if complete || error != nil { connection.cancel() } else { self.receive(connection, peer: peer, buffer: buffer) }
            case .invalid(let response):
                self.send(response, on: connection)
            case .request(let request):
                guard self.admit(peer) else {
                    self.send(.error(.throttled, "Trop de requêtes : réessayez dans une minute.", retryAfter: 60), on: connection)
                    return
                }
                let handler = self.handler
                Task {
                    let response = await handler(request, peer)
                    self.queue.async { self.send(response, on: connection) }
                }
            }
        }
    }

    private func admit(_ peer: String) -> Bool {
        let now = Date() // wall: a one-minute request window, never shown
        var times = (recent[peer] ?? []).filter { now.throttleElapsed(since: $0) < 60 }
        guard times.count < Self.maximumRequestsPerMinute else { recent[peer] = times; return false }
        times.append(now)
        recent[peer] = times
        if recent.count > 64 { recent = recent.filter { !$0.value.isEmpty && now.throttleElapsed(since: $0.value.last!) < 60 } }
        return true
    }

    private func send(_ response: PhoneLinkResponse, on connection: NWConnection) {
        connection.send(content: response.serialized(), contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}
#endif
