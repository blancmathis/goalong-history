#if os(macOS)
import Foundation

/// « lire 20 minutes chaque soir »: the habit a sentence says, its length, its number, its days and its moment. What is
/// understood leaves the name; what is not stays in it.
enum HabitPhrase {
    struct Found: Equatable {
        var name: String
        var kind = Habit.Kind.simple
        var minutes: Int?
        var times: Int?
        var per: Habit.Period?
        var weekdays = Habit.everyDay
        /// « Le soir ».
        var anchor = ""
        /// « courir 5 km dans 4 semaines »: an aim with its date, not a habit.
        var isDated = false
    }

    private static let count = #"(\d{1,3}|une?|deux|trois|quatre|cinq|six|sept|huit|neuf|dix|douze|quinze|vingt-cinq|vingt|trente|quarante-cinq|quarante|cinquante|soixante)"#
    private static let start = #"(?<![\p{L}\d])"#, end = #"(?![\p{L}\d])"#
    private static let dayNames = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"]
    private static let day = "(?:" + dayNames.joined(separator: "|") + ")s?"
    private static let moments = ["matin": "Le matin", "midi": "Le midi", "soir": "Le soir", "nuit": "La nuit", "après-midi": "L’après-midi"]
    private static let moment = #"(matin|midi|soir|nuit|après-midi)s?"#

    static func read(_ text: String, today: HabitDay) -> Found {
        let whole = tidy(text)
        var rest = whole, found = Found(name: whole), hasRhythm = false
        // « Moins de 2 h d’écran », « 3 cafés par jour au plus »: a maximum is not something to do for that long.
        let isMost = match(start + #"(?:moins\s+de|pas\s+plus|au\s+plus|maximum|max)"# + end, rest) != nil

        if !isMost {
            if let groups = take(start + count + #"\s*(?:fois|x|×)\s*(?:par\s+|/\s*|dans\s+la\s+|chaque\s+|la\s+|le\s+)(jours?|semaines?)"# + end, &rest), let times = groups[0].flatMap(number) {
                let isDay = groups[1]?.lowercased().hasPrefix("j") == true
                if !(isDay && times == 1) { found.kind = .count; found.times = times; found.per = isDay ? .day : .week }
                hasRhythm = true
            } else if let groups = take(start + count + #"\s*jours?\s*(?:par\s+|/\s*)semaine"# + end, &rest), let times = groups[0].flatMap(number) {
                if times < 7 { found.kind = .count; found.times = times; found.per = .week }
                hasRhythm = true
            }
        }
        if let days = days(&rest) {
            hasRhythm = true
            if found.times == nil { found.weekdays = days }
        }
        if let groups = take(start + #"(?:chaque|tous\s+les|le|la|l['’]|par)\s*"# + moment + end, &rest), let word = groups[0]?.lowercased() {
            found.anchor = moments[word] ?? ""; hasRhythm = true
        }
        if !isMost, found.times == nil, take(start + #"(?:chaque\s+|toutes\s+les\s+|par\s+)semaines?"# + end, &rest) != nil {
            // « Chaque semaine, le lundi » is every Monday; alone, it is once a week.
            if found.weekdays == Habit.everyDay { found.kind = .count; found.times = 1; found.per = .week }
            hasRhythm = true
        }
        if !isMost, found.times == nil, let minutes = length(&rest) { found.kind = .time; found.minutes = minutes }

        // The moment of a number has no place on its line: it stays in the name.
        if found.kind == .count, !found.anchor.isEmpty { rest += " " + found.anchor.prefix(1).lowercased() + found.anchor.dropFirst(); found.anchor = "" }
        found.name = tidy(rest)
        // « 20 minutes chaque soir »: nothing says what. The words stay as they are written.
        if found.name.isEmpty { found.name = whole }
        let goal = GoalPhrase.read(text, today: today)
        found.isDated = !hasRhythm && goal.kind == .finish && goal.due != nil
        if found.isDated { found = Found(name: whole, isDated: true) }
        return found
    }

    // MARK: The parts of a sentence

    private static func days(_ rest: inout String) -> [Int]? {
        if take(start + #"(?:en\s+semaine|(?:tous\s+)?les\s+jours\s+de\s+(?:la\s+)?semaine|du\s+lundi\s+au\s+vendredi)"# + end, &rest) != nil { return Habit.workDays }
        if take(start + #"(?:le|les|chaque|tous\s+les)\s+week-?\s?ends?"# + end, &rest) != nil { return [6, 7] }
        // « Le lundi 4 janvier » is a date.
        let more = #"(?:\s*(?:,|et)\s*(?:le\s+|les\s+)?"# + day + end + ")"
        for pattern in [#"(?:chaque|tous\s+les|les|le)\s+"# + day + end + more + "*", day + end + more + "+"] {
            guard let hit = match(start + pattern + #"(?!\s+\d)"#, rest) else { continue }
            let words = (rest as NSString).substring(with: hit.range).lowercased()
            rest = (rest as NSString).replacingCharacters(in: hit.range, with: " ")
            // « Le lundi soir ».
            if let after = match(#"^(.*\S)\s+(matin|midi|soir|nuit|après-midi)$"#, tidy(rest)), let name = after.groups[0], let word = after.groups[1] { rest = name + " le " + word }
            return dayNames.indices.filter { words.contains(dayNames[$0]) }.map { $0 + 1 }
        }
        return take(start + #"(?:chaque\s+jour|tous\s+les\s+jours|quotidiennement|par\s+jour)"# + end, &rest) == nil ? nil : Habit.everyDay
    }

    /// An hour of the day (« à 7 h ») and a speed (« en 25 min ») are not a length.
    private static func length(_ rest: inout String) -> Int? {
        for (words, minutes) in [(#"(?:une\s+)?demi-heure"#, 30), (#"(?:un\s+)?quart\s+d['’]heure"#, 15)] where match(start + words + end, rest) != nil {
            _ = take(start + #"(?:pendant\s+|durant\s+)?"# + words + end, &rest)
            return minutes
        }
        let pattern = start + #"(?:(à|a|après|avant|vers|dès|jusqu['’]à|entre|et|en|sous|dans)\s+)?(?:pendant\s+|durant\s+)?"# + count
            + #"\s*(?:(min|minutes?|mn)|(?:h|heures?)(?:\s*(\d{1,2})(?:\s*min(?:utes?)?)?)?)"# + end + #"(\s+(?:de\s+|d['’])\p{L}+)?"#
        for hit in matches(pattern, rest) where hit.groups[0] == nil {
            guard let value = hit.groups[1].flatMap(number) else { continue }
            let minutes = hit.groups[2] != nil ? value : value * 60 + (hit.groups[3].flatMap { Int($0) } ?? 0)
            guard (1...1_440).contains(minutes) else { continue }
            // « Faire 20 minutes de sport »: without its length, the sentence would not stand.
            if hit.groups[4] == nil { rest = (rest as NSString).replacingCharacters(in: hit.range, with: " ") }
            return minutes
        }
        return nil
    }

    private static func number(_ text: String) -> Int? {
        let word = text.lowercased()
        return Int(word) ?? (word == "un" || word == "une" ? 1 : RoundPhrase.days(word))
    }

    /// No « je » (the field says it), no small word left alone at the end.
    private static func tidy(_ text: String) -> String {
        let marks = CharacterSet(charactersIn: ",;:.–—-·").union(.whitespacesAndNewlines)
        var rest = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: marks)
        rest = rest.replacingOccurrences(of: #"^(?:je\s+veux\s+|je\s+|j['’])"#, with: "", options: [.regularExpression, .caseInsensitive])
        rest = rest.replacingOccurrences(of: #"(?:[\s,]+(?:pendant|durant|et|par|le|la))+$"#, with: "", options: [.regularExpression, .caseInsensitive])
        rest = rest.replacingOccurrences(of: #"\s+([,.])"#, with: "$1", options: .regularExpression).trimmingCharacters(in: marks)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    private typealias Hit = (range: NSRange, groups: [String?])
    private static func matches(_ pattern: String, _ text: String) -> [Hit] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return expression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map { result in
            (result.range, (1..<max(1, result.numberOfRanges)).map { index in
                let range = result.range(at: index)
                return range.location == NSNotFound ? nil : (text as NSString).substring(with: range)
            })
        }
    }
    private static func match(_ pattern: String, _ text: String) -> Hit? { matches(pattern, text).first }
    private static func take(_ pattern: String, _ text: inout String) -> [String?]? {
        guard let hit = match(pattern, text) else { return nil }
        text = (text as NSString).replacingCharacters(in: hit.range, with: " ")
        return hit.groups
    }
}

extension HabitDraft {
    /// What the sentence says, in the sheet.
    init(_ found: HabitPhrase.Found, onAdded: @escaping () -> Void = {}) {
        self.init(new: found.name, onAdded: onAdded)
        kind = found.kind; weekdays = found.weekdays; anchor = found.anchor
        if let minutes = found.minutes { hours = Self.written(minutes) }
        if let count = found.times { times = String(count) }
        if let value = found.per { per = value }
    }
}
#endif
