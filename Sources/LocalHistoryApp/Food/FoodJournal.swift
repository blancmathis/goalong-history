#if os(macOS)
import Foundation

/// What was eaten, in the words of the person. The figures are read again each time, never kept.
struct FoodMeal: Codable, Equatable, Identifiable {
    var id = UUID()
    var at: Date
    var text: String
}

/// Figures the person chose for a day. Goalong proposes none.
struct FoodTargets: Codable, Equatable {
    var energy: Int?, protein: Int?, carbs: Int?, fiber: Int?
    var isEmpty: Bool { self == FoodTargets() }
}

struct FoodDocument: Codable, Equatable {
    var version = 1
    var meals: [FoodMeal] = []
    var coffees: [Date] = []
    var targets = FoodTargets()
    /// The advice that was closed. Absent from the files written before it.
    var closedAdvice: String?
}

/// One day of the page. A meal after midnight is in the new day.
struct FoodDay {
    struct Line: Identifiable {
        let meal: FoodMeal
        let reading: FoodReading
        var id: UUID { meal.id }
    }
    let lines: [Line]
    let coffees: [Date]
    let total: FoodValues
    let unknownCount: Int
    /// Caffeine stays for hours: only the last cup matters for the night.
    let lateCoffee: Bool

    static let lateMinute = 14 * 60

    init(_ document: FoodDocument, now: Date, calendar: Calendar = .current) {
        lines = document.meals.filter { calendar.isDate($0.at, inSameDayAs: now) }.sorted { $0.at < $1.at }.map { Line(meal: $0, reading: FoodReading($0.text)) }
        coffees = document.coffees.filter { calendar.isDate($0, inSameDayAs: now) }.sorted()
        total = lines.reduce(FoodValues()) { $0 + $1.reading.total }
        unknownCount = lines.reduce(0) { $0 + $1.reading.unknown.count }
        lateCoffee = coffees.last.map { calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0) > Self.lateMinute } ?? false
    }
}

/// `LocalHistory/Food/journal.json`. Every change is written at once; one that cannot be written is not shown as done.
@MainActor final class FoodJournal: ObservableObject {
    @Published private(set) var document = FoodDocument()
    /// Said on the page until it is closed.
    @Published var problem: String?
    private let file: KeptJSONFile<FoodDocument>

    static let longest = 160
    static let damaged = "Tes repas n’étaient plus lisibles. La copie d’avant est reprise, et le fichier abîmé est gardé à part."
    static let lost = "Tes repas ne sont plus lisibles. Le fichier est gardé à part dès que tu en ajoutes un."
    static let unsaved = "Rien n’a pu être enregistré. Vérifie l’espace libre de ton Mac, puis réessaie."

    init(folder: URL = AppPaths.applicationSupportDirectory.appendingPathComponent("Food", isDirectory: true)) {
        file = KeptJSONFile(url: folder.appendingPathComponent("journal.json"))
        switch file.load() {
        case .missing: break
        case .value(let kept): document = kept
        case .damaged(let previous?): document = previous; problem = Self.damaged
        case .damaged(nil): problem = Self.lost
        }
    }

    /// The first letter goes up, as in the list. Nil = nothing to add.
    static func clean(_ text: String) -> String? {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longest))
        return text.isEmpty ? nil : text.prefix(1).uppercased() + text.dropFirst()
    }

    @discardableResult func add(_ text: String, at date: Date) -> Bool {
        guard let text = Self.clean(text) else { return false }
        return change { $0.meals.append(FoodMeal(at: Self.whole(date), text: text)) }
    }
    /// The same meal in other words: its hour stays.
    @discardableResult func rewrite(_ id: UUID, _ text: String) -> Bool {
        guard let text = Self.clean(text), document.meals.contains(where: { $0.id == id }) else { return false }
        return change { document in for index in document.meals.indices where document.meals[index].id == id { document.meals[index].text = text } }
    }
    @discardableResult func remove(_ id: UUID) -> Bool { change { $0.meals.removeAll { $0.id == id } } }
    @discardableResult func putBack(_ meal: FoodMeal) -> Bool {
        change { document in if !document.meals.contains(where: { $0.id == meal.id }) { document.meals.append(meal) } }
    }
    /// The cup that was added, to undo it.
    @discardableResult func addCoffee(at date: Date) -> Date? {
        let cup = Self.whole(date)
        return change { $0.coffees.append(cup) } ? cup : nil
    }
    @discardableResult func removeCoffee(_ cup: Date) -> Bool {
        change { document in if let index = document.coffees.lastIndex(of: cup) { document.coffees.remove(at: index) } }
    }
    @discardableResult func close(_ advice: FoodAdvice) -> Bool { change { $0.closedAdvice = advice.id } }
    @discardableResult func set(_ targets: FoodTargets) -> Bool { change { $0.targets = targets } }

    /// The file keeps whole seconds.
    private static func whole(_ date: Date) -> Date { Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) }

    private func change(_ edit: (inout FoodDocument) -> Void) -> Bool {
        var next = document
        edit(&next)
        guard next != document else { return true }
        do { try file.save(next) } catch { problem = Self.unsaved; return false }
        document = next; problem = nil
        return true
    }
}
#endif
