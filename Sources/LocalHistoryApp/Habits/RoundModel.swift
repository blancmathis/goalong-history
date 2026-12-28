#if os(macOS)
import Foundation
import LocalHistoryCore

/// What the person does again every few days: « sortir une app, tous les 12 jours ». Its steps each have their day;
/// without steps it is one single thing to do.
struct Round: Codable, Equatable, Identifiable {
    struct Step: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        /// Day of the round, from 1. Nil: it takes its place between the ones that have one.
        var day: Int?
        /// The only round that has it. Nil: all of them.
        var only: Int?
    }
    /// The day it was due is kept with it: a later change of the round never rewrites what was done.
    struct Done: Codable, Equatable {
        var day: HabitDay
        var due: HabitDay
    }
    struct Past: Codable, Equatable {
        var number: Int
        var title: String
        var start: HabitDay
        var days: Int
        /// Steps left when the next one began.
        var left: Int
        var late: [UUID]
    }
    static let nameLimit = 54, titleLimit = 40, stepNameLimit = 80, stepLimit = 60
    static let rhythms = 2...90

    var id = UUID()
    var name: String
    var every = 14
    var goalID: UUID?
    var number = 1
    var title = ""
    var start: HabitDay
    var closed: HabitDay?
    var steps: [Step] = []
    var done: [String: Done] = [:]
    /// Left out of this round only.
    var skipped: [UUID] = []
    var past: [Past] = []
    /// « × » on « a pris du retard 2 fois »: it comes back only if the step is late once more.
    var quiet: [String: Int] = [:]

    var isValid: Bool {
        !name.isEmpty && Self.rhythms.contains(every) && number > 0 && Set(steps.map(\.id)).count == steps.count
            && steps.allSatisfy { !$0.name.isEmpty && ($0.day ?? 1) > 0 }
    }

    /// Several lines are several steps, without the marks of a list.
    static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { line in
            let bare = line.replacingOccurrences(of: "^\\s*(?:[-*•–—]|\\d+[.)])\\s+", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            let cut = String(bare.prefix(stepNameLimit)).trimmingCharacters(in: .whitespaces)
            return cut.prefix(1).uppercased() + cut.dropFirst()
        }.filter { !$0.isEmpty }
    }
    /// Another rhythm: the days chosen by hand keep their share of the round.
    mutating func change(every next: Int) {
        guard next != every, every > 1 else { return }
        for index in steps.indices {
            if let day = steps[index].day { steps[index].day = max(1, Int((1 + Double(day - 1) * Double(next - 1) / Double(every - 1)).rounded())) }
        }
        every = next
    }
}

/// `Habits/rounds.json`: beside the habits, so that a Goalong that does not know them never touches it.
struct RoundBook: Codable, Equatable, PageBook {
    static let current = 1
    var version = Self.current
    var rounds: [Round] = []
    var isValid: Bool { Set(rounds.map(\.id)).count == rounds.count && rounds.allSatisfy(\.isValid) }
}
#endif
