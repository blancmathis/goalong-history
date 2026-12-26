#if os(macOS)
import Foundation

/// One good practice: what to do, what it changes, how sure it is, the study. Every text comes from PracticeCatalog.
struct Practice: Identifiable, Equatable {
    enum Topic: String, CaseIterable, Identifiable {
        case sleep, work, training, food, mind, growth
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sleep: return "Sommeil"
            case .work: return "Travail"
            case .training: return "Entraînement"
            case .food: return "Repas"
            case .mind: return "Mental"
            case .growth: return "Progresser"
            }
        }
    }

    /// The page a practice leads to. Some come with another lot: no page, no button (PracticeTarget).
    enum Page { case screen, blocking, session, training, habits, goals, journal, weekReview, monthReview, day, sounds, food, breathing }

    enum Action: Equatable {
        case habit(name: String, moment: String)
        case page(Page)
        case practice(String)
    }

    let id: String
    let topic: Topic
    /// 1 to 3 dots.
    let proof: Int
    /// People were followed, not told what to do.
    let observed: Bool
    /// Popular, but the best studies find almost nothing: no dots.
    let weak: Bool
    let top: Bool
    let pubmed: Int
    let title: String
    let todo: String
    var note: String?
    let change: String
    let level: String
    let limit: String
    let study: String
    let action: Action

    /// The same sentence under a name in a list, without its full stop.
    var gain: String { change.hasSuffix(".") ? String(change.dropLast()) : change }
    var studyURL: URL? { URL(string: "https://pubmed.ncbi.nlm.nih.gov/\(pubmed)/") }

    static let levels = [3: "Preuve très solide", 2: "Preuve solide", 1: "Premiers indices"]
    static func find(_ id: String) -> Practice? { PracticeCatalog.all.first { $0.id == id } }
}

/// Where the member stands with a practice. Only real facts: a refusal, a habit created here, a measure.
enum PracticeStatus: Equatable {
    case none, refused, trying, doing

    var words: String? {
        switch self {
        case .none: return nil
        case .refused: return "Pas pour moi"
        case .trying: return "Dans tes habitudes"
        case .doing: return "Tu le fais déjà"
        }
    }
    var isStarted: Bool { self == .trying || self == .doing }
}

enum PracticeOrder {
    /// The three cards of « Pour toi »: not started, not refused, proven; first those with a real measure of the member,
    /// then the marked ones, then the strongest proof, then the order of the catalogue.
    static func cards(_ all: [Practice] = PracticeCatalog.all, measured: Set<String>, status: (Practice) -> PracticeStatus) -> [Practice] {
        func rank(_ item: (offset: Int, element: Practice)) -> (Int, Int, Int, Int) {
            (measured.contains(item.element.id) ? 0 : 1, item.element.top ? 0 : 1, -item.element.proof, item.offset)
        }
        return all.enumerated().filter { status($0.element) == .none && !$0.element.weak }
            .sorted { rank($0) < rank($1) }.prefix(3).map(\.element)
    }

    /// A topic: the refused ones at the end, what is not proven apart.
    static func topic(_ topic: Practice.Topic, weak: Bool, status: (Practice) -> PracticeStatus) -> [Practice] {
        let all = PracticeCatalog.all.filter { $0.topic == topic && $0.weak == weak }
        return all.filter { status($0) != .refused } + all.filter { status($0) == .refused }
    }

    static func started(status: (Practice) -> PracticeStatus) -> [Practice] { PracticeCatalog.all.filter { status($0).isStarted } }
}

/// The one line « Toi » that has a source: the steps of the days imported from Santé.
enum PracticeSteps {
    static let target = 7_000
    private static let days = 30, enough = 7

    /// Mean of the imported days among the last 30, today left out (not over); nil under 7 days.
    static func average(root: URL, now: Date, calendar: Calendar = .current) -> Int? {
        let values = (1...days).compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: now).flatMap { GoalongHealthSource.load(root: root, day: $0).steps }
        }
        return average(of: values)
    }
    static func average(of values: [Double]) -> Int? {
        guard values.count >= enough else { return nil }
        return Int((values.reduce(0, +) / Double(values.count) / 100).rounded()) * 100
    }
    static func sentence(_ average: Int) -> String { "Tu fais environ \(GoalongUIFormat.number(average)) pas par jour." }
}
#endif
