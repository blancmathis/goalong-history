#if os(macOS)
import Foundation

/// T-c1 J: HTTPS for the web page through `tailscale serve`, inside the tailnet only, never Funnel.
///
/// Why: a browser cannot check that Tailscale is connected. With Tailscale off on the phone, 100.64.0.0/10 is also
/// the range of mobile operators (CGNAT): the plain address could reach another machine, which would get the token
/// or a typed password. `https://<name>.ts.net:<port>` holds a certificate only this Mac has: another machine cannot
/// answer for it, so the browser stops instead of sending anything.
///
/// Only on the member's click (« Activer l’adresse HTTPS » in Réglages › Téléphone). Four fixed commands of the
/// Tailscale app's own CLI, never a shell: `status --json`, `serve status --json`,
/// `serve --bg --https=<port> http://<tailscale ip>:<link port>` and `serve --https=<port> off`. Before and after a
/// change the whole serve configuration is read: a port already used by something else is never replaced, the new
/// entry must not be open to Funnel, and every other entry (the member's own ports, Funnel included) must be the
/// same as before. Nothing else of Tailscale is read or written.
struct PhoneLinkTailscaleServe: Sendable {
    struct Output: Sendable, Equatable {
        var status: Int32
        var text: String
        /// The Tailscale app is not installed where expected.
        var missing = false
    }
    typealias Run = @Sendable ([String]) async -> Output

    static let executable = "/Applications/Tailscale.app/Contents/MacOS/tailscale"
    static let timeoutSeconds = 20

    var run: Run = PhoneLinkTailscaleServe.runTailscale

    // MARK: The only commands

    static let statusArguments = ["status", "--json"]
    static let serveStatusArguments = ["serve", "status", "--json"]
    static func enableArguments(httpsPort: UInt16, target: String) -> [String] {
        ["serve", "--bg", "--https=\(httpsPort)", target]
    }
    static func disableArguments(httpsPort: UInt16) -> [String] { ["serve", "--https=\(httpsPort)", "off"] }

    // MARK: Steps

    /// Adds `https://<name>.ts.net:<httpsPort>` → `target` (`http://<tailscale ip>:<link port>`). The
    /// `<name>.ts.net:<httpsPort>` on success.
    func enable(httpsPort: UInt16, target: String) async -> Result<String, Failure> {
        let name: String
        switch await dnsName() { case .success(let value): name = value; case .failure(let failure): return .failure(failure) }
        let hostPort = "\(name):\(httpsPort)"
        let before: [String: Any]
        switch await serveStatus() { case .success(let value): before = value; case .failure(let failure): return .failure(failure) }
        if let proxy = Self.proxy(before, hostPort: hostPort) {
            guard proxy == target else { return .failure(.portTaken(httpsPort)) }
            return Self.funnel(before, hostPort: hostPort) ? .failure(.funnel(httpsPort)) : .success(hostPort)
        }
        if Self.portUsed(before, httpsPort: httpsPort) { return .failure(.portTaken(httpsPort)) }
        let output = await run(Self.enableArguments(httpsPort: httpsPort, target: target))
        if output.missing { return .failure(.missing) }
        let after: [String: Any]
        switch await serveStatus() { case .success(let value): after = value; case .failure(let failure): return .failure(failure) }
        guard Self.rest(after, httpsPort: httpsPort, hostPort: hostPort) == Self.rest(before, httpsPort: httpsPort, hostPort: hostPort) else {
            return .failure(.othersChanged)
        }
        guard output.status == 0, Self.proxy(after, hostPort: hostPort) == target else {
            return .failure(.command(Self.short(output.text)))
        }
        return Self.funnel(after, hostPort: hostPort) ? .failure(.funnel(httpsPort)) : .success(hostPort)
    }

    /// Removes the entry `enable` added (nothing else). Success too when it is already gone.
    func disable(httpsPort: UInt16, hostPort: String, target: String) async -> Result<Void, Failure> {
        let before: [String: Any]
        switch await serveStatus() { case .success(let value): before = value; case .failure(let failure): return .failure(failure) }
        guard let proxy = Self.proxy(before, hostPort: hostPort) else {
            return Self.portUsed(before, httpsPort: httpsPort) ? .failure(.portTaken(httpsPort)) : .success(())
        }
        guard proxy == target else { return .failure(.portTaken(httpsPort)) }
        let output = await run(Self.disableArguments(httpsPort: httpsPort))
        if output.missing { return .failure(.missing) }
        let after: [String: Any]
        switch await serveStatus() { case .success(let value): after = value; case .failure(let failure): return .failure(failure) }
        guard Self.rest(after, httpsPort: httpsPort, hostPort: hostPort) == Self.rest(before, httpsPort: httpsPort, hostPort: hostPort) else {
            return .failure(.othersChanged)
        }
        guard Self.proxy(after, hostPort: hostPort) == nil else { return .failure(.command(Self.short(output.text))) }
        return .success(())
    }

    private func dnsName() async -> Result<String, Failure> {
        let output = await run(Self.statusArguments)
        if output.missing { return .failure(.missing) }
        guard output.status == 0, let name = Self.dnsName(Data(output.text.utf8)) else { return .failure(.notConnected) }
        return .success(name)
    }

    private func serveStatus() async -> Result<[String: Any], Failure> {
        let output = await run(Self.serveStatusArguments)
        if output.missing { return .failure(.missing) }
        guard output.status == 0, let value = Self.serveConfig(output.text) else {
            return .failure(.command(Self.short(output.text)))
        }
        return .success(value)
    }

    // MARK: Reading (pure)

    enum Failure: Error, Equatable {
        case missing, notConnected, portTaken(UInt16), funnel(UInt16), othersChanged, command(String)

        var message: String { GoalongNewInterface.current ? plain : former }

        /// What happened, then what to do.
        private var plain: String {
            switch self {
            case .missing: return "Tailscale n’est pas dans le dossier Applications. Installe-le, puis réessaie. Rien n’a changé."
            case .notConnected: return "Tailscale n’est pas connecté, ou ce Mac n’y a pas encore de nom en .ts.net. Ouvre Tailscale, connecte-toi, puis réessaie. Rien n’a changé."
            case .portTaken(let port): return "Tailscale utilise déjà le port \(port) pour autre chose : Goalong n’y touche pas. Libère ce port dans Tailscale, puis réessaie."
            case .funnel(let port): return "Le port \(port) est ouvert à tout Internet : Goalong ne s’en sert pas. Retire « Funnel » de ce port dans Tailscale, puis réessaie."
            case .othersChanged: return "Les réglages de Tailscale ont changé en même temps. Vérifie-les dans le Terminal avec « tailscale serve status », puis réessaie."
            case .command(let text): return "Tailscale a refusé\(text.isEmpty ? "" : " : \(text)"). Vérifie qu’il est ouvert et connecté, puis réessaie."
            }
        }
        private var former: String {
            switch self {
            case .missing: return "Tailscale introuvable dans /Applications : rien n’a été changé."
            case .notConnected: return "Tailscale n’est pas connecté, ou ce Mac n’a pas de nom en .ts.net : rien n’a été changé."
            case .portTaken(let port): return "Le port \(port) de Tailscale sert déjà à autre chose : Goalong n’y touche pas."
            case .funnel(let port): return "Le port \(port) est ouvert à Internet (Funnel) : Goalong ne s’en sert pas. Retirez-le dans Tailscale."
            case .othersChanged: return "La configuration Tailscale a changé ailleurs pendant l’opération : vérifiez « tailscale serve status »."
            case .command(let text): return "Tailscale a refusé : \(text.isEmpty ? "sans message" : text)"
            }
        }
    }

    /// This Mac's MagicDNS name (`Self.DNSName`, without its final dot), only a `*.ts.net` name.
    static func dnsName(_ statusJSON: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: statusJSON)) as? [String: Any],
              let me = object["Self"] as? [String: Any], var name = (me["DNSName"] as? String)?.lowercased() else { return nil }
        if name.hasSuffix(".") { name.removeLast() }
        return isHostPort(name + ":1") && name.hasSuffix(".ts.net") ? name : nil
    }

    /// `<name>:<port>`: lower-case letters, digits, `-` and `.`, then a port. Also the guard of the moved page.
    static func isHostPort(_ value: String) -> Bool {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let port = UInt16(parts[1]), port > 0, !parts[0].isEmpty, parts[0].count <= 253 else { return false }
        return parts[0].allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "." }
    }

    /// `serve status --json`; an empty configuration may print nothing.
    static func serveConfig(_ text: String) -> [String: Any]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "No serve config" { return [:] }
        return (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any]
    }

    /// The proxy target of `/` on `hostPort`, or nil.
    static func proxy(_ config: [String: Any], hostPort: String) -> String? {
        let web = config["Web"] as? [String: Any]
        let handlers = (web?[hostPort] as? [String: Any])?["Handlers"] as? [String: Any]
        return (handlers?["/"] as? [String: Any])?["Proxy"] as? String
    }

    static func funnel(_ config: [String: Any], hostPort: String) -> Bool {
        (config["AllowFunnel"] as? [String: Any])?[hostPort] as? Bool ?? false
    }

    /// The port is in the configuration under any name (TCP, Web or Funnel).
    static func portUsed(_ config: [String: Any], httpsPort: UInt16) -> Bool {
        if (config["TCP"] as? [String: Any])?["\(httpsPort)"] != nil { return true }
        for key in ["Web", "AllowFunnel"] {
            if ((config[key] as? [String: Any]) ?? [:]).keys.contains(where: { $0.hasSuffix(":\(httpsPort)") }) { return true }
        }
        return false
    }

    /// The configuration without Goalong's entry: it must not change when Goalong adds or removes its own.
    static func rest(_ config: [String: Any], httpsPort: UInt16, hostPort: String) -> NSDictionary {
        var value = config
        if var tcp = value["TCP"] as? [String: Any] { tcp["\(httpsPort)"] = nil; value["TCP"] = tcp.isEmpty ? nil : tcp }
        for key in ["Web", "AllowFunnel"] {
            if var map = value[key] as? [String: Any] { map[hostPort] = nil; value[key] = map.isEmpty ? nil : map }
        }
        return value as NSDictionary
    }

    static func short(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
    }

    // MARK: The process

    /// The Tailscale app's CLI with fixed arguments, no shell, no input, stopped after 20 s.
    static func runTailscale(_ arguments: [String]) async -> Output {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard FileManager.default.isExecutableFile(atPath: executable) else {
                    continuation.resume(returning: Output(status: -1, text: "", missing: true)); return
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch {
                    continuation.resume(returning: Output(status: -1, text: error.localizedDescription)); return
                }
                let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(timeoutSeconds), execute: stop)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                stop.cancel()
                continuation.resume(returning: Output(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self)))
            }
        }
    }
}
#endif
