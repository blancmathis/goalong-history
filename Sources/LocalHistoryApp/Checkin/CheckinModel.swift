#if os(macOS)
import Foundation
import LocalHistoryCore

/// The two short lists of questions of a day.
enum CheckinKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case morning, evening
    var id: String { rawValue }
    var title: String { self == .morning ? "Questions du matin" : "Questions du soir" }
    var part: String { self == .morning ? "Matin" : "Soir" }
    /// When they are asked.
    var moment: String { self == .morning ? "Chaque jour dès \(GoalongUIFormat.time(minuteOfDay: CheckinRules.morning.lowerBound))" : "Après le dernier créneau" }

    var questions: [CheckinQuestion] {
        switch self {
        case .morning: return [
            .init(id: "rest", name: "Repos", title: "Tu as bien récupéré ?", form: .scale("À plat", "En pleine forme"), side: .health,
                  why: "Des heures de sommeil ne disent pas tout. Seul ton avis dit si tu as bien récupéré."),
            .init(id: "energy", name: "Énergie", title: "Quel est ton niveau d’énergie ?", form: .scale("Bas", "Élevé"), side: .health),
            .init(id: "one", name: "La seule chose", title: "Quelle est la seule chose que tu veux finir aujourd’hui ?", form: .text, longest: CheckinAnswer.limit,
                  why: "Si ta journée change, tu sais déjà quoi garder."),
        ]
        case .evening: return [
            .init(id: "energy", name: "Énergie", title: "Il te reste combien d’énergie ?", form: .scale("Bas", "Élevé"), side: .health),
            .init(id: "day", name: "Ta journée", title: "Comment s’est passée ta journée ?", form: .scale("Dure", "Super"), side: .health,
                  why: "Les chiffres disent ce que tu as fait. Mais seul ton avis dit si la journée était bonne."),
            .init(id: "moved", name: "Ce qui a avancé", title: "Qu’est-ce qui a avancé aujourd’hui ?", form: .text),
            .init(id: CheckinQuestion.first, name: "Demain d’abord", title: "Par quoi vas-tu commencer demain ?", form: .text, longest: CheckinAnswer.limit,
                  why: "Je le garde pour demain matin, pour que tu n’y penses plus ce soir."),
        ]
        }
    }
}

struct CheckinQuestion: Equatable, Identifiable {
    enum Form: Equatable {
        case scale(String, String), text
        /// Written by the person (`QuestionSet`).
        case own(OwnQuestion)
    }
    /// The first thing of tomorrow.
    static let first = "tomorrow"
    let id: String
    /// Its name in the Journal.
    let name: String
    let title: String
    let form: Form
    var side = GoalSide.time
    /// Of a text. What becomes a slot or a line of Accueil stays short, and on one line.
    var longest = CheckinAnswer.longest
    var why: String?

    /// Nil: not an answer to this question, or a text too long for it. Nothing is ever cut.
    func clean(_ answer: CheckinAnswer?) -> CheckinAnswer? {
        if case .own(let own) = form { return answer.flatMap(own.clean) }
        guard form == .text, case .text(let value)? = answer else { return answer?.clean }
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if longest == CheckinAnswer.limit { text = text.split(whereSeparator: \.isNewline).joined(separator: " ") }
        return text.isEmpty || text.count > longest ? nil : .text(text)
    }
    /// How long a text may be; nil for the answers without one.
    var room: Int? {
        switch form {
        case .scale: return nil
        case .text: return longest
        case .own(let own): return [.text, .long, .choice].contains(own.kind) ? OwnQuestion.longLimit : nil
        }
    }
    /// A click is the whole answer: the next question comes alone.
    var isOneClick: Bool {
        switch form {
        case .scale: return true
        case .text: return false
        case .own(let own): return [.scale, .choice, .yesno].contains(own.kind)
        }
    }
}
extension CheckinQuestion {
    init(own: OwnQuestion) {
        self.init(id: own.id.uuidString, name: own.text, title: own.text, form: .own(own), side: own.theme == .health ? .health : .time, why: own.why)
    }
}

enum CheckinAnswer: Codable, Equatable {
    /// `limit`: what the phone and the former versions read in the file; past it, they take the file for damaged.
    static let limit = 160, longest = 1_600
    case scale(Int)
    case text(String)
    /// Several choices: only in the questions the person wrote, never in this file.
    case picks([String])

    private enum Key: String, CodingKey { case scale, text }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        if let value = try values.decodeIfPresent(Int.self, forKey: .scale) { self = .scale(value) } else { self = .text(try values.decode(String.self, forKey: .text)) }
    }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        switch self {
        case .scale(let value): try values.encode(value, forKey: .scale)
        case .text(let value): try values.encode(value, forKey: .text)
        case .picks: try values.encode(words, forKey: .text)
        }
    }
    /// As the file holds it: a text longer than `limit` keeps its beginning here, and the whole of it in `CheckinRecord.long`. Nil: nothing to keep.
    var clean: CheckinAnswer? {
        switch self {
        case .scale(let value): return (1...5).contains(value) ? self : nil
        case .text(let value):
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            // The cut may fall just after a space: trimmed again, what is kept is always valid.
            return text.isEmpty ? nil : .text(String(text.prefix(Self.limit)).trimmingCharacters(in: .whitespacesAndNewlines))
        case .picks: return nil
        }
    }
    var words: String {
        switch self {
        case .scale(let value): return "\(value)/5"
        case .text(let value): return value
        case .picks(let values): return values.joined(separator: ", ")
        }
    }
}

struct CheckinRecord: Codable, Equatable {
    var kind: CheckinKind
    var day: HabitDay
    var minute: Int
    /// By question.
    var answers: [String: CheckinAnswer]
    /// The whole of the texts that are longer than `CheckinAnswer.limit`. Read with `full`: a former version only changes `answers`.
    var long: [String: String]?
    /// The answers to the questions the person added, as the Journal reads them for good; `answers` has their words.
    var entries: [QuestionRecord.Entry]?
    var isValid: Bool { (0..<1_440).contains(minute) && !answers.isEmpty && answers.values.allSatisfy { $0.clean == $0 } }

    /// The whole answer. Changed since by a former version, the short one is right.
    func full(_ id: String) -> CheckinAnswer? {
        guard let head = answers[id], let whole = long?[id], CheckinAnswer.text(whole).clean == head else { return answers[id] }
        return .text(whole)
    }
    func isLong(_ id: String) -> Bool { full(id) != answers[id] }
    func entry(_ id: String) -> QuestionRecord.Entry? {
        entries?.first { $0.id.uuidString == id && CheckinAnswer.text($0.text).clean == answers[id] }
    }
    /// What these questions show when they are opened again.
    func noted(_ questions: [CheckinQuestion]) -> [String: CheckinAnswer] {
        var values: [String: CheckinAnswer] = [:]
        for question in questions {
            if case .own(let own) = question.form { values[question.id] = entry(question.id).flatMap(own.answer) } else { values[question.id] = full(question.id) }
        }
        return values
    }
    /// Nil takes the answer out.
    mutating func put(_ answer: CheckinAnswer?, to question: CheckinQuestion) {
        let id = question.id
        answers[id] = nil; long?[id] = nil; entries?.removeAll { $0.id.uuidString == id }
        if let answer = question.clean(answer) {
            if case .own(let own) = question.form {
                if let entry = own.entry(answer) { answers[id] = CheckinAnswer.text(entry.text).clean; entries = (entries ?? []) + [entry] }
            } else {
                answers[id] = answer.clean
                if case .text(let text) = answer, text.count > CheckinAnswer.limit { long = (long ?? [:]).merging([id: text]) { $1 } }
            }
        }
        if long?.isEmpty == true { long = nil }
        if entries?.isEmpty == true { entries = nil }
    }
}

/// One line of the list of the morning or of the evening: a question of Goalong by its id, or one the person wrote.
struct CheckinItem: Codable, Equatable, Identifiable {
    var id: String
    var own: OwnQuestion?

    init(_ question: CheckinQuestion) { id = question.id }
    init(own: OwnQuestion) { id = own.id.uuidString; self.own = own }
    static func standard(_ kind: CheckinKind) -> [CheckinItem] { kind.questions.map { CheckinItem($0) } }
    /// Nil: this version does not know it.
    func question(_ kind: CheckinKind) -> CheckinQuestion? {
        if let own { return own.id.uuidString == id && own.isReady ? CheckinQuestion(own: own) : nil }
        return kind.questions.first { $0.id == id }
    }
}

/// Everything the questions write: `Checkin/checkin.json`.
struct CheckinBook: Codable, Equatable, PageBook {
    static let current = 1
    var version = Self.current
    /// One per kind and per day, the oldest first.
    var records: [CheckinRecord] = []
    /// The kinds the person no longer wants to be asked.
    var paused: [CheckinKind] = []
    /// « Se vider la tête »: the lines of each day.
    var lines: [String: [String]] = [:]
    /// The lists the person changed, by kind. Nil: the ones of Goalong.
    var lists: [String: [CheckinItem]]?

    /// What is asked now. `CheckinKind.questions` stays the list of Goalong, by which the answers already given are read.
    func questions(_ kind: CheckinKind) -> [CheckinQuestion] {
        var seen: Set<String> = []
        let values = (lists?[kind.rawValue] ?? []).compactMap { $0.question(kind) }.filter { seen.insert($0.id).inserted }
        return values.isEmpty ? kind.questions : values
    }
    func items(_ kind: CheckinKind) -> [CheckinItem] {
        questions(kind).map { question in if case .own(let own) = question.form { return CheckinItem(own: own) }; return CheckinItem(question) }
    }

    var isValid: Bool {
        records.allSatisfy(\.isValid) && Set(paused).count == paused.count && lines.keys.allSatisfy { HabitDay(key: $0) != nil }
    }
    func record(_ kind: CheckinKind, _ day: HabitDay) -> CheckinRecord? { records.last { $0.kind == kind && $0.day == day } }
    /// What was chosen the evening before this day.
    func first(for day: HabitDay) -> String? {
        if case .text(let value)? = record(.evening, day - 1)?.answers[CheckinQuestion.first] { return value }
        return nil
    }
    mutating func keep(_ record: CheckinRecord) {
        guard record.isValid else { return }
        records.removeAll { $0.kind == record.kind && $0.day == record.day }
        records.append(record)
        records.sort { ($0.day, $0.minute) < ($1.day, $1.minute) }
    }
}

/// When the questions are asked. The evening goes on until 4 h: its answers stay with the day that ends.
enum CheckinRules {
    static let morning = 8 * 60..<14 * 60
    static let evening = 18 * 60 + 30, night = 4 * 60

    static func day(_ kind: CheckinKind, today: HabitDay, minute: Int) -> HabitDay { kind == .evening && minute < night ? today - 1 : today }
    /// `dayIsOver`: nothing is left in the plan of the day.
    static func asked(minute: Int, dayIsOver: Bool) -> CheckinKind? {
        if minute >= evening || minute < night || (dayIsOver && minute >= morning.upperBound) { return .evening }
        return morning.contains(minute) ? .morning : nil
    }
}

/// The questions being answered, one after the other. Nothing is written before the last one.
struct CheckinRun: Equatable {
    /// Nil for the questions the person wrote (`set`).
    let kind: CheckinKind?
    let set: QuestionSet?
    /// For a set: the day and the session these answers are about, as they were when it was opened.
    let day: HabitDay?
    let session: UUID?
    let questions: [CheckinQuestion]
    private(set) var index = 0
    private(set) var answers: [String: CheckinAnswer] = [:]
    private(set) var isOver = false
    /// What was already answered that day: shown again, and kept by « Passer » unless the person emptied it.
    private var noted: [String: CheckinAnswer] = [:]

    /// `questions`: the list of the person; nil, the one of Goalong. At least one must be left.
    init(_ kind: CheckinKind, questions: [CheckinQuestion]? = nil, without: Set<String> = [], noted: [String: CheckinAnswer] = [:]) {
        self.kind = kind; set = nil; day = nil; session = nil
        self.questions = (questions ?? kind.questions).filter { !without.contains($0.id) }
        remember(noted)
    }
    init(_ set: QuestionSet, day: HabitDay, session: UUID? = nil, noted: [String: CheckinAnswer] = [:]) {
        kind = nil; self.set = set; self.day = day; self.session = session
        questions = set.questions.map { CheckinQuestion(own: $0) }
        remember(noted)
    }
    private mutating func remember(_ values: [String: CheckinAnswer]) {
        for question in questions { if let answer = question.clean(values[question.id]) { noted[question.id] = answer } }
        answers = noted
    }
    var question: CheckinQuestion { questions[min(index, questions.count - 1)] }
    var isLast: Bool { index >= questions.count - 1 }
    var answer: CheckinAnswer? { answers[question.id] }
    var canGoOn: Bool { question.clean(answer) != nil }

    /// The answer is written or put together: a button goes on. Else a click does.
    var isWritten: Bool {
        if case .own(let own) = question.form, own.kind == .choice, case .text(let value)? = answer, !own.choices.contains(value) { return true }
        return !question.isOneClick
    }
    private var isTooLong: Bool {
        guard let room = question.room, case .text(let value)? = answer else { return false }
        return CheckinLength.count(value) > room
    }
    /// This answer was shown when the questions opened.
    func saw(_ id: String) -> Bool { noted[id] != nil }

    mutating func give(_ value: CheckinAnswer) { answers[question.id] = value }
    mutating func next() { answers[question.id] = question.clean(answer); step() }
    mutating func skip() { answers[question.id] = answer == nil || canGoOn || isTooLong ? noted[question.id] : nil; step() }
    mutating func back() { if index > 0 { index -= 1 } }
    private mutating func step() { if isLast { isOver = true } else { index += 1 } }
    /// `first`, or another short text.
    func text(_ id: String) -> String? { if case .text(let value)? = answers[id]?.clean { return value }; return nil }
}
/// What is said of the length of a text while it is written: nothing, then what is left, then what is too much. It is never cut.
enum CheckinLength {
    static func count(_ text: String) -> Int { text.trimmingCharacters(in: .whitespacesAndNewlines).count }
    static func words(_ text: String, _ limit: Int) -> String? {
        let left = limit - count(text)
        if left < 0 { return "\(FrenchCount.count(-left, "signe", "signes")) de trop" }
        return left > max(5, limit / 10) ? nil : left == 0 ? "Plus de place" : "Encore \(FrenchCount.count(left, "signe", "signes"))"
    }
    static func isOver(_ text: String, _ limit: Int) -> Bool { count(text) > limit }
}

#endif
