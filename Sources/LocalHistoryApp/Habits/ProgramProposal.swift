#if os(macOS)
import Foundation
import LocalHistoryCore

/// « Proposer une semaine »: sessions the person writes, spread over the days they can. Fixed rules, always the same answer;
/// no model and no network. It is a proposal: only « Accepter » puts it in the fields of the week, and only the button of
/// the sheet writes it on the disk.
struct ProgramProposal: Equatable {
    struct Session: Identifiable, Equatable {
        let id: UUID
        var text: String
        /// Nil: read in its words.
        var hard: Bool?

        init(id: UUID = UUID(), _ text: String, hard: Bool? = nil) { self.id = id; self.text = text; self.hard = hard }
        var isHard: Bool { hard ?? ProgramProposal.soundsHard(text) }
    }
    struct Plan: Equatable {
        /// Monday first, "" for a day off: what the sheet of a programme holds.
        var week = HabitProgram.rest
        /// More sessions than days.
        var left: [String] = []
        /// Demanding sessions on two days in a row, Sunday and Monday included.
        var hardPairs = 0
        var keepsOrder = true
        var hardCount = 0
    }
    struct Example: Equatable {
        let name: String
        let sessions: [String]
    }

    /// One session a day at most.
    static let limit = 7
    static let rests = 1...3
    var sessions: [Session]
    var days = Habit.everyDay
    var rest = 1
    /// What is shown; nil while the person writes.
    var plan: Plan?

    /// The week already written is where it starts.
    init(week: [String]) { sessions = week.map(HabitProgram.clean).filter { !$0.isEmpty }.map { Session($0) } }

    static let examples = [
        Example(name: "Course", sessions: ["Course facile 5 km", "Renforcement 30 min", "Fractionné 6 × 400 m", "Sortie longue 10 km"]),
        Example(name: "Boxe", sessions: ["Technique de boxe", "Renforcement 40 min", "Sparring", "Mobilité 20 min"]),
        Example(name: "Boxe et course", sessions: ["Course facile 5 km", "Technique de boxe", "Renforcement 40 min", "Sparring", "Course 8 km", "Sortie longue 10 km"]),
        Example(name: "Écriture", sessions: ["Plan", "Premier jet", "Premier jet", "Relecture", "Publication"]),
    ]

    private static let hardWords: Set<String> = ["fractionne", "fractionnes", "sparring", "longue", "competition", "match", "intervalle", "intervalles", "seuil", "sprint", "sprints", "hiit"]
    static func soundsHard(_ text: String) -> Bool {
        let words = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR")).split { !$0.isLetter }.map(String.init)
        return !hardWords.isDisjoint(with: words)
    }

    /// Why no week can be shown yet.
    var problem: String? {
        if written.isEmpty { return "Écris au moins une séance." }
        if let long = HabitProgram.tooLong(written.map(\.text)) { return long }
        return days.isEmpty ? "Choisis au moins un jour." : nil
    }
    private var written: [Session] { sessions.filter { !HabitProgram.clean($0.text).isEmpty } }

    /// In this order: demanding sessions apart, days off spread out, the order of the person, the first days of the week.
    func spread() -> Plan? {
        guard problem == nil else { return nil }
        let open = Array(Set(days.filter { (1...7).contains($0) })).sorted(), room = min(open.count, 7 - rest), placed = Array(written.prefix(room))
        guard !placed.isEmpty else { return nil }
        let hard = placed.map(\.isHard), orders = Self.orders(placed.count)
        var best: (score: [Int], days: [Int], order: [Int])?
        for days in Self.choices(open, placed.count) {
            let gaps = days.indices.map { index -> Int in
                let gap = (days[(index + 1) % days.count] - days[index] + 7) % 7
                return gap == 0 ? 7 : gap
            }
            let spacing = gaps.reduce(0) { $0 + $1 * $1 }
            for order in orders {
                let pairs = gaps.indices.filter { gaps[$0] == 1 && hard[order[$0]] && hard[order[($0 + 1) % order.count]] }.count
                let score = [pairs, spacing, Self.inversions(order)] + days
                if let best, !score.lexicographicallyPrecedes(best.score) { continue }
                best = (score, days, order)
            }
        }
        return best.map { best in
            var plan = Plan(left: written.dropFirst(room).map { HabitProgram.clean($0.text) }, hardPairs: best.score[0], keepsOrder: best.score[2] == 0,
                            hardCount: hard.filter { $0 }.count)
            for (index, day) in best.days.enumerated() { plan.week[day - 1] = HabitProgram.clean(placed[best.order[index]].text) }
            return plan
        }
    }
    /// The rules it followed, in words.
    static func reasons(_ plan: Plan) -> [String] {
        let off = plan.week.filter(\.isEmpty).count
        var lines = [FrenchCount.count(off, "jour de repos", "jours de repos") + (off < 6 ? ", séances espacées autant que possible." : ".")]
        if plan.hardPairs > 0 { lines.append("Des séances exigeantes se suivent : il n’y a pas assez de jours pour les séparer.") } else if plan.hardCount > 1 {
            lines.append("Jamais deux séances exigeantes deux jours de suite.")
        }
        if !plan.keepsOrder { lines.append("L’ordre de tes séances a changé pour séparer les exigeantes.") } else if plan.week.count - off > 1 {
            lines.append("Tes séances restent dans ton ordre.")
        }
        if !plan.left.isEmpty { lines.append("Sans jour : \(plan.left.joined(separator: ", ")).") }
        return lines
    }

    /// Every way to take `count` of these days, the first days first.
    private static func choices(_ days: [Int], _ count: Int) -> [[Int]] {
        guard count > 0 else { return [[]] }
        guard days.count >= count else { return [] }
        return choices(Array(days.dropFirst()), count - 1).map { [days[0]] + $0 } + choices(Array(days.dropFirst()), count)
    }
    private static func orders(_ count: Int) -> [[Int]] {
        func each(_ rest: [Int]) -> [[Int]] {
            rest.isEmpty ? [[]] : rest.flatMap { first in each(rest.filter { $0 != first }).map { [first] + $0 } }
        }
        return each(Array(0..<count))
    }
    private static func inversions(_ order: [Int]) -> Int {
        order.indices.reduce(0) { total, index in total + order[index...].filter { $0 < order[index] }.count }
    }
}
#endif
