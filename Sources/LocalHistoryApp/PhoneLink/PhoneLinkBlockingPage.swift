#if os(macOS)
import Foundation

/// T-mobile D2: `GET /v2/blocking`: the rules of the page « Blocage » (`BlockRules`). To block on the phone,
/// the app keeps reading `GET /v1/block-lists`. A rule has no UUID: its `id` is a print, never the target of an action.
@MainActor final class PhoneLinkBlockingPage: PhoneLinkV2Page {
    let name = "blocking"
    let right = PhoneLinkRight.app
    let environment: PhoneLinkService.Environment
    init(_ environment: PhoneLinkService.Environment) { self.environment = environment }

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
        let now = environment.wallClock()
        guard let blocking = environment.blocking() else { return PhoneLinkPhoto(.off, day: environment.day, asOf: now) }
        blocking.refresh(enforceLast: false)
        let data: [String: Any] = [
            "rules": environment.rules(blocking, now).map { rule($0, blocking) },
            // T-mobile D7: beside the rules with hours, those that wait for something done. Read only (contract §4.8).
            "untilRules": blocking.untilStates.map { until($0, blocking) }, "untilUnreadable": blocking.unreadableUntilRules,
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

    // MARK: « Tant que je n’ai pas fait… »

    private func until(_ value: BlockingController.UntilState, _ blocking: BlockingController) -> [String: Any] {
        let rule = value.rule, lists = rule.listIDs.compactMap { blocking.list($0) }
        // The minutes given by the password: the rule still runs, its lists are open.
        let pause = blocking.activeBlocks.first { $0.origin == .until(rule.id) }.flatMap { $0.breakEnds.values.min() }.flatMap { $0 > blocking.now ? $0 : nil }
        var state: [String: Any], closes = false
        switch value.moment {
        case .running(let end):
            if let pause { state = ["code": "paused", "until": iso(blocking.wallFrame(pause))] } else { state = ["code": "running", "until": iso(end)]; closes = true }
        case .done: state = ["code": "done"]
        case .notPlanned: state = ["code": "notPlanned"]
        case .skipped(let end): state = ["code": "stopped", "until": iso(end)]
        case .waiting(let next): state = next.map { ["code": "next", "at": iso($0)] } ?? ["code": "idle"]
        case .broken(let why): state = ["code": "broken", "why": Self.code(why)]
        }
        return [
            "id": PhoneLinkJSON.print(rule.id.uuidString), "listIds": lists.map(\.id.uuidString), "names": lists.map(\.name),
            "lock": blocking.effectiveLock(rule.lock, key: rule.passwordProfileID).rawValue, "weekdays": rule.weekdays.sorted(),
            "start": rule.startMinute, "limit": PhoneLinkJSON.orNull(rule.limitMinute), "need": rule.need.rawValue,
            "closesNow": closes, "state": state, "things": blocking.untilThings(rule).map(Self.thing),
        ]
    }
    private static func thing(_ value: BlockingController.UntilThing) -> [String: Any] {
        let thing = value.thing, (state, why) = code(value.state)
        return ["kind": thing.kind.raw, "id": PhoneLinkJSON.orNull(thing.kind.isMeasured ? nil : UUID(uuidString: thing.id)?.uuidString), "title": value.title,
                "amount": thing.amount, "unit": thing.countsMinutes ? "minutes" : "times", "per": thing.per.rawValue,
                "got": PhoneLinkJSON.orNull(value.got), "state": state, "why": PhoneLinkJSON.orNull(why)]
    }
    /// « Done » only when the Mac says so; what it cannot read is « unknown », with why.
    static func code(_ state: BlockUntilState) -> (state: String, why: String?) {
        switch state {
        case .done: return ("done", nil)
        case .notYet: return ("open", nil)
        case .notPlanned: return ("notPlanned", nil)
        case .pending: return ("unknown", "reading")
        case .missing: return ("unknown", "missing")
        case .unreadable: return ("unknown", "unreadable")
        case .off: return ("unknown", "off")
        case .blind(let why):
            switch why {
            case .paused: return ("unknown", "paused")
            case .recordingOff: return ("unknown", "recordingOff")
            case .undefined: return ("unknown", "undefined")
            case .unreadable: return ("unknown", "unreadable")
            case .late: return ("unknown", "late")
            case .unseen: return ("unknown", "unseen")
            }
        }
    }
    private static func code(_ why: BlockUntilReading.Broken) -> String {
        switch why {
        case .missing: return "missing"
        case .unreadable: return "unreadable"
        case .off: return "off"
        case .late: return "late"
        }
    }

    private func iso(_ date: Date) -> Any { BlockingFormat.isOpenEnded(date) ? NSNull() : PhoneLinkJSON.iso(date, environment.timeZone()) }
    private func state(_ state: BlockRule.State) -> [String: Any] {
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
