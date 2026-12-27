#if os(macOS)
import Foundation

/// What Goalong understands of « Lire 12 livres d’ici le 31 décembre », without any AI: a figure, what it counts, a date.
/// All of it is shown under the field before the goal is added.
struct GoalPhrase: Equatable {
    var target: Double?
    var unit = ""
    var lowerIsBetter = false
    var due: HabitDay?
    var kind: Goal.Kind = .finish

    /// « 12 livres d’ici le 31 déc. »
    func summary(today: HabitDay) -> String? {
        let quantity = target.map { (lowerIsBetter ? "moins de " : "") + GoalText.quantity($0, unit) }
        let date = kind == .finish ? due.map { "d’ici le \(GoalText.day($0, today: today, short: true))" } : nil
        let text = [quantity, date].compactMap { $0 }.joined(separator: " ")
        return text.isEmpty ? nil : text.prefix(1).uppercased() + text.dropFirst()
    }
    var measure: Goal.Measure? { target.map { Goal.Measure(unit: unit, target: $0, lowerIsBetter: lowerIsBetter) } }

    static func read(_ text: String, today: HabitDay) -> Self {
        var phrase = Self(), rest = plain(text)
        if let found = date(rest, today: today) {
            phrase.due = found.day
            rest = found.rest
        }
        if let found = figure(rest) {
            phrase.target = found.value
            // As it was written: « Elo », not « elo ».
            phrase.unit = found.unit.isEmpty ? "" : text.range(of: found.unit, options: .caseInsensitive).map { String(text[$0]) } ?? found.unit
            phrase.lowerIsBetter = match("(?:moins de|en dessous de|au-dessous de|sous(?: les)?|descendre à)\\s*$", found.before) != nil
            if ["par jour", "par semaine", "par mois"].contains(where: found.unit.hasSuffix), phrase.due == nil { phrase.kind = .ongoing }
        }
        return phrase
    }

    // MARK: Text

    /// Lower case, one kind of apostrophe and of space.
    private static func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "[\\s\u{a0}\u{202f}]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The groups of the first match; the whole match first, an absent group empty.
    private static func match(_ pattern: String, _ text: String) -> (groups: [String], range: Range<String.Index>)? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(found.range, in: text) else { return nil }
        return ((0..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" }, range)
    }

    // MARK: Date

    private static let months: [(name: String, number: Int)] = [
        ("janvier", 1), ("janv", 1), ("février", 2), ("fevrier", 2), ("févr", 2), ("mars", 3), ("avril", 4), ("avr", 4), ("mai", 5), ("juin", 6),
        ("juillet", 7), ("juil", 7), ("août", 8), ("aout", 8), ("septembre", 9), ("sept", 9), ("octobre", 10), ("oct", 10),
        ("novembre", 11), ("nov", 11), ("décembre", 12), ("decembre", 12), ("déc", 12), ("dec", 12),
    ]
    private static let words = ["un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "six": 6, "sept": 7, "huit": 8, "neuf": 9,
                                "dix": 10, "onze": 11, "douze": 12, "quinze": 15, "vingt": 20, "trente": 30]

    private static func date(_ text: String, today: HabitDay) -> (day: HabitDay, rest: String)? {
        let month = "(" + months.map(\.name).joined(separator: "|") + ")\\.?(?![a-zà-ÿ])", year = "(?: (\\d{4}))?"
        let lead = "(?:d'ici |avant |pour |jusqu'|en |dès )"
        let now = Int(today.text("yyyy")) ?? 0
        func found(_ pattern: String, _ read: ([String]) -> HabitDay?) -> (HabitDay, String)? {
            guard let match = match(pattern, text), let day = read(match.groups), day > today else { return nil }
            var rest = text
            rest.replaceSubrange(match.range, with: " ")
            return (day, rest)
        }
        func number(_ month: String) -> Int { months.first { $0.name == month }?.number ?? 0 }
        /// Without a year, the next one that comes.
        func next(_ year: String, _ make: (Int) -> HabitDay?) -> HabitDay? {
            if let year = Int(year) { return make(year) }
            return make(now).flatMap { $0 > today ? $0 : make(now + 1) }
        }
        func day(_ year: Int, _ month: Int, _ day: Int) -> HabitDay? { HabitDay(key: String(format: "%04d-%02d-%02d", year, month, day)) }
        func last(_ year: Int, _ month: Int) -> HabitDay? { (month == 12 ? day(year + 1, 1, 1) : day(year, month + 1, 1)).map { $0 - 1 } }

        let readers: [(pattern: String, read: ([String]) -> HabitDay?)] = [
            ("(?:\(lead)?(?:au |le |la )?)(\\d{1,2})(?:er)? \(month)\(year)", { groups in
                Int(groups[1]).flatMap { date in next(groups[3]) { day($0, number(groups[2]), date) } }
            }),
            ("(?:\(lead)?(?:au |le )?)(\\d{1,2})/(\\d{1,2})(?:/(\\d{4}))?(?!\\d)", { groups in
                Int(groups[1]).flatMap { date in Int(groups[2]).flatMap { month in next(groups[3]) { day($0, month, date) } } }
            }),
            ("(?:dans |d'ici |en )(\\d{1,3}|\(words.keys.sorted().joined(separator: "|"))) (jours?|semaines?|mois|ans?|années?)(?![a-zà-ÿ])", { groups in
                guard let count = Int(groups[1]) ?? words[groups[1]] else { return nil }
                return groups[2].hasPrefix("jour") ? today + count : groups[2].hasPrefix("semaine") ? today + count * 7
                    : after(today, months: groups[2] == "mois" ? count : count * 12)
            }),
            ("\(lead)?(?:à )?(?:la )?fin (?:de )?(?:l'|d')?année", { _ in
                next("") { day($0, 12, 31) }
            }),
            ("avant (?:le mois de |le mois d')?\(month)\(year)", { groups in
                next(groups[2]) { day($0, number(groups[1]), 1).map { $0 - 1 } }
            }),
            ("\(lead)?(?:à )?(?:la )?fin (?:de |d')?\(month)\(year)", { groups in
                next(groups[2]) { last($0, number(groups[1])) }
            }),
            ("\(lead)\(month)\(year)", { groups in
                next(groups[2]) { last($0, number(groups[1])) }
            }),
            ("(?:d'ici |en |avant )(20\\d{2})(?!\\d)", { groups in
                Int(groups[1]).flatMap { text.contains("avant \($0)") ? day($0, 1, 1).map { $0 - 1 } : day($0, 12, 31) }
            }),
        ]
        for reader in readers { if let value = found(reader.pattern, reader.read) { return value } }
        return nil
    }

    /// The same date some months later; the 31st becomes the last day of a shorter month.
    static func after(_ today: HabitDay, months count: Int) -> HabitDay {
        let parts = today.key.split(separator: "-").compactMap { Int($0) }
        let index = parts[0] * 12 + parts[1] - 1 + count
        for date in stride(from: parts[2], to: 0, by: -1) {
            if let day = HabitDay(key: String(format: "%04d-%02d-%02d", index / 12, index % 12 + 1, date)) { return day }
        }
        return today + count * 30
    }

    // MARK: Figure

    private static let number = "(\\d{1,3}(?: \\d{3})+|\\d+)(?:[,.](\\d+))?(?![/\\d])"
    /// Words that count nothing.
    private static let empty: Set<String> = ["de", "d", "du", "des", "le", "la", "les", "en", "par", "à", "au", "aux", "et", "ou", "avant", "pour", "sur", "chaque", "dans", "avec", "sans", "fini", "finis"]

    private static func decimal(_ whole: String, _ part: String) -> Double? {
        Double(whole.replacingOccurrences(of: " ", with: "") + (part.isEmpty ? "" : ".\(part)"))
    }

    private static func figure(_ text: String) -> (value: Double, unit: String, before: String)? {
        // « 1 h 45 », « 45 min »
        if let found = match("(?<![\\w,.])(\\d{1,4}) ?(?:h|heures?)(?: ?(\\d{1,2})(?: ?min(?:utes?)?)?)?(?![\\w])", text), let hours = Double(found.groups[1]) {
            let minutes = hours * 60 + (Double(found.groups[2]) ?? 0)
            return minutes > 0 ? (minutes, "min", String(text[..<found.range.lowerBound])) : nil
        }
        if let found = match("(?<![\\w,.])(\\d{1,5}) ?min(?:utes?)?(?![\\w])", text), let minutes = Double(found.groups[1]) {
            return minutes > 0 ? (minutes, "min", String(text[..<found.range.lowerBound])) : nil
        }
        let written = words.keys.filter { !["un", "une"].contains($0) }.sorted().joined(separator: "|")
        guard let found = match("(?<![\\w,.'/])(?:\(number)(?: ?(k€|m€|k|m(?= ?€)|millions?|milliers?|mille)(?![\\w]))?|(\(written))(?![\\w])) ?(€|euros?|\\$|dollars?|%|pour cent)?", text),
              var value = found.groups[1].isEmpty ? words[found.groups[4]].map { Double($0) } : decimal(found.groups[1], found.groups[2]) else { return nil }
        let size = found.groups[3], before = String(text[..<found.range.lowerBound]), after = String(text[found.range.upperBound...])
        if size.hasPrefix("k") || size.hasPrefix("mil") && !size.hasPrefix("million") { value *= 1_000 }
        if size.hasPrefix("million") || size.hasPrefix("m") && !size.hasPrefix("mil") { value *= 1_000_000 }
        guard value > 0, value <= Goal.largest else { return nil }
        let money = found.groups[5]
        if size.hasSuffix("€") || money.hasPrefix("€") || money.hasPrefix("euro") || after.range(of: "^ ?d'euros?", options: .regularExpression) != nil { return (value, "€", before) }
        if money.hasPrefix("$") || money.hasPrefix("dollar") { return (value, "$", before) }
        if money == "%" || money == "pour cent" { return (value, "%", before) }
        // The thing counted: one word, two after an adjective, and its rhythm.
        var unit: [String] = [], tail = after.trimmingCharacters(in: .whitespaces)
        if let thing = match("^(?:d'|de )?((?:nouveaux|nouvelles|nouveau|nouvelle|grands?|grandes?|petits?|petites?|premiers?|premières?|bons?|bonnes?) )?([a-zà-ÿ][a-zà-ÿ-]*)", tail),
           !empty.contains(thing.groups[2]) {
            unit = [thing.groups[1].trimmingCharacters(in: .whitespaces), thing.groups[2]].filter { !$0.isEmpty }
            tail = String(tail[thing.range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        if let rhythm = match("^(?:par|chaque|tous les|toutes les) ?(jour|semaine|mois)s?(?![\\w])", tail) { unit.append("par \(rhythm.groups[1])") }
        return (value, String(unit.joined(separator: " ").prefix(40)), before)
    }

    /// A value typed by hand in the unit of the goal: « 412 », « 412 k€ », « 1 h 45 », « 1,5 ». Nil: not a value.
    static func value(_ text: String, unit: String) -> Double? {
        let text = plain(text)
        guard !text.isEmpty else { return nil }
        let sign: Double = text.hasPrefix("-") || text.hasPrefix("−") ? -1 : 1, body = sign < 0 ? String(text.dropFirst()).trimmingCharacters(in: .whitespaces) : text
        if unit == "min" {
            if let found = match("^(\\d{1,4}) ?(?:h|:) ?(\\d{1,2})?(?: ?min)?$", body), let hours = Double(found.groups[1]) { return sign * (hours * 60 + (Double(found.groups[2]) ?? 0)) }
            return match("^(\\d{1,5}) ?(?:min(?:utes?)?)?$", body).flatMap { Double($0.groups[1]) }.map { $0 * sign }
        }
        guard let found = match("^\(number) ?(k|m|)(?: ?(€|\\$|%)|(?: [a-zà-ÿ -]+))?$", body), let value = decimal(found.groups[1], found.groups[2]) else { return nil }
        let scale: Double = found.groups[3] == "k" ? 1_000 : found.groups[3] == "m" ? 1_000_000 : 1
        guard found.groups[4].isEmpty || found.groups[4] == unit, value * scale <= Goal.largest else { return nil }
        return sign * value * scale
    }
}
#endif
