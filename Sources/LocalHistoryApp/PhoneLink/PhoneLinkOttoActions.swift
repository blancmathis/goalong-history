#if os(macOS)
import Foundation

/// T-mobile D4: `otto.answer`, the two buttons under the question of `/v2/now`.
@MainActor enum PhoneLinkOttoActions {
    static func types(_ environment: PhoneLinkService.Environment) -> [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "otto.answer", right: .app, keeps: nil) { try answer($0, environment) }]
    }

    /// `{questionId, answer: yes | no}`. `yes` to the notes opens nothing on the Mac: the phone sorts them.
    private static func answer(_ action: PhoneLinkAction, _ environment: PhoneLinkService.Environment) throws -> PhoneLinkActionResult {
        let otto = environment.now.otto(), notes = environment.now.notes(), now = environment.wallClock(), pages = ["home", "calendar", "focus"]
        guard let id = action.args["questionId"] as? String, let answer = action.args["answer"] as? String, ["yes", "no"].contains(answer) else {
            throw PhoneLinkRefusal(.badRequest, "questionId, et answer : yes ou no.")
        }
        _ = try action.requiredBase()
        guard let controller = environment.now.concentration() else { throw PhoneLinkRefusal(.off, "Concentration est éteint sur ce Mac.") }
        otto.update(controller, notes: notes, now: now)
        func current() -> Any { PhoneLinkJSON.orNull(otto.question.flatMap { PhoneLinkNow.question($0.id, plan: controller.plan, notes: notes.waiting.count) }) }
        guard let question = otto.question, question.id == id else {
            if otto.hasAnswered(id, on: controller.plan.day) { return PhoneLinkActionResult(applied: false, pages: pages) }
            throw PhoneLinkRefusal(.conflict, "Otto ne demande plus cela.", extra: ["current": current()])
        }
        guard answer == "yes" else { otto.no(notes: notes, now: now); return PhoneLinkActionResult(pages: pages) }
        if case .slotOver = question.subject { try controller.phoneMayFinish(at: now) }
        otto.yes(notes: notes, now: now, openNotes: {})
        if let problem = otto.problem {
            otto.close()
            throw PhoneLinkRefusal(.conflict, problem, extra: ["current": current()])
        }
        if case .notes = question.subject { return PhoneLinkActionResult(result: ["open": "notes"], pages: pages) }
        let until = environment.undos.keep(action.id, at: now, pages: pages) {
            otto.update(controller, notes: notes, now: environment.wallClock())
            guard otto.reply?.question == id else { throw PhoneLinkUndos.movedOn }
            otto.undo(notes: notes, now: environment.wallClock())
            guard otto.problem == nil else { throw PhoneLinkUndos.movedOn }
        }
        return PhoneLinkActionResult(undoUntil: until, pages: pages)
    }
}
#endif
