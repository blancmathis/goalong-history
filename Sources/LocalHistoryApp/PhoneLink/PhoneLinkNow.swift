#if os(macOS)
import Foundation
import LocalHistoryCore

/// Where `GET /v2/now` reads: the centers the Mac's own pages use.
struct PhoneLinkNowSources {
    var concentration: @MainActor () -> ConcentrationController? = {
        GoalongModuleStore.shared.isEnabled(.concentration) ? ConcentrationRuntime.shared.controller : nil
    }
    var otto: @MainActor () -> OttoQuestions = { OttoQuestions.current }
    var notes: @MainActor () -> QuickNotes = { QuickNotes.current }
    var checkin: @MainActor () -> CheckinCenter = { CheckinCenter.current }
    var routines: @MainActor () -> RoutinesCenter = { RoutinesCenter.current }
    /// The recording was paused by the member; nil = not known.
    var paused: @MainActor () -> Bool? = { PhoneLinkRuntime.shared.recordingPaused?() }

    /// The routines at this minute. Not `RoutinesCenter.refresh()`, which closes a place left open: a read writes nothing.
    @MainActor func routineRules(at now: Date) -> RoutineRules {
        let moment = RoutinesCenter.moment(now)
        return RoutineRules(book: routines().book, today: moment.day, minute: moment.minute)
    }
    /// The questions Accueil offers now (`HomeMoment`): the plan of the day may be over before the evening. Nil while a
    /// routine asks them, or will.
    @MainActor func asked(at now: Date) -> CheckinKind? {
        let today = concentration().map { HomeToday.make(plan: $0.plan, session: $0.currentSession, phase: $0.phase, now: now) }
        guard case .questions(let kind)? = HomeMoment.now(checkin: checkin(), routines: routineRules(at: now), today: today) else { return nil }
        return kind
    }
}

/// T-mobile D1: `GET /v2/now`, the only route the phone reads in a loop: the tag of each page, and what runs now.
/// Dates of ends, never « 48 min left »: nothing here moves by itself.
@MainActor final class PhoneLinkNow {
    private let environment: PhoneLinkService.Environment
    init(environment: PhoneLinkService.Environment) { self.environment = environment }

    func photo(_ device: PhoneLinkDevice, tags: [String: String]) -> PhoneLinkPhoto {
        let sources = environment.now, now = environment.wallClock(), controller = sources.concentration()
        let blocking = environment.blocking()
        blocking?.refresh(enforceLast: false)
        let otto = sources.otto()
        // As Accueil and the menu bar do: with the window closed, nobody else may have looked at the plan.
        otto.update(controller, notes: sources.notes(), now: now)
        let asksCheckins = device.shares(.checkins)
        var data: [String: Any] = [
            "tags": tags,
            "session": PhoneLinkJSON.orNull(PhoneLinkFocusPage.session(controller, blocking: blocking, now: now, zone: environment.timeZone())),
            "blocks": blocking.map(blocks) ?? [],
            "otto": NSNull(), "ottoReply": NSNull(),
            "checkin": PhoneLinkJSON.orNull(asksCheckins ? sources.asked(at: now)?.rawValue : nil),
            "paused": PhoneLinkJSON.orNull(sources.paused()),
        ]
        if let controller {
            if let question = otto.question, asksCheckins || question.id != OttoQuestion.notesID,
               var row = Self.question(question.id, plan: controller.plan, notes: sources.notes().waiting.count) {
                row["rev"] = PhoneLinkJSON.print(row)
                data["otto"] = row
            }
            if let reply = otto.reply, var row = Self.question(reply.question, plan: controller.plan, notes: 0) {
                row["questionId"] = row.removeValue(forKey: "id")
                row["undoUntil"] = PhoneLinkJSON.orNull(reply.undo == nil ? nil : iso(reply.at.addingTimeInterval(OttoQuestions.replyHolds)))
                data["ottoReply"] = row
            }
        }
        return PhoneLinkPhoto(.ready, day: environment.day, asOf: now, data: PhoneLinkJSON.data(data))
    }

    private func iso(_ date: Date) -> String { PhoneLinkJSON.iso(date, environment.timeZone()) }

    /// Otto's subject as a code: the phone has the sentence, in its language.
    static func question(_ id: String, plan: FocusPlan, notes: Int) -> [String: Any]? {
        if id == OttoQuestion.notesID { return ["id": id, "kind": "notes", "params": ["count": notes]] }
        if id.hasPrefix("slot-"), let slot = UUID(uuidString: String(id.dropFirst(5))),
           let title = plan.agenda?.slots.first(where: { $0.id == slot })?.title {
            return ["id": id, "kind": "slotOver", "params": ["title": String(title.prefix(140))]]
        }
        if id.hasPrefix("task-"), let item = UUID(uuidString: String(id.dropFirst(5))), let title = plan.items.first(where: { $0.id == item })?.title {
            return ["id": id, "kind": "taskLeft", "params": ["title": String(title.prefix(140))]]
        }
        return nil
    }

    private func blocks(_ blocking: BlockingController) -> [[String: Any]] {
        let now = blocking.now
        return blocking.activeBlocks.map { block in
            let pauses = block.listIDs.map { blocking.pauseEnd(of: $0, at: now) }
            // Paused only when all its lists are: a phone never shows as open a block that still holds.
            let paused = pauses.contains { $0 == nil } ? nil : pauses.compactMap { $0 }.min()
            return ["id": block.id.uuidString, "listIds": block.listIDs.map(\.uuidString), "names": block.listIDs.compactMap { blocking.list($0)?.name },
                    "lock": block.lock.rawValue,
                    "until": PhoneLinkJSON.orNull(BlockingFormat.isOpenEnded(block.end) ? nil : iso(blocking.wallFrame(block.end))),
                    "pausedUntil": PhoneLinkJSON.orNull(paused.map { iso(blocking.wallFrame($0)) })]
        }
    }
}
#endif
