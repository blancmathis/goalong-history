#if os(macOS)
import Foundation
import LocalHistoryCore

/// A programme: one session written for each day of the week, « Repos » where there is none. It is ticked by hand.
enum HabitProgram {
    /// Of one session.
    static let limit = 60
    static let rest = Array(repeating: "", count: 7)

    static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// A session is never cut: it says how much to take out. Nil: they all fit.
    static func tooLong(_ sessions: [String]) -> String? {
        guard let long = sessions.map(clean).first(where: { $0.count > limit }) else { return nil }
        return "« \(long.prefix(24))… » : \(GoalText.tooLong(long.count - limit))"
    }
    /// Monday 1 … Sunday 7: the days with a session.
    static func days(_ week: [String]) -> [Int] { week.indices.filter { !week[$0].isEmpty }.map { $0 + 1 } }

    static func target(_ week: [String], from day: HabitDay) -> Habit.Target {
        let texts = (0..<7).map { $0 < week.count ? clean(week[$0]) : "" }
        return Habit.Target(from: day, weekdays: days(texts), texts: texts)
    }

    private static let names = [["lundi", "lun"], ["mardi", "mar"], ["mercredi", "mer"], ["jeudi", "jeu"], ["vendredi", "ven"], ["samedi", "sam"], ["dimanche", "dim"]]

    /// A whole week pasted into one day: « Lundi : course 5 km », one line per day. Without any day name, the first line is
    /// Monday. The days that are not in the text keep what they have. Nil: a single line is what that day holds.
    static func pasted(_ text: String, over week: [String]) -> [String]? {
        let lines = text.split(whereSeparator: \.isNewline).map { bare(String($0)) }.filter { !$0.isEmpty }
        guard lines.count > 1 else { return nil }
        var next = week, read = false, open: Int?
        for line in lines {
            if let (day, session) = named(line) {
                next[day] = session.map(session(_:)) ?? ""
                // « Mardi » alone on its line: the next line is its session.
                open = session == nil ? day : nil
                read = true
            } else if let day = open { next[day] = session(line); open = nil }
        }
        if !read { for (index, line) in lines.prefix(7).enumerated() { next[index] = session(line) } }
        return next
    }
    /// Without the marks of a list: « - », « • », « **Lundi** ».
    private static func bare(_ line: String) -> String {
        line.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "-–—•·#").union(.whitespaces))
    }
    private static func named(_ line: String) -> (day: Int, session: String?)? {
        let word = line.prefix { $0.isLetter }, key = word.lowercased()
        guard let day = names.firstIndex(where: { $0.contains(key) }) else { return nil }
        let rest = bare(String(line.dropFirst(word.count)).trimmingCharacters(in: CharacterSet(charactersIn: ".:").union(.whitespaces)))
        return (day, rest.isEmpty ? nil : rest)
    }
    private static func session(_ line: String) -> String {
        let text = clean(line)
        return ["repos", "repos complet", "repos total", "off"].contains(text.lowercased().trimmingCharacters(in: .punctuationCharacters)) ? "" : text
    }
}

/// A session done another day. The day it leaves stays missed, and is no longer asked in its week.
struct HabitMove: Codable, Equatable {
    let from: HabitDay
    let to: HabitDay
    let text: String
}

/// The programmes: `Habits/programs.json`, beside the habits. A Goalong that does not know them reads and writes
/// `habits.json` as before, and never touches this file.
struct ProgramBook: Codable, Equatable, PageBook {
    struct Entry: Codable, Equatable {
        /// Its place among all the habits.
        var place: Int
        var habit: Habit
    }
    static let current = 1
    var version = Self.current
    var programs: [Entry] = []
    var checks: [String: [HabitDay]] = [:]
    var refused: [String: HabitDay] = [:]

    var isValid: Bool {
        Set(programs.map(\.habit.id)).count == programs.count && programs.allSatisfy { $0.habit.kind == .plan && $0.habit.isValid }
    }
}

extension HabitBook {
    /// The page and its rules read one list; the disk keeps two files.
    init(_ habits: HabitBook, with programs: ProgramBook) {
        self = habits
        for entry in programs.programs.sorted(by: { $0.place < $1.place }) where !self.habits.contains(where: { $0.id == entry.habit.id }) {
            self.habits.insert(entry.habit, at: min(max(0, entry.place), self.habits.count))
            checks[entry.habit.id.uuidString] = programs.checks[entry.habit.id.uuidString]
            refused[entry.habit.id.uuidString] = programs.refused[entry.habit.id.uuidString]
        }
    }
    var files: (habits: HabitBook, programs: ProgramBook) {
        var own = self, others = ProgramBook()
        own.habits.removeAll { $0.kind == .plan }
        for (place, habit) in habits.enumerated() where habit.kind == .plan {
            let key = habit.id.uuidString
            others.programs.append(.init(place: place, habit: habit))
            others.checks[key] = checks[key]; others.refused[key] = refused[key]
            own.checks[key] = nil; own.refused[key] = nil
        }
        return (own, others)
    }
}

extension HabitRules {
    /// What a programme asks on this day; empty on a day off.
    func session(_ habit: Habit, _ day: HabitDay) -> String {
        guard habit.kind == .plan, day >= habit.created else { return "" }
        let own = habit.target(on: day).texts.map { $0[day.weekday - 1] } ?? ""
        return ((habit.moves ?? []).filter { $0.to == day }.map(\.text) + [own]).filter { !$0.isEmpty }.joined(separator: " + ")
    }
    /// Its session is done another day: this one no longer counts in « 4 / 6 ».
    func isMovedAway(_ habit: Habit, _ day: HabitDay) -> Bool { habit.moves?.contains { $0.from == day } == true }

    struct Missed: Equatable {
        let habit: Habit
        let text: String
        let from: HabitDay
        let to: HabitDay
        /// The session of the day after `to`: it is said, so that nothing piles up.
        let next: String
    }
    /// « Tu as raté … hier. Samedi est libre »: the session of yesterday, when tomorrow has none.
    var missedSession: Missed? {
        for habit in book.habits where habit.kind == .plan {
            let from = today - 1, to = today + 1
            guard book.refused[habit.id.uuidString] != today, isMiss(habit, from), !isMovedAway(habit, from), session(habit, to).isEmpty else { continue }
            return Missed(habit: habit, text: session(habit, from), from: from, to: to, next: session(habit, to + 1))
        }
        return nil
    }
}

extension HabitText {
    /// « Aujourd’hui : course 8 km ».
    static func program(_ session: String) -> String { session.isEmpty ? "Repos aujourd’hui" : "Aujourd’hui : \(session)" }
    static func missed(_ value: HabitRules.Missed) -> String {
        let day = value.to.text("EEEE"), start = "Tu as raté « \(value.text) » hier. \(day.prefix(1).uppercased() + day.dropFirst()) est libre"
        return value.next.isEmpty ? start + "." : start + ", mais vas-y doucement : « \(value.next) » \((value.to + 1).text("EEEE"))."
    }
    /// One day of the week, for the help and VoiceOver.
    static func spoken(_ habit: Habit, _ rules: HabitRules, _ day: HabitDay) -> String {
        let mark = spoken(rules.mark(habit, day)), session = rules.session(habit, day)
        guard !session.isEmpty else { return habit.kind == .plan && mark == spoken(.rest) ? "repos" : mark }
        let to = habit.moves?.last { $0.from == day }?.to
        return "\(session), \(mark)" + (to.map { ", déplacé à \($0.text("EEEE d MMMM"))" } ?? "")
    }
}
#endif
