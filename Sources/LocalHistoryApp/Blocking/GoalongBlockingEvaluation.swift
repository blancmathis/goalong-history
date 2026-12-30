#if os(macOS)
import AppKit
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI

/// T-060 L5: `goalong blocking evaluate`. The verdict comes from `BlockingController.decide`, the function `enforce`
/// acts on: same lists, blocks, pauses, quotas, cover and window-title rules. Nothing is shown, nothing is written,
/// and a window title given or read is used for this call only: the answer never contains it.
@MainActor enum GoalongBlockingEvaluation {
    struct Target {
        var observation: BlockingObservation
        var source: String
        var titleProvided: Bool
        var title: String?
    }

    static func handle(_ input: GoalongFocusRequest, controller: BlockingController,
                       frontmost: () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }) throws -> Data {
        let request = try input.validated()
        if request.command == "blocking quota-usage" { return try quotaUsage(request, controller: controller) }
        guard request.command == "blocking evaluate" else { throw GoalongFocusError.invalidArgument }
        controller.refresh(enforceLast: false)
        let now = controller.now
        let at: Date
        if let raw = request.options["--at"] {
            guard let value = GoalongFocusCLI.evaluationInstant(raw, now: now, calendar: controller.civilCalendar) else { throw GoalongFocusError.invalidArgument }
            at = value
        } else { at = now }
        let target: Target
        if request.flags.contains("--now") {
            guard let value = foreground(controller: controller, at: at, frontmost: frontmost) else { throw GoalongFocusError.notFound }
            target = value
        } else {
            target = synthetic(request, controller: controller, at: at)
        }
        return try JSONSerialization.data(withJSONObject: evaluate(target, controller: controller, at: at, live: at == now), options: [.sortedKeys])
    }

    /// r59: `goalong blocking quota-usage [--day D] --json`. Per quota list, the day's seconds on this Mac and on each
    /// imported device. `usedSecondsTotal` is their sum, a phone imported under two ids counted once; `countedSecondsTotal` is what the quota counts (it never goes
    /// down within a day, so it can be above the sum after a smaller re-import). Reads only; writes nothing new.
    static func quotaUsage(_ request: GoalongFocusRequest, controller: BlockingController) throws -> Data {
        controller.refreshOtherDevices()
        let today = controller.todayUsage().day
        let day = request.options["--day"] ?? today
        let usage = controller.usage(forDay: day)
        let devices = controller.deviceUsageDays(day, force: true)
        let physical = GoalongDeviceUsageStore.onePerDevice(devices)
        let lists: [[String: Any]] = controller.lists.compactMap { list in
            guard let minutes = list.quotaMinutesPerDay else { return nil }
            var byDevice: [String: Int] = ["mac": Int((usage.quotaSecondsUsed[list.id] ?? 0).rounded())]
            for device in devices {
                if let item = device.listUsage.first(where: { $0.listId == list.id }) { byDevice[device.device.id] = Int(item.seconds.rounded()) }
            }
            return ["listId": list.id.uuidString, "name": list.name, "quotaMinutes": minutes, "usedSecondsByDevice": byDevice,
                    "usedSecondsTotal": (byDevice["mac"] ?? 0) + physical.reduce(0) { sum, device in
                        sum + Int((device.listUsage.first { $0.listId == list.id }?.seconds ?? 0).rounded())
                    },
                    "countedSecondsTotal": Int(BlockingRules.quotaSecondsUsedTotal(list.id, usage: usage).rounded())]
        }
        return try JSONSerialization.data(withJSONObject: ["schema": 1, "day": day, "lists": lists] as [String: Any], options: [.sortedKeys])
    }

    /// The target the CLI names: a regular app in front, read in steady state (its 3 s windows have passed).
    static func synthetic(_ request: GoalongFocusRequest, controller: BlockingController, at: Date) -> Target {
        let bundle = request.options["--bundle"] ?? ""
        let isBrowser = BlockingRules.isKnownBrowser(bundle, configured: RecorderConfig.default.browserBundleIdentifiers)
        var observation = BlockingObservation(bundleIdentifier: bundle, pid: -1, windowFrame: nil, isBrowser: isBrowser,
                                              url: nil, privateWindow: false, at: at)
        if let raw = request.options["--url"] {
            // The form `enforce` gets from the browser reader (T-060 revue F2).
            (observation.url, observation.isInternalPage) = BlockingRules.observedAddress(raw)
        }
        let title = request.options["--title"]
        let lists = activeLists(controller, at: at)
        if isBrowser {
            let keywords = Array(Set(lists.flatMap { $0.keywords ?? [] })).sorted()
            observation.titleKeywordMatches = BlockingRules.matchingTitleKeywords(keywords) { title }
        } else if let filters = BlockingRules.windowTitleFilters(lists)[bundle] {
            observation.windowTitleMatches = BlockingRules.matchingWindowTitleKeys(filters) { title }
        }
        return Target(observation: observation, source: "arguments", titleProvided: title != nil, title: title)
    }

    /// The real app in front, without any window: the controller's last sample when it is still that app (its address and
    /// title matches, never the title), else the bare frontmost app (no address, no title read).
    static func foreground(controller: BlockingController, at: Date, frontmost: () -> NSRunningApplication?) -> Target? {
        let front = frontmost()
        if var last = controller.lastObservation, last.isForeground, front.map({ $0.processIdentifier == last.pid }) ?? true {
            last.at = at; last.isActivation = last.isActivation && last.url == nil
            return Target(observation: last, source: "lastSample", titleProvided: false, title: nil)
        }
        guard let front, let bundle = front.bundleIdentifier else { return nil }
        let observation = BlockingObservation(bundleIdentifier: bundle, pid: front.processIdentifier, windowFrame: nil,
            isBrowser: BlockingRules.isKnownBrowser(bundle, configured: RecorderConfig.default.browserBundleIdentifiers),
            url: nil, privateWindow: false, at: at, regular: front.activationPolicy == .regular)
        return Target(observation: observation, source: "frontmostApp", titleProvided: false, title: nil)
    }

    static func activeLists(_ controller: BlockingController, at: Date) -> [BlockList] {
        let blocks = controller.blocks(at: at, usage: controller.usage(at: at))
        return controller.lists.filter { list in blocks.contains { $0.listIDs.contains(list.id) } }
    }

    static func evaluate(_ target: Target, controller: BlockingController, at: Date, live: Bool) -> [String: Any] {
        let usage = controller.usage(at: at)
        let blocks = live ? controller.activeBlocks : controller.blocks(at: at, usage: usage)
        let observation = target.observation
        // A named target is read in steady state: an unreadable address or title has waited its 3 s.
        // The real sample keeps the clocks `enforce` holds for it.
        let clocks: (address: Date?, title: Date?) = observation.pid == -1
            ? (at.addingTimeInterval(-3), at.addingTimeInterval(-3)) : controller.pendingClocks(pid: observation.pid)
        let freeze = controller.freeze.flatMap { $0.start <= at && $0.end > at ? $0 : nil }
        let decision = controller.decide(observation, blocks: blocks, usage: usage, freeze: freeze,
                                         unreadableSince: clocks.address, titleUnreadableSince: clocks.title)
        var result: [String: Any] = [
            "schema": 1,
            "at": ISO8601DateFormatter().string(from: at),
            "target": [
                "bundle": observation.bundleIdentifier, "isBrowser": observation.isBrowser, "source": target.source,
                "url": observation.url as Any? ?? NSNull(), "titleProvided": target.titleProvided,
                "titleRead": observation.windowTitleMatches != nil || !observation.titleKeywordMatches.isEmpty,
            ] as [String: Any],
            "titlePending": decision.titlePending,
        ]
        func blockJSON(_ block: BlockingActiveBlock) -> [String: Any] {
            ["start": ISO8601DateFormatter().string(from: block.start), "end": ISO8601DateFormatter().string(from: block.end),
             "lock": block.lock.rawValue, "origin": origin(block.origin)]
        }
        func listJSON(_ list: BlockList) -> [String: Any] {
            ["id": list.id.uuidString, "name": list.name, "mode": list.mode.rawValue, "action": list.effectiveAction.rawValue]
        }
        func quotaJSON(_ list: BlockList) -> Any {
            guard let seconds = BlockingRules.effectiveQuotaSeconds(list, usage: usage) else { return NSNull() }
            let used = BlockingRules.quotaSecondsUsedTotal(list.id, usage: usage)
            var quota: [String: Any] = ["minutesPerDay": Int((seconds / 60).rounded()), "usedMinutes": Int((used / 60).rounded(.down)),
                    "leftMinutes": Int((max(0, seconds - used) / 60).rounded(.down)), "exhausted": used >= seconds,
                    // False too when a rule « tant que » closes the list, whatever is left (T-deblocage D1b).
                    "allows": BlockingRules.quotaAllows(observation, list: list, usage: usage, at: at, blocks: blocks)]
            if let warn = list.softLimit?.warnMinutes { quota["warnMinutes"] = warn; quota["warnedToday"] = usage.softWarned?.contains(list.id) == true }
            if let grace = graceJSON(list) { quota["grace"] = grace }
            return quota
        }
        /// T-060 L3: the day's grace of `list` at `at`: available, running (with its end) or used.
        func graceJSON(_ list: BlockList) -> [String: Any]? {
            guard let soft = list.softLimit, let minutes = soft.graceMinutes else { return nil }
            // A rule « tant que » closes the list: its grace opens nothing.
            let closed = BlockingRules.untilCloses(list.id, in: blocks, at: at)
            let running = !closed && BlockingRules.graceRunning(list, usage: usage, at: at)
            var grace: [String: Any] = ["minutes": minutes, "sites": soft.graceSites.map(\.pattern),
                                        "usedToday": usage.graceStarts?[list.id] != nil, "running": running,
                                        "available": !closed && BlockingRules.graceAvailable(list, usage: usage)]
            if running, let end = BlockingRules.graceEnd(list, usage: usage) {
                grace["end"] = ISO8601DateFormatter().string(from: controller.wallFrame(end))
            }
            return grace
        }
        switch decision.outcome {
        case .exempt:
            result["verdict"] = "exempt"
            result["reason"] = ["code": "exempt", "message": BlockingMatchExplanation(blocked: false, reason: .exempt).message]
        case .shield:
            result["verdict"] = "freezeShield"
            result["reason"] = ["code": "freeze", "message": "Un gel est en cours : seules ses applications autorisées passent."]
        case .act(let list, let block, let special):
            let explanation = BlockingRules.explain(observation, list: list, title: observation.isBrowser ? nil : target.title)
            // The same split as `enforce`: an app (or a browser listed as an app) is blocked or covered whole,
            // a page gets the veil; a cover keeps its tab under the veil.
            let wholeApp = !observation.isBrowser || (list.mode == .block && list.apps.contains { $0.bundleIdentifier == observation.bundleIdentifier })
            if list.effectiveAction == .cover { result["verdict"] = "cover" }
            else { result["verdict"] = wholeApp ? "block" : "veil" }
            result["list"] = listJSON(list); result["block"] = blockJSON(block); result["quota"] = quotaJSON(list)
            result["reason"] = special != nil
                ? (controller.siteBlockingAvailable
                    ? ["code": "unreadableURL", "message": "L’adresse reste illisible : la page est voilée par précaution."]
                    : ["code": "siteBlockingUnavailable", "message": "Le blocage des sites n’est pas disponible : la page est voilée par précaution."])
                : reasonJSON(explanation)
        case .none:
            if let (list, block) = decision.slowCandidates.first {
                result["verdict"] = "slowDown"
                result["list"] = listJSON(list); result["block"] = blockJSON(block); result["quota"] = quotaJSON(list)
                result["reason"] = reasonJSON(BlockingRules.explain(observation, list: list, title: observation.isBrowser ? nil : target.title))
            } else if !decision.titlePending, let list = controller.lists.first(where: { list in
                BlockingController.ruling(for: list.id, in: blocks) != nil && BlockingRules.graceRunning(list, usage: usage, at: at)
                    && !BlockingRules.untilCloses(list.id, in: blocks, at: at)
                    && BlockingRules.wouldBlock(observation, list: list)
                    && BlockingController.pauseEnd(of: list.id, blocks: blocks, at: at) == nil }) {
                // T-060 L3: the quota is used, but the day's grace lets this target through until it ends.
                result["verdict"] = "allow"
                result["list"] = listJSON(list); result["quota"] = quotaJSON(list)
                result["reason"] = ["code": "grace", "message": "Sursis en cours pour la liste « \(list.name) » : le quota du jour est utilisé."]
            } else {
                result["verdict"] = decision.titlePending ? "pending" : "allow"
                result["reason"] = ["code": decision.titlePending ? "titlePending" : "noMatch",
                                    "message": decision.titlePending ? "Le titre de la fenêtre n’est pas encore lu." : "Aucune liste active ne bloque cette cible."]
            }
        }
        // Each active list, for the agent: does it match, and why. Explanations never contain the title.
        result["lists"] = controller.lists.compactMap { list -> [String: Any]? in
            guard let block = BlockingController.ruling(for: list.id, in: blocks) else { return nil }
            var entry = listJSON(list)
            let explanation = BlockingRules.explain(observation, list: list, title: observation.isBrowser ? nil : target.title)
            entry["matches"] = explanation.blocked
            entry["reason"] = reasonJSON(explanation)
            entry["paused"] = BlockingController.pauseEnd(of: list.id, blocks: blocks, at: at) != nil
            entry["block"] = blockJSON(block)
            entry["quota"] = quotaJSON(list)
            entry["windowTitleFilters"] = list.apps.compactMap { app in
                app.windowTitle.map { ["bundle": app.bundleIdentifier, "match": $0.match.rawValue, "pattern": $0.pattern] }
            }
            return entry
        }
        return result
    }

    static func reasonJSON(_ explanation: BlockingMatchExplanation) -> [String: Any] {
        let code: String
        switch explanation.reason {
        case .exempt: code = "exempt"
        case .appRule: code = "appRule"
        case .internalPage: code = "internalPage"
        case .exception: code = "exception"
        case .keyword(_, let source): code = source == .url ? "keywordURL" : "keywordTitle"
        case .siteRule: code = "siteRule"
        case .unlistedSite: code = "unlistedSite"
        case .unlistedApp: code = "unlistedApp"
        case .unreadableURL: code = "unreadableURL"
        case .noMatch: code = "noMatch"
        case .windowTitle: code = "windowTitle"
        case .unlistedWindowTitle: code = "unlistedWindowTitle"
        case .unreadableTitle: code = "unreadableTitle"
        }
        return ["code": code, "message": explanation.message]
    }

    static func origin(_ origin: BlockSession.Origin) -> String {
        switch origin {
        case .manual: return "manual"
        case .program: return "program"
        case .commitment: return "commitment"
        case .trigger: return "trigger"
        case .focus: return "focus"
        case .routine: return "routine"
        case .until: return "until"
        }
    }
}
#endif
