#if os(macOS)
import Foundation

/// Normalized requests use the existing same-UID app broker. No distributed notifications.
public enum GoalongBraiseCLI {
    public static func parse(_ arguments: [String]) throws -> GoalongFocusRequest {
        guard arguments.count <= 12, arguments.allSatisfy({ $0.utf8.count <= 256 && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }),
              let action = arguments.first else { throw GoalongFocusError.invalidArgument }
        if ["status", "probe", "show", "on", "off", "auto", "pause", "resume", "enable", "disable", "quit"].contains(action), arguments.count == 1 {
            return .init(command: "braise " + action)
        }
        if ["intensity", "brightness"].contains(action), arguments.count == 2,
           let value = Double(arguments[1]), value.isFinite,
           (action == "intensity" ? 0.0...100.0 : 20.0...100.0).contains(value) {
            return .init(command: "braise " + action, options: ["value": arguments[1]])
        }
        if action == "login", arguments.count == 2, ["on", "off"].contains(arguments[1]) {
            return .init(command: "braise login", options: ["value": arguments[1]])
        }
        // T-060 L5: `evaluate [--at HH:mm]`, read-only.
        if action == "evaluate" {
            if arguments.count == 1 { return .init(command: "braise evaluate") }
            guard arguments.count == 3, arguments[1] == "--at", minute(arguments[2]) != nil else { throw GoalongFocusError.invalidArgument }
            return .init(command: "braise evaluate", options: ["at": arguments[2]])
        }
        guard action == "schedule", arguments.count >= 2 else { throw GoalongFocusError.invalidArgument }
        let operation = arguments[1]
        if operation == "list", arguments.count == 2 { return .init(command: "braise schedule") }
        if operation == "add", arguments.count >= 5 {
            let tokens = arguments[2].split(separator: ",", omittingEmptySubsequences: false)
            let days = tokens.compactMap { Int($0) }
            guard !days.isEmpty, days.count == tokens.count, days.allSatisfy({ (1...7).contains($0) }),
                  let start = minute(arguments[3]), let end = minute(arguments[4]), start != end else { throw GoalongFocusError.invalidArgument }
            var options = try rangeOptions(Array(arguments.dropFirst(5)), allowed: ["--intensity", "--brightness", "--lock", "--password-profile"])
            guard options["brightness"] != "off" else { throw GoalongFocusError.invalidArgument }
            // T-060 L2b: a password profile only with `--lock password`.
            guard options["password-profile"] == nil || options["lock"] == "password" else { throw GoalongFocusError.invalidArgument }
            options["days"] = arguments[2]; options["start"] = arguments[3]; options["end"] = arguments[4]
            return .init(command: "braise rule-add", options: options)
        }
        // `set ID [--intensity 0…100] [--brightness 5…100|off] [--lock free|typing|password] [--start HH:mm --end HH:mm]
        // [--password-profile UUID|global]`.
        if operation == "set", arguments.count >= 4, UUID(uuidString: arguments[2]) != nil {
            var options = try rangeOptions(Array(arguments.dropFirst(3)), allowed: ["--intensity", "--brightness", "--lock", "--start", "--end", "--password-profile"])
            guard options["password-profile"] == nil || options["lock"] == nil || options["lock"] == "password",
                  (options["start"] == nil) == (options["end"] == nil),
                  options["start"].map({ minute($0)! != minute(options["end"]!)! }) ?? true else { throw GoalongFocusError.invalidArgument }
            options["id"] = arguments[2]
            return .init(command: "braise rule-set", options: options)
        }
        if ["remove", "enable", "disable"].contains(operation), arguments.count == 3, UUID(uuidString: arguments[2]) != nil {
            return .init(command: "braise rule-" + operation, options: ["id": arguments[2]])
        }
        throw GoalongFocusError.invalidArgument
    }
    /// Options of a range, bounded like the engine: intensity 0…100, brightness 5…100 (or `off` to remove it), a lock the
    /// command line may set (« Verrouillé » stays a native choice).
    private static func rangeOptions(_ arguments: [String], allowed: Set<String>) throws -> [String: String] {
        guard arguments.count % 2 == 0 else { throw GoalongFocusError.invalidArgument }
        var options: [String: String] = [:]
        for index in stride(from: 0, to: arguments.count, by: 2) {
            let key = arguments[index], value = arguments[index + 1]
            guard allowed.contains(key), options[String(key.dropFirst(2))] == nil else { throw GoalongFocusError.invalidArgument }
            let valid: Bool
            switch key {
            case "--intensity": valid = Double(value).map { $0.isFinite && (0...100).contains($0) } ?? false
            case "--brightness": valid = value == "off" || (Double(value).map { $0.isFinite && (5...100).contains($0) } ?? false)
            case "--lock": valid = ["free", "typing", "password"].contains(value)
            case "--password-profile": valid = value == "global" || UUID(uuidString: value) != nil
            default: valid = minute(value) != nil
            }
            guard valid else { throw GoalongFocusError.invalidArgument }
            options[String(key.dropFirst(2))] = value
        }
        return options
    }
    public static func minute(_ value: String) -> Int? {
        let p = value.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, p.allSatisfy({ $0.count == 2 && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }),
              let h = Int(p[0]), let m = Int(p[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }
    public static func validated(_ request: GoalongFocusRequest) throws -> GoalongFocusRequest {
        guard request.flags.isEmpty, request.body == nil else { throw GoalongFocusError.invalidArgument }
        let parts = request.command.split(separator: " ").map(String.init)
        guard parts.count == 2, parts[0] == "braise" else { throw GoalongFocusError.invalidArgument }
        let action = parts[1], o = request.options
        var args = [action]
        switch action {
        case "schedule": args = ["schedule", "list"]
        case "rule-add":
            args = ["schedule", "add", o["days"] ?? "", o["start"] ?? "", o["end"] ?? ""]
            for key in ["intensity", "brightness", "lock", "password-profile"] { if let value = o[key] { args += ["--" + key, value] } }
        case "rule-set":
            args = ["schedule", "set", o["id"] ?? ""]
            for key in ["intensity", "brightness", "lock", "start", "end", "password-profile"] { if let value = o[key] { args += ["--" + key, value] } }
        case "evaluate": if let at = o["at"] { args += ["--at", at] }
        case "rule-remove", "rule-enable", "rule-disable": args = ["schedule", String(action.dropFirst(5)), o["id"] ?? ""]
        case "intensity", "brightness", "login": args.append(o["value"] ?? "")
        default: break
        }
        guard try parse(args) == request else { throw GoalongFocusError.invalidArgument }; return request
    }
}
#endif
