#if os(macOS)
import Foundation
import LocalHistoryCore

/// The questions a person writes for themselves: a name, a moment, and what is asked.
struct QuestionSet: Codable, Equatable, Identifiable {
    enum When: String, Codable, CaseIterable {
        case daily, weekdays, focus, last
        var title: String {
            switch self {
            case .daily: return "Chaque jour"
            case .weekdays: return "En semaine"
            case .focus: return "Après chaque séance"
            case .last: return "Après le dernier créneau"
            }
        }
        var hasHour: Bool { self == .daily || self == .weekdays }
    }
    static let nameLimit = 60, questionLimit = 12
    var id = UUID()
    var name: String
    var when = When.daily
    /// Only for the ones with an hour.
    var minute = 8 * 60
    var paused = false
    var questions: [OwnQuestion]
    var created: HabitDay
    /// Asked « après chaque séance » from then: a session that ended before says nothing.
    var since: Date?

    /// « Chaque jour dès 08:00 ».
    var moment: String {
        switch when {
        case .daily: return "Chaque jour dès \(GoalongUIFormat.time(minuteOfDay: minute))"
        case .weekdays: return "En semaine à \(GoalongUIFormat.time(minuteOfDay: minute))"
        case .focus, .last: return when.title
        }
    }
    var size: String { FrenchCount.count(questions.count, "question", "questions") }
    /// Its texts without the spaces around them; what its kinds do not use is not kept.
    var clean: QuestionSet {
        var value = self
        value.name = OwnQuestion.trim(name); value.questions = questions.map(\.clean)
        return value
    }
    /// What is missing, in words; nil once it can be saved.
    func problem(among others: [QuestionSet] = []) -> String? {
        let value = clean
        if value.name.isEmpty { return "Donne un nom à tes questions." }
        if value.name.count > Self.nameLimit { return "Le nom est trop long : \(Self.nameLimit) signes au plus." }
        let taken = CheckinKind.allCases.map(\.title) + others.filter { $0.id != id }.map(\.name)
        if taken.contains(where: { $0.compare(value.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) { return "D’autres questions ont déjà ce nom." }
        if value.questions.isEmpty { return "Écris au moins une question." }
        return value.questions.lazy.compactMap(\.problem).first
    }
    var isValid: Bool {
        clean == self && !name.isEmpty && name.count <= Self.nameLimit && (0..<1_440).contains(minute) && (1...Self.questionLimit).contains(questions.count)
            && Set(questions.map(\.id)).count == questions.count && questions.allSatisfy { $0.problem == nil && $0.fits }
    }
}

struct OwnQuestion: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case scale, choice, multi, yesno, text, long, number, time, duration
        var title: String {
            switch self {
            case .scale: return "Échelle"
            case .choice: return "Choix unique"
            case .multi: return "Choix multiple"
            case .yesno: return "Oui / Non"
            case .text: return "Texte court"
            case .long: return "Texte long"
            case .number: return "Nombre avec unité"
            case .time: return "Heure"
            case .duration: return "Durée"
            }
        }
    }
    enum Theme: String, Codable, CaseIterable {
        case work, health, neutral
        var title: String {
            switch self {
            case .work: return "Temps d’objectif"
            case .health: return "Santé"
            case .neutral: return "Neutre"
            }
        }
    }
    static let textLimit = 120, whyLimit = 180, optionLimit = 55, optionCount = 2...6, wordLimit = 30, unitLimit = 20, longLimit = 1_600
    static let yes = "Oui", no = "Non", unsure = "Je ne sais pas"

    var id = UUID()
    var text = ""
    var kind = Kind.text
    var theme = Theme.work
    /// « À quoi servira cette réponse ? »
    var why: String?
    var options: [String]?
    /// « Autre… »: a choice of one's own.
    var other: Bool?
    /// 5 or 10 steps, drawn as gauges or as numbers.
    var steps: Int?
    var numbers: Bool?
    var low: String?
    var high: String?
    var unit: String?
    var min: Double?
    var max: Double?
    var step: Double?
    /// « Je ne sais pas » beside yes and no.
    var maybe: Bool?

    static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func some(_ text: String?) -> String? { text.map(trim).flatMap { $0.isEmpty ? nil : $0 } }

    var clean: OwnQuestion {
        var value = OwnQuestion(id: id, text: Self.trim(text), kind: kind, theme: theme, why: Self.some(why))
        switch kind {
        case .scale: value.steps = steps ?? 5; value.numbers = numbers == true ? true : nil; value.low = Self.some(low); value.high = Self.some(high)
        case .choice, .multi:
            value.options = (options ?? []).map(Self.trim).filter { !$0.isEmpty }
            if kind == .choice { value.other = other == true ? true : nil }
        case .yesno: value.maybe = maybe == true ? true : nil
        case .number: value.unit = Self.some(unit); value.min = min ?? 0; value.max = max ?? 100; value.step = step ?? 1
        case .text, .long, .time, .duration: break
        }
        return value
    }
    var problem: String? {
        let value = clean
        if value.text.isEmpty { return "Écris le texte de chaque question." }
        if value.text.count > Self.textLimit { return "Une question est trop longue : \(Self.textLimit) signes au plus." }
        switch kind {
        case .choice, .multi:
            let options = value.options ?? []
            if options.count < Self.optionCount.lowerBound { return "« \(value.text) » : écris au moins deux choix." }
            let reserved = kind == .choice && value.other == true ? ["Autre…"] : []
            if Set((options + reserved).map { $0.lowercased() }).count != options.count + reserved.count { return "« \(value.text) » : deux choix sont les mêmes." }
        case .number:
            guard let min = value.min, let max = value.max, let step = value.step, min < max, step > 0, step <= max - min else {
                return "« \(value.text) » : le minimum doit être plus petit que le maximum, et le pas doit tenir entre les deux."
            }
        default: break
        }
        return value.fits ? nil : "« \(value.text) » : " + (kind == .number ? "un texte est trop long, ou un nombre trop grand." : "un des textes est trop long.")
    }
    /// Nothing is missing, and nothing is too long.
    var isReady: Bool { clean == self && problem == nil }
    /// Each text within its limit: the fields say it, they cut nothing.
    fileprivate var fits: Bool {
        text.count <= Self.textLimit && (why?.count ?? 0) <= Self.whyLimit && (options ?? []).count <= Self.optionCount.upperBound
            && (options ?? []).allSatisfy { $0.count <= Self.optionLimit } && [5, 10].contains(steps ?? 5)
            && [low, high].allSatisfy { ($0?.count ?? 0) <= Self.wordLimit } && (unit?.count ?? 0) <= Self.unitLimit
            && [min, max, step].allSatisfy { $0.map { $0.isFinite && abs($0) <= 1_000_000 } ?? true }
    }
    var choices: [String] {
        switch kind {
        case .yesno: return [Self.yes, Self.no] + (maybe == true ? [Self.unsure] : [])
        case .choice, .multi: return options ?? []
        default: return []
        }
    }

    // MARK: Its answer

    static func number(_ text: String) -> Double? {
        let value = trim(text).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: "\u{00A0}", with: "")
        return Double(value).flatMap { $0.isFinite ? $0 : nil }
    }
    static func words(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(format: "%.4g", value).replacingOccurrences(of: ".", with: ",")
    }

    /// Nil: not an answer to this question. What it returns is what is kept.
    func clean(_ answer: CheckinAnswer) -> CheckinAnswer? {
        switch (kind, answer) {
        case (.scale, .scale(let value)): return (1...(steps ?? 5)).contains(value) ? answer : nil
        case (.multi, .picks(let values)):
            let picked = choices.filter(values.contains)
            return picked.isEmpty ? nil : .picks(picked)
        case (.multi, _), (.scale, _), (_, .scale), (_, .picks): return nil
        case (.yesno, .text(let value)): return choices.contains(value) ? answer : nil
        case (.choice, .text(let value)):
            let text = Self.trim(value)
            return choices.contains(text) || (other == true && !text.isEmpty && text != "Autre…" && text.count <= Self.longLimit) ? .text(text) : nil
        case (.text, .text(let value)), (.long, .text(let value)):
            let text = Self.trim(value)
            return text.isEmpty || text.count > Self.longLimit ? nil : .text(text)
        case (.number, .text(let value)):
            guard let number = Self.number(value), let min, let max, let step, number >= min, number <= max else { return nil }
            let steps = (number - min) / step
            return abs(steps - steps.rounded()) < 1e-6 ? .text(Self.words(number)) : nil
        case (.time, .text(let value)): return ScheduleTimeField.parse(value).flatMap { (0..<1_440).contains($0) ? .text(GoalongUIFormat.time(minuteOfDay: $0)) : nil }
        case (.duration, .text(let value)): return Int(Self.trim(value)).flatMap { (0...1_440).contains($0) ? .text(String($0)) : nil }
        }
    }
    /// As the Journal reads it, for good: the question can change after.
    func entry(_ answer: CheckinAnswer) -> QuestionRecord.Entry? {
        guard let answer = clean(answer) else { return nil }
        var entry = QuestionRecord.Entry(id: id, question: text, text: answer.words, theme: theme)
        switch (kind, answer) {
        case (.scale, .scale(let value)): entry.value = Double(value); entry.max = steps ?? 5; entry.text = "\(value)/\(steps ?? 5)"
        case (.number, .text(let value)): entry.value = Self.number(value); entry.unit = unit; entry.text = [value, unit].compactMap { $0 }.joined(separator: " ")
        case (.time, .text(let value)): entry.value = ScheduleTimeField.parse(value).map(Double.init)
        case (.duration, .text(let value)): entry.value = Double(value); entry.unit = "min"; entry.text = "\(value) min"
        default: break
        }
        return entry
    }
    /// The other way: what the fields show for an answer already given. Nil once the question no longer takes it.
    func answer(_ entry: QuestionRecord.Entry) -> CheckinAnswer? {
        switch kind {
        case .scale:
            guard let value = entry.value.flatMap({ Int(exactly: $0) }), (entry.max ?? 5) == (steps ?? 5) else { return nil }
            return clean(.scale(value))
        case .multi:
            let text = ", \(entry.text), "
            return clean(.picks(choices.filter { text.contains(", \($0), ") }))
        case .number, .duration: return entry.value.flatMap { clean(.text(Self.words($0))) }
        case .choice, .yesno, .text, .long, .time: return clean(.text(entry.text))
        }
    }
}

struct QuestionRecord: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var id: UUID
        var question: String
        var text: String
        var theme: OwnQuestion.Theme
        var value: Double?
        var max: Int?
        var unit: String?
        var line: String { question + (question.hasSuffix("?") ? " " : " : ") + text }
    }
    var set: UUID
    var name: String
    var day: HabitDay
    var minute: Int
    /// « Après chaque séance »: the session it is about.
    var session: UUID?
    var entries: [Entry]

    var isValid: Bool { (0..<1_440).contains(minute) && !entries.isEmpty && entries.allSatisfy { !$0.text.isEmpty && !$0.question.isEmpty } }
    /// « Ton énergie ? 4/5 · Tu as bu combien ? 2 litres », then what was written, one line each.
    var words: String {
        let short = entries.filter { $0.value != nil }, long = entries.filter { $0.value == nil }
        return ([short.map(\.line).joined(separator: " · ")] + long.map(\.line)).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// Everything about these questions: `Checkin/sets.json`. Beside the two lists of Goalong, whose file does not change.
struct QuestionSetBook: Codable, Equatable, PageBook {
    static let current = 1, setLimit = 30
    var version = Self.current
    var sets: [QuestionSet] = []
    /// The oldest first.
    var records: [QuestionRecord] = []

    var isValid: Bool { Set(sets.map(\.id)).count == sets.count && sets.count <= Self.setLimit && sets.allSatisfy(\.isValid) && records.allSatisfy(\.isValid) }

    func isAnswered(_ set: UUID, _ day: HabitDay, session: UUID? = nil) -> Bool { records.contains { $0.set == set && $0.day == day && $0.session == session } }
    mutating func keep(_ record: QuestionRecord) {
        guard record.isValid else { return }
        records.removeAll { $0.set == record.set && $0.day == record.day && $0.session == record.session }
        records.append(record)
        records.sort { ($0.day, $0.minute) < ($1.day, $1.minute) }
    }
}

/// The last focus session of the day, once it is over.
struct EndedSession: Equatable {
    let id: UUID
    let end: Date
    /// Shorter, there is nothing to say of it.
    static let shortest: TimeInterval = 300

    static func last(_ sessions: [FocusSession]) -> EndedSession? {
        sessions.compactMap { session -> EndedSession? in
            guard let stop = session.events.last, stop.kind == .stop, stop.reason == .completed || stop.reason == .member,
                  stop.at.throttleElapsed(since: session.startedAt) >= shortest else { return nil }
            return EndedSession(id: session.id, end: stop.at)
        }.max { $0.end < $1.end }
    }
}

enum QuestionSetRules {
    /// The questions to offer now, the first asked first. `session`: the last one, when none runs.
    static func due(_ book: QuestionSetBook, now: Date, calendar: Calendar = .current, dayIsOver: Bool, session: EndedSession?) -> [(set: QuestionSet, session: UUID?)] {
        let today = HabitDay(now, calendar: calendar), parts = calendar.dateComponents([.hour, .minute], from: now), minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return book.sets.filter { !$0.paused }.compactMap { set -> (QuestionSet, UUID?, Int)? in
            switch set.when {
            case .daily, .weekdays:
                guard minute >= set.minute, set.when == .daily || today.weekday <= 5, !book.isAnswered(set.id, today) else { return nil }
                return (set, nil, set.minute)
            case .last:
                guard CheckinRules.asked(minute: minute, dayIsOver: dayIsOver) == .evening,
                      !book.isAnswered(set.id, CheckinRules.day(.evening, today: today, minute: minute)) else { return nil }
                return (set, nil, CheckinRules.evening)
            case .focus:
                guard let session, HabitDay(session.end, calendar: calendar) == today, !book.isAnswered(set.id, today, session: session.id) else { return nil }
                let at = calendar.dateComponents([.hour, .minute], from: session.end)
                return (set, session.id, (at.hour ?? 0) * 60 + (at.minute ?? 0))
            }
        }
        .sorted { $0.2 < $1.2 }.map { ($0.0, $0.1) }
    }
}
#endif
