#if os(macOS)
import Foundation

/// T-mobile D2: `GET /v2/blocking`, read only: the rules of the page « Blocage » (`BlockRules`). To block on the phone,
/// the app keeps reading `GET /v1/block-lists`. A rule has no UUID: its `id` is a print, never the target of an action.
@MainActor final class PhoneLinkBlockingPage: PhoneLinkV2Page {
    let name = "blocking"
    let right = PhoneLinkRight.app
    private let environment: PhoneLinkService.Environment
    init(_ environment: PhoneLinkService.Environment) { self.environment = environment }

    func photo(_ query: [String: String]) async throws -> PhoneLinkPhoto {
        let now = environment.wallClock()
        guard let blocking = environment.blocking() else { return PhoneLinkPhoto(.off, day: environment.day, asOf: now) }
        blocking.refresh(enforceLast: false)
        let data: [String: Any] = [
            "rules": environment.rules(blocking, now).map { rule($0, blocking) },
            "startable": blocking.lists.filter { !$0.isEmpty }.map { ["listId": $0.id.uuidString, "name": $0.name] },
        ]
        return PhoneLinkPhoto(.ready, day: environment.day, asOf: now, data: PhoneLinkPhoto.fit(data, list: "rules", maximum: PhoneLinkGoalsPage.maximumBytes))
    }

    private func rule(_ rule: BlockRule, _ blocking: BlockingController) -> [String: Any] {
        let actions = rule.lists.map { Self.action($0.kind) }
        var row: [String: Any] = [
            "id": PhoneLinkJSON.print(rule.id), "listIds": rule.lists.map(\.id.uuidString), "names": rule.lists.map(\.name),
            // One word when all the lists do the same; `actions` follows `listIds`.
            "action": PhoneLinkJSON.orNull(Set(actions).count > 1 ? "mixed" : actions.first), "actions": actions,
            "weekdays": rule.key.weekdays.sorted(), "start": rule.key.start, "end": rule.key.end, "lock": rule.lock.rawValue,
            "reason": PhoneLinkJSON.orNull(rule.lists.lazy.compactMap { blocking.list($0.id)?.reason }.first { !$0.isEmpty }),
            "state": state(rule.state), "pauses": NSNull(), "red": NSNull(), "watches": rule.jev != nil,
        ]
        if let red = rule.red {
            row["red"] = ["intensity": PhoneLinkJSON.number(red.intensity), "brightness": PhoneLinkJSON.orNull(red.brightness.map(PhoneLinkJSON.number))]
        }
        if let policy = rule.pause {
            let left = blocking.pauseBudgetLeft(policy, listID: rule.lists.first { $0.pause?.id == policy.id }?.id)
            row["pauses"] = ["left": PhoneLinkJSON.orNull(left.count), "minutes": left.next, "minutesLeft": left.minutes,
                             "period": policy.period.rawValue, "gate": PhoneLinkFocusPage.gate(policy.gate)] as [String: Any]
        }
        return row
    }
    private func state(_ state: BlockRule.State) -> [String: Any] {
        func iso(_ date: Date) -> Any { BlockingFormat.isOpenEnded(date) ? NSNull() : PhoneLinkJSON.iso(date, environment.timeZone()) }
        switch state {
        case .running(let end): return ["code": "running", "until": iso(end)]
        case .stopped(let end): return ["code": "stopped", "until": iso(end)]
        case .next(let start): return ["code": "next", "at": iso(start)]
        case .paused: return ["code": "paused"]
        case .idle: return ["code": "idle"]
        }
    }
    private static func action(_ kind: BlockRule.ListPart.Kind) -> String {
        switch kind {
        case .block: return "block"
        case .cover: return "cover"
        case .slowDown: return "slowDown"
        case .allowOnly: return "allowOnly"
        }
    }
}
#endif
