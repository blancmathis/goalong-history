#if os(macOS)
import Foundation

/// T-mobile D4: `checkin.save`, `note.add`, `note.put`. The answers are kept; the step of a routine that asks them is not
/// finished for all that (contract §6.3: that could open its lists).
extension PhoneLinkCheckinsPage {
    /// How late the answers of a day may come, from the day of the gesture.
    static let daysBack = 2
    /// Older, back to here: only a day without any answer (D7). A late answer writes nothing in a plan.
    static let longestPast = 62

    var actions: [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "checkin.save", right: .checkins, keeps: 2 * PhoneLinkActionType.day) { [unowned self] in try save($0) },
         PhoneLinkActionType(name: "note.add", right: .checkins, keeps: 7 * PhoneLinkActionType.day) { [unowned self] in try add($0) },
         PhoneLinkActionType(name: "note.put", right: .checkins, keeps: nil) { [unowned self] in try put($0) }]
    }

    /// `{kind, day, answers: {id: {scale} | {text} | null}}`: only the questions the phone asked; the others keep their
    /// answer. `null`, or an empty text: passed.
    private func save(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        guard let kind = (action.args["kind"] as? String).flatMap(CheckinKind.init(rawValue:)) else { throw PhoneLinkRefusal(.badRequest, "kind : morning ou evening.") }
        let day = try action.day("day"), base = try action.requiredBase(), wanted = try answers(action.args["answers"], kind)
        let center = environment.now.checkin()
        guard !center.isReadOnly else { throw PhoneLinkRefusal(.off, "Les réponses ne peuvent pas être modifiées sur ce Mac pour le moment.") }
        let moment = RoutinesCenter.moment(action.at), latest = center.day(kind), seen = min(CheckinRules.day(kind, today: moment.day, minute: moment.minute), latest)
        let isOld = day < seen - Self.daysBack
        guard day <= latest, day >= latest - Self.longestPast else { throw PhoneLinkRefusal(.badRequest, "day : un des \(Self.longestPast) derniers jours, jamais demain.") }
        let current = center.book.record(kind, day)?.answers ?? [:]
        func done(_ applied: Bool) -> PhoneLinkActionResult { PhoneLinkActionResult(applied: applied, rev: Self.rev(kind, day, center.book), pages: [name]) }
        if wanted.allSatisfy({ current[$0.key] == $0.value }) { return done(false) }
        // An old print: only a question already answered otherwise is a conflict.
        // An old day that has an answer is never written, whatever was seen of it.
        guard isOld ? current.isEmpty : base == Self.rev(kind, day, center.book) || wanted.allSatisfy({ current[$0.key] == nil || current[$0.key] == $0.value }) else {
            throw PhoneLinkRefusal(.conflict, "Ces questions ont déjà une réponse sur le Mac.", extra: ["current": Self.set(kind, day, center.book)])
        }
        // The phone has only the beginning of a long text: it would erase the rest without having shown it.
        if let record = center.book.record(kind, day), wanted.contains(where: { record.isLong($0.key) && $0.value != record.answers[$0.key] }) {
            throw PhoneLinkRefusal(.needsMac, "Cette réponse est plus longue sur ton Mac : change-la là-bas.")
        }
        var run = CheckinRun(kind, without: Set(kind.questions.map(\.id)).subtracting(wanted.keys))
        for question in run.questions {
            if let value = wanted[question.id] ?? nil { run.give(value); run.next() } else { run.skip() }
        }
        guard !run.answers.isEmpty else { throw PhoneLinkRefusal(.badRequest, "answers : au moins une réponse.") }
        // Answers that waited for the Mac: the first thing of a day that has begun is no longer put in its plan.
        let now = center.now, next = day + 1
        guard center.finish(run, on: day, plans: !isOld && (next > now.today || (next == now.today && now.minute < TomorrowPlan.from))) else {
            throw PhoneLinkRefusal(.off, "Le Mac n’a pas pu enregistrer ces réponses. Réessayez.")
        }
        return done(true)
    }

    private func answers(_ raw: Any?, _ kind: CheckinKind) throws -> [String: CheckinAnswer?] {
        guard let object = raw as? [String: Any], !object.isEmpty else { throw PhoneLinkRefusal(.badRequest, "answers manquant.") }
        var value: [String: CheckinAnswer?] = [:]
        for (id, raw) in object {
            guard let question = kind.questions.first(where: { $0.id == id }) else { throw PhoneLinkRefusal(.badRequest, "Question inconnue : \(id.prefix(20)).") }
            if raw is NSNull { value[id] = .some(nil); continue }
            guard let answer = raw as? [String: Any], answer.count == 1 else { throw PhoneLinkRefusal(.badRequest, "\(id) : {scale} ou {text}.") }
            switch question.form {
            case .scale:
                guard let scale = PhoneLinkJSON.double(answer["scale"]).flatMap({ Int(exactly: $0) }), (1...5).contains(scale) else {
                    throw PhoneLinkRefusal(.badRequest, "\(id) : scale de 1 à 5.")
                }
                value[id] = .some(.scale(scale))
            case .text:
                guard let text = try PhoneLinkAction.words("text", in: answer, maximum: CheckinAnswer.limit) else { throw PhoneLinkRefusal(.badRequest, "\(id) : text attendu.") }
                value[id] = .some(text.isEmpty ? nil : .text(text))
            // Never in the two lists of Goalong; the questions the person wrote are answered on the Mac.
            case .own: throw PhoneLinkRefusal(.needsMac, "Réponds à cette question sur ton Mac.")
            }
        }
        return value
    }

    // MARK: Notes

    /// `{text}`: one line for tonight, dated from the gesture. The note takes its id.
    private func add(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        guard let text = try action.words("text", maximum: QuickNotes.longest), !text.isEmpty else { throw PhoneLinkRefusal(.badRequest, "text : 1 à \(QuickNotes.longest) caractères.") }
        let notes = environment.now.notes(), result = ["noteId": action.id.uuidString]
        if notes.note(action.id) != nil { return PhoneLinkActionResult(applied: false, result: result, pages: [name]) }
        try writing(notes) { notes.add(text, id: action.id, at: min(action.at, notes.now)) }
        return PhoneLinkActionResult(result: result, pages: [name])
    }

    /// `{noteId, place}`: where the person puts it. « Demain » makes a slot in the plan of tomorrow when it has room.
    private func put(_ action: PhoneLinkAction) throws -> PhoneLinkActionResult {
        let id = try action.uuid("noteId"), notes = environment.now.notes(), controller = environment.now.concentration()
        guard let place = (action.args["place"] as? String).flatMap(QuickNote.Place.init(rawValue:)) else { throw PhoneLinkRefusal(.badRequest, "place : tomorrow, later ou dropped.") }
        guard let old = notes.note(id) else { throw PhoneLinkRefusal(.notFound, "Cette note n’existe plus sur le Mac.") }
        let pages = [name, "calendar"], today = FocusCalendar.dayKey(notes.now)
        if old.place == place, !old.waits(on: today) { return PhoneLinkActionResult(applied: false, pages: pages) }
        // Its old slot leaves the plan first, as « Annuler » does on the Mac.
        try writing(notes) { place == .tomorrow ? notes.sendToTomorrow(id, plan: controller) : notes.putBack(id, plan: controller, to: place) }
        let after = notes.note(id)
        let until = environment.undos.keep(action.id, at: environment.wallClock(), pages: pages) { [self] in
            guard notes.note(id) == after else { throw PhoneLinkUndos.movedOn }
            try writing(notes) { old.place == .tomorrow && !old.waits(on: today) ? notes.sendToTomorrow(id, plan: controller) : notes.putBack(id, plan: controller, to: old.place == .tomorrow ? nil : old.place) }
        }
        return PhoneLinkActionResult(undoUntil: until, pages: pages)
    }
    /// What the notes say when they refuse goes to the phone, not beside the Mac's field.
    private func writing(_ notes: QuickNotes, _ change: () -> Bool) throws {
        let shown = notes.problem
        guard change() else {
            let said = notes.problem
            notes.problem = shown
            throw PhoneLinkRefusal(.off, said ?? "Le Mac n’a pas pu changer cette note. Réessayez.")
        }
    }
}
#endif
