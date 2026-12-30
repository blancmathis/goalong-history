#if os(macOS)
import Foundation

/// T-mobile D2: `GET /v2/focus`: the running session, what is planned, what waits for its « C’est fait ? ».
@MainActor final class PhoneLinkFocusPage: PhoneLinkV2Page {
    let name = "focus"
    let right = PhoneLinkRight.app
    let environment: PhoneLinkService.Environment
    init(_ environment: PhoneLinkService.Environment) { self.environment = environment }

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
        let now = environment.wallClock()
        guard let controller = environment.now.concentration() else { return PhoneLinkPhoto(.off, day: environment.day, asOf: now) }
        let blocking = environment.blocking()
        blocking?.refresh(enforceLast: false)
        let session = Self.session(controller, blocking: blocking, now: now, zone: environment.timeZone())
        let data: [String: Any] = [
            "session": PhoneLinkJSON.orNull(session), "planned": Self.planned(controller.plan),
            // The Mac remembers a length and no list.
            "defaults": ["minutes": PhoneLinkJSON.orNull(Self.minutes(environment.settings.composer())), "listIds": [String]()] as [String: Any],
            "toReview": PhoneLinkJSON.orNull(Self.review(controller)),
        ]
        return PhoneLinkPhoto(.ready, day: environment.day, asOf: now, data: PhoneLinkPhoto.fit(data, list: "planned", maximum: PhoneLinkGoalsPage.maximumBytes))
    }

    /// The session and what it allows now, as Accueil and the menu bar say it (`FocusSessionControls`); also in `/v2/now`.
    /// Dates of ends only.
    static func session(_ controller: ConcentrationController?, blocking: BlockingController?, now: Date, zone: TimeZone) -> [String: Any]? {
        guard let controller, let session = controller.currentSession else { return nil }
        func iso(_ date: Date) -> String { PhoneLinkJSON.iso(date, zone) }
        let controls = FocusSessionControls.make(controller, blocking), locked = controller.lockedPhaseBlockEnd
        var row: [String: Any] = [
            "id": session.id.uuidString, "intent": session.intent, "startedAt": iso(session.startedAt),
            "endsAt": PhoneLinkJSON.orNull(FocusPhases.plannedEnd(session).map(iso)),
            "phase": FocusPhases.phase(session, at: now).kind.rawValue,
            "listNames": session.blockListIds.compactMap { blocking?.list($0)?.name },
            // What `stopSession` refuses: its locked block, or its protected « Surveillance ».
            "stoppable": !controller.hasLockedSessionBlock && !controller.surveillanceProtected,
            "lockedUntil": PhoneLinkJSON.orNull(locked.map { iso(blocking?.wallFrame($0) ?? $0) }),
            "pause": NSNull(), "restingUntil": PhoneLinkJSON.orNull(controls?.resting?.until.map(iso)),
            "resting": NSNull(), "canExtend": controls?.canExtend ?? false, "stopsTimer": controls?.stopsTimer ?? false,
        ]
        switch controls?.resting {
        case .lists: row["resting"] = "lists"
        case .rest: row["resting"] = "rest"
        case nil: break
        }
        switch controls?.pause {
        case .rest: row["pause"] = ["kind": "rest"]
        case .lists(let list, let minutes, _):
            let block = blocking?.activeBlocks.first { $0.id == controller.ownedPhaseBlockID }
            // « Pause en plus » always asks the password.
            let gate = blocking?.offersExtraBreak(listID: list) == true ? "password" : block?.pauses[list].map { gate($0.gate) } ?? "none"
            row["pause"] = ["kind": "lists", "listId": list.uuidString, "minutes": minutes, "gate": gate, "needsPassword": gate == "password"] as [String: Any]
        case nil: break
        }
        // What a phone may do now; the rest is done on the Mac.
        row["phoneCan"] = gestures(controller, blocking)
        row["rev"] = PhoneLinkJSON.print(row)
        return row
    }
    /// What comes before a pause. `typing` can only be done on the Mac.
    static func gate(_ gate: PausePolicy.Gate) -> String {
        switch gate {
        case .none: return "none"
        case .wait: return "wait"
        case .typing: return "typing"
        case .password: return "password"
        }
    }

    /// The slots of today that start a session. The Mac starts them without a list and without a lock.
    static func planned(_ plan: FocusPlan) -> [[String: Any]] {
        (plan.agenda?.slots ?? []).filter { slot in slot.state == .planned && plan.items.contains { $0.id == slot.itemID && $0.status == .open } }.sorted { $0.startMinute < $1.startMinute }.map {
            ["slotId": $0.id.uuidString, "itemId": $0.itemID!.uuidString, "title": String($0.title.prefix(140)), "start": $0.startMinute, "end": $0.endMinute,
             "minutes": $0.durationMinutes, "listIds": [String](), "willLock": false]
        }
    }
    /// The length of the Mac’s own form; nil = without an end.
    static func minutes(_ draft: FocusComposerDraft) -> Int? {
        switch draft.free {
        case .minutes(let value): return value
        case .custom: return draft.customMinutes
        case .open: return nil
        }
    }
    private static func review(_ controller: ConcentrationController) -> [String: Any]? {
        guard let panel = controller.panel, panel.kind == .sessionReview, let id = panel.sessionID else { return nil }
        // Stopped with its answer: the window of the Mac may still be there, but nothing is left to ask.
        if (try? controller.endedSession(id))?.outcome != nil { return nil }
        let session = controller.reviewedSession.flatMap { $0.id == id ? $0 : nil } ?? controller.sessions.first { $0.id == id }
        return ["sessionId": id.uuidString, "intent": session?.intent ?? ""]
    }
}
#endif
