#if os(macOS)
import Foundation

/// What the page makes of « moins de YouTube » or « au plus 30 min de TikTok par jour », without any AI: a name and a
/// time. It is a maximum only when the name is an app of this Mac or a site; else the sentence stays a goal.
struct LessPhrase: Equatable {
    var name: String
    var minutes: Int?

    private static let length = "(\\d{1,3}(?:[.,]\\d)?\\s?(?:h(?:eures?)?(?:\\s?\\d{1,2}(?:\\s?min)?)?|min(?:utes?)?))"
    private static let start = "^(?:passer |rester |être )?", day = "(?:\\s+(?:par|chaque) jour)?"
    private static let most = "(?:(?:au plus|au maximum|maximum|max) |(?:pas plus|moins) d(?:e |'))"

    /// The times people say in words; the longest first.
    private static let spoken = [("une heure et demie", "1 h 30"), ("une demi[- ]heure", "30 min"), ("un quart d'heure", "15 min"), ("une heure", "1 h")]

    static func read(_ text: String) -> Self? {
        var clean = text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "[\\s\u{a0}\u{202f}]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
        for (words, figures) in spoken { clean = clean.replacingOccurrences(of: "\\b" + words + "\\b", with: figures, options: [.regularExpression, .caseInsensitive]) }
        // « au plus 30 min de TikTok par jour »
        if let found = match(start + most + length + day + "\\s+(?:de |d'|sur )(.+?)" + day + "$", clean) { return make(found[1], found[0]) }
        // « 30 min de TikTok par jour au maximum »
        if let found = match(start + length + day + "\\s+(?:de |d'|sur )(.+?)" + day + "\\s+(?:au plus|au maximum|maximum|max)$", clean) { return make(found[1], found[0]) }
        // « moins de YouTube »
        if let found = match(start + "(?:moins de |moins d'|réduire )(?:temps (?:sur|dans) )?([^\\d\\s].*?)" + day + "$", clean) { return make(found[0], nil) }
        return nil
    }

    private static func make(_ name: String, _ length: String?) -> Self? {
        let minutes = length.flatMap(self.minutes)
        guard length == nil || minutes != nil else { return nil }
        return Self(name: name.trimmingCharacters(in: .whitespaces), minutes: minutes)
    }

    /// « 30 », « 30 min », « 1 h 15 », « 1,5 h ». A figure alone is minutes.
    static func minutes(_ text: String) -> Int? {
        let clean = text.lowercased().filter { !$0.isWhitespace }
        if !clean.isEmpty, clean.allSatisfy(\.isNumber) { return Int(clean).flatMap { LessLimit.range.contains($0) ? $0 : nil } }
        return HabitDraft.minutes(clean.replacingOccurrences(of: "heures?", with: "h", options: .regularExpression)
            .replacingOccurrences(of: "minutes?", with: "min", options: .regularExpression))
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    // MARK: The app or the site

    enum Found: Equatable {
        case thing(LessThing)
        /// « youtube.com/shorts »: time is measured by site, never by page.
        case page
    }

    /// An app of this Mac first, then an address, then a site everyone knows by its name.
    @MainActor static func find(_ text: String, apps: [BlockAppRule]) -> Found? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        // The name of an app in full, or a known site, before the first letters of an app.
        if let app = apps.first(where: { fold($0.name) == fold(clean) }) { return .thing(.app(app)) }
        if let site = known(clean) { return .thing(.site(site)) }
        switch BlocageListForm.item(clean, apps: apps) {
        case .app(let app)?: return .thing(.app(app))
        case .site(let site)?:
            guard !site.contains("/") else { return .page }
            return site.contains(".") ? .thing(.site(site)) : nil
        case .symbol?, nil: return nil
        }
    }

    /// « YouTube »: youtube.com.
    private static func known(_ name: String) -> String? {
        let name = fold(name).filter { !$0.isWhitespace }
        guard name.count > 1 || name == "x" else { return nil }
        let hosts = SiteLogoAssets.domains.filter { $0.value == name || $0.key.split(separator: ".").first.map(String.init) == name }.map(\.key)
        return hosts.min { a, b in
            let one = a.hasPrefix(name + "."), two = b.hasPrefix(name + ".")
            return one != two ? one : (a.count, a) < (b.count, b)
        }
    }
    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
    }
}
#endif
