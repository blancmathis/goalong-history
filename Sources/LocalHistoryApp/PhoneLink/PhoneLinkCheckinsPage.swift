#if os(macOS)
import Foundation

/// T-mobile D2: `GET /v2/checkins?day=J`: the questions of a day with their answers, and the quick notes.
/// Without `day`: the questions of now (those of the evening stay with the day that ends, until 4 h).
@MainActor final class PhoneLinkCheckinsPage: PhoneLinkV2Page {
    let name = "checkins"
    let right = PhoneLinkRight.checkins
    let environment: PhoneLinkService.Environment
    init(_ environment: PhoneLinkService.Environment) { self.environment = environment }

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
        let now = environment.wallClock(), sources = environment.now, center = sources.checkin(), notes = sources.notes()
        var asked: HabitDay?
        if let text = ask.query["day"] {
            guard let day = HabitDay(key: text), day <= center.now.today else { throw PhoneLinkRefusal(.badRequest, "day (AAAA-MM-JJ, au plus aujourd’hui) invalide.") }
            asked = day
        }
        // Unreadable, or written by a later version: no answer would say « not answered ».
        guard !center.isReadOnly else { return PhoneLinkPhoto(.error, day: environment.day, asOf: now) }
        let data: [String: Any] = [
            "asked": PhoneLinkJSON.orNull(sources.asked(at: now)?.rawValue),
            "sets": CheckinKind.allCases.map { Self.set($0, asked ?? center.day($0), center.book) },
            "notes": Self.notes(notes, zone: environment.timeZone()),
        ]
        return PhoneLinkPhoto(.ready, day: environment.day, asOf: now, data: PhoneLinkPhoto.fit(data, list: "notes", maximum: PhoneLinkGoalsPage.maximumBytes))
    }

    static func set(_ kind: CheckinKind, _ day: HabitDay, _ book: CheckinBook) -> [String: Any] {
        let record = book.record(kind, day)
        // The phone knows the questions of Goalong; the ones the person added are answered on the Mac.
        let known = book.questions(kind).filter { question in kind.questions.contains { $0.id == question.id } }
        let answers = known.map { question -> [String: Any] in
            let isScale: Bool
            if case .scale = question.form { isScale = true } else { isScale = false }
            return ["id": question.id, "form": isScale ? "scale" : "text", "side": question.side.rawValue, "answer": answer(record?.answers[question.id])]
        }
        return ["kind": kind.rawValue, "day": day.key, "minute": PhoneLinkJSON.orNull(record?.minute), "paused": book.paused.contains(kind) || known.isEmpty,
                "questions": answers, "rev": rev(kind, day, book)]
    }
    /// What was answered that day; the same for « nothing yet » whatever the hour.
    static func rev(_ kind: CheckinKind, _ day: HabitDay, _ book: CheckinBook) -> String {
        let answers = book.record(kind, day)?.answers.mapValues { answer($0) } ?? [:]
        return PhoneLinkJSON.print(["kind": kind.rawValue, "day": day.key, "answers": answers] as [String: Any])
    }
    private static func answer(_ value: CheckinAnswer?) -> Any {
        switch value {
        case .scale(let value): return ["scale": value]
        case .text(let value): return ["text": value]
        // Only in the questions the person wrote, which this page does not send: as its file would write it.
        case .picks: return ["text": value?.words ?? ""]
        case nil: return NSNull()
        }
    }

    /// What waits first, then tomorrow, then later. A dropped note, or one that became a slot of a past day, is not sent.
    static func notes(_ notes: QuickNotes, zone: TimeZone) -> [[String: Any]] {
        let waiting = notes.waiting, held = Set(waiting.map(\.id)), today = FocusCalendar.dayKey(notes.now)
        let tomorrow = notes.document.notes.filter { $0.place == .tomorrow && !held.contains($0.id) && ($0.day ?? "") > today }.sorted { $0.at < $1.at }
        return [("waiting", waiting), ("tomorrow", tomorrow), ("later", notes.later)].flatMap { state, notes in
            notes.map { ["id": $0.id.uuidString, "text": $0.text, "at": PhoneLinkJSON.iso($0.at, zone), "state": state] }
        }
    }
}
#endif
