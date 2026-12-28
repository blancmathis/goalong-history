#if os(macOS)
import Foundation

/// T-mobile L3b-1: `run.add` and `run.remove` (contract §5 bis). The identifier of the run decides, without `base`. They
/// write `PhoneRuns` and nothing else: no list, block, habit or goal. A run that proves something is another route and
/// another right.
@MainActor enum PhoneLinkRunActions {
    /// Beside the types in `capabilities`: without it the phone keeps its runs and waits.
    static let capability = "runs"

    static func types(_ environment: PhoneLinkService.Environment) -> [PhoneLinkActionType] {
        // Never too late: the runs of before the link leave too.
        [PhoneLinkActionType(name: "run.add", right: .app, keeps: .infinity) { action in
            let received = try run(action.args["run"], now: environment.wallClock())
            return try done(environment.runs().add(received), received.id)
        },
         PhoneLinkActionType(name: "run.remove", right: .app, keeps: .infinity) { action in
            let id = try identifier(action.args["runId"], "runId")
            return try done(environment.runs().remove(id), id)
        }]
    }

    private static func done(_ change: PhoneRuns.Change, _ id: String) throws -> PhoneLinkActionResult {
        guard change != .failed else { throw PhoneLinkRefusal(.off, "Le Mac n’a pas pu enregistrer cette course. Réessayez.") }
        return PhoneLinkActionResult(applied: change == .done, result: ["runId": id])
    }

    // MARK: Reading a run

    private static let fields: Set<String> = ["id", "start", "end", "seconds", "moving", "meters", "partial", "climb", "splits", "last", "source"]
    static let longest = 86_400, farthest = 1_000_000, highest = 20_000

    /// An unknown field is refused, not ignored: a position sent by mistake is never kept.
    static func run(_ raw: Any?, now: Date) throws -> PhoneRun {
        guard let run = raw as? [String: Any] else { throw refusal("run manquant.") }
        guard fields.isSuperset(of: run.keys) else { throw refusal("Champ inconnu dans run : une course n’a ni position ni lieu.") }
        let id = try identifier(run["id"], "id"), source = try identifier(run["source"], "source", longest: 255)
        let start = try moment(run["start"], "start"), end = try moment(run["end"], "end")
        guard end.date >= start.date else { throw refusal("end est avant start.") }
        // The phone's clock may run ahead by as much as `at`.
        guard end.date.timeIntervalSince(now) <= PhoneLinkActions.ahead else { throw refusal("end est dans le futur : vérifiez l’heure du téléphone.") }
        guard end.date.timeIntervalSince(start.date) <= Double(longest) else { throw refusal("Une course dure 24 h au plus.") }
        guard let seconds = whole(run["seconds"], 0...longest) else { throw refusal("seconds : des secondes, 24 h au plus.") }
        guard let moving = whole(run["moving"], 0...seconds) else { throw refusal("moving : des secondes, seconds au plus.") }
        guard let partial = PhoneLinkJSON.bool(run["partial"]) else { throw refusal("partial doit valoir true ou false.") }
        guard let list = run["splits"] as? [Any], list.count <= PhoneRun.maximumSplits else { throw refusal("splits : \(PhoneRun.maximumSplits) kilomètres au plus.") }
        let splits = list.compactMap { whole($0, 1...longest) }
        guard splits.count == list.count else { throw refusal("splits : des secondes.") }
        return PhoneRun(id: id, start: start.date, end: end.date, startOffset: start.offset, endOffset: end.offset, seconds: seconds, moving: moving,
                        meters: try known(run["meters"], "meters", 0...farthest), partial: partial, climb: try known(run["climb"], "climb", 0...highest),
                        splits: splits, last: try rest(run["last"]), source: source)
    }

    private static func rest(_ raw: Any?) throws -> PhoneRun.Rest? {
        guard let raw, !(raw is NSNull) else { return nil }
        guard let rest = raw as? [String: Any], Set(rest.keys) == ["meters", "seconds"],
              let meters = whole(rest["meters"], 0...farthest), let seconds = whole(rest["seconds"], 0...longest) else { throw refusal("last : meters et seconds, rien d’autre.") }
        return .init(meters: meters, seconds: seconds)
    }
    private static func whole(_ value: Any?, _ allowed: ClosedRange<Int>) -> Int? {
        PhoneLinkJSON.double(value).flatMap { Int(exactly: $0) }.flatMap { allowed.contains($0) ? $0 : nil }
    }
    /// Nil: not measured, sent as `null` or left out. Never 0 in its place.
    private static func known(_ value: Any?, _ name: String, _ allowed: ClosedRange<Int>) throws -> Int? {
        guard let value, !(value is NSNull) else { return nil }
        guard let number = whole(value, allowed) else { throw refusal("\(name) : un entier, ou null.") }
        return number
    }
    /// An identifier or the name of an app: no sentence, so no place either.
    private static func identifier(_ value: Any?, _ name: String, longest: Int = 100) throws -> String {
        guard let text = value as? String, (1...longest).contains(text.utf8.count),
              text.range(of: "[^A-Za-z0-9._:-]", options: .regularExpression) == nil else { throw refusal("\(name) manquant ou invalide.") }
        return text
    }
    /// To the second, with the phone's offset: « 2026-12-28T18:02:11+01:00 ».
    private static func moment(_ value: Any?, _ name: String) throws -> (date: Date, offset: Int) {
        guard let text = value as? String, text.count <= 40, let date = PhoneLinkJSON.date(text), let shift = offset(text) else { throw refusal("\(name) doit être une date ISO 8601 avec son décalage.") }
        return (Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)), shift)
    }
    static func offset(_ text: String) -> Int? {
        if text.hasSuffix("Z") { return 0 }
        let tail = text.suffix(6), parts = tail.dropFirst().split(separator: ":")
        guard let sign = tail.first, sign == "+" || sign == "-", parts.count == 2, parts.allSatisfy({ $0.count == 2 }),
              let hours = Int(parts[0]), let minutes = Int(parts[1]), (0...14).contains(hours), (0...59).contains(minutes) else { return nil }
        return (sign == "-" ? -1 : 1) * (hours * 3_600 + minutes * 60)
    }
    private static func refusal(_ text: String) -> PhoneLinkRefusal { PhoneLinkRefusal(.badRequest, text) }
}
#endif
