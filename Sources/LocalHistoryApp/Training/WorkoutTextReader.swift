#if os(macOS)
import Foundation

/// Turns the member's own words into steps, in French first, in English too. On the Mac, no network, no model.
enum WorkoutTextReader {
    struct Reading: Equatable {
        var steps: [WorkoutStep] = []
        /// The pieces nothing was read in: said to the member, never dropped in silence.
        var missed: [String] = []
    }

    private static let unit = "(heures?|hours?|hrs?|h|minutes?|mins?|mn|m|secondes?|seconds?|secs?|s)(?![a-zà-ÿ0-9])"
    /// « 1 min 30 », « 1 h 05 », « 90 s », « 1,5 min », « 3:00 ».
    private static let time = "(?:(\\d{1,3}):(\\d{2})(?![:\\d])|(\\d+(?:[.,]\\d+)?)\\s*(?:(h)\\s*(\\d{1,2})(?![\\d.,:])(?:\\s*(?:minutes?|mins?|mn)(?![a-zà-ÿ]))?|(min|mn)\\s*(\\d{1,2})(?:\\s*(?:secondes?|seconds?|secs?|s)(?![a-zà-ÿ])|(?=\\s*(?:$|[;,.)]|de\\s|d['’]|of\\s|repos|récup|pause|rest)))|" + unit + "))"
    private static let restWord = "(?:repos|récupération|récup|recuperation|recup|pause|rest|break)"
    private static let distance = "(\\d+(?:[.,]\\d+)?)\\s*(kilomètres?|kilometres?|kilometers?|km|mètres?|metres?|meters?|m)(?![a-zà-ÿ0-9])"
    private static let between = "(?:\\s*(?:entre\\s+(?:les|chaque)\\s+(?:séries?|tours?|reprises?|rounds?)|between\\s+(?:sets?|rounds?)))?"

    static func read(_ text: String) -> Reading {
        var result = Reading()
        for piece in pieces(text) {
            var part = piece, rest: Int?
            // « 3 min repos 1 min »: the time after the word is the rest, so this order.
            if let found = take(&part, "(?:(?:avec|with|et|and)\\s+)?" + restWord + "\\s*(?:de\\s+|of\\s+|for\\s+|:\\s*)?" + time + between) {
                rest = seconds(found, from: 1)
            } else if let found = take(&part, "(?:(?:avec|with|et|and)\\s+)?" + time + "\\s*(?:de\\s+|d['’]|of\\s+)?" + restWord + "(?![a-zà-ÿ])" + between) {
                rest = seconds(found, from: 1)
            } else if take(&part, "(?:sans|no|without)\\s+" + restWord + "(?![a-zà-ÿ])") != nil { rest = 0 }
            if name(part).isEmpty, !part.contains(where: \.isNumber) {
                // A rest alone belongs to the step before it.
                if let rest, let last = result.steps.indices.last { result.steps[last].restSeconds = rest } else { result.missed.append(piece) }
                continue
            }
            guard let step = step(part, rest: rest ?? 0) else { result.missed.append(piece); continue }
            result.steps.append(step)
        }
        return result
    }

    /// The field « Durée ou répétitions »: « 3:00 », « 3 min », « 12 », « 12 rép. », « 5 km ».
    static func goal(_ text: String) -> StepGoal? {
        var part = longTimes(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let goal = takeGoal(&part), part.trimmingCharacters(in: CharacterSet(charactersIn: " .")).isEmpty else { return nil }
        return goal
    }

    /// The field « Repos »: empty is none, a bare number is seconds.
    static func rest(_ text: String) -> Int? {
        let part = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if part.isEmpty { return 0 }
        if let bare = Int(part) { return (0...3_600).contains(bare) ? bare : nil }
        guard let goal = goal(part), goal.kind == .seconds, goal.amount <= 3_600 else { return nil }
        return goal.amount
    }

    /// « 1:05:00 », as Goalong writes it, becomes « 3900 s ».
    private static func longTimes(_ text: String) -> String {
        var text = text
        while let found = find(text, "(?<![\\d:])(\\d{1,2}):([0-5]\\d):([0-5]\\d)(?![\\d:])") {
            let parts = found.groups.dropFirst().compactMap { Int($0) }
            text.replaceSubrange(found.range, with: "\(parts[0] * 3_600 + parts[1] * 60 + parts[2]) s")
        }
        return text
    }

    // MARK: Pieces

    private static func pieces(_ text: String) -> [String] {
        let plain = longTimes(text).replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        let cut = replace(plain, "\\r?\\n|;|,(?!\\d)|\\s\\+\\s|\\.\\s+(?=[A-ZÀ-Þ0-9])|(?<![a-zà-ÿ])(?:et\\s+|and\\s+)?(?:puis|ensuite|then)(?![a-zà-ÿ])|\\s(?:et|and)\\s+(?=\\d+\\s*[x×*])", with: "\u{1}")
        return cut.split(separator: "\u{1}").map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".-–•"))) }.filter { !$0.isEmpty }
    }

    private static func step(_ text: String, rest: Int) -> WorkoutStep? {
        var part = text, sets = 1, goal: StepGoal?
        if let found = take(&part, "(\\d+)\\s*(?:[x×*]|(?:séries?|series|sets?|rounds?|tours?|reprises?|fois)(?![a-zà-ÿ]))\\s*(?:de\\s+|d['’]|of\\s+)?", leaving: "\u{2}"), let count = Int(found[1]) {
            guard WorkoutStep.setsRange.contains(count) else { return nil }
            sets = count
            // The number right after « 4 x » is what each set asks: « 4 x 8 à 60 kg » is eight repetitions.
            if let mark = part.range(of: "\u{2}") {
                var after = String(part[mark.upperBound...])
                goal = takeGoal(&after, anchored: true)
                let before = String(part[..<mark.lowerBound])
                part = before + " " + after
            }
        } else if let found = take(&part, "\\s[x×*]\\s*(\\d+)\\s*(?:séries?|sets?|fois)?\\s*$"), let count = Int(found[1]) {
            // « Gainage 45 s x 3 ».
            guard WorkoutStep.setsRange.contains(count) else { return nil }
            sets = count
        }
        if goal == nil { goal = takeGoal(&part) }
        guard let goal else { return nil }
        let words = name(part)
        return WorkoutStep(name: words.isEmpty ? "Exercice" : String((words.prefix(1).uppercased() + words.dropFirst()).prefix(60)), sets: sets, goal: goal, restSeconds: min(3_600, rest))
    }

    /// A time first, then a distance, then a number of repetitions. « 45 kg » is none of them.
    private static func takeGoal(_ part: inout String, anchored: Bool = false) -> StepGoal? {
        let start = anchored ? "^\\s*" : ""
        // « 400 m » is a distance, « 5 m » is a time.
        if let found = match(part, start + distance), let metres = metres(found), metres >= 100 {
            // « 5 km en 30 min » has a timer, and its distance stays in the name.
            var without = part
            _ = take(&without, start + distance)
            if !anchored, let time = match(without, "(?:(?:en|in|pendant|for)\\s+)?" + time), let value = seconds(time, from: 1), value > 0,
               let range = part.range(of: time[0]) {
                part.replaceSubrange(range, with: " ")
                return .seconds(value)
            }
            part = without
            return metres <= 500_000 ? .metres(metres) : nil
        }
        if let found = take(&part, start + time) {
            guard let value = seconds(found, from: 1), (1...86_400).contains(value) else { return nil }
            return .seconds(value)
        }
        let numbers = [start + "(\\d+)\\s*(?:répétitions?|repetitions?|réps?|reps?)(?![a-zà-ÿ])\\.?", start + "(?<![\\d.,])(\\d+)(?![\\d.,:]|\\s*(?:kg|kilos?|lbs?|%|°))"]
        for pattern in numbers {
            if let found = take(&part, pattern) {
                guard let value = Int(found[1]), (1...1_000).contains(value) else { return nil }
                return .reps(value)
            }
        }
        return nil
    }

    /// The words left once the numbers are out, without the small words that held them.
    private static func name(_ text: String) -> String {
        var words = replace(text, "\\s+", with: " ")
        words = replace(words, "^(?:(?:de|du|des|of|for|with|avec|pendant|en|à|a|et|and|puis)(?![a-zà-ÿ'’])|d['’]|[:.,\\-–\\s])+", with: "")
        return replace(words, "(?:(?<![a-zà-ÿ'’])(?:de|du|des|of|for|with|avec|pendant|en|à|et|and)|\\sd['’]|[:.,\\-–\\s])+$", with: "")
    }

    // MARK: Numbers

    private static func metres(_ found: [String]) -> Int? {
        guard let value = number(found[1]) else { return nil }
        return found[2].lowercased().hasPrefix("k") ? Int((value * 1_000).rounded()) : Int(value.rounded())
    }

    /// The eight groups of `time`, from `index`.
    private static func seconds(_ found: [String], from index: Int) -> Int? {
        if let minutes = Int(found[index]), let rest = Int(found[index + 1]) { return rest < 60 ? minutes * 60 + rest : nil }
        guard let value = number(found[index + 2]), value < 100_000 else { return nil }
        if let minutes = Int(found[index + 4]) { return Int(value * 3_600) + minutes * 60 }
        if let small = Int(found[index + 6]) { return Int(value * 60) + small }
        let unit = found[index + 7].lowercased()
        return Int((value * (unit.hasPrefix("h") ? 3_600 : unit.hasPrefix("m") ? 60 : 1)).rounded())
    }

    private static func number(_ text: String) -> Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }

    // MARK: Patterns

    private static func find(_ text: String, _ pattern: String) -> (range: Range<String.Index>, groups: [String])? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(found.range, in: text) else { return nil }
        return (range, (0..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" })
    }

    /// The groups of the first match, absent ones empty.
    private static func match(_ text: String, _ pattern: String) -> [String]? { find(text, pattern)?.groups }

    private static func take(_ text: inout String, _ pattern: String, leaving mark: String = " ") -> [String]? {
        guard let found = find(text, pattern) else { return nil }
        text.replaceSubrange(found.range, with: mark)
        return found.groups
    }

    private static func replace(_ text: String, _ pattern: String, with value: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: NSRegularExpression.escapedTemplate(for: value))
    }
}
#endif
