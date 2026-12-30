#if os(macOS)
import Foundation

/// « Sortir une app tous les 12 jours »: the rhythm said in a sentence, and the rest of it. A week is 7 days and a month 30:
/// a round counts civil days, never hours.
enum RoundPhrase {
    struct Found: Equatable {
        var every: Int
        /// The sentence without its rhythm; empty when it says nothing else.
        var name: String
    }

    private static let simple: [String: Int] = [
        "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "six": 6, "sept": 7, "huit": 8, "neuf": 9, "dix": 10, "onze": 11, "douze": 12, "treize": 13,
        "quatorze": 14, "quinze": 15, "seize": 16, "dix-sept": 17, "dix-huit": 18, "dix-neuf": 19, "vingt": 20, "trente": 30,
        "quarante": 40, "cinquante": 50, "soixante": 60,
    ]
    /// And « vingt et un », « trente-deux », « soixante-dix », « quatre-vingt-quinze ».
    private static let words: [String: Int] = {
        var words = simple
        for (ten, value) in simple where value >= 20 {
            words[ten + "-et-un"] = value + 1; words[ten + "-et-une"] = value + 1
            for (unit, more) in simple where (2...9).contains(more) { words[ten + "-" + unit] = value + more }
        }
        words["soixante-et-onze"] = 71; words["quatre-vingts"] = 80; words["quatre-vingt"] = 80; words["quatre-vingt-un"] = 81; words["quatre-vingt-une"] = 81
        for (unit, more) in simple where (2...19).contains(more) {
            words["quatre-vingt-" + unit] = 80 + more
            if more == 10 || more > 11 { words["soixante-" + unit] = 60 + more }
        }
        return words
    }()
    private static let count = #"(\d{1,4}|\p{L}[\p{L}-]*(?:\s+et\s+(?:une?|onze)(?!\p{L}))?)"#
    private static let rhythm = #"(?<![\p{L}\d])tou(?:te)?s\s+les\s+(?:"# + count + #"\s+)?(jours?|semaines?|mois)(?![\p{L}\d])"#
    private static let oneIn = #"(?<![\p{L}\d])un\s+jour\s+sur\s+"# + count + #"(?![\p{L}\d])"#
    private static let length = #"^"# + count + #"(?:\s*(jours?|j|semaines?|mois))?$"#

    /// Nil without a rhythm, and for « tous les jours » or « toutes les semaines »: those are habits. A number a round
    /// cannot have is given as it is written, so that the sheet can say why.
    static func read(_ text: String) -> Found? {
        let days: Int, range: NSRange
        if let match = match(rhythm, text) {
            // « Toutes les semaines » has no number; « tous les quelques jours » has a word that is not one.
            guard let count = match.groups[0] == nil ? 1 : match.groups[0].flatMap(number), let unit = match.groups[1].map(size), count > 0,
                  count > 1 || unit > 7 else { return nil }
            (days, range) = (count * unit, match.range)
        } else if let match = match(oneIn, text) {
            guard let count = match.groups[0].flatMap(number), count > 1 else { return nil }
            (days, range) = (count, match.range)
        } else { return nil }
        return Found(every: days, name: name((text as NSString).replacingCharacters(in: range, with: " ")))
    }

    /// What the field « Tous les » holds: « 12 », « 12 jours », « 2 semaines », « douze ».
    static func days(_ text: String) -> Int? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = match(length, clean) else { return read(clean)?.every }
        return match.groups[0].flatMap(number).map { $0 * (match.groups[1].map(size) ?? 1) }
    }

    private static func number(_ text: String) -> Int? { Int(text) ?? words[text.lowercased().replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)] }
    private static func size(_ unit: String) -> Int {
        switch unit.lowercased().first {
        case "s": return 7
        case "m": return 30
        default: return 1
        }
    }
    private static func name(_ text: String) -> String {
        let marks = CharacterSet(charactersIn: ",;:.–—-·").union(.whitespacesAndNewlines)
        var rest = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: marks)
        // The field already says « je ».
        if rest.lowercased().hasPrefix("je ") { rest = String(rest.dropFirst(3)) }
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }
    private static func match(_ pattern: String, _ text: String) -> (range: NSRange, groups: [String?])? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let result = expression.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
        let groups = (1..<result.numberOfRanges).map { index -> String? in
            let range = result.range(at: index)
            return range.location == NSNotFound ? nil : (text as NSString).substring(with: range)
        }
        return (result.range, groups)
    }
}

extension RoundsCenter {
    /// « Sortir une app tous les 12 jours »: the round begins today, open on its first step. False: the sheet asks what is missing.
    func make(_ found: RoundPhrase.Found) -> Bool {
        guard !isReadOnly, !found.name.isEmpty, Round.rhythms.contains(found.every) else { return false }
        refresh()
        return saveThenWrite(Round(name: String(found.name.prefix(Round.nameLimit)), every: found.every, start: rules.today))
    }
}
#endif
