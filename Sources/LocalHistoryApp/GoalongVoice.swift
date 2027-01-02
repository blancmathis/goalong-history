#if os(macOS)
import Foundation

/// The new interface says « tu » and calls the second level of a stop « Strict »; the old one keeps « vous » and
/// « Difficile ». The sentences stay written once, in the old voice: `tu("…")` gives them in the voice of the interface
/// on screen. For texts of the app only, never for what the member wrote nor for what is sent or stored.
func tu(_ text: String) -> String { GoalongNewInterface.current ? GoalongVoice.informal(text) : text }

/// The same with a name the member gave (a list, a password, a task, a site): the name is put back as it was written.
/// « Vos projets » never becomes « Tes projets ».
func tu(_ name: String, _ text: (String) -> String) -> String {
    guard GoalongNewInterface.current else { return text(name) }
    return GoalongVoice.informal(text(GoalongVoice.token)).replacingOccurrences(of: GoalongVoice.token, with: name)
}

enum GoalongVoice {
    /// Stands for a name while the sentence changes voice: a private character, in no text of the app.
    static let token = "\u{E000}"

    /// Groups of words that a word by word reading gets wrong. Read first, in this order.
    static let phrases: [(String, String)] = [
        ("travaillez-vous", "travailles-tu"), ("Travaillez-vous", "Travailles-tu"), ("voulez-vous", "veux-tu"), ("Voulez-vous", "Veux-tu"),
        ("Vous vérifiez puis confirmez", "Tu vérifies puis confirmes"),
        ("Vous ou un agent choisissez", "Tu choisis, ou ton agent,"),
        ("Dites ce", "Dis ce"),
        ("et terminez vers", "et termines vers"),
        ("vous explique et", "t’explique et"),
        ("vous explique", "t’explique"), ("vous l’indiquera", "te l’indiquera"),
        ("vous rappelle", "te rappelle"), ("vous guide", "te guide"), ("vous propose", "te propose"),
        ("vous pose", "te pose"), ("vous distrait", "te distrait"), ("vous faire", "te faire"),
        ("sans vous le", "sans te le"), ("à vous de", "à toi de"),
        ("par vous", "par toi"), ("pour vous", "pour toi"), ("Pour vous", "Pour toi"), ("avec vous", "avec toi"),
        ("vous-même", "toi-même"), ("Connectez-vous", "Connecte-toi"), ("connectez-vous", "connecte-toi"),
        ("Difficile", "Strict"), ("Effacer de l’historique", "Effacer l’historique"),
        // The places of the former Réglages.
        ("Réglages › Envoyer au site Goalong › Configurer les envois", "Réglages › Ce qui sort de ce Mac › Together"),
        ("Réglages › Analyse ChatGPT", "Réglages › Ce qui sort de ce Mac"), ("Réglages › Enregistrement", "Réglages › Ce que Goalong enregistre"),
        // « Blocage » has its own part; the guided day stays in « Travail et concentration ».
        ("le blocage dans Réglages › Modules", "le blocage dans Réglages › Blocage et surveillance"), ("Blocage dans Réglages › Modules", "Blocage dans Réglages › Blocage et surveillance"),
        ("Activez-le dans Réglages › Modules", "Activez-le dans Réglages › Blocage et surveillance"),
        ("groupes de contextes en attente", "moments en attente"), ("jetons par jour, passage manuel compris", "jetons par jour (ce que ChatGPT compte), tes lancements compris"),
        ("Pour chaque groupe : nom", "Pour chaque moment : nom"),
        ("Réglages › Apps et sites", "Réglages › Ce que Goalong enregistre"), ("Réglages › Modules", "Réglages › Travail et concentration"),
        ("Réglages › Permissions", "Réglages › Ce Mac"), ("Réglages › Stockage", "Réglages › Ce Mac"),
        ("suivi du programme dans Concentration", "suivi du programme de ta journée"),
    ]

    /// Nouns that take « ta »; every other one takes « ton ».
    static let feminine: Set<String> = [
        "clé", "confirmation", "connexion", "demande", "définition", "fin", "journée", "limite", "note", "pause", "place",
        "préférence", "relecture", "reprise", "réponse", "session", "sélection", "version", "règle", "liste", "séance", "plage", "part", "validation",
    ]

    /// After « vous »: what the verb becomes after « tu ». A verb in -ez that is not here takes -es.
    static let present: [String: String] = [
        "êtes": "es", "avez": "as", "aviez": "avais", "faites": "fais", "pouvez": "peux", "voulez": "veux",
        "gérez": "gères", "relisez": "relis", "choisissez": "choisis", "répondez": "réponds", "écrivez": "écris", "excluez": "exclus",
        "attendiez": "attendais", "faisiez": "faisais", "supprimiez": "supprimes", "arrêtiez": "arrêtes", "reprenez": "reprends",
    ]

    /// An order. A verb in -ez that is not here loses its « z ».
    static let order: [String: String] = [
        "choisissez": "choisis", "définissez": "définis", "réduisez": "réduis", "raccourcissez": "raccourcis", "mettez": "mets",
        "reprenez": "reprends", "saisissez": "saisis", "écrivez": "écris", "décrivez": "décris", "relisez": "relis",
        "partez": "pars", "revenez": "reviens", "reproduisez": "reproduis", "produisez": "produis", "essayez": "essaie",
        "réessayez": "réessaie", "voyez": "vois", "envoyez": "envoie", "libérez": "libère", "régénérez": "régénère", "attendez": "attends",
    ]
    /// Words in -ez that are not verbs.
    static let kept: Set<String> = ["chez", "assez", "nez", "rendez"]

    private static let cache = NSCache<NSString, NSString>()
    private static let word = try! NSRegularExpression(
        pattern: "(?<!-)\\b(?:([Vv])ous((?: |\\u00A0)(?:(?:ne|le|la|les|en|y) |[nly]['’]|n['’]y )*)([\\p{L}]+)|([Vv])ous\\b|([Vv])otre (propre )?([\\p{L}]+)|([Vv])otre\\b|([Vv])os\\b|([\\p{L}]{2,}ez)\\b)")

    static func informal(_ text: String) -> String {
        guard ["ous", "ez", "otre", "os ", "Difficile", "Effacer de l’historique", "Réglages › ", "dans Concentration"].contains(where: text.contains) else { return text }
        if let known = cache.object(forKey: text as NSString) { return known as String }
        var out = text
        for (old, new) in phrases { out = out.replacingOccurrences(of: old, with: new) }
        let source = out as NSString
        for match in word.matches(in: out, range: NSRange(location: 0, length: source.length)).reversed() {
            func part(_ i: Int) -> String? { match.range(at: i).location == NSNotFound ? nil : source.substring(with: match.range(at: i)) }
            let new: String
            if let v = part(1), let between = part(2), let verb = part(3) {
                new = (v == "V" ? "Tu" : "tu") + between + after(verb)
            } else if let v = part(4) {
                new = v == "V" ? "Toi" : "toi"
            } else if let v = part(5), let noun = part(7) {
                let own = part(6) ?? ""
                new = (v == "V" ? "T" : "t") + (feminine.contains(noun) ? "a " : "on ") + own + noun
            } else if let v = part(8) {
                new = v == "V" ? "Ton" : "ton"
            } else if let v = part(9) {
                new = v == "V" ? "Tes" : "tes"
            } else if let verb = part(10), !kept.contains(verb.lowercased()) {
                new = command(verb)
            } else { continue }
            out = (out as NSString).replacingCharacters(in: match.range, with: new)
        }
        cache.setObject(out as NSString, forKey: text as NSString)
        return out
    }

    private static func after(_ verb: String) -> String {
        if let known = present[verb] { return known }
        if verb.hasSuffix("rez") { return verb.dropLast(2) + "as" } // a future: « pourrez »
        return verb.hasSuffix("ez") ? verb.dropLast(1) + "s" : verb
    }

    private static func command(_ verb: String) -> String {
        let small = verb.lowercased()
        let new = order[small] ?? String(small.dropLast())
        return verb.first?.isUppercase == true ? new.prefix(1).uppercased() + new.dropFirst() : new
    }
}
#endif
