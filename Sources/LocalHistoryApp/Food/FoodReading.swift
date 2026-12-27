#if os(macOS)
import Foundation

/// How a word is compared: no accent, no plural, no link word.
enum FoodWords {
    static let links: Set<String> = ["a", "au", "aux", "d", "de", "des", "du", "en", "l", "la", "le", "les"].reduce(into: []) { $0.insert(stem($1)) }

    static func fold(_ word: String) -> String {
        word.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "œ", with: "oe").folding(options: .diacriticInsensitive, locale: nil)
    }
    static func stem(_ folded: String) -> String { folded.count > 3 && (folded.hasSuffix("s") || folded.hasSuffix("x")) ? String(folded.dropLast()) : folded }
    static func key(_ word: String) -> String {
        let folded = fold(word)
        // Without accents, « pâtes », « pâté » and « pâte à tartiner » are one word.
        if folded == "pate" || folded == "pates" {
            if stem(word.precomposedStringWithCanonicalMapping.lowercased()).hasSuffix("é") { return "terrine" }
            return folded
        }
        return stem(folded)
    }
    /// « Beurre de cacahuète » → beurre, cacahuete.
    static func name(_ text: String) -> [String] {
        text.split { " '’-".contains($0) }.map { key(String($0)) }.filter { !links.contains($0) }
    }
}

/// What a sentence says was eaten. What is not in the table, or has no known weight, is said and never guessed.
struct FoodReading: Equatable {
    struct Item: Equatable {
        let food: Food
        let grams: Double
        /// The person wrote no weight: the portion is the one of Goalong.
        let isUsual: Bool
        var values: FoodValues { food.values(grams: grams) }
        var weight: String { "\(GoalongUIFormat.number(grams.rounded()))\u{00A0}\(food.isDrink ? "ml" : "g")" }
    }
    var items: [Item] = []
    var unknown: [String] = []
    var total: FoodValues { items.reduce(FoodValues()) { $0 + $1.values } }

    static let mostGrams = 3_000.0

    init(_ text: String) {
        for part in Self.parts(text) { read(part) }
    }

    // MARK: Parts and words

    private struct Word {
        let range: Range<String.Index>
        let key: String
        var number: Double?
        /// Written with digits: « 150 g » needs them, « un demi litre » does not.
        var isDigits = false
        /// « un », « une »: one, or simply the article.
        var isArticle = false
    }

    /// Commas, « et », « avec »… cut the sentence. « 1,5 » stays whole.
    static func parts(_ text: String) -> [String] {
        var parts = [""]
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            let decimal = index > 0 && index + 1 < characters.count && characters[index - 1].isNumber && characters[index + 1].isNumber
            // « 1 c. à s. »: one letter and a dot is a short word.
            let short = character == "." && index > 0 && characters[index - 1].isLetter && (index == 1 || !characters[index - 2].isLetter)
            if short { parts[parts.count - 1].append(" ") } else if ";+&\n:()!?".contains(character) || (",.".contains(character) && !decimal) { parts.append("") } else { parts[parts.count - 1].append(character) }
        }
        return parts.flatMap { part in
            var pieces: [[Substring]] = [[]]
            for word in part.split(whereSeparator: \.isWhitespace) {
                if ["et", "avec", "puis", "plus"].contains(word.lowercased()) { pieces.append([]) } else { pieces[pieces.count - 1].append(word) }
            }
            return pieces.map { $0.joined(separator: " ") }.filter { !$0.isEmpty }
        }
    }

    private static let numbers: [String: Double] = ["un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "six": 6, "sept": 7, "huit": 8, "neuf": 9,
        "dix": 10, "douze": 12, "demi": 0.5, "demie": 0.5, "moitie": 0.5, "quart": 0.25, "½": 0.5, "¼": 0.25, "¾": 0.75, "1/2": 0.5, "1/4": 0.25, "3/4": 0.75]
    private static let units: [String: (grams: Double, isVolume: Bool)] = ["g": (1, false), "gr": (1, false), "gramme": (1, false), "kg": (1_000, false), "kilo": (1_000, false),
        "ml": (1, true), "cl": (10, true), "l": (1_000, true), "litre": (1_000, true)]
    /// Said of an amount, but nobody can weigh them.
    private static let vague: Set<String> = Set(["peu", "pincée", "louche", "plat", "paquet", "saladier", "barquette", "sachet", "boîte", "pot", "verre", "bol"].map(FoodWords.key))
    /// These change nothing in the count.
    private static let quiet: Set<String> = Set(["petit", "petite", "grand", "grande", "gros", "grosse", "bon", "bonne", "mon", "ma", "mes", "quelques", "cuit", "cuite", "cru", "crue",
        "grillé", "grillée", "rôti", "rôtie", "poêlé", "poêlée", "sauté", "sautée", "vapeur", "nature", "bio", "frais", "fraîche", "maison", "chaud", "chaude", "froid", "froide",
        "entier", "entière", "vert", "verte", "rouge", "jaune", "noir", "noire", "blanc", "blanche", "gazeuse", "plate", "four", "midi", "matin", "soir"].map(FoodWords.key))

    private static func words(_ part: String) -> [Word] {
        var words: [Word] = [], start: String.Index?, digits = false
        func close(_ end: String.Index) {
            guard let from = start else { return }
            let raw = String(part[from..<end]), folded = FoodWords.fold(raw)
            var word = Word(range: from..<end, key: FoodWords.key(raw), number: numbers[folded] ?? (digits ? Double(raw.replacingOccurrences(of: ",", with: ".")) : nil))
            word.isDigits = digits && word.number != nil; word.isArticle = folded == "un" || folded == "une"
            words.append(word); start = nil
        }
        for index in part.indices {
            let character = part[index]
            if " '’-".contains(character) { close(index); continue }
            // « 150g » is a number and a unit.
            let isDigit = character.isNumber || (digits && start != nil && ",./".contains(character))
            if start != nil, isDigit != digits { close(index) }
            if start == nil { start = index; digits = isDigit }
        }
        close(part.endIndex)
        return spoons(words)
    }

    /// « Cuillère à soupe », « c. à s. », « cas » → cuillere. « Cuillère à café », « cac » → cac.
    private static func spoons(_ words: [Word]) -> [Word] {
        var joined: [Word] = [], index = 0
        while index < words.count {
            let word = words[index]
            if ["cuillere", "cuilleree", "cuill", "c"].contains(word.key) {
                if index + 2 < words.count, words[index + 1].key == "a", let size = ["soupe": "cuillere", "s": "cuillere", "cafe": "cac", "c": "cac"][words[index + 2].key] {
                    joined.append(Word(range: word.range.lowerBound..<words[index + 2].range.upperBound, key: size)); index += 3; continue
                }
                if word.key != "c" { joined.append(Word(range: word.range, key: "cuillere")); index += 1; continue }
            }
            joined.append(word.key == "cas" ? Word(range: word.range, key: "cuillere") : word)
            index += 1
        }
        return joined
    }

    /// The longest name that starts here, link words left out.
    private static func food(_ words: [Word], at index: Int) -> (food: Food, end: Int)? {
        for (name, food) in FoodTable.byWord[words[index].key] ?? [] {
            var next = index + 1, matched = 1
            while matched < name.count, next < words.count {
                if words[next].key == name[matched] { matched += 1 } else if !FoodWords.links.contains(words[next].key) { break }
                next += 1
            }
            if matched == name.count { return (food, next) }
        }
        return nil
    }

    // MARK: One part

    private mutating func read(_ part: String) {
        let words = Self.words(part)
        guard !words.isEmpty else { return }
        let found = (items.count, unknown.count)
        /// Where the amount being read starts, and what it is.
        var amount: Int?, count: Double?, article = false, weight: (grams: Double, isVolume: Bool)?, measure: String?
        /// Words nobody knows, side by side.
        var strange: Range<Int>?, loose: [Range<Int>] = []
        func clear() { amount = nil; count = nil; article = false; weight = nil; measure = nil }
        func closeStrange() { if let run = strange { loose.append(run); strange = nil } }
        func nextFood(_ from: Int) -> Food? { (from..<max(from, words.count)).lazy.compactMap { Self.food(words, at: $0)?.food }.first }
        func said(_ range: Range<Int>) -> String { String(part[words[range.lowerBound].range.lowerBound..<words[range.upperBound - 1].range.upperBound]) }
        var index = 0
        while index < words.count {
            let word = words[index]
            // « Sans sucre »: nothing more to count.
            if word.key == "san" { break }
            if let number = word.number {
                closeStrange()
                if index + 1 < words.count, let unit = Self.units[words[index + 1].key], word.isDigits || words[index + 1].key.count > 3 {
                    let written = (grams: number * unit.grams, isVolume: unit.isVolume)
                    // « Riz 150 g »
                    if amount == nil, items.count > found.0, let last = items.last, last.isUsual, nextFood(index + 2) == nil,
                       let grams = Self.grams(last.food, count: nil, article: false, weight: written, measure: nil) {
                        items[items.count - 1] = Item(food: last.food, grams: grams, isUsual: false)
                    } else {
                        amount = amount ?? index; weight = written
                    }
                    index += 2; continue
                }
                // « La moitié d’une pizza », « une demi-baguette ».
                if let before = count, before < 1 || number < 1 { count = before * number; article = false } else { count = number; article = word.isArticle }
                amount = amount ?? index; index += 1; continue
            }
            // « Noix de beurre » is a measure, « noix » a food.
            let portion = word.key == "portion"
            if portion || (FoodTable.measureWords.contains(word.key) && index + 1 < words.count && nextFood(index + 1)?.measures[word.key] != nil && Self.food(words, at: index).map({ $0.end == index + 1 }) ?? true) {
                closeStrange(); amount = amount ?? index; measure = word.key; index += 1; continue
            }
            if let (food, end) = Self.food(words, at: index) {
                closeStrange()
                if let grams = Self.grams(food, count: count, article: article, weight: weight, measure: measure ?? (food.measures[word.key] == nil || count == nil ? nil : word.key)) {
                    items.append(Item(food: food, grams: grams, isUsual: weight == nil))
                } else {
                    unknown.append(said((amount ?? index)..<end))
                }
                clear(); index = end
                if food.takesTheRest { while index < words.count, words[index].number == nil, words[index].key != "san", !Self.isBeside(words, index) { index += 1 } }
                if food.holdsItsEggs { index = Self.afterEggs(words, from: index) }
                continue
            }
            if FoodTable.measureWords.contains(word.key) || Self.vague.contains(word.key) {
                closeStrange(); amount = amount ?? index; measure = word.key; index += 1; continue
            }
            if !FoodWords.links.contains(word.key), !Self.quiet.contains(word.key) {
                strange = (strange?.lowerBound ?? amount ?? index)..<(index + 1); clear()
            }
            index += 1
        }
        closeStrange()
        if (items.count, unknown.count) == found { unknown.append(part.trimmingCharacters(in: .whitespaces)); return }
        if let amount, !article { loose.append(amount..<max(amount + 1, min(index, words.count))) }
        unknown += loose.map(said)
    }

    /// « Burger frites coca »: chips and a drink are not in the burger. « Glace au café » is an ice cream.
    private static func isBeside(_ words: [Word], _ index: Int) -> Bool {
        guard !FoodWords.links.contains(words[index - 1].key), let food = food(words, at: index)?.food else { return false }
        return food.isDrink || food.words.contains(["frite"])
    }

    private static func afterEggs(_ words: [Word], from index: Int) -> Int {
        guard let egg = words[index...].firstIndex(where: { !FoodWords.links.contains($0.key) && $0.number == nil }), words[egg].key == "oeuf" else { return index }
        return egg + 1
    }

    /// Nil = no weight can be said: a measure this food does not have, a number of plates, or far too much.
    private static func grams(_ food: Food, count: Double?, article: Bool, weight: (grams: Double, isVolume: Bool)?, measure: String?) -> Double? {
        let piece = food.measures["1"], grams: Double?
        if let weight {
            grams = weight.isVolume && !food.isDrink ? nil : weight.grams
        } else if let measure {
            grams = (food.measures[measure] ?? (measure == "portion" ? food.portion : nil)).map { $0 * (count ?? 1) }
        } else if let count {
            grams = article || count <= 1 ? (piece ?? food.portion) * count : piece.map { $0 * count }
        } else {
            grams = food.portion
        }
        return grams.flatMap { $0 > 0 && $0 <= mostGrams ? $0 : nil }
    }
}
#endif
