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
            .init(id: "rest", name: "Repos", title: "Tu as bien récupéré ?", form: .scale("À plat", "En pleine forme"), side: .health),
            .init(id: "energy", name: "Énergie", title: "Quel est ton niveau d’énergie ?", form: .scale("Bas", "Élevé"), side: .health),
            .init(id: "one", name: "La seule chose", title: "Quelle est la seule chose que tu veux finir aujourd’hui ?", form: .text),
        ]
        case .evening: return [
            .init(id: "energy", name: "Énergie", title: "Il te reste combien d’énergie ?", form: .scale("Bas", "Élevé"), side: .health),
            .init(id: "day", name: "Ta journée", title: "Comment s’est passée ta journée ?", form: .scale("Dure", "Super"),
                  why: "Les chiffres disent ce que tu as fait. Mais seul ton avis dit si la journée était bonne."),
            .init(id: "moved", name: "Ce qui a avancé", title: "Qu’est-ce qui a avancé aujourd’hui ?", form: .text),
            .init(id: CheckinQuestion.first, name: "Demain d’abord", title: "Par quoi vas-tu commencer demain ?", form: .text,
                  why: "Je le garde pour demain matin, pour que tu n’y penses plus ce soir."),
        ]
        }
    }
}

struct CheckinQuestion: Equatable, Identifiable {
    enum Form: Equatable { case scale(String, String), text }
    /// The first thing of tomorrow.
    static let first = "tomorrow"
    let id: String
    /// Its name in the Journal.
    let name: String
    let title: String
    let form: Form
    var side = GoalSide.time
    var why: String?
}

enum CheckinAnswer: Codable, Equatable {
    static let limit = 160
    case scale(Int)
    case text(String)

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
        }
    }
    /// Nil: nothing to keep.
    var clean: CheckinAnswer? {
        switch self {
        case .scale(let value): return (1...5).contains(value) ? self : nil
        case .text(let value):
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : .text(String(text.prefix(Self.limit)))
        }
    }
    var words: String {
        switch self {
        case .scale(let value): return "\(value)/5"
        case .text(let value): return value
        }
    }
}

struct CheckinRecord: Codable, Equatable {
    var kind: CheckinKind
    var day: HabitDay
    var minute: Int
    /// By question.
    var answers: [String: CheckinAnswer]
    var isValid: Bool { (0..<1_440).contains(minute) && !answers.isEmpty && answers.values.allSatisfy { $0.clean == $0 } }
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
    let kind: CheckinKind
    let questions: [CheckinQuestion]
    private(set) var index = 0
    private(set) var answers: [String: CheckinAnswer] = [:]
    private(set) var isOver = false

    init(_ kind: CheckinKind, without: Set<String> = []) {
        self.kind = kind; questions = kind.questions.filter { !without.contains($0.id) }
    }
    var question: CheckinQuestion { questions[min(index, questions.count - 1)] }
    var isLast: Bool { index >= questions.count - 1 }
    var answer: CheckinAnswer? { answers[question.id] }
    var canGoOn: Bool { answer?.clean != nil }

    mutating func give(_ value: CheckinAnswer) { answers[question.id] = value }
    mutating func next() { answers[question.id] = answer?.clean; step() }
    mutating func skip() { answers[question.id] = nil; step() }
    mutating func back() { if index > 0 { index -= 1 } }
    private mutating func step() { if isLast { isOver = true } else { index += 1 } }
    func text(_ id: String) -> String? { if case .text(let value)? = answers[id]?.clean { return value }; return nil }
}

/// T-portage D1: what the questions receive from the other lots.
enum CheckinLinks {
    /// « Notes » (lot D2): the notes of a day. Nil: nothing is shown.
    @MainActor static var notes: ((Date) -> [String])?
}
#endif
