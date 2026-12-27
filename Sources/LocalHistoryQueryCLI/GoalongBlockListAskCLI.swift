#if os(macOS)
import Foundation

/// T-cli-ask: `block-list put|delete|apply --ask [--ask-timeout 10…600]`. The agent asks; Mathis answers in Goalong with
/// his password. The CLI never reads, sends nor prints a password: it sends the request, then polls the app once per
/// second until the answer or its own time limit (then it cancels). If the CLI dies, the app cancels the ask after
/// `leaseSeconds` without a poll and closes its window.
public enum GoalongBlockListAskCLI {
    public static let defaultTimeout = 120
    public static let timeoutRange = 10...600
    /// Mirrors the app's lease (`BlockListAsk.leaseSeconds`): the CLI polls well inside it.
    public static let leaseSeconds = 10
    public static let pollSeconds: TimeInterval = 1

    /// `--ask` and `--password-stdin` exclude each other; `--ask-timeout` needs `--ask`. Returns the number of
    /// options they add (0 or 1).
    static func checkFlags(_ flags: Set<String>, _ options: [String: String]) throws -> Int {
        guard flags.isSubset(of: ["--password-stdin", "--ask"]), flags.count <= 1 else { throw GoalongFocusError.invalidArgument }
        guard let raw = options["--ask-timeout"] else { return 0 }
        guard flags.contains("--ask"), let value = Int(raw), String(value) == raw, timeoutRange.contains(value) else { throw GoalongFocusError.invalidArgument }
        return 1
    }

    public static func isPending(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["state"] as? String == "pending", let id = object["ask"] as? String, UUID(uuidString: id) != nil else { return nil }
        return id
    }

    /// Sends the ask and waits for its final answer: the applied payload (same shape as put/delete), or a thrown
    /// `declined`, `askTimeout`, `busy`, `askLimit`, `locked`, `conflict`…
    public static func run(_ request: GoalongFocusRequest,
                           send: (GoalongFocusRequest) throws -> Data,
                           uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                           wait: () -> Void = { Thread.sleep(forTimeInterval: pollSeconds) }) throws -> Data {
        let first = try send(request)
        guard let id = isPending(first) else { return first }
        let timeout = request.options["--ask-timeout"].flatMap(Int.init) ?? defaultTimeout
        // A little more than the app's own deadline: the app answers askTimeout first.
        let deadline = uptime() + Double(timeout) + 5
        while true {
            wait()
            guard uptime() < deadline else {
                _ = try? send(GoalongFocusRequest(command: "block-list ask-cancel", options: ["id": id]))
                throw GoalongFocusError.askTimeout
            }
            let data: Data
            do { data = try send(GoalongFocusRequest(command: "block-list ask-status", options: ["id": id])) }
            catch GoalongFocusError.outcomeUnknown { continue }
            catch GoalongFocusError.notFound { throw GoalongFocusError.askTimeout }
            if isPending(data) == nil { return data }
        }
    }
}
#endif
